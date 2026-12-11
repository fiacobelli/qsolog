import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:geolocator/geolocator.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:file_picker/file_picker.dart';
import '../models/models.dart';
import '../services/app_state.dart';
import '../app_themes.dart';

class SettingsScreen extends StatefulWidget {
  final int initialTabIndex;
  const SettingsScreen({super.key, this.initialTabIndex = 0});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with SingleTickerProviderStateMixin {
  late TabController _tabs;
  String? _versionLabel;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 5, vsync: this, initialIndex: widget.initialTabIndex);
    PackageInfo.fromPlatform().then((info) {
      if (mounted) setState(() => _versionLabel = 'Log599 v${info.version}');
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Settings'),
            if (_versionLabel != null)
              Text(_versionLabel!, style: const TextStyle(fontSize: 11, color: Colors.white70)),
          ],
        ),
        bottom: TabBar(
          controller: _tabs,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white54,
          indicatorColor: Colors.amber,
          indicatorWeight: 3,
          tabs: const [
            Tab(icon: Icon(Icons.person), text: 'Station'),
            Tab(icon: Icon(Icons.radio), text: 'Rig'),
            Tab(icon: Icon(Icons.cloud), text: 'QRZ'),
            Tab(icon: Icon(Icons.tune), text: 'Prefs'),
            Tab(icon: Icon(Icons.link), text: 'Links'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: const [
          _StationTab(),
          _RigTab(),
          _QrzTab(),
          _PrefsTab(),
          _LinksTab(),
        ],
      ),
    );
  }
}

class _StationTab extends StatefulWidget {
  const _StationTab();
  @override
  State<_StationTab> createState() => _StationTabState();
}

class _StationTabState extends State<_StationTab> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _callCtrl, _nameCtrl, _qthCtrl, _gridCtrl, _latCtrl, _lonCtrl;
  bool _locating = false;

  @override
  void initState() {
    super.initState();
    final s = context.read<AppState>().station;
    _callCtrl = TextEditingController(text: s.callsign);
    _nameCtrl = TextEditingController(text: s.operatorName);
    _qthCtrl = TextEditingController(text: s.qth);
    _gridCtrl = TextEditingController(text: s.grid);
    _latCtrl = TextEditingController(text: s.lat?.toString() ?? '');
    _lonCtrl = TextEditingController(text: s.lon?.toString() ?? '');
  }

  @override
  void dispose() {
    for (final c in [_callCtrl, _nameCtrl, _qthCtrl, _gridCtrl, _latCtrl, _lonCtrl]) c.dispose();
    super.dispose();
  }

  Future<void> _useDeviceLocation() async {
    setState(() => _locating = true);
    try {
      // Check if location services are enabled
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Location services are disabled. Please enable them in device settings.')));
        setState(() => _locating = false);
        return;
      }

      // Check and request permission
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Location permission denied.')));
          setState(() => _locating = false);
          return;
        }
      }
      if (permission == LocationPermission.deniedForever) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Location permission permanently denied. Please enable in device settings.')));
        setState(() => _locating = false);
        return;
      }

      // Get position
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );

      // Convert lat/lon to Maidenhead grid square
      final grid = _latLonToGrid(pos.latitude, pos.longitude);

      if (mounted) {
        setState(() {
          _latCtrl.text = pos.latitude.toStringAsFixed(6);
          _lonCtrl.text = pos.longitude.toStringAsFixed(6);
          if (grid != null && _gridCtrl.text.isEmpty) {
            _gridCtrl.text = grid;
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Location acquired: ${pos.latitude.toStringAsFixed(4)}, '
                '${pos.longitude.toStringAsFixed(4)}'
                '${grid != null ? ' ($grid)' : ''}')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not get location: $e')));
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// Convert latitude/longitude to a 6-character Maidenhead grid square
  String? _latLonToGrid(double lat, double lon) {
    try {
      // Adjust to positive ranges
      final adjLon = lon + 180.0;
      final adjLat = lat + 90.0;

      // Field (2 chars)
      final fieldLon = String.fromCharCode(65 + (adjLon / 20).floor());
      final fieldLat = String.fromCharCode(65 + (adjLat / 10).floor());

      // Square (2 digits)
      final squareLon = ((adjLon % 20) / 2).floor();
      final squareLat = (adjLat % 10).floor();

      // Subsquare (2 chars)
      final subLon = String.fromCharCode(97 + ((adjLon % 2) / (2 / 24)).floor());
      final subLat = String.fromCharCode(97 + ((adjLat % 1) / (1 / 24)).floor());

      return '$fieldLon$fieldLat$squareLon$squareLat$subLon$subLat';
    } catch (_) {
      return null;
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final state = context.read<AppState>();
    await state.saveStation(StationSettings(
      callsign: _callCtrl.text.trim().toUpperCase(),
      operatorName: _nameCtrl.text.trim(),
      qth: _qthCtrl.text.trim(),
      grid: _gridCtrl.text.trim().toUpperCase(),
      lat: double.tryParse(_latCtrl.text),
      lon: double.tryParse(_lonCtrl.text),
      activeRigId: state.station.activeRigId,
    ));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Station settings saved')));
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            TextFormField(
              controller: _callCtrl,
              decoration: const InputDecoration(labelText: 'My Callsign', border: OutlineInputBorder()),
              textCapitalization: TextCapitalization.characters,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Operator Name', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _qthCtrl,
              decoration: const InputDecoration(labelText: 'QTH / Location', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _gridCtrl,
              decoration: const InputDecoration(labelText: 'Grid Square (e.g. EM73)', border: OutlineInputBorder()),
              textCapitalization: TextCapitalization.characters,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _latCtrl,
                    decoration: const InputDecoration(labelText: 'Latitude', border: OutlineInputBorder()),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _lonCtrl,
                    decoration: const InputDecoration(labelText: 'Longitude', border: OutlineInputBorder()),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            // Location services button
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _locating ? null : _useDeviceLocation,
                icon: _locating
                    ? const SizedBox(
                        width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.my_location),
                label: Text(_locating
                    ? 'Getting location...'
                    : 'Use Device Location'),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Fills in your latitude and longitude automatically. '
              'Also sets grid square if not already entered.',
              style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
            ),
            const SizedBox(height: 20),
            SizedBox(width: double.infinity, child: ElevatedButton(onPressed: _save, child: const Text('Save Station Settings'))),
          ],
        ),
      ),
    );
  }
}

