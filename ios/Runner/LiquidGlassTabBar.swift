import Flutter
import UIKit

// MARK: - Factory & Registration

final class LiquidGlassTabBarFactory: NSObject, FlutterPlatformViewFactory {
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
    return LiquidGlassTabBarPlatformView(
      frame: frame,
      viewId: viewId,
      arguments: args,
      messenger: messenger
    )
  }
}

// MARK: - PlatformView Wrapper

final class LiquidGlassTabBarPlatformView: NSObject, FlutterPlatformView {
  private let containerView: LiquidGlassTabBarView
  private let channel: FlutterMethodChannel

  init(
    frame: CGRect,
    viewId: Int64,
    arguments args: Any?,
    messenger: FlutterBinaryMessenger
  ) {
    self.containerView = LiquidGlassTabBarView(frame: frame)
    self.channel = FlutterMethodChannel(
      name: "com.shis.securecalc/liquid_glass_tab_bar_\(viewId)",
      binaryMessenger: messenger
    )
    super.init()

    if let params = args as? [String: Any] {
      containerView.applyState(params)
    }

    containerView.onTabSelected = { [weak self] index in
      self?.channel.invokeMethod("onTabSelected", arguments: ["index": index])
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
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func view() -> UIView {
    return containerView
  }
}

// MARK: - Native Apple UITabBar Host (Exact Phone-App Liquid Glass UI, Hold & Drag Animations)

private final class LiquidGlassTabBarView: UIView, UITabBarDelegate {
  var onTabSelected: ((Int) -> Void)?

  private let tabBar = UITabBar()
  private var tabItems: [UITabBarItem] = []

  // State
  private var selectedIndex: Int = 0
  private var isDark: Bool = false
  private var primaryColor: UIColor = UIColor(red: 0.0, green: 122.0 / 255.0, blue: 1.0, alpha: 1.0)
  private var chatsBadge: Int = 0
  private var callsBadge: Int = 0
  private var avatarPath: String = ""
  private var authToken: String = ""
  private var flutterBottomInset: CGFloat = 0

  // Avatar loading
  private var loadedAvatarTask: URLSessionDataTask?
  private var loadedAvatarImage: UIImage?
  private static let avatarCache = NSCache<NSString, UIImage>()
  private var lastConfiguredWidth: CGFloat = 0

  override init(frame: CGRect) {
    super.init(frame: frame)
    setupTabBar()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    setupTabBar()
  }

  deinit {
    loadedAvatarTask?.cancel()
  }

  private func setupTabBar() {
    backgroundColor = .clear
    isOpaque = false
    clipsToBounds = false

    tabBar.delegate = self
    tabBar.clipsToBounds = false
    tabBar.isTranslucent = true
    tabBar.itemPositioning = .fill

    let chatsItem = UITabBarItem(
      title: "Chats",
      image: UIImage(systemName: "bubble.left.and.bubble.right"),
      selectedImage: UIImage(systemName: "bubble.left.and.bubble.right.fill")
    )
    chatsItem.tag = 0
    chatsItem.badgeColor = .systemRed

    let callsItem = UITabBarItem(
      title: "Calls",
      image: UIImage(systemName: "phone"),
      selectedImage: UIImage(systemName: "phone.fill")
    )
    callsItem.tag = 1
    callsItem.badgeColor = .systemRed

    let inviteItem = UITabBarItem(
      title: "Invite",
      image: UIImage(systemName: "person.3"),
      selectedImage: UIImage(systemName: "person.3.fill")
    )
    inviteItem.tag = 2

    let profileItem = UITabBarItem(
      title: "Profile",
      image: UIImage(systemName: "person.crop.circle"),
      selectedImage: UIImage(systemName: "person.crop.circle.fill")
    )
    profileItem.tag = 3

    tabItems = [chatsItem, callsItem, inviteItem, profileItem]

    addSubview(tabBar)
    applyAppearance()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    setNeedsLayout()
    if window != nil {
      DispatchQueue.main.async { [weak self] in
        guard let self = self, self.bounds.width > 0 else { return }
        self.rebuildItemsLayoutIfNeeded(force: true)
      }
    }
  }

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 0, bounds.height > 0 else { return }

    // On iOS 26+, UITabBar.sizeThatFits already includes its bottom floating
    // clearance (~83pt total: 62pt glass pill + 21pt bottom margin) even when
    // hosted inside a platform view whose safeAreaInsets are zero. Pinning
    // tabBar flush to bounds.height avoids double-padding it upward.
    let fittingSize = tabBar.sizeThatFits(CGSize(width: bounds.width, height: 0))
    let barHeight = max(49, min(fittingSize.height, bounds.height))

    var bottomOffset: CGFloat = 0
    if #unavailable(iOS 26.0) {
      bottomOffset = max(0, flutterBottomInset - safeAreaInsets.bottom)
    }

    tabBar.frame = CGRect(
      x: 0,
      y: max(0, bounds.height - bottomOffset - barHeight),
      width: bounds.width,
      height: barHeight
    )

    if abs(bounds.width - lastConfiguredWidth) > 1 {
      rebuildItemsLayoutIfNeeded(force: false)
    }
  }

