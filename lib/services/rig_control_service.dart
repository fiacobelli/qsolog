// lib/services/rig_control_service.dart
//
// Talks to Hamlib's `rigctld` daemon: discovers/auto-starts it, lists the
// rig models it supports, and polls/pushes VFO frequency + mode over its
// line-based "netrigctl" TCP protocol (default port 4532).
//
// Every public method here is best-effort and never throws — callers
// (AppState) treat a missing/unreachable rig exactly like "no rig control
// configured at all". See rig_control_spec.md for the full design.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import '../models/models.dart';
import 'win32_job_object.dart';

class RigControlService {
  Socket? _socket;
  String? _socketHost;
  int? _socketPort;
  StreamController<String>? _lines;

  List<RigModel>? _cachedModels;

  // The rigctld process this app itself spawned, if any — tracked so we
  // know it's ours to kill (on app exit) or kill-and-restart (on a rig
  // switch), and never touch a daemon we didn't start.
  Process? _managedProcess;
  String? _managedRigId;

  // On Windows, backs up Dart-side cleanup with an OS-enforced guarantee:
  // a spawned rigctld is killed the instant this app's own process ends,
  // for any reason (graceful close, crash, force-kill) — see
  // win32_job_object.dart for why this is necessary.
  final Win32JobObject? _jobObject = Platform.isWindows ? Win32JobObject() : null;

  // Port actually in use for a given rig id, when it differs from
  // RigDefinition.rigctldPort — set when a randomly offset port had to be
  // picked to avoid colliding with a rigctld instance this app doesn't
  // control. Not persisted; chosen fresh each time it's needed.
  final Map<String, int> _effectivePort = {};
  final Random _random = Random();

  int _portFor(RigDefinition rig) => _effectivePort[rig.id] ?? rig.rigctldPort;

  static const _commonWindowsDirs = [
    r'C:\Program Files\hamlib\bin',
    r'C:\Program Files (x86)\hamlib\bin',
  ];
  static const _commonUnixDirs = [
    '/usr/local/bin',
    '/opt/homebrew/bin',
    '/usr/bin',
  ];

  // Hamlib mode name -> app mode. Only unambiguous mappings are included;
  // anything else (PKTUSB, PKTLSB, DIGITAL variants, ...) is left out on
  // purpose since the rig alone can't tell which digital mode is running
  // on top of the sideband.
  static const _hamlibToAppMode = {
    'CW': 'CW',
    'CWR': 'CW',
    'USB': 'SSB',
    'LSB': 'SSB',
    'FM': 'FM',
    'WFM': 'FM',
    'AM': 'AM',
    'RTTY': 'RTTY',
    'RTTYR': 'RTTY',
  };

  // App mode -> Hamlib mode, used when pushing. Digital modes have no
  // dedicated Hamlib mode on most rigs — they run on top of USB.
  static const _appToHamlibMode = {
    'CW': 'CW',
    'AM': 'AM',
    'FM': 'FM',
    'RTTY': 'RTTY',
    'FT8': 'USB',
    'FT4': 'USB',
    'PSK31': 'USB',
    'JS8': 'USB',
    'DIGITAL': 'USB',
  };

  /// Maps a Hamlib mode name (as reported by rigctld) to this app's mode
  /// string, or null if the mapping would be ambiguous (caller should leave
  /// its existing mode untouched rather than guess).
  static String? hamlibModeToApp(String hamlibMode) =>
      _hamlibToAppMode[hamlibMode.trim().toUpperCase()];

  /// Maps this app's mode string to a Hamlib mode name to push to the rig.
  /// SSB splits into USB/LSB by the usual ham convention (LSB below 10 MHz).
  static String? appModeToHamlib(String appMode, double freqMhz) {
    final upper = appMode.trim().toUpperCase();
    if (upper == 'SSB') return freqMhz < 10.0 ? 'LSB' : 'USB';
    return _appToHamlibMode[upper];
  }

  // ── Executable discovery ────────────────────────────────────────────────

  /// Expands a leading `~` to the user's home directory — the shell does
  /// this normally, but a raw path typed into a text field and handed
  /// straight to `dart:io` never gets that expansion.
  String _expandHome(String path) {
    if (!path.startsWith('~')) return path;
    final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    if (home == null || home.isEmpty) return path;
    if (path == '~') return home;
    if (path.startsWith('~/') || path.startsWith('~\\')) {
      return '$home${path.substring(1)}';
    }
    return path;
  }

  Future<String?> _findExecutable(String? overridePath) async =>
      (await _locateExecutable(overridePath)).path;

