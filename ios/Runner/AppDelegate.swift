import Flutter
import UIKit
import Security
import UserNotifications
import FirebaseCore
import FirebaseMessaging
import AVFoundation
import WebRTC
import CallKit
import PushKit
import BackgroundTasks
import flutter_callkit_incoming

// MARK: - Keychain Helper

class KeychainHelper {
  static let service = "com.shis.securecalc.device_id"
  static let account = "hardware_device_id"
  static let secureStorageService = "com.shis.securecalc.secure_storage"

  static func save(_ value: String) {
    saveValue(value, service: service, account: account)
  }

  static func load() -> String? {
    return loadValue(service: service, account: account)
  }

  static func saveValue(_ value: String, service: String = secureStorageService, account: String) {
    guard let data = value.data(using: .utf8) else { return }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account
    ]
    SecItemDelete(query as CFDictionary)

    var saveQuery = query
    saveQuery[kSecValueData as String] = data
    saveQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

    let status = SecItemAdd(saveQuery as CFDictionary, nil)
    if status != errSecSuccess {
      print("[PIN_DEBUG][iOS Keychain] saveValue failed for account=\(account) status=\(status)")
    }
  }

  static func loadValue(service: String = secureStorageService, account: String) -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne
    ]

    var dataTypeRef: AnyObject?
    let status = SecItemCopyMatching(query as CFDictionary, &dataTypeRef)

    if status == errSecSuccess,
       let data = dataTypeRef as? Foundation.Data,
       let val = String(data: data, encoding: .utf8),
       !val.isEmpty {
      return val
    }
    if status != errSecItemNotFound && status != errSecSuccess {
      print("[PIN_DEBUG][iOS Keychain] loadValue failed for account=\(account) status=\(status)")
    }
    return nil
  }

  static func removeValue(service: String = secureStorageService, account: String) {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account
    ]
    SecItemDelete(query as CFDictionary)
  }
}

// MARK: - App Delegate

@main
@objc class AppDelegate: FlutterAppDelegate, CallkitIncomingAppDelegate, PKPushRegistryDelegate, CXProviderDelegate {

  static let appGroupSuite = "group.com.shis.securecalc"
  static let deliverySyncTaskIdentifier = "com.shis.securecalc.deliverySync"
  static var activeChatId: String? = nil
  static var currentUserId: String? = nil

  private var voipRegistry: PKPushRegistry?
  private var fallbackCallProvider: CXProvider?
  private let fallbackCallController = CXCallController()
  private var fallbackCallsByUuid: [UUID: [String: Any]] = [:]
  private var acceptedFallbackUuids: Set<UUID> = []
  private var pendingAcceptedFallbackCall: [String: Any]? = nil

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let rtcAudio = RTCAudioSession.sharedInstance()
    rtcAudio.useManualAudio = true
    rtcAudio.isAudioEnabled = false

    FirebaseApp.configure()
    GeneratedPluginRegistrant.register(with: self)

