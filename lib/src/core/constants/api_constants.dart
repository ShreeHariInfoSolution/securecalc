import '../config/app_config.dart';

/// API and Server URL constants.
class ApiConstants {
  ApiConstants._();

  /// Dynamic Base URL sourced from [AppConfig]
  static String get baseUrl => AppConfig.instance.baseUrl;

  /// Dynamic Socket URL sourced from [AppConfig]
  static String get socketUrl => AppConfig.instance.socketUrl;

  // Timeouts
  static const Duration connectTimeout = Duration(seconds: 30);
  static const Duration receiveTimeout = Duration(seconds: 30);

  // Authentication Endpoints
  static const String login = '/auth/login';
  static const String register = '/auth/register';
  static const String checkDevice = '/auth/check-device';
  static const String deviceRegister = '/auth/device-register';
  static const String deviceLogin = '/auth/device-login';
  static const String swapDevice = '/auth/swap-device';
  static const String pin = '/auth/pin';
  static const String duressPin = '/auth/duress-pin';
  static const String account = '/auth/account';
  static const String refreshToken = '/auth/refresh';
  static const String profile = '/auth/profile';
  static const String notificationSound = '/auth/notification-sound';
  static const String subscriptionStatus = '/subscription/status';
  static const String subscriptionPlans = '/subscription/plans';
  static const String subscriptionVerify = '/subscription/verify';
  static const String subscriptionRestore = '/subscription/restore';

  // Chat Endpoints
  static const String rooms = '/chat/rooms';
  static const String messages = '/chat/messages';
  static const String sendMessage = '/chat/send';
  static const String delivered = '/chats/delivered';
  static String messageInfo(int chatId, int messageId) =>
      '/chats/$chatId/messages/$messageId/info';

  // Headers
  static const String contentTypeHeader = 'Content-Type';
  static const String jsonContentType = 'application/json';
  static const String authorizationHeader = 'Authorization';

  static Map<String, String> get defaultHeaders => {
        contentTypeHeader: jsonContentType,
      };
}
