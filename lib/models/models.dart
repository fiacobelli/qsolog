// lib/models/models.dart
import 'dart:convert';

class QsoEntry {
  final String id;
  String callsign;
  String band;
  double frequency;
  String mode;
  String rstSent;
  String rstReceived;
  String comments;
  DateTime dateTime; // always UTC

  // Contact (the other station)
  String? contactName;
  String? contactQth;
  String? contactGrid;
  String? contactCountry;
  String? contactState;
  double? contactLat;
  double? contactLon;

  // My station info — stamped automatically on every QSO
  String? myCallsign;
  String? myQth;
  String? myGrid;
  String? myRig;
  double? myPower;

  List<String> tags;
  // Stores ALL extra ADIF fields: satellite name, prop mode, contest exchange, etc.
  Map<String, String> adifFields;
  double? distanceKm;
  bool uploadedToQrz; // true once successfully uploaded to QRZ logbook

  QsoEntry({
    required this.id,
    required this.callsign,
    required this.band,
    required this.frequency,
    this.mode = 'SSB',
    this.rstSent = '599',
    this.rstReceived = '599',
    this.comments = '',
    required this.dateTime,
    this.contactName,
    this.contactQth,
    this.contactGrid,
    this.contactCountry,
    this.contactState,
    this.contactLat,
    this.contactLon,
    this.myCallsign,
    this.myQth,
    this.myGrid,
    this.myRig,
    this.myPower,
    this.tags = const [],
    this.adifFields = const {},
    this.distanceKm,
    this.uploadedToQrz = false,
  });

  // Convenience getters for common satellite / propagation fields
  String? get satName => adifFields['SAT_NAME'];
  String? get satMode => adifFields['SAT_MODE'];
  String? get propMode => adifFields['PROP_MODE'];

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'callsign': callsign,
      'band': band,
      'frequency': frequency,
      'mode': mode,
      'rstSent': rstSent,
      'rstReceived': rstReceived,
      'comments': comments,
      'dateTime': dateTime.toUtc().toIso8601String(),
      'contactName': contactName,
      'contactQth': contactQth,
      'contactGrid': contactGrid,
      'contactCountry': contactCountry,
      'contactState': contactState,
      'contactLat': contactLat,
      'contactLon': contactLon,
      'myCallsign': myCallsign,
      'myQth': myQth,
      'myGrid': myGrid,
      'myRig': myRig,
      'myPower': myPower,
      'tags': jsonEncode(tags),
      'adifFields': jsonEncode(adifFields),
      'distanceKm': distanceKm,
      'uploadedToQrz': uploadedToQrz ? 1 : 0,
    };
  }

  factory QsoEntry.fromMap(Map<String, dynamic> map) {
    final rawAdif = map['adifFields'] ?? map['extraFields'];
    return QsoEntry(
      id: map['id'],
      callsign: map['callsign'],
      band: map['band'],
      frequency: (map['frequency'] as num).toDouble(),
      mode: map['mode'] ?? 'SSB',
      rstSent: map['rstSent'] ?? '59',
      rstReceived: map['rstReceived'] ?? '59',
      comments: map['comments'] ?? '',
      dateTime: DateTime.parse(map['dateTime']).toUtc(),
      contactName: map['contactName'],
      contactQth: map['contactQth'],
      contactGrid: map['contactGrid'],
      contactCountry: map['contactCountry'],
      contactState: map['contactState'],
      contactLat: map['contactLat'] != null ? (map['contactLat'] as num).toDouble() : null,
      contactLon: map['contactLon'] != null ? (map['contactLon'] as num).toDouble() : null,
      myCallsign: map['myCallsign'],
      myQth: map['myQth'],
      myGrid: map['myGrid'],
      myRig: map['myRig'],
      myPower: map['myPower'] != null ? (map['myPower'] as num).toDouble() : null,
      tags: map['tags'] != null ? List<String>.from(jsonDecode(map['tags'])) : [],
      adifFields: rawAdif != null ? Map<String, String>.from(jsonDecode(rawAdif)) : {},
      distanceKm: map['distanceKm'] != null ? (map['distanceKm'] as num).toDouble() : null,
      uploadedToQrz: (map['uploadedToQrz'] ?? 0) == 1,
    );
  }
}

class RigDefinition {
  final String id;
  String name;
  double power;

