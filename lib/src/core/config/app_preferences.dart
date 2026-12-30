import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'shared_chat_theme.dart';
import '../storage/secure_storage_service.dart';
import '../theme/font_size_controller.dart';
import '../theme/theme_controller.dart';
import '../../features/auth/domain/models/device_auth_models.dart';
import '../../features/auth/domain/services/pin_hash_service.dart';
import '../../features/auth/domain/services/pin_throttle_service.dart';
import '../../features/chat/domain/services/push_service.dart';

/// Centralized persistent settings manager using SharedPreferences + SecureStorage.
class AppPreferences {
  AppPreferences._();

  static SharedPreferences? _prefs;

  static const String _keyThemeMode = 'PREF_THEME_MODE';
  static const String _keyFontScale = 'PREF_FONT_SCALE';
  // Legacy SharedPreferences keys kept solely for one-time migration of old installs
  static const String legacyPasscodeKey = 'PREF_SECRET_PASSCODE';
  static const String legacyDuressPasscodeKey = 'PREF_DURESS_PASSCODE';
  static const String _keyPanicShake = 'PREF_PANIC_SHAKE';
  static const String _keyDisguiseTitle = 'PREF_DISGUISE_TITLE';
  static const String _keyScreenshotPrevent = 'PREF_PREVENT_SCREENSHOTS';
  static const String _keyDisappearingTimer = 'PREF_DISAPPEARING_TIMER';
  static const String _keyEdgePanelEnabled = 'PREF_EDGE_PANEL_ENABLED';
  static const String _keyEdgePanelY = 'PREF_EDGE_PANEL_Y';
  static const String deviceIdKey = 'deviceId';
  static const String _keyDeviceId = 'PREF_DEVICE_ID';
  static const String _keyDisplayName = 'PREF_DISPLAY_NAME';
  static const String _keyProfileImagePath = 'PREF_PROFILE_IMAGE_PATH';
  static const String _keyShowOnlineStatus = 'PREF_SHOW_ONLINE_STATUS';
  static const String _keyHasConsented = 'PREF_HAS_CONSENTED';
  static const String _keyAutoDownloadImages = 'PREF_AUTO_DOWNLOAD_IMAGES';
  static const String _keyAutoDownloadVideos = 'PREF_AUTO_DOWNLOAD_VIDEOS';
  static const String _keyAutoDownloadDocs = 'PREF_AUTO_DOWNLOAD_DOCS';

  static const String _keyAutoMobilePhotos = 'PREF_AUTO_MOBILE_PHOTOS';
  static const String _keyAutoMobileVideos = 'PREF_AUTO_MOBILE_VIDEOS';
  static const String _keyAutoMobileDocs = 'PREF_AUTO_MOBILE_DOCS';
  static const String _keyAutoWifiPhotos = 'PREF_AUTO_WIFI_PHOTOS';
  static const String _keyAutoWifiVideos = 'PREF_AUTO_WIFI_VIDEOS';
  static const String _keyAutoWifiDocs = 'PREF_AUTO_WIFI_DOCS';
  static const String _keyChatBubbleColor = 'PREF_CHAT_BUBBLE_COLOR';
  static const String _keyChatWallpaperType = 'PREF_CHAT_WALLPAPER_TYPE';
  static const String _keyChatWallpaperPath = 'PREF_CHAT_WALLPAPER_PATH';
  static const String _keyChatWallpaperDim = 'PREF_CHAT_WALLPAPER_DIM';
  static const String _keyNotificationSound = 'PREF_NOTIFICATION_SOUND';
  static const String _keyPendingFirstTimeConnectGuide =
      'PREF_PENDING_FIRST_TIME_CONNECT_GUIDE';

  static final ValueNotifier<bool> edgePanelEnabledNotifier =
      ValueNotifier<bool>(false);
  static final ValueNotifier<double> edgePanelYNotifier = ValueNotifier<double>(
    0.28,
  );
  static final ValueNotifier<int> chatBubbleColorNotifier = ValueNotifier<int>(
    0xFF007AFF,
  ); // Default iOS Blue
  static final ValueNotifier<String> chatWallpaperNotifier =
      ValueNotifier<String>('default');
  static final ValueNotifier<String> notificationSoundNotifier =
      ValueNotifier<String>('sound_1');

