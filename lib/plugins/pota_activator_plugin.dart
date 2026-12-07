// lib/plugins/pota_activator_plugin.dart
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import '../models/models.dart';
import '../services/app_state.dart';
import '../widgets/common_widgets.dart';

class PotaActivatorPlugin extends StatefulWidget {
  const PotaActivatorPlugin({super.key});

  @override
  State<PotaActivatorPlugin> createState() => _PotaActivatorPluginState();
}

class _PotaActivatorPluginState extends State<PotaActivatorPlugin> {
  // Park config (set once)
  final _parkCtrl = TextEditingController();
  final _parkNameCtrl = TextEditingController();
  late double _freq;
  late String _band;
  String _mode = '';
  bool _parkConfigured = false;

  // Per-QSO fields
  final _callCtrl = TextEditingController();
  final _stateCtrl = TextEditingController();
  final _rstSentCtrl = TextEditingController(text: '59');
  final _rstRcvdCtrl = TextEditingController(text: '59');
  final _p2pParkCtrl = TextEditingController();
  final _focusNode = FocusNode();
  int _count = 0;
  bool _lookingUp = false;

  // Live POTA spots used for P2P auto-fill
  List<PotaSpot> _p2pSpots = [];

  // Country/entity of the activated park, fetched from park detail API
  String _parkEntity = '';

  // True once the user has typed into the park name field themselves —
  // once set, an in-flight/late network lookup must never overwrite it.
  bool _parkNameEditedByUser = false;
  // Guards the listener above while we set the controller's text ourselves.
  bool _settingParkNameProgrammatically = false;
  int _rigPollKey = 0;

  @override
  void initState() {
    super.initState();
    final state = context.read<AppState>();
    _freq = state.lastFreq;
    _band = state.lastBand;
    // Intentionally no default mode — user must select one

    _parkNameCtrl.addListener(() {
      if (!_settingParkNameProgrammatically) _parkNameEditedByUser = true;
    });

    // Poll the rig right now so the form reflects its live frequency from
    // the start — see rig_control_spec.md §9.3. Mode is left alone here
    // since the user must explicitly select one for this plugin.
    if (state.rigControlStatus != RigControlStatus.disabled) {
      final seedFreq = _freq, seedBand = _band;
      state.pollRigNow().then((_) {
        if (!mounted) return;
        if (_freq == seedFreq && _band == seedBand) {
          setState(() {
            _freq = state.lastFreq;
            _band = state.lastBand;
            _rigPollKey++;
          });
        }
      });
    }
  }

  @override
  void dispose() {
    for (final c in [
      _parkCtrl, _parkNameCtrl, _callCtrl, _stateCtrl,
      _rstSentCtrl, _rstRcvdCtrl, _p2pParkCtrl,
    ]) c.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  /// Debounced trigger for a park reference lookup. Runs as a non-blocking
  /// network call (Dart's I/O is async off the UI thread) so a slow or
  /// missing internet connection never holds up data entry.
  void _onParkRefChanged(String raw) {
    setState(() {}); // re-check "Start Activation" enablement
    final ref = raw.trim().toUpperCase();
    if (ref.isEmpty) return;
    Future.delayed(const Duration(milliseconds: 500), () {
      if (_parkCtrl.text.trim().toUpperCase() == ref) _fetchParkInfo(ref);
    });
  }

  Future<void> _fetchParkInfo(String ref) async {
    if (ref.isEmpty) return;
    try {
      final resp = await http.get(
        Uri.parse('https://api.pota.app/park/$ref'),
      ).timeout(const Duration(seconds: 10));
      // The reference may have changed again while this request was in flight.
      if (!mounted || _parkCtrl.text.trim().toUpperCase() != ref) return;
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        // The POTA park API returns the country as "entityName", not "entity".
        final entity = data['entityName']?.toString() ?? '';
        final name = data['name']?.toString() ?? '';
        setState(() {
          if (entity.isNotEmpty) _parkEntity = entity;
          // Never clobber a name the user typed themselves.
          if (name.isNotEmpty && !_parkNameEditedByUser) {
            _settingParkNameProgrammatically = true;
            _parkNameCtrl.text = name;
            _settingParkNameProgrammatically = false;
          }
        });
      }
    } catch (_) {
      // No internet / request failed — silently leave whatever is there.
    }
  }