class _RigTab extends StatefulWidget {
  const _RigTab();
  @override
  State<_RigTab> createState() => _RigTabState();
}

class _RigTabState extends State<_RigTab> {
  late List<RigDefinition> _rigs;
  late String _activeRigId;

  @override
  void initState() {
    super.initState();
    final state = context.read<AppState>();
    _rigs = List.from(state.rigs);
    _activeRigId = state.station.activeRigId;
  }

  void _addRig() => _showRigDialog();

  void _editRig(int i) => _showRigDialog(index: i);

  void _showRigDialog({int? index}) {
    final existing = index != null ? _rigs[index] : null;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final powerCtrl = TextEditingController(text: existing?.power.toStringAsFixed(0) ?? '100');
    final deviceCtrl = TextEditingController(text: existing?.hamlibDevice ?? '');
    final baudCtrl = TextEditingController(text: existing?.hamlibBaudRate?.toString() ?? '');
    final hostCtrl = TextEditingController(text: existing?.rigctldHost ?? '127.0.0.1');
    final portCtrl = TextEditingController(text: (existing?.rigctldPort ?? 4532).toString());
    final pathCtrl = TextEditingController(text: existing?.rigctldPath ?? '');

    bool rigControlEnabled = existing?.rigControlEnabled ?? false;
    RigModel? selectedModel = existing?.hamlibModelId != null
        ? RigModel(
            id: existing!.hamlibModelId!,
            mfg: '',
            model: existing.hamlibModelLabel ?? 'Model #${existing.hamlibModelId}',
          )
        : null;
    List<RigModel>? models;
    bool loadingModels = false;
    bool testingRig = false;
    bool? testSuccess;

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          Future<void> loadModels() async {
            setDialogState(() => loadingModels = true);
            final state = context.read<AppState>();
            final path = pathCtrl.text.trim();
            final result = await state.listHamlibModels(overridePath: path.isEmpty ? null : path);
            setDialogState(() {
              models = result;
              loadingModels = false;
              if (selectedModel != null) {
                final match = result.where((m) => m.id == selectedModel!.id);
                if (match.isNotEmpty) selectedModel = match.first;
              }
            });
          }

          Future<void> testConnection() async {
            setDialogState(() { testingRig = true; testSuccess = null; });
            final testRig = RigDefinition(
              id: existing?.id ?? 'test',
              name: nameCtrl.text.trim().isEmpty ? 'Test' : nameCtrl.text.trim(),
              power: double.tryParse(powerCtrl.text) ?? 100,
              rigControlEnabled: true,
              hamlibModelId: selectedModel?.id,
              hamlibModelLabel: selectedModel?.label,
              hamlibDevice: deviceCtrl.text.trim().isEmpty ? null : deviceCtrl.text.trim(),
              hamlibBaudRate: int.tryParse(baudCtrl.text.trim()),
              rigctldHost: hostCtrl.text.trim().isEmpty ? '127.0.0.1' : hostCtrl.text.trim(),
              rigctldPort: int.tryParse(portCtrl.text.trim()) ?? 4532,
              rigctldPath: pathCtrl.text.trim().isEmpty ? null : pathCtrl.text.trim(),
            );
            final result = await context.read<AppState>().testRigConnection(testRig);
            setDialogState(() { testingRig = false; testSuccess = result.success; });
            if (!result.success) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(result.message)),
              );
            }
          }

          return AlertDialog(
            title: Text(existing != null ? 'Edit Rig' : 'Add Rig'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Rig Name',
                      hintText: 'e.g. Icom IC-7300',
                      border: OutlineInputBorder(),
                    ),
                    autofocus: true,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: powerCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Power (Watts)',
                      border: OutlineInputBorder(),
                      suffixText: 'W',
                    ),
                    keyboardType: TextInputType.number,
                  ),
                  if (AppState.rigControlSupportedPlatform) ...[
                    const SizedBox(height: 4),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('Enable rig control. Hamlib must be installed'),
                      value: rigControlEnabled,
                      onChanged: (v) {
                        setDialogState(() => rigControlEnabled = v ?? false);
                        if (rigControlEnabled && models == null && !loadingModels) {
                          loadModels();
                        }
                      },
                    ),
                    if (rigControlEnabled) ...[
                      if (loadingModels)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              SizedBox(
                                  width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                              SizedBox(width: 8),
                              Text('Looking up rig models…', style: TextStyle(fontSize: 12)),
                            ],
                          ),
                        )
                      else if (models != null && models!.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            'Hamlib rigctld not found — rig model list unavailable. '
                            'You can still fill in the fields below manually, or set an '
                            'explicit path under Advanced.',
                            style: TextStyle(fontSize: 12, color: Colors.orange.shade800),
                          ),
                        )
                      else if (models != null)
                        DropdownMenu<RigModel>(
                          expandedInsets: EdgeInsets.zero,
                          enableFilter: true,
                          requestFocusOnTap: true,
                          label: const Text('Rig Model'),
                          initialSelection: selectedModel,
                          dropdownMenuEntries: models!
                              .map((m) => DropdownMenuEntry(value: m, label: m.label))
                              .toList(),
                          onSelected: (m) => setDialogState(() => selectedModel = m),
                        ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: deviceCtrl,
                        decoration: InputDecoration(
                          labelText: 'Serial device (optional)',
                          hintText: Platform.isWindows ? 'COM5' : '/dev/ttyUSB0',
                          border: const OutlineInputBorder(),
                          helperText: 'Leave blank for network-only/dummy rigs',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: baudCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Baud rate (optional)',
                          border: OutlineInputBorder(),
                          helperText: 'Leave blank to use the model default',
                        ),
                        keyboardType: TextInputType.number,
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: testingRig ? null : testConnection,
                        icon: testingRig
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : Icon(
                                testSuccess == null
                                    ? Icons.cable
                                    : (testSuccess! ? Icons.check_circle : Icons.error),
                              ),
                        label: const Text('Test'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: testSuccess == null
                              ? null
                              : (testSuccess! ? Colors.green : Colors.red),
                          foregroundColor: testSuccess == null ? null : Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: const Text('Advanced'),
                        children: [
                          TextField(
                            controller: hostCtrl,
                            decoration: const InputDecoration(
                              labelText: 'rigctld host',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: portCtrl,
                            decoration: const InputDecoration(
                              labelText: 'rigctld port',
                              border: OutlineInputBorder(),
                            ),
                            keyboardType: TextInputType.number,
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: pathCtrl,
                            decoration: const InputDecoration(
                              labelText: 'rigctld path override (optional)',
                              helperText: 'Folder or full path to rigctld, if not on PATH',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: () {
                                setDialogState(() => models = null);
                                loadModels();
                              },
                              child: const Text('Re-scan models'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () {
                  if (nameCtrl.text.trim().isEmpty) return;
                  final enabled = AppState.rigControlSupportedPlatform && rigControlEnabled;
                  final rig = RigDefinition(
                    id: existing?.id ?? DateTime.now().millisecondsSinceEpoch.toString(),
                    name: nameCtrl.text.trim(),
                    power: double.tryParse(powerCtrl.text) ?? 100,
                    rigControlEnabled: enabled,
                    hamlibModelId: enabled ? selectedModel?.id : null,
                    hamlibModelLabel: enabled ? selectedModel?.label : null,
                    hamlibDevice: enabled && deviceCtrl.text.trim().isNotEmpty
                        ? deviceCtrl.text.trim()
                        : null,
                    hamlibBaudRate: enabled ? int.tryParse(baudCtrl.text.trim()) : null,
                    rigctldHost: hostCtrl.text.trim().isEmpty ? '127.0.0.1' : hostCtrl.text.trim(),
                    rigctldPort: int.tryParse(portCtrl.text.trim()) ?? 4532,
                    rigctldPath: pathCtrl.text.trim().isEmpty ? null : pathCtrl.text.trim(),
                  );
                  setState(() {
                    if (existing != null) {
                      _rigs[index!] = rig;
                    } else {
                      _rigs.add(rig);
                      // Auto-select if first rig
                      if (_rigs.length == 1) _activeRigId = rig.id;
                    }
                  });
                  _save();
                  Navigator.pop(dialogContext);
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _save() async {
    final state = context.read<AppState>();
    final previousRig = state.activeRig;
    await state.saveRigs(_rigs);
    await state.setActiveRig(_activeRigId, previousRig: previousRig);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: _rigs.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.radio, size: 48, color: Colors.grey),
                      const SizedBox(height: 12),
                      const Text('No rigs configured yet'),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: _addRig,
                        icon: const Icon(Icons.add),
                        label: const Text('Add Your First Rig'),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _rigs.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final rig = _rigs[i];
                    final isActive = rig.id == _activeRigId;
                    return Card(
                      elevation: isActive ? 3 : 1,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: isActive
                            ? BorderSide(color: Theme.of(context).colorScheme.primary, width: 2)
                            : BorderSide.none,
                      ),
                      child: ListTile(
                        leading: Radio<String>(
                          value: rig.id,
                          groupValue: _activeRigId,
                          onChanged: (v) {
                            setState(() => _activeRigId = v!);
                            _save();
                          },
                        ),
                        title: Text(rig.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text('${rig.power.toStringAsFixed(0)} W'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isActive)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: Theme.of(context).colorScheme.primaryContainer,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text('Active',
                                    style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.primary)),
                              ),
                            IconButton(icon: const Icon(Icons.edit, size: 20), onPressed: () => _editRig(i)),
                            IconButton(
                              icon: const Icon(Icons.delete, size: 20),
                              onPressed: () {
                                setState(() {
                                  if (_activeRigId == rig.id) _activeRigId = '';
                                  _rigs.removeAt(i);
                                });
                                _save();
                              },
                            ),
                          ],
                        ),
                        onTap: () {
                          setState(() => _activeRigId = rig.id);
                          _save();
                        },
                      ),
                    );
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Center(
            child: IconButton.filled(
              onPressed: _addRig,
              icon: const Icon(Icons.add),
              tooltip: 'Add rig',
            ),
          ),
        ),
      ],
    );
  }
}

