import 'dart:convert';
import 'dart:typed_data';

import 'package:kuralvi_api/kuralvi_api.dart';
import 'package:test/test.dart';

final class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.status, this.body);

  final int status;
  final Map<String, Object?> body;
  RequestOptions? last;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    last = options;
    return ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>['application/json'],
      },
    );
  }
}

Map<String, Object?> _snapshotJson() => <String, Object?>{
  'server_time_ms': 1000,
  'group': {
    'id': 'grp',
    'name': 'Mullai SHG',
    'village': 'Perur',
    'district': 'Coimbatore',
    'state': 'Tamil Nadu',
    'leader_id': 'mem_kavitha',
  },
  'members': [
    {
      'id': 'mem_kavitha',
      'display_name': 'Kavitha R',
      'display_name_ta': '',
      'role': 'leader',
      'skills': ['stitching'],
      'phone_e164': '+919000001000',
      'active': true,
      'cloud_ai_consented': true,
    },
  ],
  'orders': <Object?>[],
  'payments': [
    {
      'id': 'due_1',
      'order_id': 'ORD-0101',
      'member_id': 'mem_kavitha',
      'amount_paise': 12345,
      'status': 'due',
      'paid_at': null,
      'method': 'UPI',
    },
  ],
  'progress': <Object?>[],
  'announcements': <Object?>[],
  'activity': <Object?>[],
};

void main() {
  test('pushOps sends typed ops with the token and parses the reply', () async {
    final adapter = _FakeAdapter(200, {
      'results': [
        {
          'op_id': 'op_000001',
          'status': 'applied',
          'error_code': null,
          'order_id': 'ORD-0111',
        },
      ],
      'snapshot': _snapshotJson(),
    });
    final client = DioAppSyncClient(
      baseUrl: 'https://test.invalid',
      accessTokenProvider: () => 'jwt',
      httpClientAdapter: adapter,
    );

    final reply = await client.pushOps(const [
      AppOpDto(
        opId: 'op_000001',
        type: 'cancel_order',
        fields: {'order_id': 'ORD-0110'},
      ),
    ]);

    expect(adapter.last!.path, '/v1/app/ops');
    expect(adapter.last!.headers['Authorization'], 'Bearer jwt');
    expect(adapter.last!.data, {
      'ops': [
        {'order_id': 'ORD-0110', 'type': 'cancel_order', 'op_id': 'op_000001'},
      ],
    });
    expect(reply.results.single.orderId, 'ORD-0111');
    expect(reply.results.single.isRejected, isFalse);
    expect(reply.snapshot.payments.single.amountPaise, 12345);
    expect(reply.snapshot.payments.single.isPaid, isFalse);
  });

  test('fetchSnapshot maps an HTTP failure to ApiError', () async {
    final client = DioAppSyncClient(
      baseUrl: 'https://test.invalid',
      httpClientAdapter: _FakeAdapter(401, {
        'error': {'code': 'UNAUTHENTICATED', 'message': 'Sign in'},
      }),
    );
    await expectLater(
      client.fetchSnapshot(),
      throwsA(isA<ApiError>().having((e) => e.statusCode, 'status', 401)),
    );
  });

  test('transcribeSpeech names language, speaker and a fresh key', () async {
    final adapter = _FakeAdapter(200, {
      'transcript': '200 बैग',
      'confidence': 0.9,
      'provider': 'sarvam',
      'command_text': '200 bags',
    });
    final client = DioSpeechClient(
      baseUrl: 'https://test.invalid',
      httpClientAdapter: adapter,
    );

    Future<Object?> keyOfOneCall() async {
      final res = await client.transcribeSpeech(
        wavBytes: Uint8List(44),
        language: 'hi',
        speakerId: 'mem_meena',
      );
      expect(res.commandText, '200 bags');
      return adapter.last!.headers['Idempotency-Key'];
    }

    final first = await keyOfOneCall();
    final second = await keyOfOneCall();
    expect(adapter.last!.queryParameters, {
      'language': 'hi',
      'speaker_id': 'mem_meena',
    });
    expect(first, isNotNull);
    expect(first, isNot(second));
  });

  test('synthesizeSpeech decodes the returned audio', () async {
    final client = DioSpeechClient(
      baseUrl: 'https://test.invalid',
      httpClientAdapter: _FakeAdapter(200, {
        'audio_base64': base64Encode([1, 2, 3]),
        'mime_type': 'audio/wav',
        'spoken_text': 'വണക്കം',
        'provider': 'sarvam',
      }),
    );
    final audio = await client.synthesizeSpeech(
      text: 'Hello',
      sourceLanguage: 'en',
      language: 'ml',
      pace: 1,
      speakerId: 'mem_meena',
    );
    expect(audio.audioBytes, [1, 2, 3]);
  });
}
