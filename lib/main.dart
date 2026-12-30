import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import 'firebase_options.dart';
import 'src/app.dart';
import 'src/core/config/app_config.dart';
import 'src/core/config/app_preferences.dart';
import 'src/core/config/environment.dart';
import 'src/features/chat/domain/services/call_kit_service.dart';
import 'src/features/chat/domain/services/deeplink/deep_link_handler.dart';
import 'src/features/chat/domain/services/local_chat_storage.dart';
import 'src/features/chat/domain/services/push_service.dart';
import 'src/features/chat/domain/services/server_api_service.dart';
import 'src/features/chat/domain/services/server_chat_manager.dart';
import 'src/features/chat/domain/services/socket_chat_service.dart';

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

  // Android-only: enable the Android Photo Picker on Android 15 and below (always enabled on 16+)
  // so gallery picks open the proper system Photos & Videos picker instead of the file manager.
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    final imagePickerImplementation = ImagePickerPlatform.instance;
    if (imagePickerImplementation is ImagePickerAndroid) {
      imagePickerImplementation.useAndroidPhotoPicker = true;
    }
  }

  final cache = PaintingBinding.instance.imageCache;
  cache.maximumSize = 60; // number of images
  cache.maximumSizeBytes = 80 << 20; // 80 MB
  WidgetsBinding.instance.addObserver(_MemObserver());

  // Initialize App Configuration, SecureStorage, Saved Preferences & local session (offline local only)
  AppConfig.initialize(kReleaseMode ? Environment.prod : Environment.dev);
  try {
    await AppPreferences.init();
    await LocalChatStorage.instance.init();
    await ServerApiService.instance.init();
  } catch (e) {
    debugPrint('[Startup Preferences ERROR]: $e');
  }

  // Register CallKit event listener early so cold-start CallKit accept/decline events
  // aren't delayed behind network syncs.
  CallKitService.instance.initListener();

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

  // Initialize Server REST API, Socket Manager & PushService concurrently
  try {
    await ServerApiService.instance.init();
    await Future.wait([
      ServerChatManager.instance.init(),
      PushService.instance.init(
        baseUrl: ServerApiService.baseUrl,
        getAuthToken: () async => ServerApiService.instance.authToken,
        isChatOpen: (chatId) =>
            ServerChatManager.instance.activeChatId == chatId.toString(),
      ),
    ]);

    if (ServerApiService.instance.authToken != null) {
      if (!SocketChatService.instance.canConnectSocket()) {
        unawaited(ServerChatManager.instance.syncDeliveryReceiptsRestOnly());
      }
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
