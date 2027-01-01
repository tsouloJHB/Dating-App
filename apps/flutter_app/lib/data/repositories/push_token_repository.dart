import 'package:dio/dio.dart';

import '../../core/constants/api_constants.dart';

/// Registers/unregisters this device's FCM token with the backend, which
/// uses it to push new-message, match, and like notifications (see
/// apps/server/src/lib/push.ts).
abstract class PushTokenRepository {
  Future<void> registerToken(String token);
  Future<void> unregisterToken(String token);
}

class PushTokenRepositoryImpl implements PushTokenRepository {
  PushTokenRepositoryImpl(this._dio);

  final Dio _dio;

  @override
  Future<void> registerToken(String token) async {
    await _dio.post(
      ApiConstants.accountPushToken,
      data: {
        'token': token,
        'platform': 'android',
      },
    );
  }

  @override
  Future<void> unregisterToken(String token) async {
    await _dio.delete(
      ApiConstants.accountPushToken,
      data: {'token': token},
    );
  }
}
