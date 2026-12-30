import Foundation
import AVFoundation
import UIKit
import Flutter
import WebRTC
import AVKit
import MediaPlayer
import CallKit

/// Single owner of iOS call audio routing & CallKit/interruption hold recovery.
/// - Keeps Bluetooth (.allowBluetooth and .allowBluetoothA2DP) enabled in AVAudioSession
///   so connected headphones (HFP/A2DP/wired) work seamlessly for both voice and video calls.
/// - Video calls default to Headphones when connected, otherwise built-in Speaker (never Earpiece).
/// - Voice calls default to Headphones when connected, otherwise Earpiece.
/// - Tracks CallKit holds & AVAudioSession interruptions from normal/other-app calls and
///   cleanly restores the audio route and WebRTC session on unhold.
final class AudioRouteManager: NSObject, RTCAudioSessionDelegate, CXCallObserverDelegate {
  static let shared = AudioRouteManager()
  private override init() { super.init() }

  private enum Choice: Equatable {
    case auto
    case speaker
    case earpiece
    case bluetooth
  }

  private var channel: FlutterMethodChannel?
  private var observing = false
  private let callObserver = CXCallObserver()

  private var choice: Choice = .auto
  private var userExplicitChoice: Choice? = nil
  private var pendingTarget: Choice? = nil
  private var isVideo = false
  private var active = false
  private var isApplying = false
  private var currentCallUuid: UUID? = nil

  private var isCallOnHold = false
  private var heldByCallKitAction = false
  private var heldByConnectedExternalCall = false
  private var isInterrupted = false

  private var lastActiveHeadsetName: String?
  private var lastActiveHeadsetUid: String?
  private var lastKnownHeadsetConnected = false
  private var reassertWorkItems: [DispatchWorkItem] = []
  private var speakerReassertWorkItems: [DispatchWorkItem] = []

  private var rtc: RTCAudioSession { RTCAudioSession.sharedInstance() }
  private var session: AVAudioSession { rtc.session }

  private let headsetInputTypes: [AVAudioSession.Port] = [
    .bluetoothHFP, .bluetoothLE, .headsetMic, .usbAudio, .carAudio
  ]
  private let headsetOutputTypes: [AVAudioSession.Port] = [
    .bluetoothHFP, .bluetoothA2DP, .bluetoothLE, .headphones, .usbAudio, .carAudio, .airPlay
  ]

  private let baseCategoryOptions: AVAudioSession.CategoryOptions = [
    .allowBluetooth,
    .allowBluetoothA2DP,
    .allowAirPlay
  ]

  // MARK: - Work Items Management

  private func cancelReassertions() {
    reassertWorkItems.forEach { $0.cancel() }
    reassertWorkItems.removeAll()
  }

  private func cancelSpeakerReassertions() {
    speakerReassertWorkItems.forEach { $0.cancel() }
    speakerReassertWorkItems.removeAll()
  }