  /// Flag indicating if an image/camera picker is currently open to prevent lifecycle route pop.
  static bool isPickerActive = false;

  /// Flag indicating if security settings/flags are being modified to prevent lifecycle route pop.
  static bool isChangingSettings = false;

  /// Flag indicating an external full-screen overlay (e.g. AdMob interstitial) is open
  /// so lifecycle inactive/paused transitions do not lock back to the Calculator disguise.
  static bool isPresentingExternalOverlay = false;

  static const MethodChannel _securityChannel = MethodChannel(
    'com.shis.securecalc/security',
  );

  /// Initializes SharedPreferences, SecureStorage, and restores saved settings.
  static Future<void> init() async {
    _prefs ??= await SharedPreferences.getInstance();
    await SecureStorageService.instance.init();
    PinThrottleService.instance.hydrateFromStorage();

    final p = _prefs;
    if (p == null) return;

    // 1. Restore Theme Mode
    final savedThemeIndex = p.getInt(_keyThemeMode);
    if (savedThemeIndex != null && savedThemeIndex < ThemeMode.values.length) {
      ThemeController.instance.value = ThemeMode.values[savedThemeIndex];
    }

    // 2. Restore Font Scale
    final savedFontScale = p.getDouble(_keyFontScale) ?? 1.0;
    FontSizeController.instance.value = savedFontScale;

    // 3. Restore Edge Panel Settings
    edgePanelEnabledNotifier.value = p.getBool(_keyEdgePanelEnabled) ?? false;
    edgePanelYNotifier.value = p.getDouble(_keyEdgePanelY) ?? 0.28;

    // 4. Restore/Initialize Device Identity in Secure Storage (>= 16 chars)
    String? existingId = SecureStorageService.instance.deviceKey ??
        p.getString(_keyDeviceId) ??
        p.getString(deviceIdKey);
    final hardwareId = await getSystemHardwareDeviceId();
    if (hardwareId != null && hardwareId.length >= 16) {
      existingId = hardwareId;
    } else if (existingId == null || existingId.length < 16) {
      existingId = 'device_${const Uuid().v4().replaceAll('-', '')}';
    }
    await SecureStorageService.instance.write(
      SecureStorageService.keyDeviceKey,
      existingId,
    );
    await p.setString(_keyDeviceId, existingId);
    await p.setString(deviceIdKey, existingId);

    await updateSecureFlag();

    displayNameNotifier.value = getDisplayName();
    profileImagePathNotifier.value = getProfileImagePath();

    // Restore Chat Customizations (Default Bubble Color: Blue 0xFF007AFF)
    final savedBubbleColor = p.getInt(_keyChatBubbleColor) ?? 0xFF007AFF;
    chatBubbleColorNotifier.value = savedBubbleColor;
    chatWallpaperNotifier.value =
        p.getString(_keyChatWallpaperType) ?? 'default';
    notificationSoundNotifier.value = getNotificationSound();

    debugPrint(
      '[PIN_DEBUG][AppPreferences.init] '
      'deviceKeyLen=${existingId.length}, '
      'isDeviceReadyLocally=$isDeviceReadyLocally, '
      'hasConsented=${getHasConsented()}, '
      'hasLegacyPin=${getLegacyPasscode() != null}',
    );
  }

  // Setters & Helpers
  static Future<SharedPreferences> _getPrefs() async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  static Future<void> setThemeMode(ThemeMode mode) async {
    final p = await _getPrefs();
    await p.setInt(_keyThemeMode, mode.index);
  }

  static Future<void> setFontScale(double scale) async {
    final p = await _getPrefs();
    await p.setDouble(_keyFontScale, scale);
  }

  /// True when salted `pin_hash` and `pin_salt` exist locally in secure storage.
  static bool get isDeviceReadyLocally =>
      SecureStorageService.instance.hasLocalPinSetup;

  static bool get hasDuressPin {
    final d = SecureStorageService.instance.duressPinHash;
    return d != null && d.isNotEmpty;
  }

  /// Verifies [input] against the locally stored `pin_hash` and `pin_salt`
  /// without touching throttle counters (for settings & locked-chats search).
  static bool verifyPin(String input) {
    return PinHashService.verifyPin(
      input,
      expectedHash: SecureStorageService.instance.pinHash,
      salt: SecureStorageService.instance.pinSalt,
    );
  }