  private func rebuildItemsLayoutIfNeeded(force: Bool) {
    guard bounds.width > 0, !tabItems.isEmpty else { return }
    if !force && abs(bounds.width - lastConfiguredWidth) <= 1 { return }
    lastConfiguredWidth = bounds.width

    UIView.performWithoutAnimation {
      tabBar.setItems(nil, animated: false)
      tabBar.setItems(tabItems, animated: false)
      tabBar.selectedItem = tabItems[selectedIndex]
      tabBar.setNeedsLayout()
      tabBar.layoutIfNeeded()
    }
  }

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    let converted = tabBar.convert(point, from: self)
    return tabBar.hitTest(converted, with: event) != nil
  }

  // MARK: - UITabBarDelegate

  func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
    let index = item.tag
    selectedIndex = index
    onTabSelected?(index)
  }

  // MARK: - State Sync from Flutter

  func applyState(_ params: [String: Any]) {
    let newIndex = max(0, min(tabItems.count - 1, (params["selectedIndex"] as? Int) ?? selectedIndex))
    let newIsDark = (params["isDark"] as? Bool) ?? isDark
    let newChatsBadge = (params["chatsBadge"] as? Int) ?? chatsBadge
    let newCallsBadge = (params["callsBadge"] as? Int) ?? callsBadge
    let newAvatarPath = (params["avatarPath"] as? String) ?? avatarPath
    let newAuthToken = (params["authToken"] as? String) ?? authToken
    let newBottomInset = CGFloat((params["bottomInset"] as? Double) ?? Double(flutterBottomInset))

    var colorChanged = false
    if let hex = params["primaryColor"] as? Int {
      let parsed = UIColor.fromARGB(hex)
      if parsed != primaryColor {
        primaryColor = parsed
        colorChanged = true
      }
    }

    let themeChanged = newIsDark != isDark
    isDark = newIsDark

    if abs(newBottomInset - flutterBottomInset) > 0.5 {
      flutterBottomInset = newBottomInset
      setNeedsLayout()
    }

    if newIndex != selectedIndex || tabBar.selectedItem !== tabItems[newIndex] {
      selectedIndex = newIndex
      if tabBar.items?.isEmpty == false {
        tabBar.selectedItem = tabItems[newIndex]
      }
    }

    chatsBadge = max(0, newChatsBadge)
    callsBadge = max(0, newCallsBadge)
    tabItems[0].badgeValue = chatsBadge > 0 ? (chatsBadge > 99 ? "99+" : "\(chatsBadge)") : nil
    tabItems[1].badgeValue = callsBadge > 0 ? (callsBadge > 99 ? "99+" : "\(callsBadge)") : nil

    if themeChanged || colorChanged {
      applyAppearance()
      if let avatar = loadedAvatarImage {
        updateProfileItemImages(with: avatar)
      }
    }

    if newAvatarPath != avatarPath || newAuthToken != authToken {
      avatarPath = newAvatarPath
      authToken = newAuthToken
      loadAvatar(rawPath: avatarPath, authToken: authToken)
    }
  }

  private func applyAppearance() {
    let style: UIUserInterfaceStyle = isDark ? .dark : .light
    overrideUserInterfaceStyle = style
    tabBar.overrideUserInterfaceStyle = style
    tabBar.tintColor = primaryColor

    // On iOS 26+, leave standardAppearance untouched so UIKit renders the pure
    // native Apple Phone-app Liquid Glass platter, hold-to-magnify refraction
    // droplet, and fluid drag-to-switch transitions.
    if #unavailable(iOS 26.0) {
      let appearance = UITabBarAppearance()
      appearance.configureWithDefaultBackground()
      tabBar.standardAppearance = appearance
      tabBar.scrollEdgeAppearance = appearance
    }
  }

  // MARK: - Profile Avatar Loading

  private func loadAvatar(rawPath: String, authToken: String) {
    let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedToken = authToken.trimmingCharacters(in: .whitespacesAndNewlines)
    loadedAvatarTask?.cancel()
    loadedAvatarTask = nil

    if trimmed.isEmpty {
      loadedAvatarImage = nil
      resetProfileItemToSymbol()
      return
    }

    if let cached = Self.avatarCache.object(forKey: trimmed as NSString) {
      loadedAvatarImage = cached
      updateProfileItemImages(with: cached)
      return
    }

    if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://"),
       let url = URL(string: trimmed) {
      var request = URLRequest(url: url)
      if !trimmedToken.isEmpty {
        request.setValue("Bearer \(trimmedToken)", forHTTPHeaderField: "Authorization")
      }
      loadedAvatarTask = URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
        guard let self = self,
              let data = data,
              let image = UIImage(data: data) else { return }
        Self.avatarCache.setObject(image, forKey: trimmed as NSString)
        DispatchQueue.main.async {
          guard self.avatarPath.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else {
            return
          }
          self.loadedAvatarImage = image
          self.updateProfileItemImages(with: image)
        }
      }
      loadedAvatarTask?.resume()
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
      updateProfileItemImages(with: image)
    } else {
      loadedAvatarImage = nil
      resetProfileItemToSymbol()
    }
  }

  private func updateProfileItemImages(with source: UIImage) {
    let profileItem = tabItems[3]
    profileItem.image = renderCircularAvatar(source, size: 22, borderColor: nil)
      .withRenderingMode(.alwaysOriginal)
    profileItem.selectedImage = renderCircularAvatar(source, size: 22, borderColor: primaryColor)
      .withRenderingMode(.alwaysOriginal)
    if bounds.width > 0 {
      UIView.performWithoutAnimation {
        tabBar.setNeedsLayout()
        tabBar.layoutIfNeeded()
      }
    }
  }

  private func resetProfileItemToSymbol() {
    let profileItem = tabItems[3]
    profileItem.image = UIImage(systemName: "person.crop.circle")
    profileItem.selectedImage = UIImage(systemName: "person.crop.circle.fill")
    if bounds.width > 0 {
      UIView.performWithoutAnimation {
        tabBar.setNeedsLayout()
        tabBar.layoutIfNeeded()
      }
    }
  }

  private func renderCircularAvatar(_ image: UIImage, size: CGFloat, borderColor: UIColor?) -> UIImage {
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
    return renderer.image { _ in
      let rect = CGRect(origin: .zero, size: CGSize(width: size, height: size))
      let circlePath = UIBezierPath(ovalIn: rect)
      circlePath.addClip()

      // Aspect-fill crop centered slightly above middle
      let imgSize = image.size
      if imgSize.width > 0 && imgSize.height > 0 {
        let scale = max(rect.width / imgSize.width, rect.height / imgSize.height)
        let drawWidth = imgSize.width * scale
        let drawHeight = imgSize.height * scale
        let drawRect = CGRect(
          x: (rect.width - drawWidth) / 2.0,
          y: (rect.height - drawHeight) / 2.0,
          width: drawWidth,
          height: drawHeight
        )
        image.draw(in: drawRect)
      }

      if let borderColor = borderColor {
        let strokeWidth: CGFloat = 1.8
        let strokePath = UIBezierPath(ovalIn: rect.insetBy(dx: strokeWidth / 2.0, dy: strokeWidth / 2.0))
        strokePath.lineWidth = strokeWidth
        borderColor.setStroke()
        strokePath.stroke()
      }
    }
  }
}

// MARK: - Color Helper

private extension UIColor {
  static func fromARGB(_ argb: Int) -> UIColor {
    let a = CGFloat((argb >> 24) & 0xFF) / 255.0
    let r = CGFloat((argb >> 16) & 0xFF) / 255.0
    let g = CGFloat((argb >> 8) & 0xFF) / 255.0
    let b = CGFloat(argb & 0xFF) / 255.0
    return UIColor(red: r, green: g, blue: b, alpha: a == 0 ? 1.0 : a)
  }
}