  private func scheduleBluetoothReassertion() {
    cancelReassertions()
    cancelSpeakerReassertions()

    self.apply()

    let delays = [0.15, 0.35, 0.7, 1.2]
    for delay in delays {
      let item = DispatchWorkItem { [weak self] in
        guard let self = self, self.active, !self.isCallOnHold, self.choice == .bluetooth else { return }
        let currentOut = self.session.currentRoute.outputs.first
        if let out = currentOut, self.headsetOutputTypes.contains(out.portType) {
          self.lastActiveHeadsetName = out.portName
          self.lastActiveHeadsetUid = out.uid
          self.emit()
          return
        }
        print("[AudioRoute] Reasserting bluetooth after \(delay)s delay (current output: \(currentOut?.portName ?? "none"))")
        self.apply()
        self.emit()
      }
      reassertWorkItems.append(item)
      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
  }

  private func scheduleSpeakerReassertion() {
    cancelSpeakerReassertions()

    let delays = [0.15, 0.4, 0.85]
    for delay in delays {
      let item = DispatchWorkItem { [weak self] in
        guard let self = self,
              self.active,
              !self.isCallOnHold,
              self.isVideo,
              self.choice == .speaker else { return }
        if self.hasConnectedHeadset() && self.userExplicitChoice != .speaker {
          self.choice = .bluetooth
          self.scheduleBluetoothReassertion()
          return
        }
        let currentOut = self.session.currentRoute.outputs.first
        if currentOut?.portType == .builtInSpeaker {
          self.emit()
          return
        }
        print("[AudioRoute] Reasserting speaker for video call after \(delay)s (current: \(currentOut?.portName ?? "none"))")
        self.apply()
        self.emit()
      }
      speakerReassertWorkItems.append(item)
      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
  }

  private func formatCallUuid(_ rawCallId: Any?) -> UUID? {
    guard let raw = rawCallId else { return nil }
    let str = "\(raw)".trimmingCharacters(in: .whitespacesAndNewlines)
    if let exact = UUID(uuidString: str) { return exact }
    guard let num = Int(str), num > 0 else { return nil }
    let hex = String(format: "%012llx", UInt64(num))
    let safeHex = hex.count > 12 ? String(hex.suffix(12)) : hex
    return UUID(uuidString: "00000000-0000-0000-0000-\(safeHex)")
  }

  // MARK: - Channel

  func attach(messenger: FlutterBinaryMessenger) {
    print("[AudioRoute] manager v15 (video speaker lock, headset tracking & CallKit hold/unhold) loaded")
    let ch = FlutterMethodChannel(name: "com.shis.securecalc/audio", binaryMessenger: messenger)
    channel = ch

    if !observing {
      rtc.add(self)
      callObserver.setDelegate(self, queue: DispatchQueue.main)
      let nc = NotificationCenter.default
      nc.addObserver(self, selector: #selector(routeChanged(_:)),
        name: AVAudioSession.routeChangeNotification, object: nil)
      nc.addObserver(self, selector: #selector(interrupted(_:)),
        name: AVAudioSession.interruptionNotification, object: nil)
      observing = true
    }

    ch.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(FlutterMethodNotImplemented); return }
      let args = call.arguments as? [String: Any] ?? [:]

      switch call.method {
      case "configureCall":
        self.isVideo = (args["callType"] as? String) == "video"
        self.currentCallUuid = self.formatCallUuid(args["callId"])
        self.active = true
        self.userExplicitChoice = nil
        self.pendingTarget = nil
        self.isCallOnHold = false
        self.heldByCallKitAction = false
        self.heldByConnectedExternalCall = false
        self.isInterrupted = false
        self.cancelReassertions()
        self.cancelSpeakerReassertions()

        // Ensure .playAndRecord with Bluetooth options is active BEFORE probing availableInputs
        let mode: AVAudioSession.Mode = self.isVideo ? .videoChat : .voiceChat
        self.rtc.lockForConfiguration()
        try? self.session.setCategory(.playAndRecord, mode: mode, options: self.baseCategoryOptions)
        try? self.session.setActive(true)
        self.rtc.unlockForConfiguration()

        self.lastKnownHeadsetConnected = self.refreshHeadsetDetection()

        // Connected headphones ALWAYS take priority; otherwise video -> speaker, voice -> earpiece.
        self.choice = self.lastKnownHeadsetConnected ? .bluetooth : (self.isVideo ? .speaker : .earpiece)
        self.apply()
        if self.choice == .bluetooth {
          self.scheduleBluetoothReassertion()
        } else if self.isVideo && self.choice == .speaker {
          self.scheduleSpeakerReassertion()
        }
        result(self.state())

      case "setAudioRoute":
        let routeStr = args["route"] as? String ?? ""
        let portUid = args["portUid"] as? String ?? ""
        let name = args["name"] as? String ?? ""
        print("[AudioRoute] setAudioRoute requested: route=\(routeStr), name=\(name), portUid=\(portUid)")

        self.cancelReassertions()
        self.cancelSpeakerReassertions()
        let newChoice: Choice
        switch routeStr {
        case "speaker":
          newChoice = .speaker
          self.userExplicitChoice = .speaker
        case "earpiece":
          if self.isVideo {
            newChoice = .speaker
            self.userExplicitChoice = .speaker
          } else {
            newChoice = .earpiece
            self.userExplicitChoice = .earpiece
          }
        case "bluetooth":
          newChoice = .bluetooth
          self.userExplicitChoice = .bluetooth
          if !name.isEmpty { self.lastActiveHeadsetName = name }
          if !portUid.isEmpty { self.lastActiveHeadsetUid = portUid }
          self.lastKnownHeadsetConnected = true
        default:
          newChoice = self.hasConnectedHeadset() ? .bluetooth : (self.isVideo ? .speaker : .earpiece)
        }

        self.pendingTarget = newChoice
        self.choice = newChoice
        self.apply()
        if newChoice == .bluetooth {
          self.scheduleBluetoothReassertion()
        } else if self.isVideo && newChoice == .speaker {
          self.scheduleSpeakerReassertion()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
          self?.emit()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
          self?.pendingTarget = nil
          self?.emit()
        }

        result(self.state())

      case "ensureAudioEnabled":
        if !self.isCallOnHold && !self.rtc.isAudioEnabled {
          self.rtc.isAudioEnabled = true
        }
        result(true)

      case "setCallType":
        let video = (args["isVideo"] as? Bool) ?? ((args["callType"] as? String) == "video")
        let upgraded = video && !self.isVideo
        self.isVideo = video
        if upgraded && (self.choice == .earpiece || (self.userExplicitChoice == nil && !self.hasConnectedHeadset())) {
          self.choice = self.hasConnectedHeadset() ? .bluetooth : .speaker
        }
        self.apply()
        if self.isVideo && self.choice == .speaker {
          self.scheduleSpeakerReassertion()
        }
        result(self.state())

      case "reapplyRoute":
        print("[AudioRoute] reapplyRoute called, keeping active choice=\(self.choice), onHold=\(self.isCallOnHold)")
        guard !self.isCallOnHold else {
          result(self.state())
          return
        }
        let hasHead = self.refreshHeadsetDetection()
        if self.choice == .bluetooth || (hasHead && self.userExplicitChoice == nil) {
          self.choice = .bluetooth
          self.scheduleBluetoothReassertion()
        } else {
          if self.isVideo && self.choice == .earpiece {
            self.choice = .speaker
          }
          self.apply()
          if self.isVideo && self.choice == .speaker {
            self.scheduleSpeakerReassertion()
          }
        }
        result(self.state())

      case "unholdCall":
        print("[AudioRoute] unholdCall requested from Flutter")
        self.unholdAndReapply(notifyFlutter: false)
        result(self.state())

      case "setHold":
        let onHold = (args["isOnHold"] as? Bool) ?? false
        if onHold {
          self.enterHoldState(fromCallKit: false, notifyFlutter: false)
        } else {
          self.unholdAndReapply(notifyFlutter: false)
        }
        result(self.state())

      case "getAudioRouteInfo":
        result(self.state())

      case "showRoutePicker":
        self.showSystemRoutePicker()
        result(true)

      case "endCall":
        self.active = false
        self.choice = .auto
        self.userExplicitChoice = nil
        self.pendingTarget = nil
        self.currentCallUuid = nil
        self.isVideo = false
        self.isCallOnHold = false
        self.heldByCallKitAction = false
        self.heldByConnectedExternalCall = false
        self.isInterrupted = false
        self.lastKnownHeadsetConnected = false
        self.lastActiveHeadsetName = nil
        self.lastActiveHeadsetUid = nil
        self.cancelReassertions()
        self.cancelSpeakerReassertions()
        self.rtc.lockForConfiguration()
        self.rtc.isAudioEnabled = false
        try? self.rtc.overrideOutputAudioPort(.none)
        try? self.session.overrideOutputAudioPort(.none)
        try? self.session.setPreferredInput(nil)
        try? self.session.setActive(false, options: .notifyOthersOnDeactivation)
        self.rtc.unlockForConfiguration()
        UIDevice.current.isProximityMonitoringEnabled = false
        result(self.state())

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: - Hold & Interruption Management

  private func hasOtherActiveSystemCall(connectedOnly: Bool = false) -> Bool {
    return callObserver.calls.contains { call in
      if let selfUuid = currentCallUuid, call.uuid == selfUuid {
        return false
      }
      if call.hasEnded { return false }
      return connectedOnly ? call.hasConnected : true
    }
  }

  func setCallKitHold(_ onHold: Bool) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, self.active else { return }
      if onHold {
        self.heldByCallKitAction = true
        self.enterHoldState(fromCallKit: true, notifyFlutter: true)
      } else {
        self.unholdAndReapply(notifyFlutter: true)
      }
    }
  }

  func handleAudioSessionActivated(_ audioSession: AVAudioSession) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      print("[AudioRoute] CallKit activated session (active=\(self.active), onHold=\(self.isCallOnHold))")
      self.isInterrupted = false
      self.rtc.audioSessionDidActivate(audioSession)
      self.rtc.isAudioEnabled = true
      guard self.active else { return }

      if self.isCallOnHold {
        self.unholdAndReapply(notifyFlutter: true)
      } else {
        self.reapply()
      }
    }
  }

  func handleAudioSessionDeactivated() {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      print("[AudioRoute] CallKit deactivated session (active=\(self.active), onHold=\(self.isCallOnHold))")
      self.rtc.isAudioEnabled = false
      guard self.active else { return }
      if !self.isCallOnHold && self.hasOtherActiveSystemCall(connectedOnly: false) {
        self.enterHoldState(fromCallKit: false, notifyFlutter: true)
      }
    }
  }

  private func enterHoldState(fromCallKit: Bool, notifyFlutter: Bool = true) {
    guard active else { return }
    if fromCallKit {
      heldByCallKitAction = true
    }
    let changed = !isCallOnHold
    isCallOnHold = true
    cancelReassertions()
    cancelSpeakerReassertions()
    rtc.isAudioEnabled = false
    UIDevice.current.isProximityMonitoringEnabled = false
    if changed {
      print("[AudioRoute] Call entered HOLD state (fromCallKit=\(fromCallKit))")
      if notifyFlutter {
        channel?.invokeMethod("onCallHoldChanged", arguments: ["isOnHold": true])
      }
    }
  }

  func unholdAndReapply(notifyFlutter: Bool = false) {
    guard active else { return }
    let wasHeld = isCallOnHold
    isCallOnHold = false
    heldByCallKitAction = false
    heldByConnectedExternalCall = false
    isInterrupted = false

    rtc.audioSessionDidActivate(session)
    rtc.isAudioEnabled = true

    let hasHead = refreshHeadsetDetection()
    if hasHead && (userExplicitChoice == nil || userExplicitChoice == .bluetooth) {
      choice = .bluetooth
    } else if userExplicitChoice == .speaker {
      choice = .speaker
    } else if userExplicitChoice == .earpiece && !isVideo {
      choice = .earpiece
    } else {
      choice = hasHead ? .bluetooth : (isVideo ? .speaker : .earpiece)
    }

    apply()
    if choice == .bluetooth {
      scheduleBluetoothReassertion()
    } else if isVideo && choice == .speaker {
      scheduleSpeakerReassertion()
    }
    emit()

    if wasHeld && notifyFlutter {
      channel?.invokeMethod("onCallHoldChanged", arguments: ["isOnHold": false])
    }
  }

  // MARK: - CXCallObserverDelegate

  func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
    guard active else { return }
    if let selfUuid = currentCallUuid, call.uuid == selfUuid {
      if call.isOnHold && !isCallOnHold {
        enterHoldState(fromCallKit: true, notifyFlutter: true)
      }
      return
    }

    // Another app's CallKit call or normal cellular call
    if !call.hasEnded && call.hasConnected {
      heldByConnectedExternalCall = true
      if !isCallOnHold {
        print("[AudioRoute] Another call connected (uuid=\(call.uuid)). Putting our call on HOLD.")
        enterHoldState(fromCallKit: false, notifyFlutter: true)
      }
    }
  }

  // MARK: - Apply

  private func apply() {
    guard active, !isApplying, !isCallOnHold else { return }
    isApplying = true
    defer { isApplying = false }

    let mode: AVAudioSession.Mode = isVideo ? .videoChat : .voiceChat
    let options: AVAudioSession.CategoryOptions = (choice == .speaker)
      ? baseCategoryOptions.union(.defaultToSpeaker)
      : baseCategoryOptions

    print("[AudioRoute] Applying route: \(choice), isVideo: \(isVideo), options: \(options.rawValue)")

    rtc.lockForConfiguration()
    defer { rtc.unlockForConfiguration() }

    do {
      let config = RTCAudioSessionConfiguration.webRTC()
      config.category = AVAudioSession.Category.playAndRecord.rawValue
      config.mode = mode.rawValue
      config.categoryOptions = options
      try? rtc.setConfiguration(config)

      try session.setCategory(.playAndRecord, mode: mode, options: options)
      try session.setActive(true)

      switch choice {
      case .auto:
        if hasConnectedHeadset() {
          try? rtc.overrideOutputAudioPort(.none)
          try? session.overrideOutputAudioPort(.none)
          if let target = targetHeadsetInput() {
            try? session.setPreferredInput(target)
            try? rtc.setPreferredInput(target)
            print("[AudioRoute] .auto routed to Headset preferredInput=\(target.portName)")
          } else {
            try? session.setPreferredInput(nil)
            print("[AudioRoute] .auto routed to Headset (default route)")
          }
        } else if isVideo {
          try? session.setPreferredInput(nil)
          try? rtc.overrideOutputAudioPort(.speaker)
          try? session.overrideOutputAudioPort(.speaker)
          print("[AudioRoute] .auto routed to Speaker (video)")
        } else {
          try? rtc.overrideOutputAudioPort(.none)
          try? session.overrideOutputAudioPort(.none)
          try? session.setPreferredInput(nil)
          print("[AudioRoute] .auto routed to Earpiece (voice)")
        }

      case .bluetooth:
        try? rtc.overrideOutputAudioPort(.none)
        try? session.overrideOutputAudioPort(.none)
        if let target = targetHeadsetInput() {
          try? session.setPreferredInput(target)
          try? rtc.setPreferredInput(target)
          print("[AudioRoute] Routed to Bluetooth/Headset preferredInput=\(target.portName)")
        } else {
          try? session.setPreferredInput(nil)
          print("[AudioRoute] Routed to Bluetooth/Headset (preferredInput=nil, awaiting port)")
        }

      case .speaker:
        try? session.setPreferredInput(nil)
        try? rtc.overrideOutputAudioPort(.speaker)
        try? session.overrideOutputAudioPort(.speaker)
        print("[AudioRoute] Forced to built-in Speaker")

      case .earpiece:
        try? rtc.overrideOutputAudioPort(.none)
        try? session.overrideOutputAudioPort(.none)
        if hasConnectedHeadset(), let mic = builtInMic() {
          try? session.setPreferredInput(mic)
          try? rtc.setPreferredInput(mic)
          print("[AudioRoute] Forced to Phone Earpiece by setting preferredInput to builtInMic")
        } else {
          try? session.setPreferredInput(nil)
          print("[AudioRoute] Forced to Phone Earpiece (Receiver)")
        }
      }

      if !rtc.isAudioEnabled {
        rtc.isAudioEnabled = true
      }
    } catch {
      print("[AudioRoute] Error applying route: \(error)")
    }
  }

  // MARK: - System Route Picker

  func showSystemRoutePicker() {
    DispatchQueue.main.async {
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      let window = scenes.flatMap { $0.windows }.first { $0.isKeyWindow }
        ?? UIApplication.shared.windows.first { $0.isKeyWindow }
        ?? UIApplication.shared.windows.first
      guard let rootVC = window?.rootViewController else {
        print("[AudioRoute] showSystemRoutePicker failed: no rootVC found")
        return
      }

      var topVC = rootVC
      while let presented = topVC.presentedViewController, !presented.isBeingDismissed {
        topVC = presented
      }

      func findButton(in view: UIView) -> UIButton? {
        if let button = view as? UIButton { return button }
        for sub in view.subviews {
          if let found = findButton(in: sub) { return found }
        }
        return nil
      }

      let picker = AVRoutePickerView(frame: CGRect(
        x: max(0, topVC.view.bounds.midX - 22),
        y: max(0, topVC.view.bounds.midY - 22),
        width: 44,
        height: 44
      ))
      picker.prioritizesVideoDevices = false
      picker.alpha = 0.01
      topVC.view.addSubview(picker)
      picker.layoutIfNeeded()

      func trigger() {
        if let button = findButton(in: picker) {
          button.sendActions(for: .touchUpInside)
          print("[AudioRoute] Triggered AVRoutePickerView successfully")
          DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            picker.removeFromSuperview()
          }
        } else {
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            if let button = findButton(in: picker) {
              button.sendActions(for: .touchUpInside)
              print("[AudioRoute] Triggered AVRoutePickerView (delayed) successfully")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
              picker.removeFromSuperview()
            }
          }
        }
      }
      trigger()
    }
  }

  /// Call from CallKit didActivateAudioSession or Dart reapplyRoute.
  func reapply() {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, self.active, !self.isCallOnHold else { return }
      let hasHead = self.refreshHeadsetDetection()
      if self.choice == .bluetooth || (hasHead && self.userExplicitChoice == nil) {
        self.choice = .bluetooth
        self.scheduleBluetoothReassertion()
      } else {
        if self.isVideo && self.choice == .earpiece {
          self.choice = .speaker
        }
        self.apply()
        if self.isVideo && self.choice == .speaker {
          self.scheduleSpeakerReassertion()
        }
      }
      self.emit()
    }
  }

  // MARK: - RTCAudioSessionDelegate

  func audioSessionDidStartPlayOrRecord(_ session: RTCAudioSession) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, self.active, !self.isCallOnHold else { return }
      print("[AudioRoute] WebRTC started play/record, current choice: \(self.choice)")
      let hasHead = self.refreshHeadsetDetection()
      if self.choice == .bluetooth || (hasHead && self.userExplicitChoice == nil) {
        self.choice = .bluetooth
        self.scheduleBluetoothReassertion()
      } else {
        if self.isVideo && self.choice == .earpiece {
          self.choice = .speaker
        }
        self.apply()
        if self.isVideo && self.choice == .speaker {
          self.scheduleSpeakerReassertion()
        }
      }
      self.emit()
    }
  }

  // MARK: - Ports

  private func externalInputs() -> [AVAudioSessionPortDescription] {
    (session.availableInputs ?? []).filter { headsetInputTypes.contains($0.portType) }
  }

  private func builtInMic() -> AVAudioSessionPortDescription? {
    session.availableInputs?.first { $0.portType == .builtInMic }
  }

  private func refreshHeadsetDetection() -> Bool {
    if let out = session.currentRoute.outputs.first, headsetOutputTypes.contains(out.portType) {
      lastActiveHeadsetName = out.portName
      lastActiveHeadsetUid = out.uid
      lastKnownHeadsetConnected = true
      return true
    }
    if let inp = externalInputs().first {
      lastActiveHeadsetName = inp.portName
      lastActiveHeadsetUid = inp.uid
      lastKnownHeadsetConnected = true
      return true
    }
    lastKnownHeadsetConnected = false
    return false
  }

  private func targetHeadsetInput() -> AVAudioSessionPortDescription? {
    let inputs = externalInputs()
    if inputs.isEmpty { return nil }

    if let name = lastActiveHeadsetName, !name.isEmpty,
       let match = inputs.first(where: { $0.portName == name }) {
      return match
    }
    if let uid = lastActiveHeadsetUid, !uid.isEmpty,
       let match = inputs.first(where: { $0.uid == uid }) {
      return match
    }
    return inputs.first
  }

  private func hasConnectedHeadset() -> Bool {
    if !externalInputs().isEmpty { return true }
    if let avail = session.availableInputs, avail.contains(where: { headsetInputTypes.contains($0.portType) }) {
      return true
    }
    if session.currentRoute.outputs.contains(where: { headsetOutputTypes.contains($0.portType) }) {
      return true
    }
    return lastKnownHeadsetConnected
  }

  private func activeHeadsetName() -> String {
    if let out = session.currentRoute.outputs.first, headsetOutputTypes.contains(out.portType) {
      return out.portName
    }
    if let name = lastActiveHeadsetName, !name.isEmpty {
      return name
    }
    if let inp = externalInputs().first {
      return inp.portName
    }
    for out in session.currentRoute.outputs {
      if headsetOutputTypes.contains(out.portType) {
        return out.portName
      }
    }
    return "Headphones"
  }

  // MARK: - Notifications

  @objc private func interrupted(_ n: Notification) {
    guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
          let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }

    DispatchQueue.main.async { [weak self] in
      guard let self = self, self.active else { return }

      if type == .began {
        self.isInterrupted = true
        self.cancelReassertions()
        self.cancelSpeakerReassertions()
        self.rtc.isAudioEnabled = false

        // Wait briefly in case CXCallObserver updates right after interruption begins
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
          guard let self = self, self.active, self.isInterrupted, !self.isCallOnHold else { return }
          if self.hasOtherActiveSystemCall(connectedOnly: true) {
            self.heldByConnectedExternalCall = true
            self.enterHoldState(fromCallKit: false, notifyFlutter: true)
          }
        }
        return
      }

      if type == .ended {
        self.isInterrupted = false
        let optRaw = (n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
        let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume)

        // If the call was genuinely put on hold by CallKit or another connected call,
        // keep it in Hold until the user explicitly taps Unhold (or CallKit sends CXSetHeldCallAction(false)).
        if self.isCallOnHold && (self.heldByCallKitAction || self.heldByConnectedExternalCall) {
          print("[AudioRoute] Interruption ended while on hold; awaiting Unhold")
          return
        }

        if shouldResume && !self.hasOtherActiveSystemCall(connectedOnly: true) {
          self.unholdAndReapply(notifyFlutter: self.isCallOnHold)
        }
      }
    }
  }

  @objc private func routeChanged(_ n: Notification) {
    DispatchQueue.main.async { [weak self] in self?.handleRouteChange(n) }
  }

  private func handleRouteChange(_ n: Notification) {
    guard active, !isApplying, !isCallOnHold else { return }
    let raw = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) ?? 0
    let reason = AVAudioSession.RouteChangeReason(rawValue: raw)
    print("[AudioRoute] Route changed: reason=\(raw) (\(String(describing: reason)))")

    let outPort = session.currentRoute.outputs.first
    print("[AudioRoute] Current output now: \(outPort?.portName ?? "none") (\(outPort?.portType.rawValue ?? ""))")

    switch reason {
    case .newDeviceAvailable:
      choice = .bluetooth
      userExplicitChoice = nil
      pendingTarget = nil
      lastKnownHeadsetConnected = true
      if let out = outPort, headsetOutputTypes.contains(out.portType) {
        lastActiveHeadsetName = out.portName
        lastActiveHeadsetUid = out.uid
      }
      scheduleBluetoothReassertion()
      emit()

    case .oldDeviceUnavailable:
      userExplicitChoice = nil
      pendingTarget = nil
      cancelReassertions()
      cancelSpeakerReassertions()
      let stillHasHeadset = (session.availableInputs ?? []).contains { headsetInputTypes.contains($0.portType) }
        || session.currentRoute.outputs.contains { headsetOutputTypes.contains($0.portType) }
      if !stillHasHeadset {
        lastKnownHeadsetConnected = false
        lastActiveHeadsetName = nil
        lastActiveHeadsetUid = nil
        choice = isVideo ? .speaker : .earpiece
        apply()
        if isVideo && choice == .speaker {
          scheduleSpeakerReassertion()
        }
      } else {
        lastKnownHeadsetConnected = true
        choice = .bluetooth
        if let out = session.currentRoute.outputs.first, headsetOutputTypes.contains(out.portType) {
          lastActiveHeadsetName = out.portName
          lastActiveHeadsetUid = out.uid
        }
        scheduleBluetoothReassertion()
      }
      emit()

    case .categoryChange, .override, .routeConfigurationChange:
      if let target = pendingTarget {
        if matchesTarget(outPort: outPort, target: target) {
          pendingTarget = nil
        }
      } else {
        if let out = outPort {
          if out.portType == .builtInSpeaker {
            if userExplicitChoice == .speaker {
              choice = .speaker
            } else if refreshHeadsetDetection() {
              print("[AudioRoute] Transient speaker route detected with connected headset. Preserving Bluetooth!")
              choice = .bluetooth
              scheduleBluetoothReassertion()
            } else {
              choice = .speaker
            }
          } else if headsetOutputTypes.contains(out.portType) {
            choice = .bluetooth
            lastActiveHeadsetName = out.portName
            lastActiveHeadsetUid = out.uid
            lastKnownHeadsetConnected = true
          } else if out.portType == .builtInReceiver {
            if userExplicitChoice == .earpiece && !isVideo {
              choice = .earpiece
            } else if refreshHeadsetDetection() {
              print("[AudioRoute] Transient receiver route detected with headset. Reasserting Bluetooth!")
              choice = .bluetooth
              scheduleBluetoothReassertion()
            } else if isVideo {
              print("[AudioRoute] Transient receiver route detected during video call. Reasserting Speaker!")
              choice = .speaker
              scheduleSpeakerReassertion()
            } else {
              choice = .earpiece
            }
          }
        }
      }
      emit()

    default:
      emit()
    }
  }

  private func matchesTarget(outPort: AVAudioSessionPortDescription?, target: Choice) -> Bool {
    guard let out = outPort else { return false }
    switch target {
    case .speaker:
      return out.portType == .builtInSpeaker
    case .earpiece:
      return out.portType == .builtInReceiver
    case .bluetooth:
      return headsetOutputTypes.contains(out.portType)
    case .auto:
      return true
    }
  }

  // MARK: - State

  private func actualRoute() -> String {
    if let target = pendingTarget {
      switch target {
      case .speaker: return "speaker"
      case .earpiece: return "earpiece"
      case .bluetooth: return "bluetooth"
      case .auto:
        if lastKnownHeadsetConnected || hasConnectedHeadset() { return "bluetooth" }
        return isVideo ? "speaker" : "earpiece"
      }
    }

    guard let t = session.currentRoute.outputs.first?.portType else {
      if lastKnownHeadsetConnected || hasConnectedHeadset() { return "bluetooth" }
      return isVideo ? "speaker" : "earpiece"
    }
    if t == .builtInSpeaker { return "speaker" }
    if t == .builtInReceiver {
      if choice == .bluetooth && (lastKnownHeadsetConnected || hasConnectedHeadset()) {
        return "bluetooth"
      }
      if isVideo && choice == .speaker {
        return "speaker"
      }
      return "earpiece"
    }
    if headsetOutputTypes.contains(t) { return "bluetooth" }
    return isVideo ? "speaker" : "earpiece"
  }

  private func state() -> [String: Any] {
    let r = session.currentRoute
    let inPort = r.inputs.first
    let outPort = r.outputs.first
    let actRoute = actualRoute()
    let hasHead = lastKnownHeadsetConnected || hasConnectedHeadset()

    var activeUid: String
    var activeName: String
    var activeType: String

    if actRoute == "speaker" {
      activeUid = "speaker"
      activeName = "Speaker"
      activeType = AVAudioSession.Port.builtInSpeaker.rawValue
    } else if actRoute == "earpiece" {
      activeUid = "earpiece"
      activeName = "Phone Earpiece"
      activeType = AVAudioSession.Port.builtInReceiver.rawValue
    } else {
      let name = activeHeadsetName()
      activeUid = "bluetooth"
      activeName = name
      activeType = outPort?.portType.rawValue ?? "BluetoothHFP"
    }

    var inputs: [[String: Any]] = []
    let extInps = externalInputs()
    if !extInps.isEmpty {
      for inp in extInps {
        let isCar = inp.portName.lowercased().contains("car") || inp.portType == .carAudio
        let isSelected = (actRoute == "bluetooth") &&
          (outPort?.portName == inp.portName || inPort?.portName == inp.portName || lastActiveHeadsetName == inp.portName || lastActiveHeadsetUid == inp.uid)
        inputs.append([
          "uid": inp.uid,
          "name": inp.portName,
          "type": inp.portType.rawValue,
          "isCar": isCar,
          "selected": isSelected
        ])
      }
    } else if hasHead {
      let name = activeHeadsetName()
      let isCar = name.lowercased().contains("car")
      inputs.append([
        "uid": "bluetooth",
        "name": name,
        "type": activeType,
        "isCar": isCar,
        "selected": actRoute == "bluetooth"
      ])
    }

    return [
      "success": true,
      "actualInputPort": inPort?.portName ?? "Unknown",
      "actualOutputPort": outPort?.portName ?? "Unknown",
      "actualInputType": inPort?.portType.rawValue ?? "",
      "actualOutputType": outPort?.portType.rawValue ?? "",
      "actualRoute": actRoute,
      "activeDeviceUid": activeUid,
      "activeDeviceName": activeName,
      "activeDeviceType": activeType,
      "hasBluetooth": hasHead,
      "headsetName": (actRoute == "bluetooth" || hasHead) ? activeName : "",
      "isOnHold": isCallOnHold,
      "inputs": inputs
    ]
  }

  private func updateProximity() {
    let want = active && !isVideo && !isCallOnHold && (choice == .earpiece)
    if UIDevice.current.isProximityMonitoringEnabled != want {
      UIDevice.current.isProximityMonitoringEnabled = want
    }
  }

  private func emit() {
    updateProximity()
    channel?.invokeMethod("onAudioRouteChanged", arguments: state())
  }
}
