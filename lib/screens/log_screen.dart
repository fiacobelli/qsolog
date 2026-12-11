// lib/screens/log_screen.dart
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:file_picker/file_picker.dart';
import 'dart:async';
import 'dart:convert';
import 'package:uuid/uuid.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/models.dart';
import '../services/app_state.dart';
import '../services/adif_service.dart';
import '../services/database_service.dart';
import '../widgets/common_widgets.dart';
import 'add_qso_screen.dart';
import 'settings_screen.dart';
import 'tags_screen.dart';
import 'stats_screen.dart';
import 'map_screen.dart';
import 'quick_entry_screen.dart';
import 'plugins_screen.dart';
import '../plugins/plugin_registry.dart';
import '../plugins/pota_hunter_plugin.dart';
import '../plugins/sst_plugin.dart';
import '../plugins/cwt_plugin.dart';
import '../plugins/mst_plugin.dart';
import '../plugins/pota_activator_plugin.dart';
import '../plugins/contest_plugin.dart';

class LogScreen extends StatefulWidget {
  const LogScreen({super.key});
  @override
  State<LogScreen> createState() => _LogScreenState();
}

/// Prepends https:// to a URL that's missing a scheme (e.g. a custom link
/// saved as "qrz.com" instead of "https://qrz.com") — url_launcher silently
/// fails to open a schemeless URL.
Uri? _normalizeUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final withScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(trimmed)
      ? trimmed
      : 'https://$trimmed';
  return Uri.tryParse(withScheme);
}

/// Launches a URL externally, surfacing a SnackBar if it fails instead of
/// failing silently (e.g. no browser found, malformed URL).
Future<void> _launchExternalUrl(BuildContext context, String rawUrl) async {
  final uri = _normalizeUrl(rawUrl);
  var ok = false;
  if (uri != null) {
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
  }
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Could not open $rawUrl')));
  }
}

class _LogScreenState extends State<LogScreen> {
  final _searchCtrl = TextEditingController();
  late Timer _clockTimer;
  DateTime _utcNow = DateTime.now().toUtc();

