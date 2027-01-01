import 'dart:developer' as developer;

import 'package:firebase_messaging/firebase_messaging.dart';

import 'notification_service.dart';

/// Must be a top-level (or static) function, annotated with
/// `@pragma('vm:entry-point')`, and registered (via
/// `FirebaseMessaging.onBackgroundMessage`) before `runApp` -- the plugin
/// invokes it in a separate background isolate when a push arrives while
/// the app is backgrounded or fully terminated.
///
/// Every push this backend sends carries a `notification` payload, so the
/// OS already auto-displays a system notification for it with no app code
/// involved -- this handler exists only so the plugin has one registered
/// (required for the plugin to function at all) and so a future data-only
/// push could be processed here without needing the app in the foreground.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  developer.log('Background FCM message: ${message.messageId}', name: 'FcmService');
}

/// Wires Firebase Cloud Messaging for this device: retrieving/refreshing the
/// registration token (so it can be sent to the backend) and displaying a
/// local notification while the app is in the foreground, since FCM -- by
/// design on both platforms -- does not auto-show a system notification for
/// a push that arrives while the app is open.
class FcmService {
  FcmService(this._notificationService);

  final NotificationService _notificationService;
  bool _foregroundListenerAttached = false;

  /// The current registration token for this device, or null if messaging
  /// isn't available (permission not granted, no Play services, etc.).
  Future<String?> getToken() async {
    try {
      return await FirebaseMessaging.instance.getToken();
    } catch (e) {
      developer.log('FirebaseMessaging.getToken failed: $e', name: 'FcmService');
      return null;
    }
  }

  /// Calls [onToken] with the current token (if any) and again whenever
  /// Firebase rotates it during this app session.
  void listenForTokenChanges(void Function(String token) onToken) {
    getToken().then((token) {
      if (token != null) onToken(token);
    });
    FirebaseMessaging.instance.onTokenRefresh.listen(onToken);
  }

  /// Shows a local notification for any push that arrives while the app is
  /// in the foreground. Safe to call more than once -- only attaches once.
  void attachForegroundListener() {
    if (_foregroundListenerAttached) return;
    _foregroundListenerAttached = true;

    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      final notification = message.notification;
      if (notification == null) return;
      _notificationService.showNotification(
        id: message.hashCode,
        title: notification.title ?? 'CasualMeets',
        body: notification.body ?? '',
        payload: message.data.isEmpty ? null : message.data.toString(),
      );
    });
  }
}
