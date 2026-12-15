import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kuralvi_api/kuralvi_api.dart';
import 'package:kuralvi_mobile/core/server/server_session.dart';

/// Address of the API the website uses, for example `http://localhost:8000`.
/// Left empty, the app stays fully offline on its own demo data.
const String kApiBaseUrl = String.fromEnvironment('KURALVI_API_BASE_URL');

/// Leader account the phone signs in with (Simulated OTP).
const String _syncPhone = String.fromEnvironment(
  'KURALVI_SYNC_PHONE',
  defaultValue: '+919000001000',
);

final serverSessionProvider = Provider<ServerSession?>((ref) {
  if (kApiBaseUrl.isEmpty) return null;
  return ServerSession(
    auth: DioDashboardClient(baseUrl: kApiBaseUrl),
    phoneE164: _syncPhone,
  );
});

final appSyncGatewayProvider = Provider<AppSyncGateway?>((ref) {
  final session = ref.watch(serverSessionProvider);
  if (session == null) return null;
  return SessionAppSyncGateway(
    session: session,
    inner: DioAppSyncClient(
      baseUrl: kApiBaseUrl,
      accessTokenProvider: () => session.accessToken,
    ),
  );
});

/// Sarvam speech through the server. Null when the app runs offline only.
final speechGatewayProvider = Provider<SpeechGateway?>((ref) {
  final session = ref.watch(serverSessionProvider);
  if (session == null) return null;
  return SessionSpeechGateway(
    session: session,
    inner: DioSpeechClient(
      baseUrl: kApiBaseUrl,
      accessTokenProvider: () => session.accessToken,
    ),
  );
});
