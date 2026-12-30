import Flutter
import UIKit

// MARK: - Factory & Registration

final class LiquidGlassChatHeaderFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    return FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    return LiquidGlassChatHeaderPlatformView(
      frame: frame,
      viewId: viewId,
      arguments: args,
      messenger: messenger
    )
  }
}

// MARK: - PlatformView Wrapper

final class LiquidGlassChatHeaderPlatformView: NSObject, FlutterPlatformView {
  private let containerView: LiquidGlassChatHeaderView
  private let channel: FlutterMethodChannel

  init(
    frame: CGRect,
    viewId: Int64,
    arguments args: Any?,
    messenger: FlutterBinaryMessenger
  ) {
    self.containerView = LiquidGlassChatHeaderView(frame: frame)
    self.channel = FlutterMethodChannel(
      name: "com.shis.securecalc/liquid_glass_chat_header_\(viewId)",
      binaryMessenger: messenger
    )
    super.init()

    if let params = args as? [String: Any] {
      containerView.applyState(params)
    }

    containerView.onBackTap = { [weak self] in
      self?.channel.invokeMethod("onBackTap", arguments: nil)
    }
    containerView.onVideoCallTap = { [weak self] in
      self?.channel.invokeMethod("onVideoCallTap", arguments: nil)
    }
    containerView.onVoiceCallTap = { [weak self] in
      self?.channel.invokeMethod("onVoiceCallTap", arguments: nil)
    }
    containerView.onMenuAction = { [weak self] actionId in
      self?.channel.invokeMethod("onMenuAction", arguments: ["action": actionId])
    }

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "updateState":
        if let params = call.arguments as? [String: Any] {
          self.containerView.applyState(params)
        }
        result(nil)
      case "dismissMenu":
        self.containerView.dismissMenu(animated: true)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func view() -> UIView {
    return containerView
  }
}

// MARK: - Shared Menu Item Model

private struct ChatHeaderMenuItem: Equatable {
  let id: String
  let title: String
  let sfSymbol: String
  let isDestructive: Bool

  init?(dict: [String: Any]) {
    guard let id = dict["id"] as? String,
          let title = dict["title"] as? String else { return nil }
    self.id = id
    self.title = title
    self.sfSymbol = (dict["sfSymbol"] as? String) ?? "chevron.right"
    self.isDestructive = (dict["isDestructive"] as? Bool) ?? false
  }
}

// MARK: - Native iOS Liquid Glass Chat Header View

private final class LiquidGlassChatHeaderView: UIView {
  var onBackTap: (() -> Void)?
  var onVideoCallTap: (() -> Void)?
  var onVoiceCallTap: (() -> Void)?
  var onMenuAction: ((String) -> Void)?

  // State
  private var chatName: String = "Chat"
  private var avatarPath: String = ""
  private var authToken: String = ""
  private var statusText: String = ""
  private var statusKind: String = "none" // "typing", "online", "offline", "none"
  private var unreadCount: Int = 0
  private var isDark: Bool = false
  private var useDarkChrome: Bool = false
  private var accentColorInt: Int = Int(bitPattern: 0xFF007AFF)
  private var badgeColorInt: Int = Int(bitPattern: 0xFF007AFF)
  private var badgeForegroundColorInt: Int = Int(bitPattern: 0xFFFFFFFF)
  private var glassTintColorInt: Int? = nil
  private var overlayCardTintColorInt: Int? = nil
  private var showVideoCall: Bool = true
  private var showVoiceCall: Bool = true
  private var topInset: CGFloat = 0
  private var menuItems: [ChatHeaderMenuItem] = []

  private static func colorFromARGB(_ argb: Int) -> UIColor {
    let a = CGFloat((argb >> 24) & 0xFF) / 255.0
    let r = CGFloat((argb >> 16) & 0xFF) / 255.0
    let g = CGFloat((argb >> 8) & 0xFF) / 255.0
    let b = CGFloat(argb & 0xFF) / 255.0
    return UIColor(red: r, green: g, blue: b, alpha: a)
  }

  private var accentUIColor: UIColor {
    Self.colorFromARGB(accentColorInt)
  }

  private var badgeUIColor: UIColor {
    Self.colorFromARGB(badgeColorInt)
  }

  private var badgeForegroundUIColor: UIColor {
    Self.colorFromARGB(badgeForegroundColorInt)
  }

  private var resolvedGlassTintUIColor: UIColor? {
    guard let val = glassTintColorInt else { return nil }
    return Self.colorFromARGB(val)
  }

  private var resolvedOverlayTintUIColor: UIColor? {
    guard let val = overlayCardTintColorInt else { return nil }
    return Self.colorFromARGB(val)
  }

  // Glass host container
  private let hostEffectView = UIVisualEffectView(effect: nil)
  private let backPill = LiquidGlassCapsuleView()
  private let profilePill = LiquidGlassCapsuleView()
  private let callPill = LiquidGlassCapsuleView()

  // Back pill contents
  private let backChevronView = UIImageView()
  private let backBadgeContainer = UIView()
  private let backCountLabel = UILabel()

  // Profile pill contents
  private let profileAvatarView = AvatarCircleView(size: 36)
  private let profileNameLabel = UILabel()
  private let profileStatusLabel = UILabel()

  // Call pill contents
  private let videoButton = SpringIconButton(symbolName: "video", pointSize: 19)
  private let voiceButton = SpringIconButton(symbolName: "phone", pointSize: 19)

  // Avatar loading
  private var avatarTask: URLSessionDataTask?
  private var loadedAvatarImage: UIImage?
  private static let avatarCache = NSCache<NSString, UIImage>()

  // Active morphing overlay
  private weak var activeOverlay: LiquidGlassProfileMenuOverlay?

  override init(frame: CGRect) {
    super.init(frame: frame)
    setupViews()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    setupViews()
  }

  deinit {
    avatarTask?.cancel()
    activeOverlay?.dismissImmediate()
  }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    if newWindow == nil {
      activeOverlay?.dismissImmediate()
    }
  }

