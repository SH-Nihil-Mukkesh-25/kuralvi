import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:kuralvi_api/src/api_error.dart';
import 'package:kuralvi_api/src/interceptors.dart';

/// Speech to text in one of the six voice languages.
final class SpeechTranscriptDto {
  const SpeechTranscriptDto({
    required this.transcript,
    required this.confidence,
    required this.provider,
    required this.commandText,
  });

  factory SpeechTranscriptDto.fromJson(Map<String, dynamic> json) =>
      SpeechTranscriptDto(
        transcript: json['transcript'] as String,
        confidence: (json['confidence'] as num).toDouble(),
        provider: json['provider'] as String,
        commandText: json['command_text'] as String?,
      );

  /// What was said, in the spoken language.
  final String transcript;
  final double confidence;
  final String provider;

  /// Tamil or English wording for the command rules. Null when the numbers in
  /// the translation could not be trusted.
  final String? commandText;
}

final class SpeechAudioDto {
  const SpeechAudioDto({
    required this.audioBytes,
    required this.mimeType,
    required this.spokenText,
    required this.provider,
  });

  factory SpeechAudioDto.fromJson(Map<String, dynamic> json) => SpeechAudioDto(
    audioBytes: base64Decode(json['audio_base64'] as String),
    mimeType: json['mime_type'] as String,
    spokenText: json['spoken_text'] as String,
    provider: json['provider'] as String,
  );

  final Uint8List audioBytes;
  final String mimeType;
  final String spokenText;
  final String provider;
}

/// Server speech proxy (`docs/05` §3). The Sarvam key stays on the server.
abstract interface class SpeechGateway {
  Future<SpeechTranscriptDto> transcribeSpeech({
    required Uint8List wavBytes,
    required String language,
    required String speakerId,
  });

  Future<SpeechAudioDto> synthesizeSpeech({
    required String text,
    required String sourceLanguage,
    required String language,
    required double pace,
    required String speakerId,
  });
}

final class DioSpeechClient implements SpeechGateway {
  DioSpeechClient({
    required String baseUrl,
    AccessTokenProvider? accessTokenProvider,
    String appVersion = '0.1.0',
    HttpClientAdapter? httpClientAdapter,
  }) : _dio = Dio(
         BaseOptions(
           baseUrl: baseUrl,
           connectTimeout: const Duration(seconds: 5),
           receiveTimeout: const Duration(seconds: 15),
           sendTimeout: const Duration(seconds: 15),
         ),
       ) {
    if (httpClientAdapter != null) _dio.httpClientAdapter = httpClientAdapter;
    _dio.interceptors.add(
      KuralviRequestInterceptor(
        accessTokenProvider: accessTokenProvider,
        appVersion: appVersion,
      ),
    );
  }

  final Dio _dio;
  int _keyCounter = 0;

  String _nextIdempotencyKey(String prefix) {
    _keyCounter += 1;
    final stamp = DateTime.now().toUtc().microsecondsSinceEpoch;
    return '${prefix}_${stamp}_$_keyCounter';
  }

  @override
  Future<SpeechTranscriptDto> transcribeSpeech({
    required Uint8List wavBytes,
    required String language,
    required String speakerId,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/v1/speech/stt',
        queryParameters: <String, Object?>{
          'language': language,
          'speaker_id': speakerId,
        },
        data: FormData.fromMap(<String, Object?>{
          'audio': MultipartFile.fromBytes(
            wavBytes,
            filename: 'utt.wav',
            contentType: DioMediaType('audio', 'wav'),
          ),
        }),
        options: Options(
          contentType: 'multipart/form-data',
          headers: <String, Object?>{
            'Idempotency-Key': _nextIdempotencyKey('stt'),
          },
        ),
      );
      return SpeechTranscriptDto.fromJson(res.data!);
    } on DioException catch (e) {
      throw ApiError.fromDioException(e);
    }
  }

  @override
  Future<SpeechAudioDto> synthesizeSpeech({
    required String text,
    required String sourceLanguage,
    required String language,
    required double pace,
    required String speakerId,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/v1/speech/tts',
        data: <String, Object?>{
          'text': text,
          'source_language': sourceLanguage,
          'language': language,
          'pace': pace,
          'speaker_id': speakerId,
        },
        options: Options(
          contentType: 'application/json',
          headers: <String, Object?>{
            'Idempotency-Key': _nextIdempotencyKey('tts'),
          },
        ),
      );
      return SpeechAudioDto.fromJson(res.data!);
    } on DioException catch (e) {
      throw ApiError.fromDioException(e);
    }
  }
}