  /// Same search as [_findExecutable], but also returns every location it
  /// checked (in order), so a "not found" result can tell the user exactly
  /// where it looked instead of a generic message.
  Future<({String? path, List<String> tried})> _locateExecutable(String? overridePath) async {
    final exeName = Platform.isWindows ? 'rigctld.exe' : 'rigctld';
    final tried = <String>[];

    if (overridePath != null && overridePath.trim().isNotEmpty) {
      var raw = _expandHome(overridePath.trim());
      if (raw.length > 1 &&
          (raw.endsWith('/') || raw.endsWith('\\')) &&
          !raw.endsWith(':\\')) {
        raw = raw.substring(0, raw.length - 1);
      }
      tried.add(raw);
      try {
        if (await File(raw).exists()) return (path: raw, tried: tried);
      } catch (_) {}
      final inDir = '$raw${Platform.pathSeparator}$exeName';
      tried.add(inDir);
      try {
        if (await File(inDir).exists()) return (path: inDir, tried: tried);
      } catch (_) {}
    }

    try {
      final which = Platform.isWindows ? 'where' : 'which';
      tried.add('$which rigctld');
      final result = await Process.run(which, ['rigctld']);
      if (result.exitCode == 0) {
        final out = (result.stdout as String).trim();
        if (out.isNotEmpty) return (path: out.split('\n').first.trim(), tried: tried);
      }
    } catch (_) {}

    final dirs = Platform.isWindows ? _commonWindowsDirs : _commonUnixDirs;
    for (final dir in dirs) {
      final candidatePath = '$dir${Platform.pathSeparator}$exeName';
      tried.add(candidatePath);
      try {
        if (await File(candidatePath).exists()) return (path: candidatePath, tried: tried);
      } catch (_) {}
    }
    return (path: null, tried: tried);
  }

  // ── Discovery & auto-start ──────────────────────────────────────────────