  private func setupViews() {
    backgroundColor = .clear
    isOpaque = false
    clipsToBounds = false

    hostEffectView.backgroundColor = .clear
    hostEffectView.isOpaque = false
    hostEffectView.clipsToBounds = false
    if #available(iOS 26.0, *) {
      let container = UIGlassContainerEffect()
      container.spacing = 10
      hostEffectView.effect = container
    }
    addSubview(hostEffectView)

    // 1. Back Pill
    backPill.onTap = { [weak self] in
      self?.onBackTap?()
    }
    backChevronView.image = UIImage(
      systemName: "chevron.backward",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
    )
    backChevronView.contentMode = .scaleAspectFit
    backPill.bodyView.addSubview(backChevronView)

    backBadgeContainer.layer.cornerCurve = .continuous
    backBadgeContainer.isHidden = true
    backCountLabel.font = .systemFont(ofSize: 13.5, weight: .bold)
    backCountLabel.textAlignment = .center
    backBadgeContainer.addSubview(backCountLabel)
    backPill.bodyView.addSubview(backBadgeContainer)
    hostEffectView.contentView.addSubview(backPill)

    // 2. Profile Pill
    profilePill.onTap = { [weak self] in
      self?.openProfileMenu()
    }
    profilePill.bodyView.addSubview(profileAvatarView)

    profileNameLabel.font = .systemFont(ofSize: 16.5, weight: .semibold)
    profileNameLabel.lineBreakMode = .byTruncatingTail
    profilePill.bodyView.addSubview(profileNameLabel)

    profileStatusLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
    profileStatusLabel.lineBreakMode = .byTruncatingTail
    profileStatusLabel.isHidden = true
    profilePill.bodyView.addSubview(profileStatusLabel)
    hostEffectView.contentView.addSubview(profilePill)

    // 3. Video + Voice Call Pill
    videoButton.onTap = { [weak self] in
      self?.onVideoCallTap?()
    }
    voiceButton.onTap = { [weak self] in
      self?.onVoiceCallTap?()
    }
    callPill.bodyView.addSubview(videoButton)
    callPill.bodyView.addSubview(voiceButton)
    hostEffectView.contentView.addSubview(callPill)

    applyAppearance()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 0, bounds.height > 0 else { return }

    hostEffectView.frame = bounds

    let pillHeight: CGFloat = 48
    let safeTop = max(topInset, safeAreaInsets.top)
    let rowY = max(4, min(bounds.height - pillHeight - 4, safeTop + 4))
    let sideMargin: CGFloat = 12
    let gap: CGFloat = 8

    // Back pill width: 48x48 circle when unreadCount == 0, capsule when > 0
    let backWidth: CGFloat
    if unreadCount > 0 {
      let badgeText = unreadCount > 99 ? "99+" : "\(unreadCount)"
      backCountLabel.text = badgeText
      let textSize = (badgeText as NSString).size(
        withAttributes: [.font: backCountLabel.font as Any]
      )
      let badgeW = max(22, ceil(textSize.width) + 12)
      let badgeH: CGFloat = 22
      backWidth = 12 + 12 + 5 + badgeW + 10

      backBadgeContainer.isHidden = false
      backChevronView.frame = CGRect(x: 12, y: (pillHeight - 20) / 2, width: 13, height: 20)
      backBadgeContainer.frame = CGRect(
        x: 29,
        y: (pillHeight - badgeH) / 2,
        width: badgeW,
        height: badgeH
      )
      backBadgeContainer.layer.cornerRadius = badgeH / 2
      backCountLabel.frame = backBadgeContainer.bounds
    } else {
      backWidth = pillHeight
      backBadgeContainer.isHidden = true
      // Optical -0.5pt X offset so chevron looks dead-center inside circle
      backChevronView.frame = CGRect(x: 16.5, y: (pillHeight - 20) / 2, width: 14, height: 20)
    }
    backPill.frame = CGRect(x: sideMargin, y: rowY, width: backWidth, height: pillHeight)

    // Call pill width
    let hasCalls = showVideoCall || showVoiceCall
    let callWidth: CGFloat
    if showVideoCall && showVoiceCall {
      callWidth = 98
    } else if hasCalls {
      callWidth = pillHeight
    } else {
      callWidth = 0
    }

    callPill.isHidden = !hasCalls
    if hasCalls {
      let callX = bounds.width - sideMargin - callWidth
      callPill.frame = CGRect(x: callX, y: rowY, width: callWidth, height: pillHeight)
      if showVideoCall && showVoiceCall {
        videoButton.isHidden = false
        voiceButton.isHidden = false
        videoButton.frame = CGRect(x: 0, y: 0, width: 49, height: pillHeight)
        voiceButton.frame = CGRect(x: 49, y: 0, width: 49, height: pillHeight)
      } else if showVideoCall {
        videoButton.isHidden = false
        voiceButton.isHidden = true
        videoButton.frame = CGRect(x: 0, y: 0, width: pillHeight, height: pillHeight)
      } else {
        videoButton.isHidden = true
        voiceButton.isHidden = false
        voiceButton.frame = CGRect(x: 0, y: 0, width: pillHeight, height: pillHeight)
      }
    }

    // Profile pill fills space between back pill and call pill (or trailing margin)
    let profileX = backPill.frame.maxX + gap
    let profileMaxX = hasCalls ? (callPill.frame.minX - gap) : (bounds.width - sideMargin)
    let profileWidth = max(108, profileMaxX - profileX)
    profilePill.frame = CGRect(x: profileX, y: rowY, width: profileWidth, height: pillHeight)

    profileAvatarView.frame = CGRect(x: 6, y: 6, width: 36, height: 36)
    let textX = profileAvatarView.frame.maxX + 10
    let textWidth = max(20, profileWidth - textX - 14)