  /// Verifies [input] against the locally stored `duress_pin_hash` and `pin_salt`.
  static bool verifyDuressPin(String input) {
    return PinHashService.verifyPin(
      input,
      expectedHash: SecureStorageService.instance.duressPinHash,
      salt: SecureStorageService.instance.pinSalt,
    );
  }

  /// Evaluates calculator keypad input against real & duress hashes with local throttling.
  static PasscodeMatchResult evaluatePasscode(String input) {
    final storedHash = SecureStorageService.instance.pinHash;
    final storedSalt = SecureStorageService.instance.pinSalt;
    final storedDuress = SecureStorageService.instance.duressPinHash;
    final hex64 = RegExp(r'^[0-9a-fA-F]{64}$');
    final hex32 = RegExp(r'^[0-9a-fA-F]{32}$');

    if (!isDeviceReadyLocally || input.length < 4) {
      debugPrint(
        '[PIN_DEBUG][evaluatePasscode] inputLen=${input.length}, '
        'isDeviceReadyLocally=$isDeviceReadyLocally, '
        'pinHashLen=${storedHash?.length ?? 0}, '
        'pinSaltLen=${storedSalt?.length ?? 0} -> result=none (not ready or <4)',
      );
      return PasscodeMatchResult.none;
    }

    if (PinThrottleService.instance.isLockedOut) {
      debugPrint(
        '[PIN_DEBUG][evaluatePasscode] inputLen=${input.length} -> '
        'result=throttled (failedAttemptsInRound=${PinThrottleService.instance.failedAttempts}, '
        'stage=${PinThrottleService.instance.lockoutStage}, '
        'remainingSec=${PinThrottleService.instance.remainingLockout.inSeconds})',
      );
      return PasscodeMatchResult.throttled;
    }

    final isRealMatch = verifyPin(input);
    if (isRealMatch) {
      debugPrint(
        '[PIN_DEBUG][evaluatePasscode] inputLen=${input.length} -> result=vault',
      );
      return PasscodeMatchResult.vault;
    }

    final isDuressMatch = verifyDuressPin(input);
    if (isDuressMatch) {
      debugPrint(
        '[PIN_DEBUG][evaluatePasscode] inputLen=${input.length} -> result=duress',
      );
      return PasscodeMatchResult.duress;
    }

    final cleanHash = storedHash?.trim() ?? '';
    final cleanSalt = storedSalt?.trim() ?? '';
    debugPrint(
      '[PIN_DEBUG][evaluatePasscode] inputLen=${input.length} -> result=none (MISMATCH) | '
      'pinHashLen=${storedHash?.length ?? 0} (is64Hex=${hex64.hasMatch(cleanHash)}, hasWs=${storedHash != cleanHash}), '
      'pinSaltLen=${storedSalt?.length ?? 0} (is32Hex=${hex32.hasMatch(cleanSalt)}, hasWs=${storedSalt != cleanSalt}), '
      'hasDuressHash=${storedDuress != null && storedDuress.isNotEmpty}, '
      'failedAttemptsInRound=${PinThrottleService.instance.failedAttempts}, '
      'stage=${PinThrottleService.instance.lockoutStage}',
    );
    return PasscodeMatchResult.none;
  }

  static Future<void> savePinCredentials({
    required String pinHash,
    required String pinSalt,
    String? duressPinHash,
  }) async {
    final cleanPinHash = pinHash.trim();
    final cleanPinSalt = pinSalt.trim();
    final cleanDuressHash = duressPinHash?.trim();

    await SecureStorageService.instance.write(
      SecureStorageService.keyPinHash,
      cleanPinHash,
    );
    await SecureStorageService.instance.write(
      SecureStorageService.keyPinSalt,
      cleanPinSalt,
    );
    if (cleanDuressHash != null && cleanDuressHash.isNotEmpty) {
      await SecureStorageService.instance.write(
        SecureStorageService.keyDuressPinHash,
        cleanDuressHash,
      );
    } else {
      await SecureStorageService.instance.remove(
        SecureStorageService.keyDuressPinHash,
      );
    }
    debugPrint(
      '[PIN_DEBUG][savePinCredentials] saved: '
      'pinHashLen=${cleanPinHash.length}, pinSaltLen=${cleanPinSalt.length}, '
      'hasDuress=${cleanDuressHash != null && cleanDuressHash.isNotEmpty}, '
      'isDeviceReadyLocally=$isDeviceReadyLocally',
    );
  }