  @override
  void initState() {
    super.initState();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() => _utcNow = DateTime.now().toUtc());
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _clockTimer.cancel();
    super.dispose();
  }

  void _openActivePlugin(BuildContext context) {
    final plugin = context.read<AppState>().activePlugin;
    Widget screen;
    switch (plugin) {
      case 'pota_hunter':    screen = const PotaHunterPlugin(); break;
      case 'sst':            screen = const SstPlugin(); break;
      case 'cwt':            screen = const CwtPlugin(); break;
      case 'mst':            screen = const MstPlugin(); break;
      case 'pota_activator': screen = const PotaActivatorPlugin(); break;
      case 'contest':        screen = const ContestPlugin(); break;
      default:               screen = const AddQsoScreen(); break;
    }
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  Future<void> _exportAdif(BuildContext context) async {
    final state = context.read<AppState>();
    final content = AdifService.exportQsos(state.exportList, state.station, rig: state.activeRig);
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Save ADIF',
      fileName: 'log599_${DateFormat('yyyyMMdd').format(DateTime.now())}.adi',
      allowedExtensions: ['adi', 'adif'],
      type: FileType.custom,
      bytes: utf8.encoder.convert(content),
    );
    if (uri != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Exported ${state.exportList.length} QSOs')));
    }
  }

  Future<void> _importAdif(BuildContext context) async {
    final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['adi', 'adif']);
    if (file == null) return;

    String content;
    try {
      final bytes = await file.readAsBytes();
      // Try UTF-8 first; fall back to Latin-1 (covers ISO-8859-1 and Windows-1252)
      try {
        content = utf8.decode(bytes);
      } catch (_) {
        content = latin1.decode(bytes);
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to read file: $e')));
      }
      return;
    }

    final qsos = AdifService.importAdif(content);
    final state = context.read<AppState>();
    int imported = 0, skipped = 0;
    for (final q in qsos) {
      final added = await state.addQso(q);
      if (added) imported++; else skipped++;
    }
    if (context.mounted) {
      final msg = skipped > 0
          ? 'Imported $imported QSOs, skipped $skipped duplicates'
          : 'Imported $imported QSOs';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  // Small passive status indicator for Hamlib rig control (rig_control_spec.md §8.2).
  // Hidden entirely unless the active rig has rig control enabled.
  Widget _rigStatusIcon(BuildContext context, AppState state) {
    final rig = state.activeRig;
    if (rig == null || !rig.rigControlEnabled) return const SizedBox.shrink();

    final connected = state.rigControlStatus == RigControlStatus.connected;
    final color = connected ? Colors.green : Colors.amber.shade800;
    final message = connected
        ? 'Rig control connected — ${rig.name} (${rig.rigctldHost}:${rig.rigctldPort})'
        : 'Rig control enabled for ${rig.name}, but rigctld is not reachable';

    return IconButton(
      icon: Icon(Icons.settings_input_antenna, color: color),
      tooltip: message,
      onPressed: () =>
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message))),
    );
  }

  Future<void> _uploadToQrz(BuildContext context) async {
    final state = context.read<AppState>();
    if (state.qrzSettings.apiKey.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Configure QRZ API key in Settings first')));
      return;
    }

    final candidates = state.selectedIds.isNotEmpty
        ? state.filteredQsos.where((q) => state.selectedIds.contains(q.id)).toList()
        : state.filteredQsos.where((q) => !q.uploadedToQrz).toList();

    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No new QSOs to upload — all already uploaded')));
      return;
    }

    // Show progress indicator
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Uploading ${candidates.length} QSO(s) to QRZ...')));

    // Build full ADIF for all candidates
    final adif = AdifService.exportQsos(candidates, state.station, rig: state.activeRig);

    final result = await state.qrzService.uploadAdifPaginated(
      adif,
      state.qrzSettings,
    );

    // Mark QSOs confirmed on QRZ (newly uploaded + duplicates already there)
    for (int i = 0; i < candidates.length; i++) {
      if (result.onQrzIndices.contains(i)) {
        candidates[i].uploadedToQrz = true;
        await DatabaseService.updateQso(candidates[i]);
      }
    }

    await state.loadQsos();
    if (state.selectedIds.isNotEmpty) state.clearSelection();

    if (context.mounted) {
      if (result.failed == 0 && result.duplicates == 0) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Uploaded ${result.uploaded} QSO(s) to QRZ ★')));
      } else if (result.failed == 0) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Uploaded ${result.uploaded}, ${result.duplicates} already on QRZ')));
      } else {
        // Show a dialog so the full error reason is readable
        final dupeNote = result.duplicates > 0 ? ', ${result.duplicates} already on QRZ' : '';
        final reason = result.firstError ?? 'unknown error';
        showDialog(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('QRZ upload incomplete'),
            content: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Uploaded: ${result.uploaded}$dupeNote\nFailed: ${result.failed}'),
                  const SizedBox(height: 12),
                  const Text('Reason for first failure:',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  SelectableText(reason,
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                ],
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('OK')),
            ],
          ),
        );
      }
    }
  }

  Future<void> _downloadFromQrz(BuildContext context) async {
    final state = context.read<AppState>();
    if (state.qrzSettings.apiKey.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Configure QRZ API key in Settings first')));
      return;
    }

    // Use the date of the most recent local QSO as the FROM date
    DateTime? afterDate;
    if (state.qsos.isNotEmpty) {
      final latest = state.qsos
          .map((q) => q.dateTime.toUtc())
          .reduce((a, b) => a.isAfter(b) ? a : b);
      // Truncate to date only (midnight UTC) — BETWEEN is date-based
      afterDate = DateTime.utc(latest.year, latest.month, latest.day);
    }

    final dateStr = afterDate != null
        ? '${afterDate.year}-${afterDate.month.toString().padLeft(2,'0')}-${afterDate.day.toString().padLeft(2,'0')}'
        : 'beginning';

    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Downloading QSOs from QRZ from $dateStr onwards...'),
        duration: const Duration(seconds: 5)));

    final result = await state.qrzService.fetchQsosSince(
      state.qrzSettings,
      afterDate,
    );

    if (!result.ok && result.records.isEmpty) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('QRZ download failed: ${result.error ?? "Unknown error"}'),
            duration: const Duration(seconds: 6),
          ));
      return;
    }

    // Convert ADIF field maps to QsoEntry objects and save
    int imported = 0, skipped = 0;
    for (final fields in result.records) {
      try {
        final callsign = fields['CALL'] ?? '';
        if (callsign.isEmpty) continue;

        // Parse QSO date and time
        DateTime dt = DateTime.now().toUtc();
        if (fields.containsKey('QSO_DATE') && fields.containsKey('TIME_ON')) {
          final d = fields['QSO_DATE']!;
          final t = (fields['TIME_ON'] ?? '0000').padRight(6, '0');
          dt = DateTime.utc(
            int.parse(d.substring(0, 4)),
            int.parse(d.substring(4, 6)),
            int.parse(d.substring(6, 8)),
            int.parse(t.substring(0, 2)),
            int.parse(t.substring(2, 4)),
          );
        }

        final freq = double.tryParse(fields['FREQ'] ?? '') ?? 0;
        final band = fields['BAND'] ?? BandFrequency.bandFromFrequency(freq);

        // Strip known fields, rest go to adifFields
        const knownFields = {
          'CALL', 'QSO_DATE', 'TIME_ON', 'FREQ', 'BAND', 'MODE',
          'RST_SENT', 'RST_RCVD', 'COMMENT', 'COMMENTS', 'NAME',
          'QTH', 'GRIDSQUARE', 'COUNTRY', 'STATE',
          'STATION_CALLSIGN', 'MY_GRIDSQUARE',
          'APP_QRZLOG_LOGID', 'APP_QRZLOG_QSOID',
        };
        final adifFields = Map<String, String>.fromEntries(
            fields.entries.where((e) => !knownFields.contains(e.key)));

        final qso = QsoEntry(
          id: const Uuid().v4(),
          callsign: callsign.toUpperCase(),
          band: band,
          frequency: freq,
          mode: fields['MODE'] ?? 'SSB',
          rstSent: fields['RST_SENT'] ?? '599',
          rstReceived: fields['RST_RCVD'] ?? '599',
          comments: fields['COMMENT'] ?? fields['COMMENTS'] ?? '',
          dateTime: dt,
          contactName: fields['NAME'],
          contactQth: fields['QTH'],
          contactGrid: fields['GRIDSQUARE'],
          contactCountry: fields['COUNTRY'],
          contactState: fields['STATE'],
          myCallsign: fields['STATION_CALLSIGN'],
          myGrid: fields['MY_GRIDSQUARE'],
          adifFields: adifFields,
          tags: [],
          uploadedToQrz: true, // downloaded from QRZ → already there
        );

        final added = await state.addQso(qso);
        if (added) imported++; else skipped++;
      } catch (_) {
        skipped++;
      }
    }

    await state.loadQsos();

    if (context.mounted) {
      final parts = [
        'Downloaded ${result.count} record(s) from QRZ',
        if (imported > 0) 'imported $imported new',
        if (skipped > 0) 'skipped $skipped duplicates',
        if (!result.ok) 'some errors: ${result.error}',
      ];
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(parts.join(' · '))));
    }
  }


  Future<void> _deleteSelected(BuildContext context) async {
    final state = context.read<AppState>();
    final confirm = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: Text('Delete ${state.selectedIds.length} QSOs?'),
      content: const Text('This cannot be undone.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
      ],
    ));
    if (confirm == true) {
      final ids = List.from(state.selectedIds);
      for (final id in ids) await state.deleteQso(id as String);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final qsos = state.filteredQsos;
    final hasSelection = state.selectedIds.isNotEmpty;
    final activePluginInfo = pluginById(state.activePlugin) ?? kPlugins.first;

    return Scaffold(
      appBar: AppBar(
        title: hasSelection
            ? Text('${state.selectedIds.length} selected')
            : _UtcClockTitle(utcNow: _utcNow),
        leading: hasSelection ? IconButton(icon: const Icon(Icons.close), onPressed: state.clearSelection) : null,
        actions: [
          if (hasSelection) ...[
            IconButton(icon: const Icon(Icons.upload), tooltip: 'Upload to QRZ', onPressed: () => _uploadToQrz(context)),
            PopupMenuButton<void>(itemBuilder: (_) => [
              PopupMenuItem(child: const Text('Export Selected ADIF'), onTap: () => _exportAdif(context)),
              PopupMenuItem(child: const Text('Delete selected'), onTap: () => _deleteSelected(context)),
            ]),
          ] else ...[
            _rigStatusIcon(context, state),
            IconButton(icon: const Icon(Icons.bar_chart), tooltip: 'Statistics', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StatsScreen()))),
            IconButton(icon: const Icon(Icons.map_outlined), tooltip: 'Map', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MapScreen()))),
            IconButton(icon: const Icon(Icons.cloud_upload), tooltip: 'Upload to QRZ', onPressed: () => _uploadToQrz(context)),
            IconButton(icon: const Icon(Icons.cloud_download), tooltip: 'Download from QRZ', onPressed: () => _downloadFromQrz(context)),
            PopupMenuButton<void>(itemBuilder: (_) => [
              PopupMenuItem(
                child: const Row(children: [
                  Icon(Icons.edit_note, size: 18),
                  SizedBox(width: 10),
                  Text('Quick Entry'),
                ]),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const QuickEntryScreen())),
              ),
              PopupMenuItem(
                child: const Row(children: [
                  Icon(Icons.upload_file, size: 18),
                  SizedBox(width: 10),
                  Text('Import ADIF'),
                ]),
                onTap: () => _importAdif(context),
              ),
              PopupMenuItem(
                child: const Row(children: [
                  Icon(Icons.download, size: 18),
                  SizedBox(width: 10),
                  Text('Export Selected ADIF'),
                ]),
                onTap: () => _exportAdif(context),
              ),
              const PopupMenuDivider(),
              PopupMenuItem(child: const Text('Settings'),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen()))),
              PopupMenuItem(child: const Text('Plugins'),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PluginsScreen()))),
              PopupMenuItem(child: const Text('Manage Tags'),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TagsScreen()))),
              const PopupMenuDivider(),
              PopupMenuItem(
                child: const Row(children: [
                  Icon(Icons.coffee, size: 18),
                  SizedBox(width: 8),
                  Text('Buy me a coffee'),
                ]),
                onTap: () => _launchExternalUrl(context, 'https://buymeacoffee.com/fiacobelli'),
              ),
              if (state.customLinks.isNotEmpty) ...[
                const PopupMenuDivider(),
                ...state.customLinks.map((link) => PopupMenuItem<void>(
                  child: Row(children: [
                    const Icon(Icons.open_in_browser, size: 18),
                    const SizedBox(width: 10),
                    Text(link.name),
                  ]),
                  onTap: () => _launchExternalUrl(context, link.url),
                )),
              ],
            ]),
          ],
        ],
        bottom: null,
      ),
      body: Column(
        children: [
          // Rig card + plugin selector bar
          Container(
            color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.4),
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
            child: Row(
              children: [
                _RigCard(rig: state.activeRig),
                const SizedBox(width: 8),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: state.visiblePlugins.map((p) {
                      final isActive = p.id == state.activePlugin;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          avatar: Icon(p.icon, size: 16,
                              color: isActive ? Theme.of(context).colorScheme.onPrimary : null),
                          label: Text(p.label),
                          selected: isActive,
                          selectedColor: Theme.of(context).colorScheme.primary,
                          labelStyle: TextStyle(
                            color: isActive ? Theme.of(context).colorScheme.onPrimary : null,
                            fontSize: 12,
                          ),
                          onSelected: (_) => state.setActivePlugin(p.id),
                        ),
                      );
                    }).toList()),
                  ),
                ),
              ],
            ),
          ),
          // Search bar
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText: 'Search or use today  after:YYYY-MM-DD  before:YYYY-MM-DD  band:20m  mode:SSB',
                hintStyle: const TextStyle(fontSize: 12),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(icon: const Icon(Icons.clear),
                        onPressed: () { _searchCtrl.clear(); state.setSearch(''); })
                    : null,
                filled: true,
                fillColor: Theme.of(context).colorScheme.surface,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              ),
              onChanged: state.setSearch,
            ),
          ),
          // Active operator badges — only shown when operators are in use
          if (state.activeSearchOperators.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 2),
              child: Wrap(
                spacing: 6,
                children: state.activeSearchOperators.entries.map((e) {
                  return Chip(
                    label: Text('${e.key}: ${e.value}',
                        style: const TextStyle(fontSize: 11, color: Colors.white)),
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    padding: EdgeInsets.zero,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    deleteIcon: const Icon(Icons.close, size: 14, color: Colors.white70),
                    onDeleted: () {
                      final updated = _searchCtrl.text
                          .replaceAll(RegExp('${e.key}:${e.value}',
                              caseSensitive: false), '')
                          .trim();
                      _searchCtrl.text = updated;
                      state.setSearch(updated);
                    },
                  );
                }).toList(),
              ),
            ),
          // Tag filter chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
            child: Row(children: [
              FilterChip(label: const Text('All'), selected: state.filterTag == null,
                  onSelected: (_) => state.setFilterTag(null)),
              const SizedBox(width: 6),
              ...state.tags.map((t) => Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilterChip(
                  label: Text(t.name),
                  selected: state.filterTag == t.name,
                  onSelected: (_) => state.setFilterTag(
                      state.filterTag == t.name ? null : t.name),
                ),
              )),
            ]),
          ),
          // Filtered count — shown whenever a search or tag filter is active
          if (state.searchQuery.isNotEmpty || state.filterTag != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  '${qsos.length} of ${state.qsos.length} QSO${qsos.length != 1 ? 's' : ''}',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                ),
              ),
            ),
          // QSO list
          Expanded(
            child: state.isLoading
                ? const Center(child: CircularProgressIndicator())
                : qsos.isEmpty
                    ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.radio, size: 64, color: Colors.grey),
                        const SizedBox(height: 16),
                        Text('No QSOs logged yet', style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 8),
                        const Text('Tap + to log your first contact'),
                      ]))
                    : ListView.separated(
                        itemCount: qsos.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, i) => _QsoTile(qso: qsos[i]),
                      ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openActivePlugin(context),
        icon: Icon(activePluginInfo.icon),
        label: Text(activePluginInfo.label),
      ),
    );
  }
}