    let hasStatus = !statusText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    profileStatusLabel.isHidden = !hasStatus
    if hasStatus {
      profileNameLabel.frame = CGRect(x: textX, y: 6, width: textWidth, height: 20)
      profileStatusLabel.frame = CGRect(x: textX, y: 26, width: textWidth, height: 15)
    } else {
      profileNameLabel.frame = CGRect(x: textX, y: 0, width: textWidth, height: pillHeight)
    }
  }

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    for sub in [backPill, profilePill, callPill] where !sub.isHidden && sub.alpha > 0.01 {
      let converted = sub.convert(point, from: self)
      if sub.bounds.contains(converted) {
        return true
      }
    }
    return false
  }

  // MARK: - State Sync from Flutter

  func applyState(_ params: [String: Any]) {
    let newName = (params["chatName"] as? String) ?? chatName
    let newAvatar = (params["avatarPath"] as? String) ?? avatarPath
    let newToken = (params["authToken"] as? String) ?? authToken
    let newStatusText = (params["statusText"] as? String) ?? statusText
    let newStatusKind = (params["statusKind"] as? String) ?? statusKind
    let newUnread = max(0, (params["unreadCount"] as? Int) ?? unreadCount)
    let newIsDark = (params["isDark"] as? Bool) ?? isDark
    let newUseDarkChrome = (params["useDarkChrome"] as? Bool) ?? newIsDark
    let newAccentColor = (params["accentColor"] as? Int) ?? accentColorInt
    let newBadgeColor = (params["badgeColor"] as? Int) ?? badgeColorInt
    let newBadgeFgColor = (params["badgeForegroundColor"] as? Int) ?? badgeForegroundColorInt
    let newGlassTintColor = (params["glassTintColor"] as? Int) ?? glassTintColorInt
    let newOverlayTintColor = (params["overlayCardTintColor"] as? Int) ?? overlayCardTintColorInt
    let newShowVideo = (params["showVideoCall"] as? Bool) ?? showVideoCall
    let newShowVoice = (params["showVoiceCall"] as? Bool) ?? showVoiceCall
    let newTopInset = CGFloat((params["topInset"] as? Double) ?? Double(topInset))

    if let rawItems = params["menuItems"] as? [[String: Any]] {
      menuItems = rawItems.compactMap(ChatHeaderMenuItem.init(dict:))
    }

    let themeChanged =
      newIsDark != isDark ||
      newUseDarkChrome != useDarkChrome ||
      newAccentColor != accentColorInt ||
      newBadgeColor != badgeColorInt ||
      newBadgeFgColor != badgeForegroundColorInt ||
      newGlassTintColor != glassTintColorInt ||
      newOverlayTintColor != overlayCardTintColorInt
    let unreadChanged = newUnread != unreadCount
    let layoutChanged =
      abs(newTopInset - topInset) > 0.5 ||
      newShowVideo != showVideoCall ||
      newShowVoice != showVoiceCall ||
      (newStatusText.isEmpty != statusText.isEmpty)

    chatName = newName
    statusText = newStatusText
    statusKind = newStatusKind
    unreadCount = newUnread
    isDark = newIsDark
    useDarkChrome = newUseDarkChrome
    accentColorInt = newAccentColor
    badgeColorInt = newBadgeColor
    badgeForegroundColorInt = newBadgeFgColor
    glassTintColorInt = newGlassTintColor
    overlayCardTintColorInt = newOverlayTintColor
    showVideoCall = newShowVideo
    showVoiceCall = newShowVoice
    topInset = newTopInset

    profileNameLabel.text = chatName
    profileStatusLabel.text = statusText
    profileAvatarView.setInitials(from: chatName)

    if themeChanged {
      applyAppearance()
    } else {
      updateStatusColor()
    }

    if newAvatar != avatarPath || newToken != authToken {
      avatarPath = newAvatar
      authToken = newToken
      loadAvatar(rawPath: avatarPath, authToken: authToken)
    }

    if unreadChanged || layoutChanged {
      if unreadChanged && window != nil {
        UIView.animate(
          withDuration: 0.30,
          delay: 0,
          usingSpringWithDamping: 0.85,
          initialSpringVelocity: 0.2,
          options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
          self.setNeedsLayout()
          self.layoutIfNeeded()
        }
      } else {
        setNeedsLayout()
      }
    }

    activeOverlay?.updateLiveContent(
      chatName: chatName,
      statusText: statusText,
      statusKind: statusKind,
      avatarImage: loadedAvatarImage,
      menuItems: menuItems,
      isDark: useDarkChrome,
      accentColor: accentUIColor,
      glassTintColor: resolvedGlassTintUIColor,
      overlayCardTintColor: resolvedOverlayTintUIColor
    )
  }

  private func applyAppearance() {
    let style: UIUserInterfaceStyle = useDarkChrome ? .dark : .light
    overrideUserInterfaceStyle = style
    hostEffectView.overrideUserInterfaceStyle = style

    let tint = resolvedGlassTintUIColor
    backPill.applyTheme(isDark: useDarkChrome, tintColor: tint)
    profilePill.applyTheme(isDark: useDarkChrome, tintColor: tint)
    callPill.applyTheme(isDark: useDarkChrome, tintColor: tint)

    let fgColor: UIColor = useDarkChrome ? .white : .label
    backChevronView.tintColor = fgColor
    profileNameLabel.textColor = fgColor
    videoButton.setTintColor(fgColor)
    voiceButton.setTintColor(fgColor)

    backBadgeContainer.backgroundColor = badgeUIColor
    backCountLabel.textColor = badgeForegroundUIColor

    updateStatusColor()
  }

  private func updateStatusColor() {
    switch statusKind {
    case "typing":
      profileStatusLabel.textColor = accentUIColor
    case "online":
      profileStatusLabel.textColor = UIColor.systemGreen
    default:
      profileStatusLabel.textColor = useDarkChrome
        ? UIColor.white.withAlphaComponent(0.72)
        : UIColor.secondaryLabel
    }
  }

  // MARK: - Morphing Profile Menu Presentation

  private func openProfileMenu() {
    guard activeOverlay == nil else { return }
    guard let hostWindow = window else { return }

    hostWindow.endEditing(true)
    UIImpactFeedbackGenerator(style: .light).impactOccurred()

    let startFrame = profilePill.convert(profilePill.bounds, to: hostWindow)
    let overlay = LiquidGlassProfileMenuOverlay(
      frame: hostWindow.bounds,
      startFrame: startFrame,
      chatName: chatName,
      statusText: statusText,
      statusKind: statusKind,
      avatarImage: loadedAvatarImage,
      menuItems: menuItems,
      isDark: useDarkChrome,
      accentColor: accentUIColor,
      glassTintColor: resolvedGlassTintUIColor,
      overlayCardTintColor: resolvedOverlayTintUIColor
    )

    overlay.onSelectAction = { [weak self] actionId in
      self?.onMenuAction?(actionId)
    }
    overlay.onWillDismiss = { [weak self] in
      guard let self = self else { return }
      // Reveal profilePill smoothly just as the shrinking card converges back onto it.
      UIView.animate(
        withDuration: 0.16,
        delay: 0.10,
        options: [.curveEaseOut, .allowUserInteraction]
      ) {
        self.profilePill.alpha = 1
      }
    }
    overlay.onDidDismiss = { [weak self] in
      self?.profilePill.alpha = 1
      self?.activeOverlay = nil
    }

    activeOverlay = overlay
    hostWindow.addSubview(overlay)

    // Keep backPill & callPill visible behind dimView so there's zero pop/flicker;
    // only cross-fade profilePill into the expanding glass card.
    UIView.animate(withDuration: 0.10, delay: 0, options: [.curveEaseOut]) {
      self.profilePill.alpha = 0
    }
    overlay.animateOpen()
  }

  func dismissMenu(animated: Bool) {
    guard let overlay = activeOverlay else { return }
    if animated {
      overlay.animateClose()
    } else {
      overlay.dismissImmediate()
      backPill.alpha = 1
      profilePill.alpha = 1
      callPill.alpha = 1
      activeOverlay = nil
    }
  }

  // MARK: - Avatar Loading

  private func loadAvatar(rawPath: String, authToken: String) {
    let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedToken = authToken.trimmingCharacters(in: .whitespacesAndNewlines)
    avatarTask?.cancel()
    avatarTask = nil

    if trimmed.isEmpty {
      loadedAvatarImage = nil
      profileAvatarView.setImage(nil)
      return
    }

    if let cached = Self.avatarCache.object(forKey: trimmed as NSString) {
      loadedAvatarImage = cached
      profileAvatarView.setImage(cached)
      activeOverlay?.updateAvatar(cached)
      return
    }

    if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://"),
       let url = URL(string: trimmed) {
      var request = URLRequest(url: url)
      if !trimmedToken.isEmpty {
        request.setValue("Bearer \(trimmedToken)", forHTTPHeaderField: "Authorization")
      }
      avatarTask = URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
        guard let self = self,
              let data = data,
              let image = UIImage(data: data) else { return }
        Self.avatarCache.setObject(image, forKey: trimmed as NSString)
        DispatchQueue.main.async {
          guard self.avatarPath.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else {
            return
          }
          self.loadedAvatarImage = image
          self.profileAvatarView.setImage(image)
          self.activeOverlay?.updateAvatar(image)
        }
      }
      avatarTask?.resume()
      return
    }

    let localPath: String
    if trimmed.hasPrefix("file://"), let url = URL(string: trimmed) {
      localPath = url.path
    } else {
      localPath = trimmed
    }

    if let image = UIImage(contentsOfFile: localPath) {
      Self.avatarCache.setObject(image, forKey: trimmed as NSString)
      loadedAvatarImage = image
      profileAvatarView.setImage(image)
      activeOverlay?.updateAvatar(image)
    } else {
      loadedAvatarImage = nil
      profileAvatarView.setImage(nil)
    }
  }
}

