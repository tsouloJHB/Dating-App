import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/dio_provider.dart';
import '../../data/repositories/push_token_repository.dart';
import 'fcm_service.dart';
import 'notification_settings_provider.dart';

final fcmServiceProvider = Provider<FcmService>((ref) {
  final notificationService = ref.watch(notificationServiceProvider);
  return FcmService(notificationService);
});

final pushTokenRepositoryProvider = Provider<PushTokenRepository>((ref) {
  final dio = ref.watch(dioProvider).maybeWhen(
        data: (dio) => dio,
        orElse: () => throw Exception('Dio not initialized'),
      );
  return PushTokenRepositoryImpl(dio);
});
