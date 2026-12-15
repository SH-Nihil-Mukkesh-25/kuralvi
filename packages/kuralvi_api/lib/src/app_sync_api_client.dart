import 'package:dio/dio.dart';
import 'package:kuralvi_api/src/api_error.dart';
import 'package:kuralvi_api/src/app_sync_dto.dart';
import 'package:kuralvi_api/src/interceptors.dart';

/// Gateway for the rows the phone shares with the website (`docs/05` §4.6).
abstract interface class AppSyncGateway {
  Future<AppSnapshotDto> fetchSnapshot();

  Future<AppOpsResultDto> pushOps(List<AppOpDto> ops);
}

final class DioAppSyncClient implements AppSyncGateway {
  DioAppSyncClient({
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
           contentType: 'application/json',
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

  @override
  Future<AppSnapshotDto> fetchSnapshot() async {
    try {
      final res = await _dio.get<Map<String, dynamic>>('/v1/app/snapshot');
      return AppSnapshotDto.fromJson(res.data!);
    } on DioException catch (e) {
      throw ApiError.fromDioException(e);
    }
  }

  @override
  Future<AppOpsResultDto> pushOps(List<AppOpDto> ops) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/v1/app/ops',
        data: <String, Object?>{
          'ops': [for (final op in ops) op.toJson()],
        },
      );
      return AppOpsResultDto.fromJson(res.data!);
    } on DioException catch (e) {
      throw ApiError.fromDioException(e);
    }
  }
}