  Future<bool> _portOpen(String host, int port,
      {Duration timeout = const Duration(milliseconds: 300)}) async {
    try {
      final socket = await Socket.connect(host, port, timeout: timeout);
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Ensures something is listening on [rig]'s rigctld host/port, starting
  /// `rigctld` if needed, and confirms it actually answers a VFO query — a
  /// rigctld that's listening but can't reach the rig itself (wrong device,
  /// wrong baud, rig powered off) is not good enough. Never throws; returns
  /// false on any failure.
  Future<bool> ensureRunning(RigDefinition rig) async {
    try {
      return (await _ensureAndVerify(rig)).success;
    } catch (_) {
      return false;
    }
  }

  /// Like [ensureRunning], but returns a human-readable summary of what was
  /// tried and, on failure, why — for the Settings "Test" button. Never
  /// throws.
  Future<RigTestResult> testConnection(RigDefinition rig) async {
    try {
      final r = await _ensureAndVerify(rig);
      return RigTestResult(r.success, r.message);
    } catch (e) {
      return RigTestResult(false, 'Unexpected error: $e');
    }
  }

  Future<({bool success, String message})> _ensureAndVerify(RigDefinition rig) async {
    final port = _portFor(rig);
    if (await _portOpen(rig.rigctldHost, port)) {
      final vfo = await _verifyLink(rig);
      return vfo != null
          ? (success: true, message: 'Connected — ${_fmtVfo(vfo)}')
          : (
              success: false,
              message: 'rigctld is running on ${rig.rigctldHost}:$port, but '
                  'the rig did not respond to a frequency query. Check the serial '
                  'device/baud rate and make sure the rig is powered on.',
            );
    }
    return _spawnAndVerify(rig, port);
  }

  /// Launches a brand-new `rigctld` for [rig] on [port] (no check for
  /// something already there — callers decide that). Tracks the resulting
  /// process as ours to manage if it comes up successfully.
  Future<({bool success, String message})> _spawnAndVerify(RigDefinition rig, int port) async {
    if (rig.hamlibModelId == null) {
      return (success: false, message: 'No rig model selected.');
    }
    final located = await _locateExecutable(rig.rigctldPath);
    final exe = located.path;
    if (exe == null) {
      return (
        success: false,
        message: 'rigctld executable not found. Checked:\n'
            '${located.tried.map((p) => '  • $p').join('\n')}\n'
            'Install Hamlib, or set its exact location (folder or full path '
            'to the rigctld binary) under Advanced.',
      );
    }

    final args = <String>['-m', rig.hamlibModelId.toString()];
    final device = rig.hamlibDevice?.trim();
    if (device != null && device.isNotEmpty) {
      args.addAll(['-r', device]);
    }
    if (rig.hamlibBaudRate != null) {
      args.addAll(['-s', rig.hamlibBaudRate.toString()]);
    }
    args.addAll(['-t', port.toString()]);

    Process process;
    try {
      process = await Process.start(exe, args, mode: ProcessStartMode.detachedWithStdio);
    } catch (e) {
      return (success: false, message: 'Failed to launch rigctld: $e');
    }

    for (var i = 0; i < 10; i++) {
      await Future.delayed(const Duration(milliseconds: 200));
      if (await _portOpen(rig.rigctldHost, port)) {
        _managedProcess = process;
        _managedRigId = rig.id;
        _jobObject?.assignProcess(process.pid);
        final vfo = await _verifyLink(rig);
        return vfo != null
            ? (success: true, message: 'Connected — ${_fmtVfo(vfo)}')
            : (
                success: false,
                message: 'rigctld started, but the rig did not respond to a '
                    'frequency query. Check the serial device/baud rate and make '
                    'sure the rig is powered on.',
              );
      }
    }
    try {
      process.kill();
    } catch (_) {}
    return (success: false, message: 'rigctld did not start listening on the configured port.');
  }

  /// Kills the `rigctld` process this app itself spawned, if any. No-ops
  /// (and never throws) if nothing is managed, or if [rig] is given and
  /// isn't the rig whose daemon we're managing.
  Future<void> stopManagedDaemon([RigDefinition? rig]) async {
    if (_managedProcess == null) return;
    if (rig != null && _managedRigId != rig.id) return;
    try {
      _managedProcess!.kill();
    } catch (_) {}
    _managedProcess = null;
    _managedRigId = null;
    await _closeSocket();
  }

  /// Handles the active rig changing (a different rig selected, or the
  /// active rig's own hamlib settings edited) after startup:
  /// - If this app was managing [previousRig]'s daemon, kill it, wait a
  ///   few seconds for the port to free up, then start a fresh one for
  ///   [newRig] on its configured default port.
  /// - Otherwise, a daemon we don't control might already be using that
  ///   port (or there may be none at all) — either way we never touch it.
  ///   Start a separate, fresh `rigctld` for [newRig] on a port randomly
  ///   offset from the default so it can't collide.
  /// Never throws; returns false on any failure.
  Future<bool> switchRig(RigDefinition? previousRig, RigDefinition newRig) async {
    try {
      if (previousRig != null && _managedProcess != null && _managedRigId == previousRig.id) {
        await stopManagedDaemon(previousRig);
        await Future.delayed(const Duration(seconds: 3));
        _effectivePort.remove(newRig.id);
        return (await _spawnAndVerify(newRig, _portFor(newRig))).success;
      }

      final port = newRig.rigctldPort + 10 + _random.nextInt(990);
      _effectivePort[newRig.id] = port;
      return (await _spawnAndVerify(newRig, port)).success;
    } catch (_) {
      return false;
    }
  }

  /// Confirms the link actually works by polling the VFO, with a couple of
  /// short retries in case the rig is still warming up right after rigctld
  /// opened the serial port.
  Future<RigVfo?> _verifyLink(RigDefinition rig) async {
    for (var i = 0; i < 2; i++) {
      final vfo = await pollVfo(rig);
      if (vfo != null) return vfo;
      await Future.delayed(const Duration(milliseconds: 300));
    }
    return null;
  }

  String _fmtVfo(RigVfo vfo) => '${vfo.freqMhz.toStringAsFixed(5)} MHz, ${vfo.mode}';

  // ── Rig model listing ────────────────────────────────────────────────────

  /// Lists every rig model this Hamlib install supports. Does not require a
  /// running daemon — `rigctld -l` just dumps the compiled-in model table
  /// and exits. Cached for the lifetime of this service instance.
  Future<List<RigModel>> listSupportedModels({String? overridePath}) async {
    if (_cachedModels != null) return _cachedModels!;
    try {
      final exe = await _findExecutable(overridePath);
      if (exe == null) return [];
      final result = await Process.run(exe, ['-l']).timeout(const Duration(seconds: 10));
      final out = result.stdout is String ? result.stdout as String : '';
      final lines = out.split('\n').map((l) => l.replaceAll('\r', '')).toList();

      // `rigctld -l` uses fixed-width columns, but the exact widths vary
      // across Hamlib builds — derive each column's start offset from the
      // header row itself (" Rig #  Mfg   Model   Version  Status  Macro")
      // instead of hardcoding positions.
      final header = lines.firstWhere(
        (l) => l.contains('Mfg') && l.contains('Model'),
        orElse: () => '',
      );
      final mfgStart = header.indexOf('Mfg');
      final modelStart = header.indexOf('Model');
      final versionStart = header.indexOf('Version');
      final models = <RigModel>[];
      if (mfgStart >= 0 && modelStart > mfgStart) {
        final end = versionStart > modelStart ? versionStart : -1;
        for (final line in lines) {
          if (line.trim().isEmpty || line == header) continue;
          final idStr = line.substring(0, mfgStart.clamp(0, line.length)).trim();
          final id = int.tryParse(idStr);
          if (id == null) continue; // header row or stray output
          final lineEnd = end > 0 ? end : line.length;
          final padded = line.length >= lineEnd ? line : line.padRight(lineEnd);
          final mfg = padded.substring(mfgStart, modelStart).trim();
          final model = padded.substring(modelStart, lineEnd).trim();
          if (mfg.isEmpty && model.isEmpty) continue;
          models.add(RigModel(id: id, mfg: mfg, model: model));
        }
      }
      models.sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
      if (models.isNotEmpty) _cachedModels = models;
      return models;
    } catch (_) {
      return [];
    }
  }

  // ── Wire protocol (rigctld "netrigctl" text protocol) ───────────────────

  Future<Socket?> _connect(RigDefinition rig) async {
    final port = _portFor(rig);
    if (_socket != null && _socketHost == rig.rigctldHost && _socketPort == port) {
      return _socket;
    }
    await _closeSocket();
    try {
      final socket = await Socket.connect(rig.rigctldHost, port,
          timeout: const Duration(milliseconds: 500));
      final lines = StreamController<String>.broadcast();
      socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) => lines.add(line),
            onError: (_) => _closeSocket(),
            onDone: () => _closeSocket(),
          );
      _socket = socket;
      _socketHost = rig.rigctldHost;
      _socketPort = port;
      _lines = lines;
      return socket;
    } catch (_) {
      return null;
    }
  }