class _QrzTab extends StatefulWidget {
  const _QrzTab();
  @override
  State<_QrzTab> createState() => _QrzTabState();
}

class _QrzTabState extends State<_QrzTab> {
  late TextEditingController _userCtrl, _passCtrl, _apiKeyCtrl;
  bool _obscurePass = true;
  bool _obscureKey = true;
  bool _testingLogin = false;
  bool _testingKey = false;
  String? _loginResult;
  String? _keyResult;

  @override
  void initState() {
    super.initState();
    final s = context.read<AppState>().qrzSettings;
    _userCtrl = TextEditingController(text: s.username);
    _passCtrl = TextEditingController(text: s.password);
    _apiKeyCtrl = TextEditingController(text: s.apiKey);
  }

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    _apiKeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final state = context.read<AppState>();
    await state.saveQrz(QrzSettings(
      username: _userCtrl.text.trim(),
      password: _passCtrl.text.trim(),
      apiKey: _apiKeyCtrl.text.trim(),
    ));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('QRZ settings saved')));
  }

  Future<void> _testLogin() async {
    setState(() { _testingLogin = true; _loginResult = null; });
    final settings = QrzSettings(
      username: _userCtrl.text.trim(),
      password: _passCtrl.text.trim(),
      apiKey: _apiKeyCtrl.text.trim(),
    );
    final ok = await context.read<AppState>().qrzService.testLogin(settings);
    setState(() {
      _testingLogin = false;
      _loginResult = ok
          ? '✓ Login successful — callsign lookup will work'
          : '✗ Login failed — check username and password';
    });
  }

  Future<void> _testApiKey() async {
    setState(() { _testingKey = true; _keyResult = null; });
    final settings = QrzSettings(
      username: _userCtrl.text.trim(),
      password: _passCtrl.text.trim(),
      apiKey: _apiKeyCtrl.text.trim(),
    );
    final ok = await context.read<AppState>().qrzService.testApiKey(settings);
    setState(() {
      _testingKey = false;
      _keyResult = ok
          ? '✓ API key valid — logbook upload will work'
          : '✗ API key invalid — check your QRZ logbook API key';
    });
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Section: Callsign lookup
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(Icons.search, size: 18, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 6),
                  Text('Callsign Lookup',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14,
                          color: Theme.of(context).colorScheme.primary)),
                ]),
                const SizedBox(height: 4),
                const Text(
                    'Requires a QRZ XML Data subscription. Used to auto-fill '
                    'name, QTH, grid and coordinates when logging a QSO.',
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _userCtrl,
                  decoration: const InputDecoration(
                    labelText: 'QRZ Username',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.person),
                  ),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _passCtrl,
                  obscureText: _obscurePass,
                  decoration: InputDecoration(
                    labelText: 'QRZ Password',
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.lock),
                    suffixIcon: IconButton(
                      icon: Icon(_obscurePass ? Icons.visibility : Icons.visibility_off),
                      onPressed: () => setState(() => _obscurePass = !_obscurePass),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _testingLogin ? null : _testLogin,
                    icon: _testingLogin
                        ? const SizedBox(width: 16, height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.wifi_tethering, size: 18),
                    label: const Text('Test Login'),
                  ),
                ),
                if (_loginResult != null) ...[
                  const SizedBox(height: 8),
                  Text(_loginResult!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _loginResult!.startsWith('✓') ? Colors.green : Colors.red,
                      )),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Section: Logbook upload
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(Icons.cloud_upload, size: 18, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 6),
                  Text('Logbook Upload',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14,
                          color: Theme.of(context).colorScheme.primary)),
                ]),
                const SizedBox(height: 4),
                const Text(
                    'Requires a QRZ Logbook API key. Find it at QRZ.com → Logbook → Settings → API. '
                    'Used to upload QSOs directly to your QRZ logbook.',
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _apiKeyCtrl,
                  obscureText: _obscureKey,
                  decoration: InputDecoration(
                    labelText: 'QRZ Logbook API Key',
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.vpn_key),
                    suffixIcon: IconButton(
                      icon: Icon(_obscureKey ? Icons.visibility : Icons.visibility_off),
                      onPressed: () => setState(() => _obscureKey = !_obscureKey),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _testingKey ? null : _testApiKey,
                    icon: _testingKey
                        ? const SizedBox(width: 16, height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.check_circle_outline, size: 18),
                    label: const Text('Test API Key'),
                  ),
                ),
                if (_keyResult != null) ...[
                  const SizedBox(height: 8),
                  Text(_keyResult!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _keyResult!.startsWith('✓') ? Colors.green : Colors.red,
                      )),
                ],
              ],
            ),
          ),
          const SizedBox(height: 24),

          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.save),
              label: const Text('Save QRZ Settings'),
            ),
          ),
        ],
      ),
    );
  }
}