  static Future<void> saveDuressPinHash(String duressPinHash) async {
    await SecureStorageService.instance.write(
      SecureStorageService.keyDuressPinHash,
      duressPinHash,
    );
  }

  static String? getLegacyPasscode() => _prefs?.getString(legacyPasscodeKey);

  static String? getLegacyDuressPasscode() =>
      _prefs?.getString(legacyDuressPasscodeKey);

  static Future<void> clearLegacyPasscodes() async {
    final p = await _getPrefs();
    await p.remove(legacyPasscodeKey);
    await p.remove(legacyDuressPasscodeKey);
  }

  static Future<void> setPanicShake(bool enabled) async {
    final p = await _getPrefs();
    await p.setBool(_keyPanicShake, enabled);
  }

  static bool getPanicShake() => _prefs?.getBool(_keyPanicShake) ?? true;

  static Future<void> setDisguiseTitle(bool enabled) async {
    final p = await _getPrefs();
    await p.setBool(_keyDisguiseTitle, enabled);
  }

  static bool getDisguiseTitle() => _prefs?.getBool(_keyDisguiseTitle) ?? true;

  static Future<void> setEdgePanelEnabled(bool enabled) async {
    final p = await _getPrefs();
    await p.setBool(_keyEdgePanelEnabled, enabled);
    edgePanelEnabledNotifier.value = enabled;
  }

  static bool getEdgePanelEnabled() =>
      _prefs?.getBool(_keyEdgePanelEnabled) ?? false;

  static Future<void> setEdgePanelY(double relativeY) async {
    final p = await _getPrefs();
    await p.setDouble(_keyEdgePanelY, relativeY);
    edgePanelYNotifier.value = relativeY;
  }

  static double getEdgePanelY() => _prefs?.getDouble(_keyEdgePanelY) ?? 0.28;

  static Future<void> setPreventScreenshots(bool enabled) async {
    isChangingSettings = true;
    try {
      final p = await _getPrefs();
      await p.setBool(_keyScreenshotPrevent, enabled);
      await updateSecureFlag();
    } finally {
      Future.delayed(const Duration(milliseconds: 1000), () {
        isChangingSettings = false;
      });
    }
  }

  static bool getPreventScreenshots() =>
      _prefs?.getBool(_keyScreenshotPrevent) ?? true;

  static Future<void> setDisappearingTimer(String value) async {
    final p = await _getPrefs();
    await p.setString(_keyDisappearingTimer, value);
  }

  static String getDisappearingTimer() =>
      _prefs?.getString(_keyDisappearingTimer) ?? '24 hours';

  static Future<String?> getSystemHardwareDeviceId() async {
    try {
      final String? id = await _securityChannel.invokeMethod<String>(
        'getSystemDeviceId',
      );
      if (id != null && id.isNotEmpty) {
        return id;
      }
    } catch (e) {
      debugPrint('[AppPreferences] Get system hardware device ID failed: $e');
    }
    return null;
  }

  static Future<void> setDeviceId(String id) async {
    final p = await _getPrefs();
    await p.setString(_keyDeviceId, id);
    await p.setString(deviceIdKey, id);
  }

  static final ValueNotifier<String> displayNameNotifier =
      ValueNotifier<String>('Profile');
  static final ValueNotifier<String?> profileImagePathNotifier =
      ValueNotifier<String?>(null);

  static String? getDeviceIdSync() {
    return _prefs?.getString(_keyDeviceId) ?? _prefs?.getString(deviceIdKey);
  }

  static Future<void> setDisplayName(String name) async {
    final clean = name.trim();
    final p = await _getPrefs();
    await p.setString(_keyDisplayName, clean);
    displayNameNotifier.value = clean.isNotEmpty ? clean : 'Profile';
  }

  /// Removes the values tied to the currently signed-in account.
  static Future<void> clearAccountProfile() async {
    final p = await _getPrefs();
    await p.remove(_keyDisplayName);
    await p.remove(_keyProfileImagePath);
    await p.remove(_keyShowOnlineStatus);
    displayNameNotifier.value = 'Profile';
    profileImagePathNotifier.value = null;
  }

