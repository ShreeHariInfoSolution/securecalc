import Flutter
import UIKit
import Security
import UserNotifications
import FirebaseCore
import FirebaseMessaging
import AVFoundation
import WebRTC
import CallKit
import flutter_callkit_incoming

// MARK: - Keychain Helper

class KeychainHelper {
  static let service = "com.shis.securecalc.device_id"
  static let account = "hardware_device_id"

  static func save(_ value: String) {
    guard let data = value.data(using: .utf8) else { return }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account
    ]
    SecItemDelete(query as CFDictionary)

    var saveQuery = query
    saveQuery[kSecValueData as String] = data
    saveQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

    SecItemAdd(saveQuery as CFDictionary, nil)
  }

  static func load() -> String? {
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
       let id = String(data: data, encoding: .utf8),
       !id.isEmpty {
      return id
    }
    return nil
  }
}

// MARK: - App Delegate

@main
@objc class AppDelegate: FlutterAppDelegate, CallkitIncomingAppDelegate {

  static let appGroupSuite = "group.com.shis.securecalc"
  static var activeChatId: String? = nil
  static var currentUserId: String? = nil

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let rtcAudio = RTCAudioSession.sharedInstance()
    rtcAudio.useManualAudio = true
    rtcAudio.isAudioEnabled = false

    FirebaseApp.configure()
    GeneratedPluginRegistrant.register(with: self)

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

    if let registrar = self.registrar(forPlugin: "LiquidGlassTabBarPlugin") {
      let factory = LiquidGlassTabBarFactory(messenger: registrar.messenger())
      registrar.register(factory, withId: "com.shis.securecalc/liquid_glass_tab_bar")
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
    let rtc = RTCAudioSession.sharedInstance()
    rtc.audioSessionDidActivate(audioSession)
    rtc.isAudioEnabled = true
    AudioRouteManager.shared.reapply()     // re-apply route once the session is really live
  }

  func didDeactivateAudioSession(_ audioSession: AVAudioSession) {
    let rtc = RTCAudioSession.sharedInstance()
    rtc.audioSessionDidDeactivate(audioSession)
    rtc.isAudioEnabled = false
  }

  func onAccept(_ call: Call, _ action: CXAnswerCallAction) { action.fulfill() }
  func onDecline(_ call: Call, _ action: CXEndCallAction) { action.fulfill() }
  func onEnd(_ call: Call, _ action: CXEndCallAction) { action.fulfill() }
  func onTimeOut(_ call: Call) {}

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
          return str
        }
        if let num = value as? NSNumber {
          return num.stringValue
        }
      }
    }
    if let nestedData = dict["data"] as? [AnyHashable: Any] {
      for key in keys {
        if let value = nestedData[key] {
          if let str = value as? String, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return str
          }
          if let num = value as? NSNumber {
            return num.stringValue
          }
        }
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
        if let persistentId = KeychainHelper.load() {
          result(persistentId)
          return
        }

        let vendorId = UIDevice.current.identifierForVendor?.uuidString
          .replacingOccurrences(of: "-", with: "")
          .lowercased() ?? ""

        let manufacturer = "apple"
        let model = AppDelegate.getDeviceModel()
          .lowercased()
          .replacingOccurrences(of: " ", with: "")

        let hardwareId = !vendorId.isEmpty ? "\(manufacturer)\(model)_\(vendorId)" : "\(manufacturer)\(model)"

        if !hardwareId.isEmpty {
          KeychainHelper.save(hardwareId)
        }

        result(hardwareId)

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

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  static func setupAudioChannel(with messenger: FlutterBinaryMessenger) {
    AudioRouteManager.shared.attach(messenger: messenger)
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
