import 'dart:io';

import 'package:cohere_rt_transcript/main.dart';
import 'package:cohere_rt_transcript/models/app_models.dart';
import 'package:cohere_rt_transcript/services/hyper_island_service.dart';
import 'package:cohere_rt_transcript/services/live_transcription_controller.dart';
import 'package:cohere_rt_transcript/services/model_download_service.dart';
import 'package:cohere_rt_transcript/services/storage_service.dart';
import 'package:material_ui/material_ui.dart' show ListView;
import 'package:flutter/services.dart';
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
  Future<void> checkInstalledStatus({OnDeviceModelVariant? variant}) async {}

  @override
  Future<void> checkAllInstalledStatus() async {}
}

class _FakeHyperIslandService extends HyperIslandService {
  @override
  Future<HyperIslandCapabilities> getCapabilities() async =>
      const HyperIslandCapabilities(
        isXiaomi: true,
        osVersionName: 'OS4.0',
        hasHyperIsland: true,
        focusProtocol: 3,
        sdkInt: 37,
        supportsLiveUpdates: true,
        canPostPromoted: true,
        notificationsEnabled: true,
      );

  @override
  Future<DevicePerformanceInfo> getDeviceInfo() async =>
      const DevicePerformanceInfo(
        socManufacturer: 'QTI',
        socModel: 'SM8750',
        platform: 'sun',
        isQualcomm: true,
        totalCores: 8,
        performanceCores: 6,
        maxFreqMhz: 4320,
        hasDotProd: true,
        hasI8mm: true,
        supportsNnapi: true,
        recommendedThreads: 6,
        recommendedProvider: 'cpu',
      );
}