class _PrefsTab extends StatefulWidget {
  const _PrefsTab();
  @override
  State<_PrefsTab> createState() => _PrefsTabState();
}

class _PrefsTabState extends State<_PrefsTab> {
  late String _unit;
  late int _mapCount;
  late String _theme;
  late TextEditingController _mapCountCtrl;

  @override
  void initState() {
    super.initState();
    final state = context.read<AppState>();
    _unit = state.distanceUnit;
    _mapCount = state.mapQsoCount;
    _theme = state.appTheme;
    _mapCountCtrl = TextEditingController(text: _mapCount.toString());
  }

  @override
  void dispose() {
    _mapCountCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final state = context.read<AppState>();
    final count = int.tryParse(_mapCountCtrl.text) ?? 10;
    await state.setDistanceUnit(_unit);
    await state.setMapQsoCount(count.clamp(1, 500));
    await state.setAppTheme(_theme);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Preferences saved')));
  }

  Future<void> _exportSettings() async {
    final state = context.read<AppState>();
    final bytes = await state.exportSettingsBytes();
    final now = DateTime.now();
    final date = '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Save Settings Backup',
      fileName: 'log599_settings_$date.settings',
      allowedExtensions: ['settings'],
      type: FileType.custom,
      bytes: bytes,
    );
    if (uri != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Settings exported')));
    }
  }

  Future<void> _importSettings() async {
    final file = await FilePicker.pickFile(
        type: FileType.custom, allowedExtensions: ['settings']);
    if (file == null) return;

    Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to read file: $e')));
      }
      return;
    }

    final state = context.read<AppState>();
    final ok = await state.importSettingsBytes(bytes);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Failed to import settings: invalid or corrupted file')));
      return;
    }
    // Re-enter Settings fresh so every tab's local state (each copied from
    // AppState at initState time) reflects the just-imported values.
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const SettingsScreen(initialTabIndex: 3)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Theme ──
          const Text('Theme',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          const SizedBox(height: 10),
          ...kThemeLabels.entries.map((entry) {
            final id = entry.key;
            final label = entry.value;
            final icon = kThemeIcons[id]!;
            final isSelected = _theme == id;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => setState(() => _theme = id),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isSelected
                          ? Theme.of(context).colorScheme.primary
                          : Colors.grey.shade300,
                      width: isSelected ? 2 : 1,
                    ),
                    color: isSelected
                        ? Theme.of(context).colorScheme.primaryContainer
                        : Theme.of(context).colorScheme.surface,
                  ),
                  child: Row(children: [
                    Icon(icon,
                        color: isSelected
                            ? Theme.of(context).colorScheme.primary
                            : Colors.grey),
                    const SizedBox(width: 12),
                    Expanded(child: Text(label,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                          color: isSelected
                              ? Theme.of(context).colorScheme.primary
                              : null,
                        ))),
                    if (isSelected)
                      Icon(Icons.check_circle,
                          color: Theme.of(context).colorScheme.primary),
                  ]),
                ),
              ),
            );
          }),
          const SizedBox(height: 24),

          // ── Distance Unit ──
          const Text('Distance Unit',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'km',
                  label: Text('Kilometers (km)'), icon: Icon(Icons.straighten)),
              ButtonSegment(value: 'mi',
                  label: Text('Miles (mi)'), icon: Icon(Icons.straighten)),
            ],
            selected: {_unit},
            onSelectionChanged: (v) => setState(() => _unit = v.first),
          ),
          const SizedBox(height: 24),

          // ── Map QSO Count ──
          const Text('Map — Number of Recent QSOs',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          const SizedBox(height: 4),
          const Text('How many of the most recent QSOs to show on the map.',
              style: TextStyle(fontSize: 13, color: Colors.grey)),
          const SizedBox(height: 8),
          TextFormField(
            controller: _mapCountCtrl,
            decoration: const InputDecoration(
              labelText: 'Number of QSOs',
              border: OutlineInputBorder(),
              hintText: '10',
            ),
            keyboardType: TextInputType.number,
          ),
          const SizedBox(height: 24),

          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.save),
              label: const Text('Save Preferences'),
            ),
          ),
          const SizedBox(height: 32),

          // ── Backup & Restore ──
          const Text('Backup & Restore',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          const SizedBox(height: 4),
          const Text(
              'Export all app settings (station, rigs, QRZ credentials, tags, '
              'prefs, links) to a file, or restore them from one.',
              style: TextStyle(fontSize: 13, color: Colors.grey)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _exportSettings,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Export Settings'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _importSettings,
                  icon: const Icon(Icons.download),
                  label: const Text('Import Settings'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Links tab ─────────────────────────────────────────────────────────────────

class _LinksTab extends StatefulWidget {
  const _LinksTab();
  @override
  State<_LinksTab> createState() => _LinksTabState();
}

class _LinksTabState extends State<_LinksTab> {
  late List<CustomLink> _links;

  @override
  void initState() {
    super.initState();
    _links = List.from(context.read<AppState>().customLinks);
  }

  void _showDialog({int? index}) {
    final existing = index != null ? _links[index] : null;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final urlCtrl = TextEditingController(text: existing?.url ?? '');

    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(existing != null ? 'Edit Link' : 'Add Link'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Name',
                hintText: 'e.g. QRZ.com',
                border: OutlineInputBorder(),
              ),
              autofocus: true,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: urlCtrl,
              decoration: const InputDecoration(
                labelText: 'URL',
                hintText: 'https://...',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.link),
              ),
              keyboardType: TextInputType.url,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              final name = nameCtrl.text.trim();
              final rawUrl = urlCtrl.text.trim();
              if (name.isEmpty || rawUrl.isEmpty) return;
              // Ensure a scheme is present — a bare "qrz.com" has no scheme
              // and url_launcher silently fails to open it.
              final url = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(rawUrl)
                  ? rawUrl
                  : 'https://$rawUrl';
              setState(() {
                if (existing != null) {
                  _links[index!] = CustomLink(name: name, url: url);
                } else {
                  _links.add(CustomLink(name: name, url: url));
                }
              });
              _save();
              Navigator.pop(context);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _save() => context.read<AppState>().saveCustomLinks(_links);

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: _links.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.link, size: 48, color: Colors.grey),
                      const SizedBox(height: 12),
                      const Text('No links configured yet'),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: () => _showDialog(),
                        icon: const Icon(Icons.add),
                        label: const Text('Add Your First Link'),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _links.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final link = _links[i];
                    return Card(
                      elevation: 1,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                      child: ListTile(
                        leading: const Icon(Icons.link),
                        title: Text(link.name,
                            style: const TextStyle(
                                fontWeight: FontWeight.w600)),
                        subtitle: Text(link.url,
                            style: const TextStyle(fontSize: 12),
                            overflow: TextOverflow.ellipsis),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.edit, size: 20),
                              onPressed: () => _showDialog(index: i),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete, size: 20),
                              onPressed: () {
                                setState(() => _links.removeAt(i));
                                _save();
                              },
                            ),
                          ],
                        ),
                        onTap: () => _showDialog(index: i),
                      ),
                    );
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Center(
            child: IconButton.filled(
              onPressed: () => _showDialog(),
              icon: const Icon(Icons.add),
              tooltip: 'Add link',
            ),
          ),
        ),
      ],
    );
  }
}