// MARK: - Interactive Liquid Glass Capsule Pill

private final class LiquidGlassCapsuleView: UIView {
  var onTap: (() -> Void)? {
    didSet {
      tapGesture.isEnabled = (onTap != nil)
    }
  }

  private let effectView = UIVisualEffectView(effect: nil)
  private let tintOverlayView = UIView()
  private let fallbackBorderLayer = CAShapeLayer()
  private lazy var tapGesture = UITapGestureRecognizer(
    target: self,
    action: #selector(handleTap)
  )
  let bodyView = UIView()
  private var isDark: Bool = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    setup()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    setup()
  }

  private func setup() {
    backgroundColor = .clear
    isOpaque = false
    clipsToBounds = false

    effectView.clipsToBounds = true
    if #available(iOS 26.0, *) {
      let glass = UIGlassEffect(style: .regular)
      glass.isInteractive = true
      effectView.effect = glass
      effectView.cornerConfiguration = .capsule()
    } else {
      effectView.layer.cornerCurve = .continuous
    }
    addSubview(effectView)

    tintOverlayView.backgroundColor = .clear
    tintOverlayView.isUserInteractionEnabled = false
    effectView.contentView.addSubview(tintOverlayView)

    bodyView.backgroundColor = .clear
    bodyView.isOpaque = false
    effectView.contentView.addSubview(bodyView)

    if #unavailable(iOS 26.0) {
      fallbackBorderLayer.fillColor = UIColor.clear.cgColor
      fallbackBorderLayer.lineWidth = 0.75
      effectView.layer.addSublayer(fallbackBorderLayer)
    }

    tapGesture.isEnabled = false
    addGestureRecognizer(tapGesture)
  }

  func applyTheme(isDark: Bool, tintColor: UIColor? = nil) {
    self.isDark = isDark
    let style: UIUserInterfaceStyle = isDark ? .dark : .light
    overrideUserInterfaceStyle = style
    effectView.overrideUserInterfaceStyle = style

    if #available(iOS 26.0, *) {
      let glass = UIGlassEffect(style: .regular)
      glass.isInteractive = true
      glass.tintColor = tintColor ?? (isDark
        ? UIColor(red: 0.13, green: 0.13, blue: 0.15, alpha: 0.54)
        : UIColor(red: 0.97, green: 0.97, blue: 0.99, alpha: 0.64))
      effectView.effect = glass
      tintOverlayView.backgroundColor = .clear
    } else {
      effectView.effect = UIBlurEffect(
        style: isDark ? .systemChromeMaterialDark : .systemChromeMaterialLight
      )
      if let tintColor = tintColor {
        tintOverlayView.backgroundColor = tintColor.withAlphaComponent(isDark ? 0.36 : 0.42)
      } else {
        tintOverlayView.backgroundColor = isDark
          ? UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 0.36)
          : UIColor.white.withAlphaComponent(0.44)
      }
      fallbackBorderLayer.strokeColor = (isDark
        ? UIColor.white.withAlphaComponent(0.18)
        : UIColor.white.withAlphaComponent(0.85)).cgColor
      layer.shadowColor = UIColor.black.cgColor
      layer.shadowOpacity = isDark ? 0.30 : 0.08
      layer.shadowRadius = 10
      layer.shadowOffset = CGSize(width: 0, height: 3)
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    effectView.frame = bounds
    tintOverlayView.frame = effectView.contentView.bounds
    bodyView.frame = effectView.contentView.bounds
    if #unavailable(iOS 26.0) {
      let radius = min(bounds.width, bounds.height) / 2
      effectView.layer.cornerRadius = radius
      fallbackBorderLayer.path = UIBezierPath(
        roundedRect: bounds,
        cornerRadius: radius
      ).cgPath
    }
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesBegan(touches, with: event)
    guard onTap != nil else { return }
    UIView.animate(
      withDuration: 0.16,
      delay: 0,
      options: [.allowUserInteraction, .beginFromCurrentState]
    ) {
      self.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
    }
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesEnded(touches, with: event)
    resetScale()
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesCancelled(touches, with: event)
    resetScale()
  }

  private func resetScale() {
    UIView.animate(
      withDuration: 0.28,
      delay: 0,
      usingSpringWithDamping: 0.72,
      initialSpringVelocity: 0.4,
      options: [.allowUserInteraction, .beginFromCurrentState]
    ) {
      self.transform = .identity
    }
  }

  @objc private func handleTap() {
    guard let onTap = onTap else { return }
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    onTap()
  }
}

