import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cohere_rt_transcript/core/audio/local_agreement.dart';
import 'package:cohere_rt_transcript/core/audio/pcm_utils.dart';
import 'package:cohere_rt_transcript/core/audio/vad_segmenter.dart';
import 'package:cohere_rt_transcript/core/audio/wav_file_writer.dart';
import 'package:cohere_rt_transcript/core/export/transcript_formatter.dart';
import 'package:cohere_rt_transcript/engines/cohere_api_engine.dart';
import 'package:cohere_rt_transcript/engines/on_device_sherpa_engine.dart';
import 'package:cohere_rt_transcript/engines/openai_compatible_engine.dart';
import 'package:cohere_rt_transcript/engines/transcription_engine.dart';
import 'package:cohere_rt_transcript/models/app_models.dart';
import 'package:cohere_rt_transcript/services/hyper_island_service.dart';
import 'package:cohere_rt_transcript/services/model_download_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Float32List _tone(int sampleCount, double amplitude) {
  final out = Float32List(sampleCount);
  for (var i = 0; i < sampleCount; i++) {
    out[i] = amplitude * math.sin(2 * math.pi * 440 * i / 16000);
  }
  return out;
}

void main() {
  group('PcmUtils & PcmByteAccumulator', () {
    test('handles odd-sized byte chunks without corrupting alignment', () {
      final bd = ByteData(6);
      bd.setInt16(0, 16384, Endian.little);
      bd.setInt16(2, -16384, Endian.little);
      bd.setInt16(4, 8192, Endian.little);
      final raw = bd.buffer.asUint8List();

      final acc = PcmByteAccumulator();
      final p1 = acc.push(raw.sublist(0, 3)); // 1 sample + 1 carry byte
      final p2 = acc.push(raw.sublist(3, 6)); // carry + 3 bytes = 2 samples

      expect(p1.length, 1);
      expect(p1[0], closeTo(0.5, 1e-4));
      expect(p2.length, 2);
      expect(p2[0], closeTo(-0.5, 1e-4));
      expect(p2[1], closeTo(0.25, 1e-4));
    });

    test('encodes valid 16 kHz mono RIFF/WAVE header', () {
      final samples = Float32List.fromList([0.0, 0.5, -0.5, 1.0]);
      final wav = PcmUtils.encodeWavPcm16(samples, sampleRate: 16000);
      expect(wav.length, 44 + samples.length * 2);
      expect(ascii.decode(wav.sublist(0, 4)), 'RIFF');
      expect(ascii.decode(wav.sublist(8, 12)), 'WAVE');
      expect(ascii.decode(wav.sublist(12, 16)), 'fmt ');
      expect(ascii.decode(wav.sublist(36, 40)), 'data');
      final header = ByteData.sublistView(wav);
      expect(header.getUint32(24, Endian.little), 16000);
      expect(header.getUint16(22, Endian.little), 1);
      expect(header.getUint16(34, Endian.little), 16);
      expect(header.getUint32(40, Endian.little), 8);
    });

    test('WavFileWriter streams odd chunks and patches RIFF/data sizes', () async {
      final tmpDir = await Directory.systemTemp.createTemp('ameano_wav_test_');
      try {
        final target = '${tmpDir.path}/sample.wav';
        final writer = await WavFileWriter.open(target, sampleRate: 16000);
        await writer.appendPcm16(Uint8List.fromList([1, 0, 2]));
        await writer.appendPcm16(Uint8List.fromList([0, 3, 0]));
        final savedPath = await writer.close();

        expect(savedPath, target);
        final bytes = await File(target).readAsBytes();
        expect(bytes.length, 44 + 6);
        final header = ByteData.sublistView(bytes);
        expect(ascii.decode(bytes.sublist(0, 4)), 'RIFF');
        expect(header.getUint32(4, Endian.little), 36 + 6);
        expect(header.getUint32(40, Endian.little), 6);

        // Empty recording removes placeholder file automatically.
        final emptyTarget = '${tmpDir.path}/empty.wav';
        final emptyWriter = await WavFileWriter.open(emptyTarget);
        expect(await emptyWriter.close(), isNull);
        expect(await File(emptyTarget).exists(), isFalse);
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });
  });

  group('VadSegmenter', () {
    test('emits partial snapshots and finalizes on endpoint silence', () {
      final vad = VadSegmenter(
        sampleRate: 16000,
        baseThreshold: 0.02,
        endpointSilenceMs: 600,
        hopIntervalMs: 500,
        minPartialMs: 400,
        minSpeechMs: 200,
        maxWindowMs: 10000,
      );

      final events = <VadSpeechEvent>[];
      events.addAll(vad.push(Float32List(16000 ~/ 2))); // 500 ms silence
      events.addAll(vad.push(_tone(16000, 0.2))); // 1000 ms voice
      events.addAll(vad.push(Float32List(16000))); // 1000 ms trailing silence

      expect(
        events.any((e) => e.kind == VadEventKind.partialWindow),
        isTrue,
      );
      final finals =
          events.where((e) => e.kind == VadEventKind.finalUtterance).toList();
      expect(finals.length, 1);
      expect(finals.first.durationMs, greaterThanOrEqualTo(1000));
    });

    test('ignores very brief noise blips', () {
      final vad = VadSegmenter(
        sampleRate: 16000,
        baseThreshold: 0.02,
        minSpeechMs: 300,
        endpointSilenceMs: 400,
      );
      final events = <VadSpeechEvent>[];
      events.addAll(vad.push(_tone((16000 * 100) ~/ 1000, 0.2))); // 100 ms blip
      events.addAll(vad.push(Float32List(16000))); // silence
      expect(events, isEmpty);
    });

    test('force-finalizes before exceeding max window ceiling', () {
      final vad = VadSegmenter(
        sampleRate: 16000,
        baseThreshold: 0.02,
        maxWindowMs: 2000,
        hopIntervalMs: 1000,
      );
      final events = vad.push(_tone(16000 * 3, 0.2));
      expect(
        events.any((e) => e.kind == VadEventKind.finalUtterance),
        isTrue,
      );
    });
  });

  group('LocalAgreementTracker', () {
    test('promotes agreed Vietnamese words and keeps unstable tail partial', () {
      final tracker = LocalAgreementTracker();

      final pass1 = tracker.updatePartial(
        utteranceIndex: 0,
        hypothesis: 'Xin chào mọi người hôm',
      );
      expect(pass1.committed, isEmpty);
      expect(pass1.partial, 'Xin chào mọi người hôm');

      final pass2 = tracker.updatePartial(
        utteranceIndex: 0,
        hypothesis: 'Xin chào mọi người hôm nay trời đẹp',
      );
      expect(pass2.committed, 'Xin chào mọi người hôm');
      expect(pass2.partial, 'nay trời đẹp');

      final pass3 = tracker.updatePartial(
        utteranceIndex: 0,
        hypothesis: 'Xin chào mọi người hôm nay trời rất đẹp.',
      );
      expect(pass3.committed, 'Xin chào mọi người hôm nay trời');
      expect(pass3.partial, 'rất đẹp.');

      final finalText = tracker.finalize(
        utteranceIndex: 0,
        hypothesis: 'Xin chào mọi người hôm nay trời rất đẹp!',
      );
      expect(finalText, 'Xin chào mọi người hôm nay trời rất đẹp!');
    });

    test('keeps non-space-delimited CJK text in partial until finalized', () {
      final tracker = LocalAgreementTracker();
      tracker.updatePartial(
        utteranceIndex: 0,
        hypothesis: 'こんにちは',
        isSpaceDelimited: false,
      );
      final p2 = tracker.updatePartial(
        utteranceIndex: 0,
        hypothesis: 'こんにちは世界',
        isSpaceDelimited: false,
      );
      expect(p2.committed, isEmpty);
      expect(p2.partial, 'こんにちは世界');
    });
  });

  group('TranscriptFormatter', () {
    test('formats SRT cues and TXT output accurately', () {
      final session = TranscriptSession(
        id: 'abc',
        title: 'Cuộc họp sản phẩm',
        createdAt: DateTime(2026, 12, 30, 9, 15),
        durationMs: 12500,
        engineType: TranscriptionEngineType.onDevice,
        modelName: 'cohere-transcribe-2.0-nano (int4)',
        language: 'vi',
        transcriptMode: TranscriptMode.clean,
        fullText: 'Xin chào.\nHôm nay bắt đầu sớm.',
        segments: const [
          TranscriptSegment(
            id: '1',
            text: 'Xin chào.',
            startMs: 500,
            endMs: 2400,
          ),
          TranscriptSegment(
            id: '2',
            text: 'Hôm nay bắt đầu sớm.',
            startMs: 3100,
            endMs: 7500,
          ),
        ],
      );

      final srt = TranscriptFormatter.formatAsSrt(session);
      expect(srt, contains('00:00:00,500 --> 00:00:02,400'));
      expect(srt, contains('00:00:03,100 --> 00:00:07,500'));
      expect(srt, contains('Hôm nay bắt đầu sớm.'));

      final txt = TranscriptFormatter.formatAsTxt(session);
      expect(txt, contains('Cuộc họp sản phẩm'));
      expect(txt, contains('[00:00] Xin chào.'));
      expect(txt, contains('[00:03] Hôm nay bắt đầu sớm.'));
    });
  });

  group('Engines & AppSettings', () {
    test('builds OpenAI-compatible transcription URIs properly', () {
      expect(
        OpenAiCompatibleEngine.buildTranscriptionUri('https://my.host/v1/')
            .toString(),
        'https://my.host/v1/audio/transcriptions',
      );
      expect(
        OpenAiCompatibleEngine.buildTranscriptionUri(
          'https://my.host/v1/audio/transcriptions',
        ).toString(),
        'https://my.host/v1/audio/transcriptions',
      );
      expect(
        () => OpenAiCompatibleEngine.buildTranscriptionUri('   '),
        throwsA(isA<EngineException>()),
      );
    });

    test('CohereApiEngine sends auth header and handles 200 & 429', () async {
      final mockOk = MockClient((req) async {
        expect(req.url.toString(), CohereApiEngine.endpoint);
        expect(req.headers['Authorization'], 'Bearer test-key');
        return http.Response(
          jsonEncode({'text': 'Chào bạn', 'language': 'vi'}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final engine = CohereApiEngine(apiKey: 'test-key', client: mockOk);
      final result = await engine.transcribe(
        _tone(16000, 0.1),
        language: 'vi',
        mode: TranscriptMode.clean,
      );
      expect(result.text, 'Chào bạn');
      expect(result.detectedLanguage, 'vi');
      await engine.dispose();

      final mock429 = MockClient((_) async => http.Response('{}', 429));
      final rateEngine = CohereApiEngine(apiKey: 'test-key', client: mock429);
      await expectLater(
        () => rateEngine.transcribe(
          _tone(16000, 0.1),
          language: 'auto',
          mode: TranscriptMode.verbatim,
        ),
        throwsA(predicate<EngineException>((e) => e.isRateLimit)),
      );
      await rateEngine.dispose();
    });

    test('AppSettings applies on-device auto fallback and API hop floor', () {
      const s1 = AppSettings(
        engineType: TranscriptionEngineType.onDevice,
        languageCode: 'auto',
        onDeviceFallbackLanguage: 'vi',
        hopIntervalMs: 1200,
      );
      expect(s1.effectiveLanguageCode, 'vi');
      expect(s1.effectiveHopIntervalMs, 1200);

      const s2 = AppSettings(
        engineType: TranscriptionEngineType.cohereApi,
        languageCode: 'auto',
        hopIntervalMs: 1200,
      );
      expect(s2.effectiveLanguageCode, 'auto');
      expect(s2.effectiveHopIntervalMs, 3200);
    });

    test('DevicePerformanceInfo recommends optimal Snapdragon threads', () {
      // Snapdragon 8 Gen 2/3 (1+3+4 / 1+5+2) -> cap at 4 perf cores to avoid E-core stalls
      expect(
        DevicePerformanceInfo.recommendThreads(
          totalCores: 8,
          performanceCores: 4,
          maxFreqMhz: 3200,
        ),
        4,
      );
      // Snapdragon 8 Elite (Oryon 2+6, high-clock performance cluster)
      expect(
        DevicePerformanceInfo.recommendThreads(
          totalCores: 8,
          performanceCores: 6,
          maxFreqMhz: 4320,
        ),
        6,
      );
      // Mid-range 2+6 big.LITTLE
      expect(
        DevicePerformanceInfo.recommendThreads(
          totalCores: 8,
          performanceCores: 2,
          maxFreqMhz: 2400,
        ),
        2,
      );

      final parsed = DevicePerformanceInfo.fromMap({
        'socManufacturer': 'QTI',
        'socModel': 'SM8650',
        'isQualcomm': true,
        'totalCores': 8,
        'performanceCores': 5,
        'maxFreqMhz': 3300,
        'hasDotProd': true,
        'hasI8mm': true,
        'supportsNnapi': true,
      });
      expect(parsed.isQualcomm, isTrue);
      expect(parsed.recommendedThreads, 4);
      expect(parsed.displayLabel, contains('Qualcomm Snapdragon SM8650'));
      expect(parsed.displayLabel, contains('DotProd+I8MM'));
    });

    test('OnDeviceSherpaEngine resolves execution providers and copyWith works',
        () {
      expect(
        OnDeviceSherpaEngine.resolveProviderName(OnDeviceProvider.auto),
        'cpu',
      );
      expect(
        OnDeviceSherpaEngine.resolveProviderName(OnDeviceProvider.cpu),
        'cpu',
      );
      expect(
        OnDeviceSherpaEngine.resolveProviderName(OnDeviceProvider.nnapi),
        'nnapi',
      );

      const base = AppSettings();
      expect(base.autoTuneThreads, isTrue);
      expect(base.onDeviceProvider, OnDeviceProvider.auto);

      final updated = base.copyWith(
        autoTuneThreads: false,
        onDeviceProvider: OnDeviceProvider.nnapi,
        onDeviceModelVariant: OnDeviceModelVariant.fullInt8,
        numThreads: 6,
      );
      expect(updated.autoTuneThreads, isFalse);
      expect(updated.onDeviceProvider, OnDeviceProvider.nnapi);
      expect(updated.onDeviceModelVariant, OnDeviceModelVariant.fullInt8);
      expect(updated.activeModelName, 'cohere-transcribe-2.0 (int8)');
      expect(updated.numThreads, 6);
    });

    test('ModelDownloadService pins valid Nano and Full 2B manifests', () {
      final nano = ModelDownloadService.packFor(OnDeviceModelVariant.nanoInt4);
      final full = ModelDownloadService.packFor(OnDeviceModelVariant.fullInt8);

      expect(nano.files.length, 5);
      expect(nano.totalBytes, 479945423);
      expect(ModelDownloadService.formatBytes(nano.totalBytes), '457.7 MiB');

      expect(full.files.length, 5);
      expect(full.totalBytes, 2148168922);
      expect(ModelDownloadService.formatBytes(full.totalBytes), '2.00 GiB');
      for (final f in [...nano.files, ...full.files]) {
        expect(f.sha256.length, 64);
        expect(f.sizeBytes, greaterThan(0));
      }
      expect(
        full.downloadUrlFor('encoder.onnx.data'),
        'https://huggingface.co/sakurasui/cohere-transcribe-2.0-sherpa-onnx-int8/resolve/547f4f99834883cb3ce964a83d538ea476f5ccfb/encoder.onnx.data',
      );
      expect(nano.folderName, isNot(full.folderName));
    });
  });
}
