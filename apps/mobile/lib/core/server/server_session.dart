import 'dart:typed_data';

import 'package:kuralvi_api/kuralvi_api.dart';

const int _httpUnauthorized = 401;

/// Signs the phone in to the Kuralvi server with the Simulated OTP.
///
/// No SMS is sent: the server returns the demo code in its reply. The token
/// lives in memory only.
final class ServerSession {
  ServerSession({
    required DashboardGateway auth,
    required this.phoneE164,
    this.deviceId = 'dev_mobile_app',
  }) : _auth = auth;

  final DashboardGateway _auth;
  final String phoneE164;
  final String deviceId;

  String? _accessToken;
  Future<void>? _signingIn;

  String? get accessToken => _accessToken;

  Future<void> _signIn() async {
    try {
      final otp = await _auth.requestOtp(phoneE164);
      final tokens = await _auth.verifyOtp(
        phoneE164: phoneE164,
        otp: otp.demoOtp,
        deviceId: deviceId,
      );
      _accessToken = tokens.accessToken;
    } finally {
      _signingIn = null;
    }
  }

  /// Runs [call] signed in, and signs in once more when the token has expired.
  Future<T> run<T>(Future<T> Function() call) async {
    if (_accessToken == null) await (_signingIn ??= _signIn());
    final usedToken = _accessToken;
    try {
      return await call();
    } on ApiError catch (err) {
      if (err.statusCode != _httpUnauthorized) rethrow;
      if (_accessToken == usedToken) _accessToken = null;
      if (_accessToken == null) await (_signingIn ??= _signIn());
      return call();
    }
  }
}

final class SessionAppSyncGateway implements AppSyncGateway {
  const SessionAppSyncGateway({
    required ServerSession session,
    required AppSyncGateway inner,
  }) : _session = session,
       _inner = inner;

  final ServerSession _session;
  final AppSyncGateway _inner;

  @override
  Future<AppSnapshotDto> fetchSnapshot() => _session.run(_inner.fetchSnapshot);

  @override
  Future<AppOpsResultDto> pushOps(List<AppOpDto> ops) =>
      _session.run(() => _inner.pushOps(ops));
}

final class SessionSpeechGateway implements SpeechGateway {
  const SessionSpeechGateway({
    required ServerSession session,
    required SpeechGateway inner,
  }) : _session = session,
       _inner = inner;

  final ServerSession _session;
  final SpeechGateway _inner;

  @override
  Future<SpeechTranscriptDto> transcribeSpeech({
    required Uint8List wavBytes,
    required String language,
    required String speakerId,
  }) => _session.run(
    () => _inner.transcribeSpeech(
      wavBytes: wavBytes,
      language: language,
      speakerId: speakerId,
    ),
  );

  @override
  Future<SpeechAudioDto> synthesizeSpeech({
    required String text,
    required String sourceLanguage,
    required String language,
    required double pace,
    required String speakerId,
  }) => _session.run(
    () => _inner.synthesizeSpeech(
      text: text,
      sourceLanguage: sourceLanguage,
      language: language,
      pace: pace,
      speakerId: speakerId,
    ),
  );
}