// MARK: - Spring Icon Button (Video / Voice / Close)

private final class SpringIconButton: UIView {
  var onTap: (() -> Void)?
  private let iconView = UIImageView()

  init(symbolName: String, pointSize: CGFloat, weight: UIImage.SymbolWeight = .medium) {
    super.init(frame: .zero)
    backgroundColor = .clear
    isExclusiveTouch = true
    iconView.image = UIImage(
      systemName: symbolName,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
    )
    iconView.contentMode = .scaleAspectFit
    iconView.isUserInteractionEnabled = false
    addSubview(iconView)

    let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
    tap.cancelsTouchesInView = false
    addGestureRecognizer(tap)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setTintColor(_ color: UIColor) {
    iconView.tintColor = color
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let side: CGFloat = 22
    iconView.frame = CGRect(
      x: (bounds.width - side) / 2,
      y: (bounds.height - side) / 2,
      width: side,
      height: side
    )
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesBegan(touches, with: event)
    animatePressed(true)
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesEnded(touches, with: event)
    animatePressed(false)
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesCancelled(touches, with: event)
    animatePressed(false)
  }

  private func animatePressed(_ pressed: Bool) {
    UIView.animate(
      withDuration: pressed ? 0.12 : 0.24,
      delay: 0,
      options: [.allowUserInteraction, .beginFromCurrentState]
    ) {
      self.iconView.transform = pressed
        ? CGAffineTransform(scaleX: 0.86, y: 0.86)
        : .identity
      self.iconView.alpha = pressed ? 0.65 : 1.0
    }
  }

  @objc private func handleTap() {
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    onTap?()
  }
}

// MARK: - Circular Avatar View with Initials Fallback

private final class AvatarCircleView: UIView {
  private let imageView = UIImageView()
  private let initialsLabel = UILabel()
  private let fixedSize: CGFloat

  init(size: CGFloat) {
    self.fixedSize = size
    super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
    layer.cornerRadius = size / 2
    layer.cornerCurve = .continuous
    clipsToBounds = true
    backgroundColor = UIColor.systemBlue.withAlphaComponent(0.22)

    initialsLabel.font = .systemFont(ofSize: round(size * 0.39), weight: .bold)
    initialsLabel.textAlignment = .center
    initialsLabel.textColor = .white
    addSubview(initialsLabel)

    imageView.contentMode = .scaleAspectFill
    imageView.clipsToBounds = true
    imageView.isHidden = true
    addSubview(imageView)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    layer.cornerRadius = min(bounds.width, bounds.height) / 2
    initialsLabel.frame = bounds
    imageView.frame = bounds
  }

  func setInitials(from name: String) {
    let parts = name
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .split(separator: " ")
      .filter { !$0.isEmpty }
    let initials: String
    if parts.count >= 2 {
      initials = "\(parts[0].prefix(1))\(parts[1].prefix(1))".uppercased()
    } else if let first = parts.first {
      initials = String(first.prefix(2)).uppercased()
    } else {
      initials = "?"
    }
    initialsLabel.text = initials
    backgroundColor = Self.colorForName(name)
  }

  func setImage(_ image: UIImage?) {
    if let image = image {
      imageView.image = image
      imageView.isHidden = false
      initialsLabel.isHidden = true
    } else {
      imageView.image = nil
      imageView.isHidden = true
      initialsLabel.isHidden = false
    }
  }

  private static func colorForName(_ name: String) -> UIColor {
    let palette: [UIColor] = [
      UIColor(red: 0.20, green: 0.56, blue: 0.96, alpha: 1),
      UIColor(red: 0.21, green: 0.72, blue: 0.52, alpha: 1),
      UIColor(red: 0.62, green: 0.42, blue: 0.94, alpha: 1),
      UIColor(red: 0.92, green: 0.52, blue: 0.24, alpha: 1),
      UIColor(red: 0.85, green: 0.34, blue: 0.54, alpha: 1),
    ]
    let hash = abs(name.hashValue)
    return palette[hash % palette.count]
  }
}

// MARK: - Morphing Liquid Glass Profile Popup Menu Overlay (120fps GPU Transform)

private final class LiquidGlassProfileMenuOverlay: UIView {
  var onSelectAction: ((String) -> Void)?
  var onWillDismiss: (() -> Void)?
  var onDidDismiss: (() -> Void)?

  private let startFrame: CGRect
  private var targetFrame: CGRect = .zero
  private var collapsedTransform: CGAffineTransform = .identity
  private var isDark: Bool
  private var accentColor: UIColor
  private var glassTintColor: UIColor?
  private var overlayCardTintColor: UIColor?
  private var menuItems: [ChatHeaderMenuItem]
  private var isClosing = false