  Future<void> _closeSocket() async {
    try {
      _socket?.destroy();
    } catch (_) {}
    try {
      await _lines?.close();
    } catch (_) {}
    _socket = null;
    _socketHost = null;
    _socketPort = null;
    _lines = null;
  }

  /// Sends [cmd] and waits for exactly [lineCount] response lines (rigctld's
  /// `m`/`M` commands reply with two lines — mode, then passband width —
  /// and both must be drained or the next command would misread the second
  /// line as its own reply).
  Future<List<String>?> _sendLines(String cmd, int lineCount) async {
    final socket = _socket;
    final lines = _lines;
    if (socket == null || lines == null) return null;
    try {
      final collected = <String>[];
      final completer = Completer<void>();
      final sub = lines.stream.listen((line) {
        collected.add(line);
        if (collected.length >= lineCount && !completer.isCompleted) {
          completer.complete();
        }
      });
      socket.write('$cmd\n');
      await completer.future.timeout(const Duration(milliseconds: 500));
      await sub.cancel();
      return collected.length >= lineCount ? collected : null;
    } catch (_) {
      await _closeSocket();
      return null;
    }
  }

  Future<String?> _send(String cmd) async {
    final lines = await _sendLines(cmd, 1);
    return lines?.first;
  }

  /// Sends [cmd] and reports whether rigctld replied with success (`RPRT
  /// 0`) rather than an error code or no reply at all.
  Future<bool> _sendOk(String cmd) async {
    final line = await _send(cmd);
    return line != null && line.trim() == 'RPRT 0';
  }

  /// Reads the rig's current frequency + mode. Returns null on any failure
  /// — not connected, timeout, malformed response, or rigctld reporting an
  /// error code (e.g. `RPRT -6` when the rig itself isn't answering) —
  /// callers should treat that exactly like "no rig control available right
  /// now".
  Future<RigVfo?> pollVfo(RigDefinition rig) async {
    final socket = await _connect(rig);
    if (socket == null) return null;
    final freqLine = await _send('f');
    if (freqLine == null || freqLine.trim().startsWith('RPRT')) return null;
    final modeLines = await _sendLines('m', 2);
    if (modeLines == null || modeLines[0].trim().startsWith('RPRT')) return null;
    final freqHz = double.tryParse(freqLine.trim());
    final mode = modeLines[0].trim();
    if (freqHz == null || mode.isEmpty) return null;
    return RigVfo(freqMhz: freqHz / 1e6, mode: mode);
  }

  /// Pushes a frequency (and, if mappable, a mode) to the rig. Returns
  /// whether rigctld confirmed the change (`RPRT 0`) rather than reporting
  /// an error or not responding at all. Best-effort — never throws.
  Future<bool> pushVfo(RigDefinition rig, double freqMhz, String? mode) async {
    final socket = await _connect(rig);
    if (socket == null) return false;
    final hz = (freqMhz * 1e6).round();
    if (!await _sendOk('F $hz')) return false;
    if (mode != null && mode.isNotEmpty) {
      final hamlibMode = appModeToHamlib(mode, freqMhz);
      if (hamlibMode != null) {
        return await _sendOk('M $hamlibMode 0');
      }
    }
    return true;
  }
}