  /// Wipes all account, consent, and PIN data while preserving `device_key`.
  static Future<void> wipeAllExceptDeviceKey() async {
    await clearAccountProfile();
    final p = await _getPrefs();
    await p.remove(_keyHasConsented);
    await p.remove(_keyPendingFirstTimeConnectGuide);
    await p.remove(legacyPasscodeKey);
    await p.remove(legacyDuressPasscodeKey);
    await SecureStorageService.instance.clearAuthAndPinKeepingDeviceKey();
  }

  static String getDisplayName() {
    final saved = _prefs?.getString(_keyDisplayName);
    if (saved != null && saved.trim().isNotEmpty) {
      return saved.trim();
    }
    return 'Profile';
  }

  static Future<void> setProfileImagePath(String path) async {
    final p = await _getPrefs();
    await p.setString(_keyProfileImagePath, path);
    profileImagePathNotifier.value = path;
  }

  static String? getProfileImagePath() {
    return _prefs?.getString(_keyProfileImagePath);
  }

  static bool getShowOnlineStatus() =>
      _prefs?.getBool(_keyShowOnlineStatus) ?? true;

  static Future<void> setShowOnlineStatus(bool enabled) async {
    final p = await _getPrefs();
    await p.setBool(_keyShowOnlineStatus, enabled);
  }

  static bool getHasConsented() => _prefs?.getBool(_keyHasConsented) ?? false;

  static Future<void> setHasConsented(bool value) async {
    final p = await _getPrefs();
    await p.setBool(_keyHasConsented, value);
  }

  static bool getPendingFirstTimeConnectGuide() =>
      _prefs?.getBool(_keyPendingFirstTimeConnectGuide) ?? false;

  static Future<void> setPendingFirstTimeConnectGuide(bool value) async {
    final p = await _getPrefs();
    await p.setBool(_keyPendingFirstTimeConnectGuide, value);
  }

  static bool getAutoDownloadImages() =>
      _prefs?.getBool(_keyAutoDownloadImages) ?? true;

  static Future<void> setAutoDownloadImages(bool enabled) async {
    final p = await _getPrefs();
    await p.setBool(_keyAutoDownloadImages, enabled);
  }

  static bool getAutoDownloadVideos() =>
      _prefs?.getBool(_keyAutoDownloadVideos) ?? true;

  static Future<void> setAutoDownloadVideos(bool enabled) async {
    final p = await _getPrefs();
    await p.setBool(_keyAutoDownloadVideos, enabled);
  }

  static bool getAutoDownloadDocs() =>
      _prefs?.getBool(_keyAutoDownloadDocs) ?? true;

  static Future<void> setAutoDownloadDocs(bool enabled) async {
    final p = await _getPrefs();
    await p.setBool(_keyAutoDownloadDocs, enabled);
  }

  // Mobile Data Auto-Download
  static bool getAutoMobilePhotos() =>
      _prefs?.getBool(_keyAutoMobilePhotos) ?? true;
  static Future<void> setAutoMobilePhotos(bool enabled) async {
    final p = await _getPrefs();
    await p.setBool(_keyAutoMobilePhotos, enabled);
  }

  static bool getAutoMobileVideos() =>
      _prefs?.getBool(_keyAutoMobileVideos) ?? false;
  static Future<void> setAutoMobileVideos(bool enabled) async {
    final p = await _getPrefs();
    await p.setBool(_keyAutoMobileVideos, enabled);
  }

  static bool getAutoMobileDocs() =>
      _prefs?.getBool(_keyAutoMobileDocs) ?? true;
  static Future<void> setAutoMobileDocs(bool enabled) async {
    final p = await _getPrefs();
    await p.setBool(_keyAutoMobileDocs, enabled);
  }

  // Wi-Fi Auto-Download
  static bool getAutoWifiPhotos() =>
      _prefs?.getBool(_keyAutoWifiPhotos) ?? true;
  static Future<void> setAutoWifiPhotos(bool enabled) async {
    final p = await _getPrefs();
    await p.setBool(_keyAutoWifiPhotos, enabled);
  }

