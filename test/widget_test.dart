import 'dart:ui';

import 'package:cohere_rt_transcript/main.dart';
import 'package:cohere_rt_transcript/models/app_models.dart';
import 'package:cohere_rt_transcript/services/live_transcription_controller.dart';
import 'package:cohere_rt_transcript/services/model_download_service.dart';
import 'package:cohere_rt_transcript/services/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSettingsStorage extends SettingsStorage {
  @override
  Future<AppSettings> loadSettings() async => const AppSettings();

  @override
  Future<void> saveSettings(AppSettings settings) async {}

  @override
  Future<String> loadCohereApiKey() async => '';

  @override
  Future<void> saveCohereApiKey(String key) async {}

  @override
  Future<String> loadSelfHostedApiKey() async => '';

  @override
  Future<void> saveSelfHostedApiKey(String key) async {}
}

class _FakeHistoryDatabase extends HistoryDatabase {
  @override
  Future<List<TranscriptSession>> listSessions({String query = ''}) async =>
      const [];

  @override
  Future<void> close() async {}
}

class _FakeModelDownloadService extends ModelDownloadService {
  @override
  Future<void> checkInstalledStatus() async {}
}

void main() {
  testWidgets('EchoNano renders 3 tabs and switches cleanly', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final controller = AppController(
      settingsStorage: _FakeSettingsStorage(),
      historyDatabase: _FakeHistoryDatabase(),
      modelDownloads: _FakeModelDownloadService(),
    );

    await tester.pumpWidget(EchoNanoApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('EchoNano'), findsOneWidget);
    expect(find.text('Ghi âm'), findsOneWidget);
    expect(find.text('Lịch sử'), findsOneWidget);
    expect(find.text('Cài đặt'), findsOneWidget);
    expect(find.text('Cần tải model On-device (~458 MiB)'), findsOneWidget);

    await tester.tap(find.text('Lịch sử'));
    await tester.pumpAndSettle();
    expect(find.text('Chưa có phiên ghi âm nào'), findsOneWidget);

    await tester.tap(find.text('Cài đặt'));
    await tester.pumpAndSettle();
    expect(find.text('ENGINE PHIÊN ÂM'), findsOneWidget);
    expect(find.text('Cohere Transcribe 2.0 Nano (int4)'), findsOneWidget);

    // Also ensure compact 360x640 phone screen has zero layout overflow.
    await tester.tap(find.text('Ghi âm'));
    tester.view.physicalSize = const Size(360, 640);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    controller.dispose();
  });
}
