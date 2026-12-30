import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../models/app_models.dart';

/// Persists non-secret preferences in SharedPreferences and API keys in
/// platform-encrypted Keystore/Keychain via FlutterSecureStorage.
class SettingsStorage {
  SettingsStorage({FlutterSecureStorage? secureStorage})
      : _secureStorage = secureStorage ?? const FlutterSecureStorage();

  static const _kEngineType = 'engine_type';
  static const _kLanguageCode = 'language_code';
  static const _kOnDeviceFallbackLang = 'on_device_fallback_lang';
  static const _kTranscriptMode = 'transcript_mode';
  static const _kCohereModel = 'cohere_model';
  static const _kSelfHostedUrl = 'self_hosted_url';
  static const _kSelfHostedModel = 'self_hosted_model';
  static const _kNumThreads = 'num_threads';
  static const _kAutoTuneThreads = 'auto_tune_threads';
  static const _kOnDeviceProvider = 'on_device_provider';
  static const _kOnDeviceModelVariant = 'on_device_model_variant';
  static const _kVadThreshold = 'vad_threshold';
  static const _kEndpointSilenceMs = 'endpoint_silence_ms';
  static const _kHopIntervalMs = 'hop_interval_ms';
  static const _kSaveAudioRecording = 'save_audio_recording';
  static const _kEnableHyperIsland = 'enable_hyper_island';
  static const _kThemeMode = 'theme_mode';

  static const _kCohereApiKey = 'cohere_api_key';
  static const _kSelfHostedApiKey = 'self_hosted_api_key';

  final FlutterSecureStorage _secureStorage;

  Future<AppSettings> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final themeName = prefs.getString(_kThemeMode) ?? 'dark';
    final themeMode = ThemeMode.values.firstWhere(
      (t) => t.name == themeName,
      orElse: () => ThemeMode.dark,
    );

