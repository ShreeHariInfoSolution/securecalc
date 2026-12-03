import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'firebase_options.dart';
import 'src/app.dart';
import 'src/core/config/app_config.dart';
import 'src/core/config/app_preferences.dart';
import 'src/core/config/environment.dart';
import 'src/features/chat/domain/services/deeplink/deep_link_handler.dart';
import 'src/features/chat/domain/services/local_chat_storage.dart';
import 'src/features/chat/domain/services/push_service.dart';
import 'src/features/chat/domain/services/server_api_service.dart';
import 'src/features/chat/domain/services/server_chat_manager.dart';

class _MemObserver with WidgetsBindingObserver {
  @override
  void didHaveMemoryPressure() {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final cache = PaintingBinding.instance.imageCache;
  cache.maximumSize = 60; // number of images
  cache.maximumSizeBytes = 80 << 20; // 80 MB
  WidgetsBinding.instance.addObserver(_MemObserver());

  // Initialize App Configuration & Saved Preferences (offline local settings)
  AppConfig.initialize(kReleaseMode ? Environment.prod : Environment.dev);
  try {
    await AppPreferences.init();
    await LocalChatStorage.instance.init();
  } catch (e) {
    debugPrint('[Startup Preferences ERROR]: $e');
  }

  // Render UI IMMEDIATELY: do not block the initial frame with network, FCM, or background services
  runApp(const SynqChatApp());

  // Apply orientation lock asynchronously after initial frame
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // Initialize background services (Firebase, Push Notifications, Server API, Sockets)
  // in background without blocking or delaying the Calculator UI
  unawaited(_initBackgroundServices());
}

Future<void> _initBackgroundServices() async {
  // Initialize Firebase App & Background Notification Handler
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  } catch (e) {
    debugPrint('[Firebase] Initialize error: $e');
  }

  // Initialize Server REST API & Socket Manager
  try {
    await ServerApiService.instance.init();
    await ServerChatManager.instance.init();

    // Initialize Push Notification Service
    await PushService.instance.init(
      baseUrl: ServerApiService.baseUrl,
      getAuthToken: () async => ServerApiService.instance.authToken,
      isChatOpen: (chatId) =>
          ServerChatManager.instance.activeChatId == chatId.toString(),
    );

    if (ServerApiService.instance.authToken != null) {
      await PushService.instance.registerAfterLogin();
    }
  } catch (e) {
    debugPrint('[Services] Initialize error: $e');
  }

  // Start buffering deep links securely in the background
  try {
    DeepLinkHandler.instance.startListening();
  } catch (e) {
    debugPrint('[DeepLink] Initialize error: $e');
  }
}