  Future<void> _fetchPotaSpots() async {
    try {
      final resp = await http.get(Uri.parse('https://api.pota.app/spot/activator'));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as List;
        if (mounted) {
          setState(() {
            _p2pSpots = data.map((e) => PotaSpot.fromJson(e)).toList();
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _lookupContact(String call) async {
    if (call.length < 3) return;
    setState(() => _lookingUp = true);

    // Check live POTA spots for P2P auto-fill
    final upperCall = call.toUpperCase().trim();
    final match = _p2pSpots
        .where((s) => s.activatorCallsign.toUpperCase() == upperCall)
        .firstOrNull;
    if (mounted) {
      _p2pParkCtrl.text = match?.parkReference ?? '';
    }

    // QRZ lookup for state/name
    final state = context.read<AppState>();

    // Poll the rig right now too, so a frequency/mode change made while
    // typing the callsign is captured before logging — see
    // rig_control_spec.md §9.3.
    if (state.rigControlStatus != RigControlStatus.disabled) {
      final seedFreq = _freq, seedBand = _band, seedMode = _mode;
      state.pollRigNow().then((_) {
        if (!mounted) return;
        if (_freq == seedFreq && _band == seedBand && _mode == seedMode) {
          setState(() {
            _freq = state.lastFreq;
            _band = state.lastBand;
            _mode = state.lastMode;
            _rigPollKey++;
          });
        }
      });
    }

    if (state.qrzSettings.username.isNotEmpty) {
      final data = await state.qrzService.lookupCallsign(call, state.qrzSettings);
      if (mounted && data != null) {
        _stateCtrl.text = data.state ?? _stateCtrl.text;
      }
    }
    if (mounted) setState(() => _lookingUp = false);
  }

  Future<void> _logQso() async {
    if (_callCtrl.text.trim().isEmpty) return;
    if (_mode.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a mode before logging')),
      );
      return;
    }
    final state = context.read<AppState>();
    final p2pRef = _p2pParkCtrl.text.trim().toUpperCase();

    final qso = QsoEntry(
      id: const Uuid().v4(),
      callsign: _callCtrl.text.trim().toUpperCase(),
      band: _band,
      frequency: _freq,
      mode: _mode,
      rstSent: _rstSentCtrl.text,
      rstReceived: _rstRcvdCtrl.text,
      comments: p2pRef.isNotEmpty
          ? 'POTA Activating ${_parkCtrl.text} — P2P $p2pRef'
          : 'POTA Activating ${_parkCtrl.text}',
      dateTime: DateTime.now().toUtc(),
      contactState: _stateCtrl.text.isNotEmpty ? _stateCtrl.text : null,
      tags: ['POTA'],
      adifFields: {
        'MY_SIG': 'POTA',
        'MY_SIG_INFO': _parkCtrl.text,
        if (_parkEntity.isNotEmpty) 'MY_COUNTRY': _parkEntity,
        if (p2pRef.isNotEmpty) 'SIG': 'POTA',
        if (p2pRef.isNotEmpty) 'SIG_INFO': p2pRef,
      },
    );
    await state.addQso(qso);
    setState(() {
      _count++;
      _callCtrl.clear();
      _stateCtrl.clear();
      _p2pParkCtrl.clear();
      _rstSentCtrl.text = '59';
      _rstRcvdCtrl.text = '59';
    });
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('POTA Activator'),
        actions: [
          if (_parkConfigured)
            Center(
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Chip(
                  label: Text(_parkCtrl.text, style: const TextStyle(color: Colors.white)),
                  backgroundColor: Colors.green.shade700,
                ),
              ),
            ),
          if (_parkConfigured)
            Center(
              child: Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Text('$_count QSOs', style: const TextStyle(fontSize: 14)),
              ),
            ),
          if (_parkConfigured)
            IconButton(
              icon: const Icon(Icons.settings),
              onPressed: () => setState(() => _parkConfigured = false),
              tooltip: 'Change park',
            ),
        ],
      ),
      body: _parkConfigured ? _buildLogForm() : _buildParkConfig(),
    );
  }