void main() {
  void installAudioPlayersMocks() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const globalChannel = MethodChannel('xyz.luan/audioplayers.global');
    const playersChannel = MethodChannel('xyz.luan/audioplayers');
    const globalEvents = MethodChannel('xyz.luan/audioplayers.global/events');

    messenger.setMockMethodCallHandler(
      const MethodChannel('com.llfbandit.record/messages'),
      (call) async => null,
    );
    messenger.setMockMethodCallHandler(globalChannel, (call) async => 1);
    messenger.setMockMethodCallHandler(globalEvents, (call) async => null);
    messenger.setMockMethodCallHandler(playersChannel, (call) async {
      if (call.method == 'create') {
        final playerId = (call.arguments as Map)['playerId'] as String;
        messenger.setMockMethodCallHandler(
          MethodChannel('xyz.luan/audioplayers/events/$playerId'),
          (eventCall) async => null,
        );
        return 1;
      }
      if (call.method == 'setSourceUrl') {
        final playerId = (call.arguments as Map)['playerId'] as String;
        final encoded = const StandardMethodCodec().encodeSuccessEnvelope(
          {'event': 'audio.onPrepared', 'value': true},
        );
        messenger.handlePlatformMessage(
          'xyz.luan/audioplayers/events/$playerId',
          encoded,
          (_) {},
        );
        return 1;
      }
      if (call.method == 'getDuration') return 5000;
      if (call.method == 'getCurrentPosition') return 0;
      return 1;
    });
  }

  testWidgets(
      'Ameano renders 3 tabs, Qualcomm info, Nano/Full 2B switcher, and Hyper Island settings cleanly',
      (tester) async {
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
      hyperIsland: _FakeHyperIslandService(),
    );

    await tester.pumpWidget(AmeanoApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Ameano'), findsOneWidget);
    expect(find.text('Lưu WAV'), findsOneWidget);
    expect(find.text('Ghi âm'), findsOneWidget);
    expect(find.text('Lịch sử'), findsOneWidget);
    expect(find.text('Cài đặt'), findsOneWidget);

    await tester.tap(find.text('Lịch sử'));
    await tester.pumpAndSettle();
    expect(find.text('Chưa có phiên ghi âm nào'), findsOneWidget);

    await tester.tap(find.text('Cài đặt'));
    await tester.pumpAndSettle();
    expect(find.text('ENGINE PHIÊN ÂM'), findsOneWidget);
    expect(find.text('Cohere Transcribe 2.0 Nano (int4)'), findsOneWidget);
    expect(find.textContaining('Qualcomm Snapdragon SM8750'), findsOneWidget);
    expect(find.text('CPU (KleidiAI int4) · 6 luồng'), findsOneWidget);

    // Switch to Full 2B (int8) model variant for Snapdragon 8 Elite.
    await tester.tap(find.text('Full 2B (2.0 GiB)'));
    await tester.pumpAndSettle();
    expect(find.text('Cohere Transcribe 2.0 Full (int8 · 2B)'), findsOneWidget);
    expect(find.text('CPU (int8 · 2B) · 6 luồng'), findsOneWidget);
    expect(find.textContaining('sakurasui/cohere-transcribe-2.0-sherpa-onnx-int8'), findsOneWidget);

    // Compact 360x640 check with Full 2B active.
    tester.view.physicalSize = const Size(360, 640);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Ghi âm'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Full 2B (2.0 GiB)'), findsOneWidget);
    expect(tester.takeException(), isNull);

    controller.dispose();
  });

  testWidgets(
      'Scrolling up during live recording stays unlocked despite timer ticks',
      (tester) async {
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
      hyperIsland: _FakeHyperIslandService(),
    );

    await tester.pumpWidget(AmeanoApp(controller: controller));
    await tester.pumpAndSettle();

    final segments = List.generate(
      30,
      (i) => TranscriptSegment(
        id: 'seg-$i',
        text: 'Đây là đoạn ghi âm số $i để kiểm tra cuộn lên khi đang ghi âm.',
        startMs: i * 2000,
        endMs: (i + 1) * 2000,
      ),
    );
    controller.seedTestState(
      phase: LiveRecordingPhase.listening,
      segments: segments,
      liveCommitted: 'Đang nói',
      livePartial: 'trực tiếp',
      elapsedMs: 1000,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final listFinder = find.byType(ListView);
    expect(listFinder, findsOneWidget);

    // Drag downward on viewport (scrolls upward toward earlier segments).
    await tester.drag(listFinder, const Offset(0, 500));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final scrollCtrl =
        tester.widget<ListView>(listFinder).controller!;
    final scrolledOffset = scrollCtrl.offset;
    expect(scrolledOffset, lessThan(scrollCtrl.position.maxScrollExtent - 50));
    expect(find.text('Cuộn xuống'), findsOneWidget);

    // Simulate 5 Hz elapsed timer ticks — offset MUST remain where user scrolled.
    for (var tick = 2; tick <= 6; tick++) {
      controller.elapsedMsNotifier.value = tick * 200;
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(scrollCtrl.offset, closeTo(scrolledOffset, 1.0));
    expect(find.text('Cuộn xuống'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('Instant AudioPlayerCard renders right after recording stops',
      (tester) async {
    installAudioPlayersMocks();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final tmpDir = Directory.systemTemp.createTempSync('ameano_widget_wav_');
    addTearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });
    final wavFile = File('${tmpDir.path}/recording.wav')
      ..writeAsBytesSync(Uint8List(44 + 640));

    final controller = AppController(
      settingsStorage: _FakeSettingsStorage(),
      historyDatabase: _FakeHistoryDatabase(),
      modelDownloads: _FakeModelDownloadService(),
      hyperIsland: _FakeHyperIslandService(),
    );

    await tester.pumpWidget(AmeanoApp(controller: controller));
    await tester.pumpAndSettle();

    controller.seedTestState(
      phase: LiveRecordingPhase.idle,
      segments: const [
        TranscriptSegment(
          id: 's1',
          text: 'Xin chào Ameano',
          startMs: 0,
          endMs: 1200,
        ),
      ],
      activeAudioPath: wavFile.path,
      lastSavedSessionId: 'session-1',
      elapsedMs: 5000,
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Nghe lại bản ghi vừa xong'), findsOneWidget);
    expect(find.text('Xuất'), findsOneWidget);
    expect(tester.takeException(), isNull);

    controller.dispose();
  });
}