  // Hamlib rig control (all optional — a rig with no model set has no
  // control capability and the app behaves as if this feature doesn't exist)
  bool rigControlEnabled;
  int? hamlibModelId;       // Hamlib's numeric model id, e.g. 3081
  String? hamlibModelLabel; // cached "Mfg Model" text for display without re-querying
  String? hamlibDevice;     // serial port, e.g. "COM5" / "/dev/ttyUSB0" — null for network/dummy rigs
  int? hamlibBaudRate;      // e.g. 19200; null = let rigctld pick the model default
  String rigctldHost;
  int rigctldPort;
  String? rigctldPath;      // optional override: full path to the rigctld executable/folder

  RigDefinition({
    required this.id,
    required this.name,
    this.power = 100,
    this.rigControlEnabled = false,
    this.hamlibModelId,
    this.hamlibModelLabel,
    this.hamlibDevice,
    this.hamlibBaudRate,
    this.rigctldHost = '127.0.0.1',
    this.rigctldPort = 4532,
    this.rigctldPath,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'power': power,
    'rigControlEnabled': rigControlEnabled,
    'hamlibModelId': hamlibModelId,
    'hamlibModelLabel': hamlibModelLabel,
    'hamlibDevice': hamlibDevice,
    'hamlibBaudRate': hamlibBaudRate,
    'rigctldHost': rigctldHost,
    'rigctldPort': rigctldPort,
    'rigctldPath': rigctldPath,
  };

  factory RigDefinition.fromJson(Map<String, dynamic> json) => RigDefinition(
    id: json['id'] ?? '',
    name: json['name'] ?? '',
    power: json['power'] != null ? (json['power'] as num).toDouble() : 100,
    rigControlEnabled: json['rigControlEnabled'] ?? false,
    hamlibModelId: json['hamlibModelId'],
    hamlibModelLabel: json['hamlibModelLabel'],
    hamlibDevice: json['hamlibDevice'],
    hamlibBaudRate: json['hamlibBaudRate'],
    rigctldHost: json['rigctldHost'] ?? '127.0.0.1',
    rigctldPort: json['rigctldPort'] ?? 4532,
    rigctldPath: json['rigctldPath'],
  );
}

/// A single rig model Hamlib knows how to control, as listed by `rigctld -l`.
class RigModel {
  final int id;
  final String mfg;
  final String model;

  const RigModel({required this.id, required this.mfg, required this.model});

  String get label => '$mfg $model';
}

/// A rig's live frequency + mode, as read from `rigctld`.
class RigVfo {
  final double freqMhz;
  final String mode; // raw Hamlib mode name, e.g. "USB", "CW"

  const RigVfo({required this.freqMhz, required this.mode});
}

/// Rig-control connectivity, surfaced in the UI as a small status indicator.
enum RigControlStatus { disabled, unreachable, connected }

/// Result of an explicit, user-triggered rig connection test (Settings → Rig
/// → Test button). [message] is a short human-readable summary, shown as a
/// toast on failure.
class RigTestResult {
  final bool success;
  final String message;

  const RigTestResult(this.success, this.message);
}

class StationSettings {
  String callsign;
  String operatorName;
  String qth;
  double? lat;
  double? lon;
  String grid;
  // active rig id — empty means "none selected"
  String activeRigId;

  StationSettings({
    this.callsign = '',
    this.operatorName = '',
    this.qth = '',
    this.lat,
    this.lon,
    this.grid = '',
    this.activeRigId = '',
  });

  Map<String, dynamic> toJson() => {
    'callsign': callsign,
    'operatorName': operatorName,
    'qth': qth,
    'lat': lat,
    'lon': lon,
    'grid': grid,
    'activeRigId': activeRigId,
  };

  factory StationSettings.fromJson(Map<String, dynamic> json) => StationSettings(
    callsign: json['callsign'] ?? '',
    operatorName: json['operatorName'] ?? '',
    qth: json['qth'] ?? '',
    lat: json['lat'] != null ? (json['lat'] as num).toDouble() : null,
    lon: json['lon'] != null ? (json['lon'] as num).toDouble() : null,
    grid: json['grid'] ?? '',
    activeRigId: json['activeRigId'] ?? '',
  );
}

class QrzSettings {
  String username;  // used for XML callsign lookup login
  String password;  // used for XML callsign lookup login
  String apiKey;    // used for logbook upload API
  String? sessionKey;

