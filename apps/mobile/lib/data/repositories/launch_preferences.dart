import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';

@immutable
final class LaunchPreferences {
  const LaunchPreferences({
    required this.languageCode,
    required this.role,
    required this.memberId,
    required this.memberName,
    this.groupId = 'grp_mullai',
    this.groupName = 'Mullai SHG',
  });

  factory LaunchPreferences.fromJson(Map<String, Object?> json) =>
      LaunchPreferences(
        languageCode: json['languageCode']! as String,
        role: Role.values.byName(json['role']! as String),
        memberId: json['memberId']! as String,
        memberName: json['memberName']! as String,
        groupId: (json['groupId'] as String?) ?? 'grp_mullai',
        groupName: (json['groupName'] as String?) ?? 'Mullai SHG',
      );

  final String languageCode;
  final Role role;
  final String memberId;
  final String memberName;
  final String groupId;
  final String groupName;

  Map<String, Object?> toJson() => <String, Object?>{
    'languageCode': languageCode,
    'role': role.name,
    'memberId': memberId,
    'memberName': memberName,
    'groupId': groupId,
    'groupName': groupName,
  };
}

abstract interface class LaunchPreferencesStore {
  Future<LaunchPreferences?> load();
  Future<void> save(LaunchPreferences prefs);
  Future<void> clear();
}

final class DatabaseLaunchPreferencesStore implements LaunchPreferencesStore {
  DatabaseLaunchPreferencesStore(
    KuralviDatabase db, {
    this.storageKey = defaultStorageKey,
    DateTime Function()? nowProvider,
  }) : _db = db,
       _now = nowProvider ?? DateTime.now;

  static const String defaultStorageKey = 'kuralvi_launch_prefs_v1';

  final KuralviDatabase _db;
  final String storageKey;
  final DateTime Function() _now;

  @override
  Future<LaunchPreferences?> load() async {
    final raw = await _db.getLocalSnapshot(storageKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw) as Map<String, Object?>;
      return LaunchPreferences.fromJson(decoded);
    } on Object catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(LaunchPreferences prefs) => _db.saveLocalSnapshot(
    key: storageKey,
    jsonPayload: jsonEncode(prefs.toJson()),
    updatedAtMs: _now().millisecondsSinceEpoch,
  );

  @override
  Future<void> clear() => _db.deleteLocalSnapshot(storageKey);
}

final class InMemoryLaunchPreferencesStore implements LaunchPreferencesStore {
  LaunchPreferences? _prefs;

  @override
  Future<LaunchPreferences?> load() async => _prefs;

  @override
  Future<void> save(LaunchPreferences prefs) async {
    _prefs = prefs;
  }

  @override
  Future<void> clear() async {
    _prefs = null;
  }
}

@immutable
final class PersistedAppSettings {
  const PersistedAppSettings({
    this.textScaleFactor = 1.0,
    this.readHomeAloud = false,
    this.languageCode,
    this.voiceLanguageCode,
  });

  factory PersistedAppSettings.fromJson(Map<String, Object?> json) =>
      PersistedAppSettings(
        textScaleFactor: (json['textScaleFactor'] as num?)?.toDouble() ?? 1.0,
        readHomeAloud: (json['readHomeAloud'] as bool?) ?? false,
        languageCode: json['languageCode'] as String?,
        voiceLanguageCode: json['voiceLanguageCode'] as String?,
      );

  final double textScaleFactor;
  final bool readHomeAloud;
  final String? languageCode;

  /// Null means the voice follows the screen language.
  final String? voiceLanguageCode;

  Map<String, Object?> toJson() => <String, Object?>{
    'textScaleFactor': textScaleFactor,
    'readHomeAloud': readHomeAloud,
    if (languageCode != null) 'languageCode': languageCode,
    if (voiceLanguageCode != null) 'voiceLanguageCode': voiceLanguageCode,
  };
}

abstract interface class AppSettingsStore {
  Future<PersistedAppSettings?> load();
  Future<void> save(PersistedAppSettings settings);
  Future<void> clear();
}

final class DatabaseAppSettingsStore implements AppSettingsStore {
  DatabaseAppSettingsStore(
    KuralviDatabase db, {
    this.storageKey = defaultStorageKey,
    DateTime Function()? nowProvider,
  }) : _db = db,
       _now = nowProvider ?? DateTime.now;

  static const String defaultStorageKey = 'kuralvi_app_settings_v1';

  final KuralviDatabase _db;
  final String storageKey;
  final DateTime Function() _now;

  @override
  Future<PersistedAppSettings?> load() async {
    final raw = await _db.getLocalSnapshot(storageKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw) as Map<String, Object?>;
      return PersistedAppSettings.fromJson(decoded);
    } on Object catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(PersistedAppSettings settings) => _db.saveLocalSnapshot(
    key: storageKey,
    jsonPayload: jsonEncode(settings.toJson()),
    updatedAtMs: _now().millisecondsSinceEpoch,
  );

  @override
  Future<void> clear() => _db.deleteLocalSnapshot(storageKey);
}

final class InMemoryAppSettingsStore implements AppSettingsStore {
  PersistedAppSettings? _settings;

  @override
  Future<PersistedAppSettings?> load() async => _settings;

  @override
  Future<void> save(PersistedAppSettings settings) async {
    _settings = settings;
  }

  @override
  Future<void> clear() async {
    _settings = null;
  }
}
