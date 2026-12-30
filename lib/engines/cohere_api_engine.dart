import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/audio/pcm_utils.dart';
import '../models/app_models.dart';
import 'transcription_engine.dart';

/// Calls Cohere Audio Transcriptions API v2:
/// `POST https://api.cohere.com/v2/audio/transcriptions`
class CohereApiEngine implements TranscriptionEngine {
  CohereApiEngine({
    required this.apiKey,
    this.model = 'cohere-transcribe-2.0-nano',
    http.Client? client,
  }) : _client = client ?? http.Client();

  static const String endpoint = 'https://api.cohere.com/v2/audio/transcriptions';

  final String apiKey;
  final String model;
  final http.Client _client;

  @override
  TranscriptionEngineType get type => TranscriptionEngineType.cohereApi;

  @override
  String get modelName => model;

  @override
  Future<TranscriptionResult> transcribe(
    Float32List pcm16k, {
    required String language,
    required TranscriptMode mode,
  }) async {
    final trimmedKey = apiKey.trim();
    if (trimmedKey.isEmpty) {
      throw const EngineException(
        'Chưa nhập Cohere API key. Vào mục Cài đặt để thêm key.',
        isAuthError: true,
      );
    }

    final audioDurationMs =
        (pcm16k.length * 1000) ~/ PcmUtils.targetSampleRate;
    final wavBytes = PcmUtils.encodeWavPcm16(pcm16k);
    final stopwatch = Stopwatch()..start();

    final request = http.MultipartRequest('POST', Uri.parse(endpoint))
      ..headers['Authorization'] = 'Bearer $trimmedKey'
      ..fields['model'] = model
      ..fields['language'] = language.isEmpty ? 'auto' : language
      ..fields['transcript_mode'] = mode.id
      ..fields['response_format'] = 'verbose_json'
      ..files.add(
        http.MultipartFile.fromBytes(
          'file',
          wavBytes,
          filename: 'chunk.wav',
        ),
      );

    http.Response response;
    try {
      final streamed = await _client
          .send(request)
          .timeout(const Duration(seconds: 25));
      response = await http.Response.fromStream(streamed);
    } on SocketException {
      throw const EngineException(
        'Không thể kết nối tới Cohere API. Kiểm tra mạng Internet.',
      );
    } catch (e) {
      throw EngineException('Lỗi mạng khi gọi Cohere API: $e');
    }

    stopwatch.stop();

    if (response.statusCode == 200) {
      final body = utf8.decode(response.bodyBytes);
      final Map<String, dynamic> json =
          jsonDecode(body) as Map<String, dynamic>;
      final text = (json['text'] as String? ?? '').trim();
      final detectedLang = json['language'] as String?;
      return TranscriptionResult(
        text: text,
        latencyMs: stopwatch.elapsedMilliseconds,
        audioDurationMs: audioDurationMs,
        detectedLanguage:
            detectedLang != null && detectedLang != 'auto' ? detectedLang : null,
      );
    }

    if (response.statusCode == 401 || response.statusCode == 403 || response.statusCode == 498) {
      throw const EngineException(
        'Cohere API key không hợp lệ hoặc đã hết hạn.',
        isAuthError: true,
      );
    }

    if (response.statusCode == 429) {
      throw const EngineException(
        'Vượt giới hạn tốc độ Cohere API (trial key tối đa 20 request/phút). Hãy tăng khoảng hop trong Cài đặt.',
        isRateLimit: true,
      );
    }

    String detail = '';
    try {
      final err = jsonDecode(utf8.decode(response.bodyBytes));
      if (err is Map && err['message'] != null) {
        detail = ': ${err['message']}';
      }
    } catch (_) {}

    throw EngineException(
      'Cohere API trả lỗi ${response.statusCode}$detail',
    );
  }

  @override
  Future<void> dispose() async {
    _client.close();
  }
}