  QrzSettings({
    this.username = '',
    this.password = '',
    this.apiKey = '',
    this.sessionKey,
  });

  Map<String, dynamic> toJson() => {
    'username': username,
    'password': password,
    'apiKey': apiKey,
  };

  factory QrzSettings.fromJson(Map<String, dynamic> json) => QrzSettings(
    username: json['username'] ?? '',
    password: json['password'] ?? '',
    apiKey: json['apiKey'] ?? '',
  );
}

class CustomLink {
  String name;
  String url;
  CustomLink({required this.name, required this.url});
  Map<String, dynamic> toJson() => {'name': name, 'url': url};
  factory CustomLink.fromJson(Map<String, dynamic> json) => CustomLink(
    name: json['name']?.toString() ?? '',
    url: json['url']?.toString() ?? '',
  );
}

class TagDefinition {
  final String id;
  String name;
  String color; // hex color

  TagDefinition({required this.id, required this.name, this.color = '#2196F3'});

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'color': color};
  factory TagDefinition.fromJson(Map<String, dynamic> json) =>
      TagDefinition(id: json['id'], name: json['name'], color: json['color'] ?? '#2196F3');
}

class BandFrequency {
  static const Map<String, List<double>> bands = {
    '160m': [1.8, 2.0],
    '80m': [3.5, 4.0],
    '60m': [5.3305, 5.4035],
    '40m': [7.0, 7.3],
    '30m': [10.1, 10.15],
    '20m': [14.0, 14.35],
    '17m': [18.068, 18.168],
    '15m': [21.0, 21.45],
    '12m': [24.89, 24.99],
    '10m': [28.0, 29.7],
    '6m': [50.0, 54.0],
    '2m': [144.0, 148.0],
    '70cm': [420.0, 450.0],
  };

  static String bandFromFrequency(double freq) {
    for (final entry in bands.entries) {
      if (freq >= entry.value[0] && freq <= entry.value[1]) {
        return entry.key;
      }
    }
    return 'Unknown';
  }
}

class PotaSpot {
  final String activatorCallsign;
  final String parkReference;
  final String parkName;
  final double frequency;
  final String mode;
  final String comments;
  final String grid;
  /// State/province code only — the part after the dash in locationDesc (e.g. "MA" from "US-MA")
  final String state;
  /// Entity/country name from the POTA API (e.g. "United States of America")
  final String entity;
  final double? lat;
  final double? lon;
  final DateTime? spotTime;

  PotaSpot({
    required this.activatorCallsign,
    required this.parkReference,
    required this.parkName,
    required this.frequency,
    required this.mode,
    this.comments = '',
    this.grid = '',
    this.state = '',
    this.entity = '',
    this.lat,
    this.lon,
    this.spotTime,
  });

  factory PotaSpot.fromJson(Map<String, dynamic> json) {
    // POTA API returns frequency in kHz — convert to MHz
    final freqKhz = double.tryParse(json['frequency']?.toString() ?? '0') ?? 0;
    final freqMhz = freqKhz >= 100 ? freqKhz / 1000.0 : freqKhz;
    final locationDesc = json['locationDesc']?.toString() ?? '';
    return PotaSpot(
      activatorCallsign: json['activator'] ?? '',
      parkReference: json['reference'] ?? '',
      parkName: json['name'] ?? '',
      frequency: freqMhz,
      mode: json['mode'] ?? '',
      comments: json['comments'] ?? '',
      grid: json['grid'] ?? '',
      state: _stateFromLocation(locationDesc),
      entity: json['entityName']?.toString() ?? '',
      // lat/lon come from a separate park detail API call
      lat: (json['latitude'] as num?)?.toDouble(),
      lon: (json['longitude'] as num?)?.toDouble(),
      spotTime: _parseSpotTime(json['spotTime']?.toString()),
    );
  }

  /// Extracts the state/province code from a location like "US-MA" → "MA".
  static String _stateFromLocation(String location) {
    final idx = location.indexOf('-');
    return idx >= 0 ? location.substring(idx + 1) : location;
  }

  static DateTime? _parseSpotTime(String? s) {
    if (s == null || s.isEmpty) return null;
    try {
      // POTA API returns times like "2024-01-15T14:30:00" (UTC, no Z suffix)
      final normalized = (s.contains('Z') || s.contains('+')) ? s : '${s}Z';
      return DateTime.parse(normalized).toUtc();
    } catch (_) {
      return null;
    }
  }
}