  private let dimView = UIView()
  private let cardContainer = UIView()
  private let cardGlassView = UIVisualEffectView(effect: nil)
  private let cardTintOverlayView = UIView()
  private let fallbackBorderLayer = CAShapeLayer()

  private let headerContainer = UIView()
  private let avatarView = AvatarCircleView(size: 46)
  private let nameLabel = UILabel()
  private let statusLabel = UILabel()
  private let closeGlassView = LiquidGlassCapsuleView()
  private let closeIconView = UIImageView()

  private let rowsScrollView = UIScrollView()
  private var rowButtons: [MenuRowButton] = []

  private let headerHeight: CGFloat = 74
  private let rowHeight: CGFloat = 54
  private let bottomPadding: CGFloat = 12

  init(
    frame: CGRect,
    startFrame: CGRect,
    chatName: String,
    statusText: String,
    statusKind: String,
    avatarImage: UIImage?,
    menuItems: [ChatHeaderMenuItem],
    isDark: Bool,
    accentColor: UIColor = .systemBlue,
    glassTintColor: UIColor? = nil,
    overlayCardTintColor: UIColor? = nil
  ) {
    self.startFrame = startFrame
    self.isDark = isDark
    self.accentColor = accentColor
    self.glassTintColor = glassTintColor
    self.overlayCardTintColor = overlayCardTintColor
    self.menuItems = menuItems
    super.init(frame: frame)

    overrideUserInterfaceStyle = isDark ? .dark : .light
    setupOverlay(
      chatName: chatName,
      statusText: statusText,
      statusKind: statusKind,
      avatarImage: avatarImage
    )
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func setupOverlay(
    chatName: String,
    statusText: String,
    statusKind: String,
    avatarImage: UIImage?
  ) {
    backgroundColor = .clear
    isOpaque = false

    dimView.frame = bounds
    dimView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    dimView.backgroundColor = UIColor.black.withAlphaComponent(isDark ? 0.44 : 0.24)
    dimView.alpha = 0
    let backdropTap = UITapGestureRecognizer(target: self, action: #selector(handleBackdropTap))
    dimView.addGestureRecognizer(backdropTap)
    addSubview(dimView)

    // Compute final expanded frame (a bit wider & roomier like WhatsApp)
    let sideMargin: CGFloat = 12
    let targetWidth = max(276, bounds.width - sideMargin * 2)
    let desiredHeight = headerHeight + CGFloat(menuItems.count) * rowHeight + bottomPadding
    let maxAllowedHeight = max(230, bounds.height - startFrame.minY - 32)
    let targetHeight = min(desiredHeight, maxAllowedHeight)

    targetFrame = CGRect(
      x: sideMargin,
      y: startFrame.minY,
      width: targetWidth,
      height: targetHeight
    )

    // Outer container handles GPU scale/anchor transform + shadow so UIGlassEffect
    // never re-tessellates or changes cornerConfiguration mid-animation.
    cardContainer.frame = targetFrame
    cardContainer.backgroundColor = .clear
    cardContainer.layer.shadowColor = UIColor.black.cgColor
    cardContainer.layer.shadowOpacity = isDark ? 0.44 : 0.18
    cardContainer.layer.shadowRadius = 26
    cardContainer.layer.shadowOffset = CGSize(width: 0, height: 10)
    addSubview(cardContainer)

    let cornerRadius: CGFloat = 30
    cardGlassView.frame = cardContainer.bounds
    cardGlassView.clipsToBounds = true
    cardGlassView.overrideUserInterfaceStyle = isDark ? .dark : .light

    cardTintOverlayView.frame = cardGlassView.contentView.bounds
    cardTintOverlayView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    cardTintOverlayView.isUserInteractionEnabled = false
    cardGlassView.contentView.addSubview(cardTintOverlayView)

    if #available(iOS 26.0, *) {
      let glass = UIGlassEffect(style: .regular)
      glass.isInteractive = false
      glass.tintColor = overlayCardTintColor ?? (isDark
        ? UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 0.78)
        : UIColor(red: 0.97, green: 0.97, blue: 0.99, alpha: 0.85))
      cardGlassView.effect = glass
      cardGlassView.cornerConfiguration = .corners(radius: .fixed(cornerRadius))
      cardTintOverlayView.backgroundColor = .clear
    } else {
      cardGlassView.effect = UIBlurEffect(
        style: isDark ? .systemChromeMaterialDark : .systemChromeMaterialLight
      )
      if let overlayTint = overlayCardTintColor {
        cardTintOverlayView.backgroundColor = overlayTint.withAlphaComponent(isDark ? 0.44 : 0.48)
      } else {
        cardTintOverlayView.backgroundColor = isDark
          ? UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 0.44)
          : UIColor.white.withAlphaComponent(0.50)
      }
      cardGlassView.layer.cornerCurve = .continuous
      cardGlassView.layer.cornerRadius = cornerRadius
      fallbackBorderLayer.fillColor = UIColor.clear.cgColor
      fallbackBorderLayer.lineWidth = 0.8
      fallbackBorderLayer.strokeColor = (isDark
        ? UIColor.white.withAlphaComponent(0.18)
        : UIColor.white.withAlphaComponent(0.85)).cgColor
      fallbackBorderLayer.path = UIBezierPath(
        roundedRect: cardGlassView.bounds,
        cornerRadius: cornerRadius
      ).cgPath
      cardGlassView.layer.addSublayer(fallbackBorderLayer)
    }
    cardContainer.addSubview(cardGlassView)

    // Header row inside card
    headerContainer.frame = CGRect(x: 0, y: 0, width: targetWidth, height: headerHeight)
    cardGlassView.contentView.addSubview(headerContainer)

    avatarView.frame = CGRect(x: 16, y: 14, width: 46, height: 46)
    avatarView.setInitials(from: chatName)
    avatarView.setImage(avatarImage)
    headerContainer.addSubview(avatarView)