class _QsoTile extends StatelessWidget {
  final QsoEntry qso;
  const _QsoTile({required this.qso});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final isSelected = state.selectedIds.contains(qso.id);
    // Shorter date format to save horizontal space on small screens
    final dt = DateFormat('MM-dd HH:mm').format(qso.dateTime.toUtc());

    // Build location string: combine QTH, state, country sensibly
    final locationParts = <String>[];
    if (qso.contactQth != null && qso.contactQth!.isNotEmpty) locationParts.add(qso.contactQth!);
    if (qso.contactState != null && qso.contactState!.isNotEmpty &&
        !(qso.contactQth?.contains(qso.contactState!) ?? false)) {
      locationParts.add(qso.contactState!);
    }
    if (qso.contactCountry != null && qso.contactCountry!.isNotEmpty &&
        !(qso.contactQth?.contains(qso.contactCountry!) ?? false)) {
      locationParts.add(qso.contactCountry!);
    }
    final locationStr = locationParts.join(', ');

    return InkWell(
      onTap: () {
        if (state.selectedIds.isNotEmpty) {
          state.toggleSelection(qso.id);
        } else {
          Navigator.push(context,
              MaterialPageRoute(builder: (_) => AddQsoScreen(existing: qso)));
        }
      },
      onLongPress: () => state.toggleSelection(qso.id),
      child: Container(
        color: isSelected
            ? Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.3)
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (state.selectedIds.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 8, top: 2),
                child: Icon(
                    isSelected
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    size: 20,
                    color: isSelected
                        ? Theme.of(context).colorScheme.primary
                        : Colors.grey),
              ),
            // Country flag
            Padding(
              padding: const EdgeInsets.only(right: 8, top: 2),
              child: CountryFlagWidget(country: qso.contactCountry),
            ),
            // Main content — takes all remaining space
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Callsign + band + mode — use Flexible so badges wrap
                  // if the callsign is long
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    runSpacing: 2,
                    children: [
                      Text(qso.callsign,
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15)),
                      // QRZ link icon
                      GestureDetector(
                        onTap: () => _launchExternalUrl(
                            context, 'https://www.qrz.com/db/${qso.callsign}'),
                        child: Tooltip(
                          message: 'Open QRZ page for ${qso.callsign}',
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                                color: Colors.orange.shade700,
                                borderRadius: BorderRadius.circular(4)),
                            child: const Text('QRZ',
                                style: TextStyle(
                                    fontSize: 9,
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold)),
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .secondaryContainer,
                            borderRadius: BorderRadius.circular(6)),
                        child: Text(qso.band,
                            style: TextStyle(
                                fontSize: 11,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSecondaryContainer)),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .tertiaryContainer,
                            borderRadius: BorderRadius.circular(6)),
                        child: Text(qso.mode,
                            style: TextStyle(
                                fontSize: 11,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onTertiaryContainer)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  // Contact name
                  if (qso.contactName != null && qso.contactName!.isNotEmpty)
                    Text(qso.contactName!,
                        style: const TextStyle(fontSize: 13),
                        overflow: TextOverflow.ellipsis),
                  // Location + distance
                  if (locationStr.isNotEmpty || qso.distanceKm != null)
                    Row(children: [
                      if (locationStr.isNotEmpty)
                        Expanded(
                          child: Text(locationStr,
                              style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey.shade600),
                              overflow: TextOverflow.ellipsis),
                        ),
                      DistanceBadge(km: qso.distanceKm),
                    ]),
                  // Tags
                  if (qso.tags.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Wrap(
                        spacing: 4,
                        runSpacing: 2,
                        children: qso.tags
                            .map((t) => TagChip(tagName: t))
                            .toList()),
                  ],
                ],
              ),
            ),
            // Right column — fixed width so it never causes overflow
            SizedBox(
              width: 88,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // Star shown if uploaded to QRZ
                  if (qso.uploadedToQrz)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Icon(Icons.star, size: 11,
                            color: Colors.amber.shade600),
                        const SizedBox(width: 2),
                        Text('$dt Z',
                            style: TextStyle(
                                fontSize: 10, color: Colors.grey.shade600)),
                      ],
                    )
                  else
                    Text('$dt Z',
                        style: TextStyle(
                            fontSize: 10, color: Colors.grey.shade600)),
                  const SizedBox(height: 2),
                  Text('${qso.frequency.toStringAsFixed(5)}',
                      style: const TextStyle(fontSize: 10)),
                  Text('${qso.rstSent}/${qso.rstReceived}',
                      style: TextStyle(
                          fontSize: 10, color: Colors.grey.shade600)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RigCard extends StatelessWidget {
  final RigDefinition? rig;
  const _RigCard({required this.rig});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const SettingsScreen(initialTabIndex: 1))),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                rig?.name ?? 'No Rig',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              if (rig != null)
                Text(
                  '${rig!.power.toStringAsFixed(0)} W',
                  style: TextStyle(fontSize: 10, color: Theme.of(context).hintColor),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UtcClockTitle extends StatelessWidget {
  final DateTime utcNow;
  const _UtcClockTitle({required this.utcNow});

  @override
  Widget build(BuildContext context) {
    final timeStr = DateFormat('HH:mm:ss').format(utcNow);
    final dateStr = DateFormat('yyyy-MM-dd').format(utcNow);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Log599', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.access_time, size: 12, color: Colors.white70),
            const SizedBox(width: 3),
            Text(
              '$timeStr UTC  ·  $dateStr',
              style: const TextStyle(fontSize: 11, color: Colors.white70, letterSpacing: 0.3),
            ),
          ],
        ),
      ],
    );
  }
}