  Widget _buildParkConfig() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Configure Park', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          const Text('Set these once for your activation session.', style: TextStyle(color: Colors.grey)),
          const SizedBox(height: 20),
          TextField(
            controller: _parkCtrl,
            decoration: const InputDecoration(
              labelText: 'Park Reference (e.g. K-0001)',
              border: OutlineInputBorder(),
            ),
            textCapitalization: TextCapitalization.characters,
            onChanged: _onParkRefChanged,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _parkNameCtrl,
            decoration: const InputDecoration(
              labelText: 'Park Name',
              border: OutlineInputBorder(),
              helperText: 'Auto-filled from POTA once you enter a reference',
            ),
          ),
          const SizedBox(height: 16),
          BandFrequencySelector(
            key: ValueKey(_rigPollKey),
            initialFreq: _freq,
            initialBand: _band,
            initialMode: _mode,
            onChanged: (f, b, m) => setState(() { _freq = f; _band = b; _mode = m; }),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _parkCtrl.text.isNotEmpty && _mode.isNotEmpty
                  ? () {
                      setState(() => _parkConfigured = true);
                      _fetchPotaSpots();
                      _fetchParkInfo(_parkCtrl.text.trim().toUpperCase());
                    }
                  : null,
              icon: const Icon(Icons.hiking),
              label: const Text('Start Activation'),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.green.shade50,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.green.shade200),
            ),
            child: const Text(
              'All QSOs in this session will be tagged POTA with your park reference. '
              'You can change frequency/mode during the activation without resetting.',
              style: TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLogForm() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Quick freq/mode change
          BandFrequencySelector(
            key: ValueKey(_rigPollKey),
            initialFreq: _freq,
            initialBand: _band,
            initialMode: _mode,
            onChanged: (f, b, m) => setState(() { _freq = f; _band = b; _mode = m; }),
          ),
          const SizedBox(height: 16),

          // Callsign
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _callCtrl,
                  focusNode: _focusNode,
                  autofocus: true,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Callsign',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (v) => _lookupContact(v),
                  onChanged: (v) {
                    if (v.length >= 4) {
                      Future.delayed(const Duration(milliseconds: 600), () {
                        if (_callCtrl.text == v) _lookupContact(v);
                      });
                    }
                  },
                ),
              ),
              const SizedBox(width: 8),
              if (_lookingUp)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)),
                ),
            ],
          ),
          const SizedBox(height: 12),

          // State
          TextField(
            controller: _stateCtrl,
            decoration: const InputDecoration(
              labelText: 'Hunter State',
              border: OutlineInputBorder(),
            ),
            textCapitalization: TextCapitalization.characters,
          ),
          const SizedBox(height: 12),

          // P2P park reference
          TextField(
            controller: _p2pParkCtrl,
            decoration: const InputDecoration(
              labelText: 'P2P Park Reference (optional)',
              hintText: 'Auto-filled if contact is a POTA activator',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.park),
            ),
            textCapitalization: TextCapitalization.characters,
          ),
          const SizedBox(height: 12),

          // RST
          Row(
            children: [
              Expanded(child: TextField(
                controller: _rstSentCtrl,
                decoration: const InputDecoration(labelText: 'RST Sent', border: OutlineInputBorder()),
              )),
              const SizedBox(width: 12),
              Expanded(child: TextField(
                controller: _rstRcvdCtrl,
                decoration: const InputDecoration(labelText: 'RST Rcvd', border: OutlineInputBorder()),
              )),
            ],
          ),
          const Spacer(),

          // Log button
          SizedBox(
            width: double.infinity,
            height: 56,
            child: ElevatedButton.icon(
              onPressed: _logQso,
              icon: const Icon(Icons.add),
              label: Text('Log Contact #${_count + 1}', style: const TextStyle(fontSize: 16)),
            ),
          ),
        ],
      ),
    );
  }
}