    let registry = PKPushRegistry(queue: DispatchQueue.main)
    registry.delegate = self
    registry.desiredPushTypes = [.voIP]
    self.voipRegistry = registry

    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
        if let error = error {
          print("[Push iOS] Authorization error: \(error.localizedDescription)")
        } else {
          print("[Push iOS] Authorization granted: \(granted)")
        }
      }
    }
    application.registerForRemoteNotifications()

    if let registrar = self.registrar(forPlugin: "AudioChannelPlugin") {
      AppDelegate.setupAudioChannel(with: registrar.messenger())
    } else if let controller = window?.rootViewController as? FlutterViewController {
      AppDelegate.setupAudioChannel(with: controller.binaryMessenger)
    }

    if let registrar = self.registrar(forPlugin: "SecurityChannelPlugin") {
      AppDelegate.setupSecurityChannel(with: registrar.messenger())
    } else if let controller = window?.rootViewController as? FlutterViewController {
      AppDelegate.setupSecurityChannel(with: controller.binaryMessenger)
    }

    if let registrar = self.registrar(forPlugin: "CameraChannelPlugin") {
      AppDelegate.setupCameraChannel(with: registrar.messenger())
    } else if let controller = window?.rootViewController as? FlutterViewController {
      AppDelegate.setupCameraChannel(with: controller.binaryMessenger)
    }

    if let registrar = self.registrar(forPlugin: "LiquidGlassTabBarPlugin") {
      let factory = LiquidGlassTabBarFactory(messenger: registrar.messenger())
      registrar.register(factory, withId: "com.shis.securecalc/liquid_glass_tab_bar")
    }

    if let registrar = self.registrar(forPlugin: "LiquidGlassChatHeaderPlugin") {
      let factory = LiquidGlassChatHeaderFactory(messenger: registrar.messenger())
      registrar.register(factory, withId: "com.shis.securecalc/liquid_glass_chat_header")
    }

    if let registrar = self.registrar(forPlugin: "LiquidGlassCallHistoryHeaderPlugin") {
      let factory = LiquidGlassCallHistoryHeaderFactory(messenger: registrar.messenger())
      registrar.register(factory, withId: "com.shis.securecalc/liquid_glass_call_history_header")
    }

    if let registrar = self.registrar(forPlugin: "LiquidGlassPopupMenuPlugin") {
      LiquidGlassPopupMenuPlugin.register(with: registrar.messenger())
    } else if let controller = window?.rootViewController as? FlutterViewController {
      LiquidGlassPopupMenuPlugin.register(with: controller.binaryMessenger)
    }

    if let registrar = self.registrar(forPlugin: "LiquidGlassPeekMenuPlugin") {
      let factory = LiquidGlassPeekMenuFactory(messenger: registrar.messenger())
      registrar.register(factory, withId: "com.shis.securecalc/liquid_glass_peek_menu")
    }

    if let registrar = self.registrar(forPlugin: "LiquidGlassReactionBarPlugin") {
      let factory = LiquidGlassReactionBarFactory(messenger: registrar.messenger())
      registrar.register(factory, withId: "com.shis.securecalc/liquid_glass_reaction_bar")
    }

    if let registrar = self.registrar(forPlugin: "LiquidGlassComposerShellPlugin") {
      let factory = LiquidGlassComposerShellFactory(messenger: registrar.messenger())
      registrar.register(factory, withId: "com.shis.securecalc/liquid_glass_composer_shell")
    }

    NotificationCenter.default.addObserver(
      self,
      selector: #selector(didTakeScreenshotNotification),
      name: UIApplication.userDidTakeScreenshotNotification,
      object: nil
    )

    NotificationCenter.default.addObserver(
      self,
      selector: #selector(didBecomeActiveNotification),
      name: UIApplication.didBecomeActiveNotification,
      object: nil
    )

    if #available(iOS 13.0, *) {
      BGTaskScheduler.shared.register(
        forTaskWithIdentifier: AppDelegate.deliverySyncTaskIdentifier,
        using: nil
      ) { [weak self] task in
        guard let refreshTask = task as? BGAppRefreshTask else {
          task.setTaskCompleted(success: false)
          return
        }
        self?.handleDeliverySyncTask(refreshTask)
      }
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func applicationDidBecomeActive(_ application: UIApplication) {
    super.applicationDidBecomeActive(application)
    // Instantly wipe ALL delivered notifications and badges whenever the app
    // enters the foreground (from ANY notification tap, app switcher, or icon launch).
    clearAllDeliveredNotificationsAndBadges()
    print("[Push iOS] applicationDidBecomeActive: Wiped all delivered notifications and reset badge.")
  }

  override func applicationDidEnterBackground(_ application: UIApplication) {
    super.applicationDidEnterBackground(application)
    AppDelegate.activeChatId = nil
    UserDefaults(suiteName: AppDelegate.appGroupSuite)?.removeObject(forKey: "active_chat_id")
    if #available(iOS 13.0, *) {
      scheduleDeliverySyncIfNeeded()
    }
  }

  @objc private func didBecomeActiveNotification() {
    clearAllDeliveredNotificationsAndBadges()
  }

  private func clearAllDeliveredNotificationsAndBadges() {
    UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    if #available(iOS 16.0, *) {
      UNUserNotificationCenter.current().setBadgeCount(0) { _ in }
    } else {
      UIApplication.shared.applicationIconBadgeNumber = 0
    }
  }

  // MARK: - CallkitIncomingAppDelegate

  func didActivateAudioSession(_ audioSession: AVAudioSession) {
    print("[AudioRoute] CallKit activated session")
    AudioRouteManager.shared.handleAudioSessionActivated(audioSession)
  }

  func didDeactivateAudioSession(_ audioSession: AVAudioSession) {
    print("[AudioRoute] CallKit deactivated session")
    AudioRouteManager.shared.handleAudioSessionDeactivated()
  }

  func onAccept(_ call: Call, _ action: CXAnswerCallAction) { action.fulfill() }
  func onDecline(_ call: Call, _ action: CXEndCallAction) { action.fulfill() }
  func onEnd(_ call: Call, _ action: CXEndCallAction) { action.fulfill() }
  func onTimeOut(_ call: Call) {}

  // MARK: - PKPushRegistryDelegate (Apple VoIP PushKit)

  func pushRegistry(
    _ registry: PKPushRegistry,
    didUpdate pushCredentials: PKPushCredentials,
    for type: PKPushType
  ) {
    guard type == .voIP else { return }
    let token = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
    print("[PushKit iOS] VoIP token updated (len=\(token.count))")
    UserDefaults.standard.set(token, forKey: "DevicePushTokenVoIP")
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP(token)
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didInvalidatePushTokenFor type: PKPushType
  ) {
    guard type == .voIP else { return }
    print("[PushKit iOS] VoIP token invalidated")
    UserDefaults.standard.removeObject(forKey: "DevicePushTokenVoIP")
    SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP("")
  }

  func pushRegistry(
    _ registry: PKPushRegistry,
    didReceiveIncomingPushWith payload: PKPushPayload,
    for type: PKPushType,
    completion: @escaping () -> Void
  ) {
    guard type == .voIP else {
      completion()
      return
    }

    let userInfo = payload.dictionaryPayload
    let pushType = extractString(from: userInfo, keys: ["type"])?.lowercased()
    let callId = extractInt(from: userInfo, keys: ["call_id", "callId", "id"])
    let chatHeadId = extractInt(from: userInfo, keys: ["chat_head_id", "chat_id", "chatId", "chatHeadId"]) ?? 0
    let callerId = extractInt(from: userInfo, keys: ["caller_id", "callerId", "sender_id", "senderId", "peer_user_id"]) ?? 0
    let callerName = extractString(from: userInfo, keys: ["caller_name", "callerName", "nameCaller", "name"]) ?? "Incoming Call"
    let callTypeRaw = extractString(from: userInfo, keys: ["call_type", "callType"])?.lowercased() ?? "voice"
    let isVideo = (callTypeRaw == "video" || callTypeRaw == "1")
    let avatar = extractString(from: userInfo, keys: ["avatar", "caller_avatar", "callerAvatar"]) ?? ""
    let callUuid = formatCallUuid(callId)

    let extra: [String: Any] = [
      "call_id": callId ?? 0,
      "chat_head_id": chatHeadId,
      "caller_id": callerId,
      "caller_name": callerName,
      "call_type": isVideo ? "video" : "voice",
      "avatar": avatar
    ]

    let dataArgs: [String: Any] = [
      "id": callUuid,
      "nameCaller": callerName,
      "appName": "Calculator",
      "handle": isVideo ? "Incoming Video Call" : "Incoming Voice Call",
      "avatar": avatar,
      "type": isVideo ? 1 : 0,
      "duration": 45000,
      "extra": extra,
      "ios": [
        "iconName": "AppIcon",
        "handleType": "generic",
        "supportsVideo": isVideo,
        "maximumCallGroups": 1,
        "maximumCallsPerCallGroup": 1,
        "includesCallsInRecents": false,
        "configureAudioSession": false,
        "supportsDTMF": true,
        "supportsHolding": true,
        "supportsGrouping": true,
        "supportsUngrouping": true,
        "ringtonePath": "sound_1.wav"
      ]
    ]

    print("[PushKit iOS] Incoming VoIP push received: callId=\(callId ?? 0), isVideo=\(isVideo), pluginReady=\(SwiftFlutterCallkitIncomingPlugin.sharedInstance != nil)")

    if let callkit = SwiftFlutterCallkitIncomingPlugin.sharedInstance {
      let callData = flutter_callkit_incoming.Data(args: dataArgs)
      callkit.showCallkitIncoming(callData, fromPushKit: true) {
        if pushType == "call_ended" {
          callkit.endCall(callData)
        }
        completion()
      }
      return
    }

    // Fallback when launched purely in background under UIScene before FlutterEngine attaches:
    // Apple iOS 13+ requires CXProvider.reportNewIncomingCall synchronously on EVERY VoIP push.
    let provider = ensureFallbackCallProvider(supportsVideo: isVideo)
    let uuid = UUID(uuidString: callUuid) ?? UUID()
    let update = CXCallUpdate()
    update.remoteHandle = CXHandle(type: .generic, value: isVideo ? "Incoming Video Call" : "Incoming Voice Call")
    update.localizedCallerName = callerName
    update.hasVideo = isVideo
    update.supportsDTMF = true
    update.supportsHolding = true
    update.supportsGrouping = true
    update.supportsUngrouping = true

    fallbackCallsByUuid[uuid] = extra
    provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
      if let error = error {
        print("[PushKit iOS] Fallback reportNewIncomingCall error: \(error.localizedDescription)")
        self?.fallbackCallsByUuid.removeValue(forKey: uuid)
      } else if pushType == "call_ended" {
        self?.endFallbackCall(uuid: uuid)
      }
      completion()
    }
  }

  private func formatCallUuid(_ rawCallId: Int?) -> String {
    guard let rawId = rawCallId, rawId > 0 else {
      return UUID().uuidString.lowercased()
    }
    let hex = String(format: "%012llx", UInt64(rawId))
    let safeHex = hex.count > 12 ? String(hex.suffix(12)) : hex
    return "00000000-0000-0000-0000-\(safeHex)"
  }

  private func ensureFallbackCallProvider(supportsVideo: Bool) -> CXProvider {
    if let existing = fallbackCallProvider {
      return existing
    }
    let config = CXProviderConfiguration(localizedName: "Calculator")
    config.supportsVideo = true
    config.maximumCallGroups = 1
    config.maximumCallsPerCallGroup = 1
    config.supportedHandleTypes = [.generic, .emailAddress, .phoneNumber]
    if #available(iOS 11.0, *) {
      config.includesCallsInRecents = false
    }
    if let icon = UIImage(named: "AppIcon")?.pngData() {
      config.iconTemplateImageData = icon
    }
    config.ringtoneSound = "sound_1.wav"
    let provider = CXProvider(configuration: config)
    provider.setDelegate(self, queue: nil)
    fallbackCallProvider = provider
    return provider
  }

  func endFallbackCall(callId: Int? = nil) {
    if let targetId = callId, targetId > 0,
       let targetUuid = UUID(uuidString: formatCallUuid(targetId)),
       fallbackCallsByUuid[targetUuid] != nil {
      endFallbackCall(uuid: targetUuid)
      return
    }
    for uuid in Array(fallbackCallsByUuid.keys) {
      endFallbackCall(uuid: uuid)
    }
  }

  private func endFallbackCall(uuid: UUID) {
    let endAction = CXEndCallAction(call: uuid)
    let transaction = CXTransaction(action: endAction)
    fallbackCallController.request(transaction) { [weak self] error in
      if let error = error {
        print("[PushKit iOS] Fallback endCall error: \(error.localizedDescription)")
        self?.fallbackCallProvider?.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
      }
      self?.fallbackCallsByUuid.removeValue(forKey: uuid)
    }
  }

  func setFallbackCallConnected(callId: Int?) {
    guard let targetId = callId, targetId > 0,
          let uuid = UUID(uuidString: formatCallUuid(targetId)),
          fallbackCallsByUuid[uuid] != nil else {
      return
    }
    fallbackCallProvider?.reportOutgoingCall(with: uuid, connectedAt: Date())
  }

  func setFallbackCallHold(callId: Int?, isOnHold: Bool) {
    if let targetId = callId, targetId > 0,
       let uuid = UUID(uuidString: formatCallUuid(targetId)),
       fallbackCallsByUuid[uuid] != nil {
      let holdAction = CXSetHeldCallAction(call: uuid, onHold: isOnHold)
      fallbackCallController.request(CXTransaction(action: holdAction)) { error in
        if let error = error {
          print("[PushKit iOS] Fallback setHold(\(isOnHold)) error: \(error.localizedDescription)")
        }
      }
      return
    }
    for uuid in Array(fallbackCallsByUuid.keys) {
      let holdAction = CXSetHeldCallAction(call: uuid, onHold: isOnHold)
      fallbackCallController.request(CXTransaction(action: holdAction)) { _ in }
    }
  }

  private func activeFlutterController() -> FlutterViewController? {
    return (self.window?.rootViewController as? FlutterViewController) ??
      (UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap { $0.windows }
        .compactMap { $0.rootViewController as? FlutterViewController }
        .first)
  }

  // MARK: - CXProviderDelegate (Fallback VoIP Provider)

  func providerDidReset(_ provider: CXProvider) {
    fallbackCallsByUuid.removeAll()
    acceptedFallbackUuids.removeAll()
    pendingAcceptedFallbackCall = nil
  }

  func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
    acceptedFallbackUuids.insert(action.callUUID)
    if let extra = fallbackCallsByUuid[action.callUUID] {
      pendingAcceptedFallbackCall = extra
      DispatchQueue.main.async { [weak self] in
        if let controller = self?.activeFlutterController() {
          let channel = FlutterMethodChannel(
            name: "com.shis.securecalc/security",
            binaryMessenger: controller.binaryMessenger
          )
          channel.invokeMethod("onNativeCallAccepted", arguments: extra) { [weak self] result in
            if !(result is FlutterError),
               let handled = result as? Bool,
               handled {
              if (self?.pendingAcceptedFallbackCall?["call_id"] as? Int) == (extra["call_id"] as? Int) {
                self?.pendingAcceptedFallbackCall = nil
              }
            }
          }
        }
      }
    }
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXSetHeldCallAction) {
    AudioRouteManager.shared.setCallKitHold(action.isOnHold)
    let callId = fallbackCallsByUuid[action.callUUID]?["call_id"] as? Int
    DispatchQueue.main.async { [weak self] in
      if let controller = self?.activeFlutterController() {
        let channel = FlutterMethodChannel(
          name: "com.shis.securecalc/security",
          binaryMessenger: controller.binaryMessenger
        )
        channel.invokeMethod("onNativeCallHoldChanged", arguments: [
          "callId": callId as Any,
          "isOnHold": action.isOnHold
        ])
      }
    }
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
    let callId = fallbackCallsByUuid[action.callUUID]?["call_id"] as? Int
    DispatchQueue.main.async { [weak self] in
      if let controller = self?.activeFlutterController() {
        let channel = FlutterMethodChannel(
          name: "com.shis.securecalc/security",
          binaryMessenger: controller.binaryMessenger
        )
        channel.invokeMethod("onNativeCallMuteChanged", arguments: [
          "callId": callId as Any,
          "isMuted": action.isMuted
        ])
      }
    }
    action.fulfill()
  }

  func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
    let wasAccepted = acceptedFallbackUuids.remove(action.callUUID) != nil
    if let extra = fallbackCallsByUuid.removeValue(forKey: action.callUUID) {
      let callId = extra["call_id"] as? Int ?? 0
      if !wasAccepted, callId > 0 {
        performNativeRejectCall(callId: callId)
      } else if wasAccepted, callId > 0 {
        DispatchQueue.main.async { [weak self] in
          if let controller = self?.activeFlutterController() {
            let channel = FlutterMethodChannel(
              name: "com.shis.securecalc/security",
              binaryMessenger: controller.binaryMessenger
            )
            channel.invokeMethod("onNativeCallEnded", arguments: ["callId": callId])
          }
        }
      }
      if (pendingAcceptedFallbackCall?["call_id"] as? Int) == callId {
        pendingAcceptedFallbackCall = nil
      }
    }
    action.fulfill()
  }

  func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
    didActivateAudioSession(audioSession)
  }

  func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
    didDeactivateAudioSession(audioSession)
  }

  private func performNativeRejectCall(callId: Int) {
    let sharedDefaults = UserDefaults(suiteName: AppDelegate.appGroupSuite)
    let baseUrl = (sharedDefaults?.string(forKey: "base_url") ?? "https://synqerp.com/calculatorchat/api")
      .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    guard let token = sharedDefaults?.string(forKey: "auth_token") ?? KeychainHelper.loadValue(account: "token"),
          !token.isEmpty,
          let url = URL(string: "\(baseUrl)/calls/\(callId)/reject") else {
      return
    }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = 5
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    URLSession.shared.dataTask(with: request) { _, response, _ in
      let code = (response as? HTTPURLResponse)?.statusCode ?? -1
      print("[PushKit iOS] Native fallback reject callId=\(callId) status=\(code)")
    }.resume()
  }

  @objc private func didTakeScreenshotNotification() {
    if let controller = window?.rootViewController as? FlutterViewController {
      let securityChannel = FlutterMethodChannel(
        name: "com.shis.securecalc/security",
        binaryMessenger: controller.binaryMessenger
      )
      securityChannel.invokeMethod("onScreenshot", arguments: nil)
    }
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Foundation.Data
  ) {
    Messaging.messaging().apnsToken = deviceToken
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    print("[Push iOS] Failed to register for remote notifications: \(error.localizedDescription)")
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let userInfo = notification.request.content.userInfo

    let senderKeys = ["sender_id", "senderId", "sender_user_id", "from_id", "fromId", "user_id", "userId"]
    let chatKeys = ["chat_id", "chatId", "chat_head_id", "chatHeadId", "id"]

    let senderId = extractString(from: userInfo, keys: senderKeys)
    let chatId = extractString(from: userInfo, keys: chatKeys)

    // 1. Suppress notification if message was sent by current user
    if let currentUserId = AppDelegate.currentUserId, !currentUserId.isEmpty,
       let senderId = senderId, !senderId.isEmpty,
       currentUserId == senderId {
      print("[Push iOS] Suppressing foreground notification: message sent by current user (\(currentUserId))")
      completionHandler([])
      return
    }

    // 2. Suppress notification if user is currently inside the active chat screen
    if let activeChatId = AppDelegate.activeChatId, !activeChatId.isEmpty,
       let chatId = chatId, !chatId.isEmpty,
       activeChatId == chatId {
      print("[Push iOS] Suppressing foreground notification: user inside active chat (\(activeChatId))")
      completionHandler([])
      return
    }

    if #available(iOS 14.0, *) {
      completionHandler([.banner, .list, .sound, .badge])
    } else {
      completionHandler([.alert, .sound, .badge])
    }
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    print("[Push iOS] Notification tapped in UNUserNotificationCenter. Clearing all delivered notifications.")
    center.removeAllDeliveredNotifications()
    center.removeAllPendingNotificationRequests()
    if #available(iOS 16.0, *) {
      center.setBadgeCount(0) { _ in }
    } else {
      UIApplication.shared.applicationIconBadgeNumber = 0
    }
    super.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
  }

  private func extractString(from dict: [AnyHashable: Any], keys: [String]) -> String? {
    for key in keys {
      if let value = dict[key] {
        if let str = value as? String, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          return str.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let num = value as? NSNumber {
          return num.stringValue
        }
      }
    }
    for nestedKey in ["data", "payload", "message"] {
      if let nestedDict = dict[nestedKey] as? [AnyHashable: Any],
         let found = extractString(from: nestedDict, keys: keys) {
        return found
      } else if let nestedStr = dict[nestedKey] as? String,
                nestedStr.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{"),
                let data = nestedStr.data(using: .utf8),
                let parsed = try? JSONSerialization.jsonObject(with: data) as? [AnyHashable: Any],
                let found = extractString(from: parsed, keys: keys) {
        return found
      }
    }
    return nil
  }

  private func extractInt(from dict: [AnyHashable: Any], keys: [String]) -> Int? {
    guard let str = extractString(from: dict, keys: keys),
          let val = Int(str),
          val > 0 else {
      return nil
    }
    return val
  }

  override func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    let pushType = extractString(from: userInfo, keys: ["type"])?.lowercased()
    let status = extractString(from: userInfo, keys: ["status"])?.lowercased()
    let callId = extractInt(from: userInfo, keys: ["call_id", "callId"])
    let isCallEvent = pushType == "incoming_call" ||
      pushType == "call" ||
      pushType == "call_ended" ||
      (callId != nil && callId! > 0) ||
      (status != nil && ["ringing", "calling", "incoming", "ended", "cancelled", "rejected", "missed", "busy"].contains(status!))

    let chatId = extractInt(from: userInfo, keys: ["chat_head_id", "chat_id", "chatId", "chatHeadId", "id"])
    let messageId = extractInt(from: userInfo, keys: ["message_id", "messageId", "msg_id", "msgId"])
    let senderId = extractString(
      from: userInfo,
      keys: ["sender_id", "senderId", "sender_user_id", "from_id", "fromId", "user_id", "userId"]
    )
    let sharedDefaults = UserDefaults(suiteName: AppDelegate.appGroupSuite)
    let currentUserId = AppDelegate.currentUserId ?? sharedDefaults?.string(forKey: "current_user_id")
    let isSelfSent = currentUserId != nil && !currentUserId!.isEmpty && senderId == currentUserId

    guard !isCallEvent, let targetChatId = chatId, targetChatId > 0, !isSelfSent else {
      if pushType == "call_ended" || (status != nil && ["ended", "cancelled", "rejected", "missed", "busy"].contains(status!)) {
        endFallbackCall(callId: callId)
        if let callkit = SwiftFlutterCallkitIncomingPlugin.sharedInstance,
           !callkit.activeCalls().isEmpty {
          if let cid = callId, cid > 0 {
            let callData = flutter_callkit_incoming.Data(args: ["id": formatCallUuid(cid)])
            callkit.endCall(callData)
          } else {
            callkit.endAllCalls()
          }
        }
      }
      super.application(application, didReceiveRemoteNotification: userInfo, fetchCompletionHandler: completionHandler)
      return
    }

    performNativeBackgroundDeliveryAck(chatId: targetChatId, messageId: messageId) {
      DispatchQueue.main.async {
        super.application(application, didReceiveRemoteNotification: userInfo, fetchCompletionHandler: completionHandler)
      }
    }
  }

  private func performNativeBackgroundDeliveryAck(
    chatId: Int,
    messageId: Int?,
    completion: @escaping () -> Void
  ) {
    let sharedDefaults = UserDefaults(suiteName: AppDelegate.appGroupSuite)
    let baseUrl = (sharedDefaults?.string(forKey: "base_url") ?? "https://synqerp.com/calculatorchat/api")
      .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    let token = sharedDefaults?.string(forKey: "auth_token") ?? KeychainHelper.loadValue(account: "token")
    let deviceKey = KeychainHelper.loadValue(account: "device_key") ?? KeychainHelper.load()

    if let activeToken = token, !activeToken.isEmpty {
      postDeliveryAck(
        baseUrl: baseUrl,
        token: activeToken,
        chatId: chatId,
        messageId: messageId
      ) { [weak self] statusCode in
        if statusCode == 401, let dk = deviceKey, !dk.isEmpty {
          self?.refreshTokenWithDeviceKey(baseUrl: baseUrl, deviceKey: dk) { newToken in
            guard let refreshed = newToken, !refreshed.isEmpty else {
              completion()
              return
            }
            self?.postDeliveryAck(
              baseUrl: baseUrl,
              token: refreshed,
              chatId: chatId,
              messageId: messageId
            ) { _ in
              completion()
            }
          }
        } else {
          completion()
        }
      }
    } else if let dk = deviceKey, !dk.isEmpty {
      refreshTokenWithDeviceKey(baseUrl: baseUrl, deviceKey: dk) { [weak self] newToken in
        guard let refreshed = newToken, !refreshed.isEmpty else {
          completion()
          return
        }
        self?.postDeliveryAck(
          baseUrl: baseUrl,
          token: refreshed,
          chatId: chatId,
          messageId: messageId
        ) { _ in
          completion()
        }
      }
    } else {
      completion()
    }
  }

  private func postDeliveryAck(
    baseUrl: String,
    token: String,
    chatId: Int,
    messageId: Int?,
    completion: @escaping (Int) -> Void
  ) {
    guard let url = URL(string: "\(baseUrl)/chats/delivered") else {
      completion(-1)
      return
    }
    var body: [String: Any] = [
      "chat_head_id": chatId,
      "chat_id": chatId,
      "chatId": chatId
    ]
    if let messageId = messageId, messageId > 0 {
      body["message_id"] = messageId
    }
    guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
      completion(-1)
      return
    }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = 5
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    request.httpBody = bodyData

    URLSession.shared.dataTask(with: request) { _, response, _ in
      let code = (response as? HTTPURLResponse)?.statusCode ?? -1
      print("[Push iOS] Background didReceiveRemoteNotification ACK status=\(code) chatId=\(chatId)")
      completion(code)
    }.resume()
  }

  private func refreshTokenWithDeviceKey(
    baseUrl: String,
    deviceKey: String,
    completion: @escaping (String?) -> Void
  ) {
    guard let url = URL(string: "\(baseUrl)/auth/device-login"),
          let bodyData = try? JSONSerialization.data(withJSONObject: ["device_key": deviceKey]) else {
      completion(nil)
      return
    }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = 5
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.httpBody = bodyData

    URLSession.shared.dataTask(with: request) { data, response, _ in
      let code = (response as? HTTPURLResponse)?.statusCode ?? -1
      guard (code == 200 || code == 201),
            let data = data,
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        completion(nil)
        return
      }
      let payload = (json["data"] as? [String: Any]) ?? json
      if let newToken = (payload["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
         !newToken.isEmpty {
        UserDefaults(suiteName: AppDelegate.appGroupSuite)?.set(newToken, forKey: "auth_token")
        KeychainHelper.saveValue(newToken, account: "token")
        print("[Push iOS] Silently refreshed auth token via device-login")
        completion(newToken)
        return
      }
      completion(nil)
    }.resume()
  }

  @available(iOS 13.0, *)
  private func scheduleDeliverySyncIfNeeded() {
    let sharedDefaults = UserDefaults(suiteName: AppDelegate.appGroupSuite)
    let token = sharedDefaults?.string(forKey: "auth_token") ?? KeychainHelper.loadValue(account: "token")
    let deviceKey = KeychainHelper.loadValue(account: "device_key") ?? KeychainHelper.load()
    guard (token != nil && !token!.isEmpty) || (deviceKey != nil && !deviceKey!.isEmpty) else {
      return
    }
    let request = BGAppRefreshTaskRequest(identifier: AppDelegate.deliverySyncTaskIdentifier)
    request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
    do {
      try BGTaskScheduler.shared.submit(request)
    } catch {
      print("[Push iOS] BGTaskScheduler submit error: \(error.localizedDescription)")
    }
  }

  @available(iOS 13.0, *)
  private func handleDeliverySyncTask(_ task: BGAppRefreshTask) {
    scheduleDeliverySyncIfNeeded()
    var activeDataTask: URLSessionDataTask?
    let workGroup = DispatchGroup()
    var expired = false

    task.expirationHandler = {
      expired = true
      activeDataTask?.cancel()
    }

    syncChatsDeliveryRest(
      onTaskCreated: { dataTask in
        activeDataTask = dataTask
      },
      isCancelled: { expired },
      group: workGroup
    ) { success in
      task.setTaskCompleted(success: success && !expired)
    }
  }

  private func syncChatsDeliveryRest(
    onTaskCreated: @escaping (URLSessionDataTask) -> Void,
    isCancelled: @escaping () -> Bool,
    group: DispatchGroup,
    completion: @escaping (Bool) -> Void
  ) {
    let sharedDefaults = UserDefaults(suiteName: AppDelegate.appGroupSuite)
    let baseUrl = (sharedDefaults?.string(forKey: "base_url") ?? "https://synqerp.com/calculatorchat/api")
      .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    let token = sharedDefaults?.string(forKey: "auth_token") ?? KeychainHelper.loadValue(account: "token")
    let deviceKey = KeychainHelper.loadValue(account: "device_key") ?? KeychainHelper.load()
    var currentUserId = AppDelegate.currentUserId ?? sharedDefaults?.string(forKey: "current_user_id")
    if (currentUserId == nil || currentUserId!.isEmpty),
       let cachedUserJson = KeychainHelper.loadValue(account: "cached_user"),
       let cachedData = cachedUserJson.data(using: .utf8),
       let cachedObj = try? JSONSerialization.jsonObject(with: cachedData) as? [String: Any],
       let cachedId = AppDelegate.parseIntValue(cachedObj["id"]) {
      currentUserId = "\(cachedId)"
    }

    func runFetch(with authToken: String, allowRefresh: Bool) {
      guard !isCancelled(),
            let url = URL(string: "\(baseUrl)/chats?page=1&limit=30") else {
        completion(false)
        return
      }
      var request = URLRequest(url: url)
      request.httpMethod = "GET"
      request.timeoutInterval = 8
      request.setValue("application/json", forHTTPHeaderField: "Accept")
      request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")

      let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
        guard !isCancelled() else {
          completion(false)
          return
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? -1
        if code == 401, allowRefresh, let dk = deviceKey, !dk.isEmpty {
          self?.refreshTokenWithDeviceKey(baseUrl: baseUrl, deviceKey: dk) { newToken in
            guard let refreshed = newToken, !refreshed.isEmpty else {
              completion(false)
              return
            }
            runFetch(with: refreshed, allowRefresh: false)
          }
          return
        }
        guard code == 200, let data = data,
              let chats = AppDelegate.extractChatArray(from: data) else {
          completion(code == 200)
          return
        }

        for chat in chats {
          guard !isCancelled(),
                let chatId = AppDelegate.parseIntValue(chat["id"] ?? chat["chat_head_id"] ?? chat["chatHeadId"]),
                chatId > 0 else {
            continue
          }
          let hasUndelivered = AppDelegate.parseOptionalBool(
            chat["has_undelivered_incoming"] ?? chat["hasUndeliveredIncoming"]
          ) ?? false
          let unreadCount = AppDelegate.parseIntValue(
            chat["unread_count"] ?? chat["unreadCount"] ?? chat["unread"]
          ) ?? 0
          let lastMsg = (chat["last_message"] as? [String: Any])
            ?? (chat["lastMessage"] as? [String: Any])
          let lastSenderId = AppDelegate.parseIntValue(
            lastMsg?["sender_id"] ?? lastMsg?["senderId"] ?? chat["last_message_sender_id"]
          )
          let lastDelivered = AppDelegate.parseOptionalBool(
            lastMsg?["is_delivered"] ?? lastMsg?["isDelivered"] ?? chat["last_message_is_delivered"]
          )
          let lastRead = AppDelegate.parseOptionalBool(
            lastMsg?["is_read"] ?? lastMsg?["isRead"] ?? chat["last_message_is_read"]
          )
          let lastStatus = (lastMsg?["status"] as? String ?? chat["last_message_status"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
          let isIncomingLast = lastSenderId != nil &&
            currentUserId != nil &&
            "\(lastSenderId!)" != currentUserId!
          let isLastPending = isIncomingLast &&
            (lastDelivered == false || (lastDelivered == nil && lastRead != true && lastStatus == "sent"))

          if hasUndelivered || unreadCount > 0 || isLastPending {
            let msgId = hasUndelivered
              ? nil
              : AppDelegate.parseIntValue(lastMsg?["id"] ?? chat["last_message_id"] ?? chat["lastMessageId"])
            group.enter()
            self?.postDeliveryAck(
              baseUrl: baseUrl,
              token: authToken,
              chatId: chatId,
              messageId: msgId
            ) { _ in
              group.leave()
            }
          }
        }
        group.notify(queue: .global(qos: .utility)) {
          completion(true)
        }
      }
      onTaskCreated(task)
      task.resume()
    }

    if let activeToken = token, !activeToken.isEmpty {
      runFetch(with: activeToken, allowRefresh: true)
    } else if let dk = deviceKey, !dk.isEmpty {
      refreshTokenWithDeviceKey(baseUrl: baseUrl, deviceKey: dk) { newToken in
        guard let refreshed = newToken, !refreshed.isEmpty else {
          completion(false)
          return
        }
        runFetch(with: refreshed, allowRefresh: false)
      }
    } else {
      completion(false)
    }
  }

  private static func parseIntValue(_ raw: Any?) -> Int? {
    if let i = raw as? Int { return i }
    if let n = raw as? NSNumber { return n.intValue }
    if let s = raw as? String {
      return Int(s.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    return nil
  }

  private static func parseOptionalBool(_ raw: Any?) -> Bool? {
    if let b = raw as? Bool { return b }
    if let n = raw as? NSNumber { return n.intValue != 0 }
    if let s = raw as? String {
      let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if lower == "true" || lower == "1" { return true }
      if lower == "false" || lower == "0" { return false }
    }
    return nil
  }

  private static func extractChatArray(from data: Foundation.Data) -> [[String: Any]]? {
    guard let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
    if let arr = obj as? [[String: Any]] {
      return arr
    }
    if let dict = obj as? [String: Any] {
      if let dataArr = dict["data"] as? [[String: Any]] {
        return dataArr
      }
      if let dataDict = dict["data"] as? [String: Any],
         let chats = dataDict["chats"] as? [[String: Any]] {
        return chats
      }
      if let chats = dict["chats"] as? [[String: Any]] {
        return chats
      }
    }
    return nil
  }

  static func setupSecurityChannel(with messenger: FlutterBinaryMessenger) {
    let securityChannel = FlutterMethodChannel(
      name: "com.shis.securecalc/security",
      binaryMessenger: messenger
    )

    securityChannel.setMethodCallHandler { call, result in
      switch call.method {
      case "getSystemDeviceId":
        if let persistentId = KeychainHelper.load(), persistentId.count >= 16 {
          KeychainHelper.saveValue(persistentId, account: "device_key")
          result(persistentId)
          return
        }

        if let secureDeviceKey = KeychainHelper.loadValue(account: "device_key"), secureDeviceKey.count >= 16 {
          KeychainHelper.save(secureDeviceKey)
          result(secureDeviceKey)
          return
        }

        let randomHex = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let deviceId = "ios_\(randomHex)"
        KeychainHelper.save(deviceId)
        KeychainHelper.saveValue(deviceId, account: "device_key")
        result(deviceId)

      case "secureStorageGet":
        if let args = call.arguments as? [String: Any], let key = args["key"] as? String, !key.isEmpty {
          result(KeychainHelper.loadValue(account: key))
        } else {
          result(nil)
        }

      case "secureStorageSet":
        if let args = call.arguments as? [String: Any],
           let key = args["key"] as? String, !key.isEmpty,
           let value = args["value"] as? String {
          KeychainHelper.saveValue(value, account: key)
          result(true)
        } else {
          result(FlutterError(code: "INVALID_ARGS", message: "Key and value required", details: nil))
        }

      case "secureStorageRemove":
        if let args = call.arguments as? [String: Any], let key = args["key"] as? String, !key.isEmpty {
          KeychainHelper.removeValue(account: key)
        }
        result(true)

      case "secureStorageClearKeys":
        if let args = call.arguments as? [String: Any], let keys = args["keys"] as? [String] {
          for key in keys {
            KeychainHelper.removeValue(account: key)
          }
        }
        result(true)

      case "setSecureFlag":
        result(true)

      case "setKeepScreenOn":
        let enable: Bool
        if let args = call.arguments as? [String: Any], let e = args["enable"] as? Bool {
          enable = e
        } else if let e = call.arguments as? Bool {
          enable = e
        } else {
          enable = true
        }
        DispatchQueue.main.async {
          UIApplication.shared.isIdleTimerDisabled = enable
        }
        print("[Native iOS] setKeepScreenOn updated to: \(enable)")
        result(true)

      case "updateActiveChatId":
        if let args = call.arguments as? [String: Any], let id = args["activeChatId"] as? String {
          AppDelegate.activeChatId = id.isEmpty ? nil : id
        } else if let id = call.arguments as? String {
          AppDelegate.activeChatId = id.isEmpty ? nil : id
        } else {
          AppDelegate.activeChatId = nil
        }
        let sharedDefaultsChat = UserDefaults(suiteName: AppDelegate.appGroupSuite)
        if let active = AppDelegate.activeChatId {
          sharedDefaultsChat?.set(active, forKey: "active_chat_id")
        } else {
          sharedDefaultsChat?.removeObject(forKey: "active_chat_id")
        }
        print("[Push iOS] Native activeChatId updated to: \(AppDelegate.activeChatId ?? "nil")")
        result(true)

      case "updateCurrentUserId":
        if let args = call.arguments as? [String: Any], let id = args["currentUserId"] as? String {
          AppDelegate.currentUserId = id.isEmpty ? nil : id
        } else if let id = call.arguments as? String {
          AppDelegate.currentUserId = id.isEmpty ? nil : id
        } else {
          AppDelegate.currentUserId = nil
        }
        let sharedDefaultsUser = UserDefaults(suiteName: AppDelegate.appGroupSuite)
        if let userId = AppDelegate.currentUserId {
          sharedDefaultsUser?.set(userId, forKey: "current_user_id")
        } else {
          sharedDefaultsUser?.removeObject(forKey: "current_user_id")
        }
        print("[Push iOS] Native currentUserId updated to: \(AppDelegate.currentUserId ?? "nil")")
        result(true)

      case "updateNativeSession":
        let sharedDefaults = UserDefaults(suiteName: AppDelegate.appGroupSuite)
        if let args = call.arguments as? [String: Any] {
          if let token = args["authToken"] as? String, !token.isEmpty {
            sharedDefaults?.set(token, forKey: "auth_token")
          } else {
            sharedDefaults?.removeObject(forKey: "auth_token")
          }
          if let userId = args["currentUserId"] as? String, !userId.isEmpty {
            AppDelegate.currentUserId = userId
            sharedDefaults?.set(userId, forKey: "current_user_id")
          } else {
            AppDelegate.currentUserId = nil
            sharedDefaults?.removeObject(forKey: "current_user_id")
          }
          if let baseUrl = args["baseUrl"] as? String, !baseUrl.isEmpty {
            sharedDefaults?.set(baseUrl, forKey: "base_url")
          }
        }
        print("[Push iOS] Native App Group session updated (userId: \(AppDelegate.currentUserId ?? "nil"))")
        result(true)

      case "updateBadgeCount":
        let count: Int
        if let args = call.arguments as? [String: Any], let c = args["count"] as? Int {
          count = c
        } else if let c = call.arguments as? Int {
          count = c
        } else {
          count = 0
        }
        DispatchQueue.main.async {
          if #available(iOS 16.0, *) {
            UNUserNotificationCenter.current().setBadgeCount(count) { error in
              if let error = error {
                print("[Push iOS] Failed to set badge count: \(error.localizedDescription)")
              }
            }
          } else {
            UIApplication.shared.applicationIconBadgeNumber = count
          }
        }
        print("[Push iOS] Native badge updated to: \(count)")
        result(true)

      case "clearAllNotifications":
        DispatchQueue.main.async {
          UNUserNotificationCenter.current().removeAllDeliveredNotifications()
          UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
          if #available(iOS 16.0, *) {
            UNUserNotificationCenter.current().setBadgeCount(0) { error in
              if let error = error {
                print("[Push iOS] Failed to set badge count: \(error.localizedDescription)")
              }
            }
          } else {
            UIApplication.shared.applicationIconBadgeNumber = 0
          }
        }
        print("[Push iOS] Native cleared all delivered notifications and badge.")
        result(true)

      case "getApnsEnvironment":
        result(AppDelegate.apnsEnvironment())

      case "getVoipToken":
        let token = UserDefaults.standard.string(forKey: "DevicePushTokenVoIP")
        result((token != nil && !token!.isEmpty) ? token : nil)

      case "getNotificationStatus":
        UNUserNotificationCenter.current().getNotificationSettings { settings in
          let statusStr: String
          let enabled: Bool
          switch settings.authorizationStatus {
          case .authorized:
            statusStr = "authorized"
            enabled = true
          case .provisional:
            statusStr = "provisional"
            enabled = true
          case .ephemeral:
            statusStr = "ephemeral"
            enabled = true
          case .denied:
            statusStr = "denied"
            enabled = false
          case .notDetermined:
            statusStr = "notDetermined"
            enabled = false
          @unknown default:
            statusStr = "unknown"
            enabled = false
          }
          DispatchQueue.main.async {
            result([
              "notificationsEnabled": enabled,
              "authorizationStatus": statusStr,
              "callChannelEnabled": true,
              "canUseFullScreenIntent": true,
              "canDrawOverlays": true
            ])
          }
        }

      case "openNotificationSettings":
        DispatchQueue.main.async {
          let urlStr: String
          if #available(iOS 16.0, *) {
            urlStr = UIApplication.openNotificationSettingsURLString
          } else {
            urlStr = UIApplication.openSettingsURLString
          }
          if let url = URL(string: urlStr), UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
          }
        }
        result(true)

      case "consumePendingAcceptedCall":
        if let appDelegate = UIApplication.shared.delegate as? AppDelegate,
           let pending = appDelegate.pendingAcceptedFallbackCall {
          appDelegate.pendingAcceptedFallbackCall = nil
          result(pending)
        } else {
          result(nil)
        }

      case "setFallbackCallConnected":
        let rawId = (call.arguments as? [String: Any])?["callId"]
        let callId = (rawId as? Int) ?? Int("\(rawId ?? "")")
        if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
          appDelegate.setFallbackCallConnected(callId: callId)
        }
        result(true)

      case "setFallbackCallHold":
        let args = call.arguments as? [String: Any]
        let rawId = args?["callId"]
        let callId = (rawId as? Int) ?? Int("\(rawId ?? "")")
        let isOnHold = (args?["isOnHold"] as? Bool) ?? false
        if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
          appDelegate.setFallbackCallHold(callId: callId, isOnHold: isOnHold)
        }
        result(true)

      case "endFallbackCall":
        let rawId = (call.arguments as? [String: Any])?["callId"]
        let callId = (rawId as? Int) ?? Int("\(rawId ?? "")")
        if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
          appDelegate.endFallbackCall(callId: callId)
        }
        result(true)

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  static func apnsEnvironment() -> String {
    if let provisionPath = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision"),
       let data = try? Foundation.Data(contentsOf: URL(fileURLWithPath: provisionPath)),
       let content = String(data: data, encoding: .isoLatin1),
       let keyRange = content.range(of: "<key>aps-environment</key>") {
      let afterKey = content[keyRange.upperBound...]
      let nextKeyLoc = afterKey.range(of: "<key>")?.lowerBound ?? afterKey.endIndex
      if let devRange = afterKey.range(of: "<string>development</string>"),
         devRange.lowerBound < nextKeyLoc {
        return "sandbox"
      }
      if let prodRange = afterKey.range(of: "<string>production</string>"),
         prodRange.lowerBound < nextKeyLoc {
        return "production"
      }
    }
    #if DEBUG
    return "sandbox"
    #else
    return "production"
    #endif
  }

  static func setupAudioChannel(with messenger: FlutterBinaryMessenger) {
    AudioRouteManager.shared.attach(messenger: messenger)
  }

  static func setupCameraChannel(with messenger: FlutterBinaryMessenger) {
    CameraDeviceHelper.shared.attach(messenger: messenger)
  }

  static private func getDeviceModel() -> String {
    var systemInfo = utsname()
    uname(&systemInfo)

    let machineMirror = Mirror(reflecting: systemInfo.machine)
    let identifier = machineMirror.children.reduce("") { result, element in
      guard let value = element.value as? Int8, value != 0 else { return result }
      return result + String(UnicodeScalar(UInt8(value)))
    }

    return identifier.isEmpty ? UIDevice.current.model : identifier
  }
}