  static bool getAutoWifiVideos() =>
      _prefs?.getBool(_keyAutoWifiVideos) ?? true;
  static Future<void> setAutoWifiVideos(bool enabled) async {
    final p = await _getPrefs();
    await p.setBool(_keyAutoWifiVideos, enabled);
  }

  static bool getAutoWifiDocs() =>
      _prefs?.getBool(_keyAutoWifiDocs) ?? true;
  static Future<void> setAutoWifiDocs(bool enabled) async {
    final p = await _getPrefs();
    await p.setBool(_keyAutoWifiDocs, enabled);
  }

  static Future<bool> isConnectedToWifi() async {
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.any,
      );
      for (final interface in interfaces) {
        final name = interface.name.toLowerCase();
        if (name.contains('wlan') ||
            name.contains('wifi') ||
            name.contains('wireless') ||
            name.startsWith('en')) {
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  /// Determines whether incoming media of [mediaType] ('image', 'video', 'doc')
  /// should be automatically downloaded based on active network status (Wi-Fi vs Mobile Data).
  static Future<bool> shouldAutoDownload({required String mediaType}) async {
    final isWifi = await isConnectedToWifi();
    final type = mediaType.toLowerCase().trim();

    if (type == 'image' || type == 'photo') {
      return isWifi ? getAutoWifiPhotos() : getAutoMobilePhotos();
    } else if (type == 'video') {
      return isWifi ? getAutoWifiVideos() : getAutoMobileVideos();
    } else {
      return isWifi ? getAutoWifiDocs() : getAutoMobileDocs();
    }
  }

  static Future<void> updateSecureFlag() async {
    try {
      final prevent = getPreventScreenshots();
      await _securityChannel.invokeMethod('setSecureFlag', {'enable': prevent});
    } catch (_) {}
  }

  // --- Chat Customizations: Bubble Color & Wallpaper ---
  static String? chatBackground(String? chatId, String? legacyUrl) {
    final theme = SharedChatThemes.active.read(chatId);
    return theme.fields.containsKey('background_url') ? theme.backgroundUrl : legacyUrl;
  }

  static Color getChatBubbleColor({String? chatId}) =>
      SharedChatThemes.active.read(chatId).color ?? personalBubbleColor(chatId: chatId);

  static Color personalBubbleColor({String? chatId}) {
    if (chatId != null && chatId.isNotEmpty) {
      final perChat = _prefs?.getInt('${_keyChatBubbleColor}_$chatId');
      if (perChat != null) return Color(perChat);
    }
    final colorInt = _prefs?.getInt(_keyChatBubbleColor) ?? 0xFF007AFF;
    return Color(colorInt);
  }

  static Future<void> setChatBubbleColor(Color color, {String? chatId}) async {
    final val = color.toARGB32();
    final p = await _getPrefs();
    if (chatId != null && chatId.isNotEmpty) {
      await p.setInt('${_keyChatBubbleColor}_$chatId', val);
    } else {
      await p.setInt(_keyChatBubbleColor, val);
    }
    chatBubbleColorNotifier.value = val;
  }

  static bool hasPerChatBubbleColor(String chatId) {
    if (chatId.isEmpty) return false;
    return _prefs?.containsKey('${_keyChatBubbleColor}_$chatId') ?? false;
  }

  static Future<void> clearChatBubbleColor({String? chatId}) async {
    final p = await _getPrefs();
    if (chatId != null && chatId.isNotEmpty) {
      await p.remove('${_keyChatBubbleColor}_$chatId');
      chatBubbleColorNotifier.value =
          p.getInt(_keyChatBubbleColor) ?? 0xFF007AFF;
    } else {
      await p.remove(_keyChatBubbleColor);
      chatBubbleColorNotifier.value = 0xFF007AFF;
    }
  }

  static String getWallpaperType({String? chatId}) {
    if (chatId != null && chatId.isNotEmpty) {
      final perChat = _prefs?.getString('${_keyChatWallpaperType}_$chatId');
      if (perChat != null) return perChat;
    }
    return _prefs?.getString(_keyChatWallpaperType) ?? 'default';
  }

  static String? getWallpaperPath({String? chatId}) {
    if (chatId != null && chatId.isNotEmpty) {
      final perChat = _prefs?.getString('${_keyChatWallpaperPath}_$chatId');
      if (perChat != null && perChat.isNotEmpty) return perChat;
    }
    return _prefs?.getString(_keyChatWallpaperPath);
  }

  static double getWallpaperDim({String? chatId}) {
    if (chatId != null && chatId.isNotEmpty) {
      final perChat = _prefs?.getDouble('${_keyChatWallpaperDim}_$chatId');
      if (perChat != null) return perChat;
    }
    return _prefs?.getDouble(_keyChatWallpaperDim) ?? 0.15;
  }

  static Future<void> setWallpaperDim(String chatId, double value) async {
    final prefs = await _getPrefs();
    await prefs.setDouble('${_keyChatWallpaperDim}_$chatId', value);
    chatWallpaperNotifier.value = 'dim:$chatId:$value';
  }

  static Future<void> setChatWallpaper({
    required String type,
    String? customPath,
    double dim = 0.15,
    String? chatId,
  }) async {
    final p = await _getPrefs();
    if (chatId != null && chatId.isNotEmpty) {
      if (type == 'default' && (customPath == null || customPath.isEmpty)) {
        await p.remove('${_keyChatWallpaperType}_$chatId');
        await p.remove('${_keyChatWallpaperPath}_$chatId');
        await p.remove('${_keyChatWallpaperDim}_$chatId');
      } else {
        await p.setString('${_keyChatWallpaperType}_$chatId', type);
        if (customPath != null && customPath.isNotEmpty) {
          await p.setString(
            '${_keyChatWallpaperPath}_$chatId',
            customPath,
          );
        } else {
          await p.remove('${_keyChatWallpaperPath}_$chatId');
        }
        await p.setDouble('${_keyChatWallpaperDim}_$chatId', dim);
      }
    } else {
      await p.setString(_keyChatWallpaperType, type);
      if (customPath != null && customPath.isNotEmpty) {
        await p.setString(_keyChatWallpaperPath, customPath);
      } else {
        await p.remove(_keyChatWallpaperPath);
      }
      await p.setDouble(_keyChatWallpaperDim, dim);
    }
    chatWallpaperNotifier.value =
        '$type:${DateTime.now().millisecondsSinceEpoch}';
  }

  static const Map<String, Map<String, String>> notificationSounds = {
    'sound_1': {'name': 'Tone 1 - Chime', 'file': 'sound_1.wav'},
    'sound_2': {'name': 'Tone 2 - Gaming Lock', 'file': 'sound_2.wav'},
    'sound_3': {'name': 'Tone 3 - Interface Start', 'file': 'sound_3.wav'},
    'sound_4': {'name': 'Tone 4 - Interface Back', 'file': 'sound_4.wav'},
    'sound_5': {'name': 'Tone 5 - Pop Alert', 'file': 'sound_5.mp3'},
    'ios_antic_notification_9971': {
      'name': 'Tone 6 - iOS Antic Notification',
      'file': 'ios_antic_notification_9971.wav'
    },
  };

  static String getNotificationSound() {
    return _prefs?.getString(_keyNotificationSound) ?? 'sound_1';
  }

  static String getNotificationSoundFileName([String? soundKey]) {
    final key = soundKey ?? getNotificationSound();
    return notificationSounds[key]?['file'] ?? '$key.wav';
  }

  static String getNotificationSoundLabel([String? soundKey]) {
    final key = soundKey ?? getNotificationSound();
    return notificationSounds[key]?['name'] ?? 'Tone 1 - Chime';
  }

  static Future<void> setNotificationSound(String sound) async {
    final p = await _getPrefs();
    await p.setString(_keyNotificationSound, sound);
    notificationSoundNotifier.value = sound;
    await PushService.instance.updateNotificationSound(sound);
  }

  // --- Keyboard Height (for seamless WhatsApp-style panel transitions) ---
  static const String _keyKeyboardHeight = 'PREF_KEYBOARD_HEIGHT';
  static double get savedKeyboardHeight {
    final h = _prefs?.getDouble(_keyKeyboardHeight);
    if (h != null && h >= 200.0 && h <= 500.0) return h;
    return Platform.isIOS ? 336.0 : 290.0;
  }

  static set savedKeyboardHeight(double value) {
    if (value >= 200.0 && value <= 500.0) {
      _prefs?.setDouble(_keyKeyboardHeight, value);
    }
  }
}