    return AppSettings(
      engineType: TranscriptionEngineType.fromId(prefs.getString(_kEngineType)),
      languageCode: prefs.getString(_kLanguageCode) ?? 'vi',
      onDeviceFallbackLanguage:
          prefs.getString(_kOnDeviceFallbackLang) ?? 'vi',
      transcriptMode: TranscriptMode.fromId(prefs.getString(_kTranscriptMode)),
      cohereModel:
          prefs.getString(_kCohereModel) ?? 'cohere-transcribe-2.0-nano',
      selfHostedBaseUrl: prefs.getString(_kSelfHostedUrl) ?? '',
      selfHostedModel:
          prefs.getString(_kSelfHostedModel) ?? 'cohere-transcribe-2.0-nano',
      numThreads: prefs.getInt(_kNumThreads) ?? 4,
      autoTuneThreads: prefs.getBool(_kAutoTuneThreads) ?? true,
      onDeviceProvider:
          OnDeviceProvider.fromId(prefs.getString(_kOnDeviceProvider)),
      onDeviceModelVariant: OnDeviceModelVariant.fromId(
        prefs.getString(_kOnDeviceModelVariant),
      ),
      vadThreshold: prefs.getDouble(_kVadThreshold) ?? 0.018,
      endpointSilenceMs: prefs.getInt(_kEndpointSilenceMs) ?? 750,
      hopIntervalMs: prefs.getInt(_kHopIntervalMs) ?? 1200,
      saveAudioRecording: prefs.getBool(_kSaveAudioRecording) ?? true,
      enableHyperIsland: prefs.getBool(_kEnableHyperIsland) ?? true,
      themeMode: themeMode,
    );
  }

  Future<void> saveSettings(AppSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kEngineType, settings.engineType.id);
    await prefs.setString(_kLanguageCode, settings.languageCode);
    await prefs.setString(
      _kOnDeviceFallbackLang,
      settings.onDeviceFallbackLanguage,
    );
    await prefs.setString(_kTranscriptMode, settings.transcriptMode.id);
    await prefs.setString(_kCohereModel, settings.cohereModel);
    await prefs.setString(_kSelfHostedUrl, settings.selfHostedBaseUrl);
    await prefs.setString(_kSelfHostedModel, settings.selfHostedModel);
    await prefs.setInt(_kNumThreads, settings.numThreads);
    await prefs.setBool(_kAutoTuneThreads, settings.autoTuneThreads);
    await prefs.setString(_kOnDeviceProvider, settings.onDeviceProvider.id);
    await prefs.setString(
      _kOnDeviceModelVariant,
      settings.onDeviceModelVariant.id,
    );
    await prefs.setDouble(_kVadThreshold, settings.vadThreshold);
    await prefs.setInt(_kEndpointSilenceMs, settings.endpointSilenceMs);
    await prefs.setInt(_kHopIntervalMs, settings.hopIntervalMs);
    await prefs.setBool(_kSaveAudioRecording, settings.saveAudioRecording);
    await prefs.setBool(_kEnableHyperIsland, settings.enableHyperIsland);
    await prefs.setString(_kThemeMode, settings.themeMode.name);
  }

  Future<String> loadCohereApiKey() async {
    try {
      return await _secureStorage.read(key: _kCohereApiKey) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> saveCohereApiKey(String key) async {
    final trimmed = key.trim();
    if (trimmed.isEmpty) {
      await _secureStorage.delete(key: _kCohereApiKey);
    } else {
      await _secureStorage.write(key: _kCohereApiKey, value: trimmed);
    }
  }

  Future<String> loadSelfHostedApiKey() async {
    try {
      return await _secureStorage.read(key: _kSelfHostedApiKey) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> saveSelfHostedApiKey(String key) async {
    final trimmed = key.trim();
    if (trimmed.isEmpty) {
      await _secureStorage.delete(key: _kSelfHostedApiKey);
    } else {
      await _secureStorage.write(key: _kSelfHostedApiKey, value: trimmed);
    }
  }
}

/// Local SQLite repository for saved transcript sessions and segments.
class HistoryDatabase {
  Database? _db;

  Future<Database> _database() async {
    if (_db != null) return _db!;
    final dbDir = await getDatabasesPath();
    final dbPath = p.join(dbDir, 'ameano_history.db');
    _db = await openDatabase(
      dbPath,
      version: 2,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE sessions (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            duration_ms INTEGER NOT NULL,
            engine_type TEXT NOT NULL,
            model_name TEXT NOT NULL,
            language TEXT NOT NULL,
            transcript_mode TEXT NOT NULL,
            full_text TEXT NOT NULL,
            audio_path TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE segments (
            id TEXT PRIMARY KEY,
            session_id TEXT NOT NULL,
            sort_order INTEGER NOT NULL,
            text TEXT NOT NULL,
            start_ms INTEGER NOT NULL,
            end_ms INTEGER NOT NULL,
            language TEXT NOT NULL,
            latency_ms INTEGER,
            FOREIGN KEY (session_id) REFERENCES sessions (id) ON DELETE CASCADE
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_sessions_created_at ON sessions(created_at DESC)',
        );
        await db.execute(
          'CREATE INDEX idx_segments_session_id ON segments(session_id, sort_order)',
        );
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('ALTER TABLE sessions ADD COLUMN audio_path TEXT');
        }
      },
    );
    return _db!;
  }

  Future<void> upsertSession(TranscriptSession session) async {
    final db = await _database();
    await db.transaction((txn) async {
      await txn.insert(
        'sessions',
        session.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.delete(
        'segments',
        where: 'session_id = ?',
        whereArgs: [session.id],
      );
      for (var i = 0; i < session.segments.length; i++) {
        await txn.insert(
          'segments',
          session.segments[i].toDbMap(session.id, i),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  Future<List<TranscriptSession>> listSessions({String query = ''}) async {
    final db = await _database();
    final trimmed = query.trim();
    List<Map<String, Object?>> rows;
    if (trimmed.isEmpty) {
      rows = await db.query('sessions', orderBy: 'created_at DESC');
    } else {
      final like = '%$trimmed%';
      rows = await db.query(
        'sessions',
        where: 'title LIKE ? OR full_text LIKE ?',
        whereArgs: [like, like],
        orderBy: 'created_at DESC',
      );
    }

    return rows.map((r) => TranscriptSession.fromDbMap(r)).toList();
  }

  Future<TranscriptSession?> getSessionWithSegments(String id) async {
    final db = await _database();
    final sessionRows = await db.query(
      'sessions',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (sessionRows.isEmpty) return null;

    final segmentRows = await db.query(
      'segments',
      where: 'session_id = ?',
      whereArgs: [id],
      orderBy: 'sort_order ASC',
    );
    final segments = segmentRows
        .map((r) => TranscriptSegment.fromDbMap(r))
        .toList();
    return TranscriptSession.fromDbMap(sessionRows.first, segments: segments);
  }

  Future<void> renameSession(String id, String title) async {
    final db = await _database();
    await db.update(
      'sessions',
      {'title': title.trim()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteSession(String id) async {
    final db = await _database();
    await db.delete('sessions', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}
