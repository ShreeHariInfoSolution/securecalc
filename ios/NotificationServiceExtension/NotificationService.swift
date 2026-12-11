import Foundation
import UserNotifications

final class NotificationService: UNNotificationServiceExtension {

  private static let appGroupSuite = "group.com.shis.securecalc"
  private static let defaultBaseUrl = "https://synqerp.com/calculatorchat/api"

  private let lock = NSLock()
  private var hasFinished = false
  private var contentHandler: ((UNNotificationContent) -> Void)?
  private var bestAttemptContent: UNMutableNotificationContent?
  private var activeTask: URLSessionDataTask?

  override func didReceive(
    _ request: UNNotificationRequest,
    withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
  ) {
    self.contentHandler = contentHandler
    self.bestAttemptContent = (request.content.mutableCopy() as? UNMutableNotificationContent)

    guard let bestAttemptContent = self.bestAttemptContent else {
      finish(with: request.content)
      return
    }

    let userInfo = request.content.userInfo

    // Skip call signaling notifications
    let pushType = extractString(from: userInfo, keys: ["type"])?.lowercased()
    let status = extractString(from: userInfo, keys: ["status"])?.lowercased()
    let callId = extractInt(from: userInfo, keys: ["call_id", "callId"])
    let isCallEvent = pushType == "incoming_call" ||
      pushType == "call" ||
      pushType == "call_ended" ||
      (callId != nil && callId! > 0) ||
      (status != nil && ["ringing", "calling", "incoming", "ended", "cancelled", "rejected", "missed", "busy"].contains(status!))

    if isCallEvent {
      finish(with: bestAttemptContent)
      return
    }

    guard let chatId = extractInt(
      from: userInfo,
      keys: ["chat_head_id", "chat_id", "chatId", "chatHeadId", "id"]
    ) else {
      finish(with: bestAttemptContent)
      return
    }

    let senderId = extractString(
      from: userInfo,
      keys: ["sender_id", "senderId", "sender_user_id", "from_id", "fromId", "user_id", "userId"]
    )
    let messageId = extractInt(
      from: userInfo,
      keys: ["message_id", "messageId", "msg_id", "msgId"]
    )

    let sharedDefaults = UserDefaults(suiteName: NotificationService.appGroupSuite)
    let authToken = sharedDefaults?.string(forKey: "auth_token")
    let currentUserId = sharedDefaults?.string(forKey: "current_user_id")
    let baseUrl = (sharedDefaults?.string(forKey: "base_url") ?? NotificationService.defaultBaseUrl)
      .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

    if let currentUserId = currentUserId, !currentUserId.isEmpty,
       let senderId = senderId, !senderId.isEmpty,
       currentUserId == senderId {
      // Self-sent message notification: silence & skip delivery ACK
      bestAttemptContent.sound = nil
      finish(with: bestAttemptContent)
      return
    }

    let silentFlag = extractString(from: userInfo, keys: ["silent", "muted", "chat_muted"])?.lowercased()
    if silentFlag == "true" || silentFlag == "1" {
      bestAttemptContent.sound = nil
    }

    guard let token = authToken, !token.isEmpty,
          let url = URL(string: "\(baseUrl)/chats/delivered") else {
      finish(with: bestAttemptContent)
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
      finish(with: bestAttemptContent)
      return
    }

    var urlRequest = URLRequest(url: url)
    urlRequest.httpMethod = "POST"
    urlRequest.timeoutInterval = 8
    urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
    urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
    urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    urlRequest.httpBody = bodyData

    let task = URLSession.shared.dataTask(with: urlRequest) { [weak self] _, _, _ in
      self?.finish(with: bestAttemptContent)
    }
    self.activeTask = task
    task.resume()
  }

  override func serviceExtensionTimeWillExpire() {
    activeTask?.cancel()
    if let content = bestAttemptContent {
      finish(with: content)
    }
  }

  private func finish(with content: UNNotificationContent) {
    lock.lock()
    defer { lock.unlock() }
    guard !hasFinished else { return }
    hasFinished = true
    contentHandler?(content)
    contentHandler = nil
  }

  private func extractInt(from dict: [AnyHashable: Any], keys: [String]) -> Int? {
    guard let str = extractString(from: dict, keys: keys),
          let val = Int(str),
          val > 0 else {
      return nil
    }
    return val
  }

  private func extractString(from dict: [AnyHashable: Any], keys: [String]) -> String? {
    for key in keys {
      if let value = dict[key] {
        if let str = value as? String {
          let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
          if !trimmed.isEmpty && trimmed != "null" {
            return trimmed
          }
        } else if let num = value as? NSNumber {
          return num.stringValue
        }
      }
    }

    for nestedKey in ["data", "payload", "message"] {
      if let nestedDict = dict[nestedKey] as? [AnyHashable: Any] {
        if let found = extractString(from: nestedDict, keys: keys) {
          return found
        }
      } else if let nestedStr = dict[nestedKey] as? String,
                nestedStr.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{"),
                let data = nestedStr.data(using: .utf8),
                let parsed = try? JSONSerialization.jsonObject(with: data) as? [AnyHashable: Any] {
        if let found = extractString(from: parsed, keys: keys) {
          return found
        }
      }
    }
    return nil
  }
}
