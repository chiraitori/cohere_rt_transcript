import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/audio/pcm_utils.dart';
import '../models/app_models.dart';
import 'transcription_engine.dart';

/// Calls any OpenAI-compatible `/audio/transcriptions` server
/// (e.g., vLLM serving `CohereLabs/cohere-transcribe-2.0-nano-vllm`,
/// SGLang-Omni, or a custom FastAPI wrapper).
class OpenAiCompatibleEngine implements TranscriptionEngine {
  OpenAiCompatibleEngine({
    required this.baseUrl,
    this.apiKey = '',
    this.model = 'cohere-transcribe-2.0-nano',
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final String apiKey;
  final String model;
  final http.Client _client;

  @override
  TranscriptionEngineType get type => TranscriptionEngineType.selfHosted;

  @override
  String get modelName => model.trim().isEmpty ? 'cohere-transcribe-2.0-nano' : model.trim();

  static Uri buildTranscriptionUri(String rawBaseUrl) {
    var trimmed = rawBaseUrl.trim();
    if (trimmed.isEmpty) {
      throw const EngineException(
        'Chưa cấu hình URL server tự host. Vào Cài đặt để nhập địa chỉ (vd: https://host/v1).',
      );
    }
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.endsWith('/audio/transcriptions')) {
      return Uri.parse(trimmed);
    }
    return Uri.parse('$trimmed/audio/transcriptions');
  }

  /// Lightweight reachability check against `<baseUrl>/models` or host root.
  Future<String> testConnection() async {
    final txUri = buildTranscriptionUri(baseUrl);
    final modelsUri = txUri.replace(
      path: txUri.path.replaceFirst('/audio/transcriptions', '/models'),
    );
    final headers = <String, String>{};
    if (apiKey.trim().isNotEmpty) {
      headers['Authorization'] = 'Bearer ${apiKey.trim()}';
    }
    try {
      final resp = await _client
          .get(modelsUri, headers: headers)
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return 'Kết nối thành công (HTTP ${resp.statusCode}).';
      }
      if (resp.statusCode == 401 || resp.statusCode == 403) {
        return 'Server phản hồi nhưng từ chối xác thực (HTTP ${resp.statusCode}). Kiểm tra API key.';
      }
      if (resp.statusCode == 404) {
        return 'Server hoạt động nhưng không có /models (HTTP 404). Vẫn có thể thử ghi âm trực tiếp.';
      }
      return 'Server phản hồi mã HTTP ${resp.statusCode}.';
    } on SocketException {
      throw const EngineException('Không thể kết nối tới máy chủ tự host.');
    } catch (e) {
      throw EngineException('Lỗi kiểm tra kết nối: $e');
    }
  }

  @override
  Future<TranscriptionResult> transcribe(
    Float32List pcm16k, {
    required String language,
    required TranscriptMode mode,
  }) async {
    final uri = buildTranscriptionUri(baseUrl);
    final audioDurationMs =
        (pcm16k.length * 1000) ~/ PcmUtils.targetSampleRate;
    final wavBytes = PcmUtils.encodeWavPcm16(pcm16k);
    final stopwatch = Stopwatch()..start();

    final request = http.MultipartRequest('POST', uri)
      ..fields['model'] = modelName
      ..fields['response_format'] = 'json'
      ..files.add(
        http.MultipartFile.fromBytes(
          'file',
          wavBytes,
          filename: 'chunk.wav',
        ),
      );

    if (apiKey.trim().isNotEmpty) {
      request.headers['Authorization'] = 'Bearer ${apiKey.trim()}';
    }
    if (language.isNotEmpty && language != 'auto') {
      request.fields['language'] = language;
    }

    http.Response response;
    try {
      final streamed = await _client
          .send(request)
          .timeout(const Duration(seconds: 25));
      response = await http.Response.fromStream(streamed);
    } on SocketException {
      throw const EngineException(
        'Không thể kết nối tới máy chủ tự host. Kiểm tra URL và mạng.',
      );
    } catch (e) {
      throw EngineException('Lỗi mạng khi gọi server tự host: $e');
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
        detectedLanguage: detectedLang,
      );
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw EngineException(
        'Server tự host từ chối API key (HTTP ${response.statusCode}).',
        isAuthError: true,
      );
    }

    throw EngineException(
      'Server tự host trả lỗi HTTP ${response.statusCode}.',
    );
  }

  @override
  Future<void> dispose() async {
    _client.close();
  }
}