    closeGlassView.frame = CGRect(x: targetWidth - 15 - 40, y: 17, width: 40, height: 40)
    closeGlassView.applyTheme(isDark: isDark, tintColor: glassTintColor)
    closeGlassView.onTap = { [weak self] in
      self?.animateClose()
    }
    closeIconView.image = UIImage(
      systemName: "xmark",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 15.5, weight: .semibold)
    )
    closeIconView.tintColor = isDark ? .white : .label
    closeIconView.contentMode = .scaleAspectFit
    closeIconView.frame = CGRect(x: 12, y: 12, width: 16, height: 16)
    closeGlassView.bodyView.addSubview(closeIconView)
    headerContainer.addSubview(closeGlassView)

    let textX = avatarView.frame.maxX + 12
    let textW = max(60, closeGlassView.frame.minX - textX - 10)
    nameLabel.font = .systemFont(ofSize: 19, weight: .semibold)
    nameLabel.textColor = isDark ? .white : .label
    nameLabel.lineBreakMode = .byTruncatingTail
    nameLabel.text = chatName

    statusLabel.font = .systemFont(ofSize: 13, weight: .medium)
    statusLabel.lineBreakMode = .byTruncatingTail
    statusLabel.text = statusText
    applyStatusStyle(statusText: statusText, statusKind: statusKind)

    let hasStatus = !statusText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    statusLabel.isHidden = !hasStatus
    if hasStatus {
      nameLabel.frame = CGRect(x: textX, y: 14, width: textW, height: 24)
      statusLabel.frame = CGRect(x: textX, y: 39, width: textW, height: 17)
    } else {
      nameLabel.frame = CGRect(x: textX, y: 14, width: textW, height: 46)
    }
    headerContainer.addSubview(nameLabel)
    headerContainer.addSubview(statusLabel)

    // Scrollable menu rows container
    rowsScrollView.frame = CGRect(
      x: 0,
      y: headerHeight,
      width: targetWidth,
      height: max(0, targetHeight - headerHeight)
    )
    rowsScrollView.showsVerticalScrollIndicator = false
    rowsScrollView.alwaysBounceVertical = desiredHeight > maxAllowedHeight
    cardGlassView.contentView.addSubview(rowsScrollView)

    rebuildRows(targetWidth: targetWidth, rowHeight: rowHeight, bottomPadding: bottomPadding)

    // Anchor scale origin directly onto the collapsed profile pill center so
    // opening & closing smoothly expands from and shrinks back into the pill.
    let normX = max(0.12, min(0.88, (startFrame.midX - targetFrame.minX) / targetFrame.width))
    let normY = max(0.04, min(0.22, (startFrame.midY - targetFrame.minY) / targetFrame.height))
    setAnchorPoint(CGPoint(x: normX, y: normY), for: cardContainer)

    let sx = max(0.36, min(0.72, startFrame.width / targetFrame.width))
    let sy = max(0.24, min(0.45, (startFrame.height * 2.2) / targetFrame.height))
    collapsedTransform = CGAffineTransform(scaleX: sx, y: sy)
    cardContainer.transform = collapsedTransform
    cardContainer.alpha = 0
  }

  private func setAnchorPoint(_ anchorPoint: CGPoint, for view: UIView) {
    var newPoint = CGPoint(
      x: view.bounds.size.width * anchorPoint.x,
      y: view.bounds.size.height * anchorPoint.y
    )
    var oldPoint = CGPoint(
      x: view.bounds.size.width * view.layer.anchorPoint.x,
      y: view.bounds.size.height * view.layer.anchorPoint.y
    )
    newPoint = newPoint.applying(view.transform)
    oldPoint = oldPoint.applying(view.transform)

    var position = view.layer.position
    position.x -= oldPoint.x
    position.x += newPoint.x
    position.y -= oldPoint.y
    position.y += newPoint.y

    view.layer.position = position
    view.layer.anchorPoint = anchorPoint
  }

  private func rebuildRows(targetWidth: CGFloat, rowHeight: CGFloat, bottomPadding: CGFloat) {
    rowButtons.forEach { $0.removeFromSuperview() }
    rowButtons.removeAll()

    for (index, item) in menuItems.enumerated() {
      let row = MenuRowButton(item: item, isDark: isDark)
      row.frame = CGRect(
        x: 0,
        y: CGFloat(index) * rowHeight,
        width: targetWidth,
        height: rowHeight
      )
      row.onTap = { [weak self] actionId in
        guard let self = self else { return }
        self.animateClose {
          self.onSelectAction?(actionId)
        }
      }
      rowsScrollView.addSubview(row)
      rowButtons.append(row)
    }
    rowsScrollView.contentSize = CGSize(
      width: targetWidth,
      height: CGFloat(menuItems.count) * rowHeight + bottomPadding
    )
  }

  private func applyStatusStyle(statusText: String, statusKind: String) {
    switch statusKind {
    case "typing":
      statusLabel.textColor = accentColor
    case "online":
      statusLabel.textColor = .systemGreen
    default:
      statusLabel.textColor = isDark
        ? UIColor.white.withAlphaComponent(0.65)
        : UIColor.secondaryLabel
    }
  }

  func updateAvatar(_ image: UIImage?) {
    avatarView.setImage(image)
  }

  func updateLiveContent(
    chatName: String,
    statusText: String,
    statusKind: String,
    avatarImage: UIImage?,
    menuItems: [ChatHeaderMenuItem],
    isDark: Bool,
    accentColor: UIColor,
    glassTintColor: UIColor?,
    overlayCardTintColor: UIColor?
  ) {
    let themeChanged =
      self.isDark != isDark ||
      self.accentColor != accentColor ||
      self.glassTintColor != glassTintColor ||
      self.overlayCardTintColor != overlayCardTintColor
    let itemsChanged = self.menuItems != menuItems
    self.isDark = isDark
    self.accentColor = accentColor
    self.glassTintColor = glassTintColor
    self.overlayCardTintColor = overlayCardTintColor
    overrideUserInterfaceStyle = isDark ? .dark : .light
    cardGlassView.overrideUserInterfaceStyle = isDark ? .dark : .light
    if themeChanged {
      dimView.backgroundColor = UIColor.black.withAlphaComponent(isDark ? 0.44 : 0.24)
      if #available(iOS 26.0, *) {
        let glass = UIGlassEffect(style: .regular)
        glass.isInteractive = false
        glass.tintColor = overlayCardTintColor ?? (isDark
          ? UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 0.78)
          : UIColor(red: 0.97, green: 0.97, blue: 0.99, alpha: 0.85))
        cardGlassView.effect = glass
        cardTintOverlayView.backgroundColor = .clear
      } else {
        cardGlassView.effect = UIBlurEffect(
          style: isDark ? .systemChromeMaterialDark : .systemChromeMaterialLight
        )
        if let overlayTint = overlayCardTintColor {
          cardTintOverlayView.backgroundColor = overlayTint.withAlphaComponent(isDark ? 0.44 : 0.48)
        } else {
          cardTintOverlayView.backgroundColor = isDark
            ? UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 0.44)
            : UIColor.white.withAlphaComponent(0.50)
        }
        fallbackBorderLayer.strokeColor = (isDark
          ? UIColor.white.withAlphaComponent(0.18)
          : UIColor.white.withAlphaComponent(0.85)).cgColor
      }
      nameLabel.textColor = isDark ? .white : .label
      closeIconView.tintColor = isDark ? .white : .label
      closeGlassView.applyTheme(isDark: isDark, tintColor: glassTintColor)
    }
    nameLabel.text = chatName
    statusLabel.text = statusText
    applyStatusStyle(statusText: statusText, statusKind: statusKind)
    let hasStatus = !statusText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    statusLabel.isHidden = !hasStatus
    let textX = avatarView.frame.maxX + 12
    let textW = max(60, closeGlassView.frame.minX - textX - 10)
    if hasStatus {
      nameLabel.frame = CGRect(x: textX, y: 14, width: textW, height: 24)
      statusLabel.frame = CGRect(x: textX, y: 39, width: textW, height: 17)
    } else {
      nameLabel.frame = CGRect(x: textX, y: 14, width: textW, height: 46)
    }
    avatarView.setInitials(from: chatName)
    avatarView.setImage(avatarImage)
    self.menuItems = menuItems
    if itemsChanged || themeChanged {
      rebuildRows(targetWidth: targetFrame.width, rowHeight: rowHeight, bottomPadding: bottomPadding)
    }
  }

  func animateOpen() {
    UIView.animate(
      withDuration: 0.40,
      delay: 0,
      usingSpringWithDamping: 0.84,
      initialSpringVelocity: 0.45,
      options: [.allowUserInteraction, .beginFromCurrentState]
    ) {
      self.dimView.alpha = 1
      self.cardContainer.transform = .identity
    }

    UIView.animate(
      withDuration: 0.14,
      delay: 0,
      options: [.curveEaseOut, .allowUserInteraction]
    ) {
      self.cardContainer.alpha = 1
    }
  }

  func animateClose(completion: (() -> Void)? = nil) {
    guard !isClosing else { return }
    isClosing = true
    onWillDismiss?()

    UIView.animate(
      withDuration: 0.18,
      delay: 0.08,
      options: [.curveEaseIn]
    ) {
      self.cardContainer.alpha = 0
    }

    UIView.animate(
      withDuration: 0.30,
      delay: 0,
      usingSpringWithDamping: 0.90,
      initialSpringVelocity: 0.15,
      options: [.beginFromCurrentState]
    ) {
      self.dimView.alpha = 0
      self.cardContainer.transform = self.collapsedTransform
    } completion: { _ in
      self.removeFromSuperview()
      self.onDidDismiss?()
      completion?()
    }
  }

  func dismissImmediate() {
    isClosing = true
    removeFromSuperview()
    onDidDismiss?()
  }

  @objc private func handleBackdropTap() {
    animateClose()
  }
}

// MARK: - Menu Row Button

private final class MenuRowButton: UIControl {
  var onTap: ((String) -> Void)?
  private let actionId: String
  private let isDark: Bool

  private let highlightView = UIView()
  private let iconView = UIImageView()
  private let titleLabel = UILabel()
  private let chevronView = UIImageView()

  init(item: ChatHeaderMenuItem, isDark: Bool) {
    self.actionId = item.id
    self.isDark = isDark
    super.init(frame: .zero)

    highlightView.backgroundColor = isDark
      ? UIColor.white.withAlphaComponent(0.10)
      : UIColor.black.withAlphaComponent(0.06)
    highlightView.alpha = 0
    highlightView.isUserInteractionEnabled = false
    addSubview(highlightView)

    let fgColor: UIColor = item.isDestructive
      ? .systemRed
      : (isDark ? .white : .label)

    iconView.image = UIImage(
      systemName: item.sfSymbol,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)
    )
    iconView.tintColor = fgColor
    iconView.contentMode = .scaleAspectFit
    iconView.isUserInteractionEnabled = false
    addSubview(iconView)

    titleLabel.text = item.title
    titleLabel.font = .systemFont(ofSize: 17, weight: .regular)
    titleLabel.textColor = fgColor
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.isUserInteractionEnabled = false
    addSubview(titleLabel)

    chevronView.image = UIImage(
      systemName: "chevron.right",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
    )
    chevronView.tintColor = isDark
      ? UIColor.white.withAlphaComponent(0.35)
      : UIColor.tertiaryLabel
    chevronView.contentMode = .scaleAspectFit
    chevronView.isUserInteractionEnabled = false
    addSubview(chevronView)

    addTarget(self, action: #selector(handleTap), for: .touchUpInside)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    highlightView.frame = bounds
    iconView.frame = CGRect(x: 18, y: (bounds.height - 22) / 2, width: 24, height: 22)
    chevronView.frame = CGRect(
      x: bounds.width - 18 - 12,
      y: (bounds.height - 14) / 2,
      width: 12,
      height: 14
    )
    let titleX = iconView.frame.maxX + 16
    let titleW = max(40, chevronView.frame.minX - titleX - 10)
    titleLabel.frame = CGRect(x: titleX, y: 0, width: titleW, height: bounds.height)
  }

  override var isHighlighted: Bool {
    didSet {
      UIView.animate(withDuration: isHighlighted ? 0.08 : 0.2) {
        self.highlightView.alpha = self.isHighlighted ? 1 : 0
      }
    }
  }

  @objc private func handleTap() {
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    onTap?(actionId)
  }
}
