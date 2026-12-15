import Flutter
import UIKit

// MARK: - Data Models

struct LiquidGlassMenuHeader {
  let title: String
  let subtitle: String?
  let avatarPath: String?
  let authToken: String?

  init?(dict: [String: Any]?) {
    guard let dict = dict,
          let title = dict["title"] as? String,
          !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }
    self.title = title
    let sub = (dict["subtitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.subtitle = (sub?.isEmpty == false) ? sub : nil
    let av = (dict["avatarPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.avatarPath = (av?.isEmpty == false) ? av : nil
    let tok = (dict["authToken"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.authToken = (tok?.isEmpty == false) ? tok : nil
  }

  init(title: String, subtitle: String? = nil, avatarPath: String? = nil, authToken: String? = nil) {
    self.title = title
    self.subtitle = subtitle
    self.avatarPath = avatarPath
    self.authToken = authToken
  }
}

struct LiquidGlassMenuItem {
  let id: String
  let title: String
  let subtitle: String?
  let sfSymbol: String
  let iconColorArgb: Int?
  let iconBadge: Bool
  let badge: String?
  let isSelected: Bool
  let isCheckable: Bool
  let isDestructive: Bool
  let isEnabled: Bool
  let isMuted: Bool
  let showChevron: Bool
  let dividerBefore: Bool

  init?(dict: [String: Any]) {
    guard let id = dict["id"] as? String,
          let title = dict["title"] as? String else { return nil }
    self.id = id
    self.title = title
    let sub = (dict["subtitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.subtitle = (sub?.isEmpty == false) ? sub : nil
    self.sfSymbol = (dict["sfSymbol"] as? String) ?? "circle"
    if let num = dict["iconColor"] as? NSNumber {
      self.iconColorArgb = num.intValue
    } else {
      self.iconColorArgb = nil
    }
    self.iconBadge = (dict["iconBadge"] as? Bool) ?? false
    let b = (dict["badge"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.badge = (b?.isEmpty == false) ? b : nil
    self.isSelected = (dict["isSelected"] as? Bool) ?? false
    self.isCheckable = (dict["isCheckable"] as? Bool) ?? false
    self.isDestructive = (dict["isDestructive"] as? Bool) ?? false
    self.isEnabled = (dict["isEnabled"] as? Bool) ?? true
    self.isMuted = (dict["isMuted"] as? Bool) ?? false
    self.showChevron = (dict["showChevron"] as? Bool) ?? false
    self.dividerBefore = (dict["dividerBefore"] as? Bool) ?? false
  }

  init(
    id: String,
    title: String,
    subtitle: String? = nil,
    sfSymbol: String,
    iconColorArgb: Int? = nil,
    iconBadge: Bool = false,
    badge: String? = nil,
    isSelected: Bool = false,
    isCheckable: Bool = false,
    isDestructive: Bool = false,
    isEnabled: Bool = true,
    isMuted: Bool = false,
    showChevron: Bool = false,
    dividerBefore: Bool = false
  ) {
    self.id = id
    self.title = title
    self.subtitle = subtitle
    self.sfSymbol = sfSymbol
    self.iconColorArgb = iconColorArgb
    self.iconBadge = iconBadge
    self.badge = badge
    self.isSelected = isSelected
    self.isCheckable = isCheckable
    self.isDestructive = isDestructive
    self.isEnabled = isEnabled
    self.isMuted = isMuted
    self.showChevron = showChevron
    self.dividerBefore = dividerBefore
  }
}

// MARK: - MethodChannel Plugin

final class LiquidGlassPopupMenuPlugin: NSObject {
  static let channelName = "com.shis.securecalc/liquid_glass_popup_menu"
  private static var channel: FlutterMethodChannel?

  static func register(with messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel = ch
    ch.setMethodCallHandler { call, result in
      switch call.method {
      case "showMenu":
        guard let args = call.arguments as? [String: Any] else {
          result(nil)
          return
        }
        DispatchQueue.main.async {
          LiquidGlassPopupMenuPresenter.showFromFlutter(args: args) { selectedId in
            result(selectedId)
          }
        }
      case "dismissMenu":
        DispatchQueue.main.async {
          LiquidGlassPopupMenuPresenter.dismissCurrent(animated: true)
          result(nil)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

// MARK: - Shared Presenter

enum LiquidGlassPopupMenuAlignment: String {
  case auto
  case left
  case right
}

final class LiquidGlassPopupMenuPresenter {
  private static weak var currentOverlay: LiquidGlassPopupOverlayView?

  static func activeWindow() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }

    for scene in scenes {
      if let key = scene.windows.first(where: { $0.isKeyWindow }) {
        return key
      }
      if let first = scene.windows.first(where: { !$0.isHidden }) {
        return first
      }
    }
    return UIApplication.shared.windows.first(where: { $0.isKeyWindow })
      ?? UIApplication.shared.windows.first
  }

  static func dismissCurrent(animated: Bool) {
    guard let overlay = currentOverlay else { return }
    if animated {
      overlay.animateClose()
    } else {
      overlay.dismissImmediate()
    }
    currentOverlay = nil
  }

  static func showFromFlutter(
    args: [String: Any],
    completion: @escaping (String?) -> Void
  ) {
    guard let window = activeWindow() else {
      completion(nil)
      return
    }

    var anchorRect = CGRect(x: window.bounds.midX - 22, y: 80, width: 44, height: 44)
    if let rectMap = args["anchorRect"] as? [String: Any] {
      let x = CGFloat((rectMap["left"] as? Double) ?? 0)
      let y = CGFloat((rectMap["top"] as? Double) ?? 0)
      let w = CGFloat((rectMap["width"] as? Double) ?? 44)
      let h = CGFloat((rectMap["height"] as? Double) ?? 44)
      let rawRect = CGRect(x: x, y: y, width: max(1, w), height: max(1, h))
      if let rootView = window.rootViewController?.view {
        anchorRect = rootView.convert(rawRect, to: window)
      } else {
        anchorRect = rawRect
      }
    }

    let isDark = (args["isDark"] as? Bool) ?? (window.traitCollection.userInterfaceStyle == .dark)
    let preferredWidth = CGFloat((args["preferredWidth"] as? Double) ?? 232.0)
    let customCornerRadius = (args["cornerRadius"] as? Double).map { CGFloat($0) }
    let customRowHeight = (args["rowHeight"] as? Double).map { CGFloat($0) }
    let customBackdropAlpha = (args["backdropAlpha"] as? Double).map { CGFloat($0) }
    let customGlassTintAlpha = (args["glassTintAlpha"] as? Double).map { CGFloat($0) }
    let alignRaw = (args["alignment"] as? String) ?? "auto"
    let alignment = LiquidGlassPopupMenuAlignment(rawValue: alignRaw) ?? .auto
    let header = LiquidGlassMenuHeader(dict: args["header"] as? [String: Any])
    let rawItems = (args["items"] as? [[String: Any]]) ?? []
    let items = rawItems.compactMap(LiquidGlassMenuItem.init(dict:))

    if items.isEmpty && header == nil {
      completion(nil)
      return
    }

    show(
      in: window,
      anchorRect: anchorRect,
      header: header,
      items: items,
      isDark: isDark,
      preferredWidth: preferredWidth,
      alignment: alignment,
      cornerRadius: customCornerRadius,
      rowHeight: customRowHeight,
      backdropAlpha: customBackdropAlpha,
      glassTintAlpha: customGlassTintAlpha,
      completion: completion
    )
  }

  static func show(
    in window: UIWindow,
    anchorRect: CGRect,
    header: LiquidGlassMenuHeader?,
    items: [LiquidGlassMenuItem],
    isDark: Bool,
    preferredWidth: CGFloat = 232,
    alignment: LiquidGlassPopupMenuAlignment = .auto,
    cornerRadius: CGFloat? = nil,
    rowHeight: CGFloat? = nil,
    backdropAlpha: CGFloat? = nil,
    glassTintAlpha: CGFloat? = nil,
    completion: @escaping (String?) -> Void
  ) {
    currentOverlay?.dismissImmediate()
    currentOverlay = nil

    window.endEditing(true)
    UIImpactFeedbackGenerator(style: .light).impactOccurred()

    var didComplete = false
    let finish: (String?) -> Void = { selectedId in
      guard !didComplete else { return }
      didComplete = true
      completion(selectedId)
    }

    let overlay = LiquidGlassPopupOverlayView(
      frame: window.bounds,
      anchorRect: anchorRect,
      header: header,
      items: items,
      isDark: isDark,
      preferredWidth: preferredWidth,
      alignment: alignment,
      customCornerRadius: cornerRadius,
      customRowHeight: rowHeight,
      customBackdropAlpha: backdropAlpha,
      customGlassTintAlpha: glassTintAlpha
    )

    overlay.onSelect = { actionId in
      finish(actionId)
    }
    overlay.onDismiss = {
      if currentOverlay === overlay {
        currentOverlay = nil
      }
      finish(nil)
    }

    currentOverlay = overlay
    window.addSubview(overlay)
    overlay.animateOpen()
  }
}

// MARK: - Native Apple Liquid Glass Popup Menu Overlay

private final class LiquidGlassPopupOverlayView: UIView {
  var onSelect: ((String) -> Void)?
  var onDismiss: (() -> Void)?

  private let anchorRect: CGRect
  private let header: LiquidGlassMenuHeader?
  private let items: [LiquidGlassMenuItem]
  private let isDark: Bool
  private let preferredWidth: CGFloat
  private let alignment: LiquidGlassPopupMenuAlignment
  private let customCornerRadius: CGFloat?
  private let customRowHeight: CGFloat?
  private let customBackdropAlpha: CGFloat?
  private let customGlassTintAlpha: CGFloat?

  private var targetFrame: CGRect = .zero
  private var anchorPointNormalized = CGPoint(x: 0.5, y: 0.0)
  private var isClosing = false

  private let dimView = UIView()
  private let cardContainer = UIView()
  private let cardGlassView = UIVisualEffectView(effect: nil)
  private let tintOverlayView = UIView()
  private let fallbackBorderLayer = CAShapeLayer()
  private let scrollView = UIScrollView()

  private var avatarTask: URLSessionDataTask?
  private weak var headerAvatarView: MenuAvatarCircleView?
  private static let avatarCache = NSCache<NSString, UIImage>()

  init(
    frame: CGRect,
    anchorRect: CGRect,
    header: LiquidGlassMenuHeader?,
    items: [LiquidGlassMenuItem],
    isDark: Bool,
    preferredWidth: CGFloat,
    alignment: LiquidGlassPopupMenuAlignment,
    customCornerRadius: CGFloat? = nil,
    customRowHeight: CGFloat? = nil,
    customBackdropAlpha: CGFloat? = nil,
    customGlassTintAlpha: CGFloat? = nil
  ) {
    self.anchorRect = anchorRect
    self.header = header
    self.items = items
    self.isDark = isDark
    self.preferredWidth = preferredWidth
    self.alignment = alignment
    self.customCornerRadius = customCornerRadius
    self.customRowHeight = customRowHeight
    self.customBackdropAlpha = customBackdropAlpha
    self.customGlassTintAlpha = customGlassTintAlpha
    super.init(frame: frame)

    overrideUserInterfaceStyle = isDark ? .dark : .light
    buildUI()
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    avatarTask?.cancel()
  }

  private func buildUI() {
    backgroundColor = .clear
    isOpaque = false

    dimView.frame = bounds
    dimView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    let resolvedBackdropAlpha = customBackdropAlpha ?? (isDark ? 0.22 : 0.08)
    dimView.backgroundColor = UIColor.black.withAlphaComponent(resolvedBackdropAlpha)
    dimView.alpha = 0
    let backdropTap = UITapGestureRecognizer(target: self, action: #selector(handleBackdropTap))
    dimView.addGestureRecognizer(backdropTap)
    addSubview(dimView)

    let safe = window?.safeAreaInsets ?? safeAreaInsets
    let sideMargin: CGFloat = 14
    let topSafe = max(safe.top, 16)
    let bottomSafe = max(safe.bottom, 16)

    let hasCheckable = items.contains(where: { $0.isCheckable || $0.isSelected })
    let cardWidth = min(max(200, preferredWidth), bounds.width - sideMargin * 2)

    let verticalPad: CGFloat = 8
    let headerHeight: CGFloat = header != nil ? 62 : 0
    let rowHeight: CGFloat = customRowHeight ?? 46
    let dividerHeight: CGFloat = 9

    var contentHeight: CGFloat = verticalPad
    if header != nil {
      contentHeight += headerHeight + 1
    }
    for (idx, item) in items.enumerated() {
      if idx > 0 && item.dividerBefore {
        contentHeight += dividerHeight
      }
      contentHeight += (item.subtitle != nil) ? 54 : rowHeight
    }
    contentHeight += verticalPad

    let maxAvailableHeight = max(180, bounds.height - topSafe - bottomSafe - 24)
    let cardHeight = min(contentHeight, maxAvailableHeight)

    // Compute horizontal placement
    let openLeftSide: Bool
    switch alignment {
    case .left:
      openLeftSide = true
    case .right:
      openLeftSide = false
    case .auto:
      openLeftSide = anchorRect.midX <= bounds.midX
    }

    var targetX: CGFloat = openLeftSide
      ? anchorRect.minX
      : (anchorRect.maxX - cardWidth)
    targetX = max(sideMargin, min(bounds.width - cardWidth - sideMargin, targetX))

    // Compute vertical placement: prefer expanding cleanly from anchor top/bottom
    let spaceBelow = (bounds.height - bottomSafe) - (anchorRect.minY + 4)
    let openBelow = spaceBelow >= min(cardHeight, 220) || anchorRect.midY < bounds.midY

    var targetY: CGFloat
    if openBelow {
      // Morph overlapping slightly from the pill top or just beneath small icon buttons
      let overlap = anchorRect.height >= 36 ? anchorRect.minY : (anchorRect.maxY + 6)
      targetY = min(overlap, bounds.height - bottomSafe - cardHeight)
      targetY = max(topSafe, targetY)
    } else {
      targetY = max(topSafe, anchorRect.minY - cardHeight - 10)
    }

    targetFrame = CGRect(x: targetX, y: targetY, width: cardWidth, height: cardHeight)

    let normX = max(0.08, min(0.92, (anchorRect.midX - targetFrame.minX) / targetFrame.width))
    let normY: CGFloat = openBelow ? 0.08 : 0.94
    anchorPointNormalized = CGPoint(x: normX, y: normY)

    cardContainer.frame = targetFrame
    cardContainer.backgroundColor = .clear
    cardContainer.layer.shadowColor = UIColor.black.cgColor
    cardContainer.layer.shadowOpacity = isDark ? 0.42 : 0.16
    cardContainer.layer.shadowRadius = 24
    cardContainer.layer.shadowOffset = CGSize(width: 0, height: 10)
    addSubview(cardContainer)

    cardGlassView.frame = cardContainer.bounds
    cardGlassView.clipsToBounds = true
    cardGlassView.overrideUserInterfaceStyle = isDark ? .dark : .light

    tintOverlayView.frame = cardGlassView.contentView.bounds
    tintOverlayView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    tintOverlayView.isUserInteractionEnabled = false
    cardGlassView.contentView.addSubview(tintOverlayView)

    let cornerRadius: CGFloat = customCornerRadius ?? 26
    let resolvedTintAlpha = customGlassTintAlpha ?? (isDark ? 0.72 : 0.78)
    if #available(iOS 26.0, *) {
      let glass = UIGlassEffect(style: .regular)
      glass.isInteractive = false
      glass.tintColor = isDark
        ? UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: resolvedTintAlpha)
        : UIColor(red: 0.98, green: 0.98, blue: 1.0, alpha: resolvedTintAlpha)
      cardGlassView.effect = glass
      cardGlassView.cornerConfiguration = .corners(radius: .fixed(cornerRadius))
      tintOverlayView.backgroundColor = .clear
    } else {
      cardGlassView.effect = UIBlurEffect(
        style: isDark ? .systemChromeMaterialDark : .systemChromeMaterialLight
      )
      let fallbackTintAlpha = customGlassTintAlpha ?? (isDark ? 0.48 : 0.55)
      tintOverlayView.backgroundColor = isDark
        ? UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: fallbackTintAlpha)
        : UIColor.white.withAlphaComponent(fallbackTintAlpha)
      cardGlassView.layer.cornerCurve = .continuous
      cardGlassView.layer.cornerRadius = cornerRadius
      fallbackBorderLayer.fillColor = UIColor.clear.cgColor
      fallbackBorderLayer.lineWidth = 0.75
      fallbackBorderLayer.strokeColor = (isDark
        ? UIColor.white.withAlphaComponent(0.20)
        : UIColor.white.withAlphaComponent(0.85)).cgColor
      fallbackBorderLayer.path = UIBezierPath(
        roundedRect: cardGlassView.bounds,
        cornerRadius: cornerRadius
      ).cgPath
      cardGlassView.layer.addSublayer(fallbackBorderLayer)
    }
    cardContainer.addSubview(cardGlassView)

    scrollView.frame = cardGlassView.contentView.bounds
    scrollView.showsVerticalScrollIndicator = false
    scrollView.alwaysBounceVertical = contentHeight > maxAvailableHeight
    cardGlassView.contentView.addSubview(scrollView)

    var yCursor: CGFloat = verticalPad

    // Optional Profile Header Row
    if let header = header {
      let headerView = buildHeaderRow(header: header, width: cardWidth, height: headerHeight)
      headerView.frame = CGRect(x: 0, y: yCursor, width: cardWidth, height: headerHeight)
      scrollView.addSubview(headerView)
      yCursor += headerHeight

      let sep = UIView(frame: CGRect(x: 16, y: yCursor, width: cardWidth - 32, height: 0.5))
      sep.backgroundColor = isDark
        ? UIColor.white.withAlphaComponent(0.14)
        : UIColor.black.withAlphaComponent(0.10)
      scrollView.addSubview(sep)
      yCursor += 1
    }

    // Menu Items
    for (idx, item) in items.enumerated() {
      if idx > 0 && item.dividerBefore {
        let sep = UIView(
          frame: CGRect(x: 0, y: yCursor + 4, width: cardWidth, height: 1.0)
        )
        sep.backgroundColor = isDark
          ? UIColor.white.withAlphaComponent(0.11)
          : UIColor.black.withAlphaComponent(0.08)
        scrollView.addSubview(sep)
        yCursor += dividerHeight
      }

      let h: CGFloat = (item.subtitle != nil) ? 54 : rowHeight
      let row = PopupMenuRowButton(
        item: item,
        hasCheckableColumn: hasCheckable,
        isDark: isDark
      )
      row.frame = CGRect(x: 6, y: yCursor, width: cardWidth - 12, height: h)
      row.onTap = { [weak self] selectedId in
        self?.animateClose {
          self?.onSelect?(selectedId)
        }
      }
      scrollView.addSubview(row)
      yCursor += h
    }

    scrollView.contentSize = CGSize(width: cardWidth, height: yCursor + verticalPad)

    // Set initial collapsed transform anchored to trigger button
    setAnchorPoint(anchorPointNormalized, for: cardContainer)
    cardContainer.transform = CGAffineTransform(scaleX: 0.22, y: 0.22)
    cardContainer.alpha = 0
  }

  private func buildHeaderRow(
    header: LiquidGlassMenuHeader,
    width: CGFloat,
    height: CGFloat
  ) -> UIView {
    let container = UIView()
    let avatarSize: CGFloat = 38
    let avatar = MenuAvatarCircleView(size: avatarSize)
    avatar.frame = CGRect(x: 16, y: (height - avatarSize) / 2, width: avatarSize, height: avatarSize)
    avatar.setInitials(from: header.title)
    container.addSubview(avatar)
    self.headerAvatarView = avatar

    if let path = header.avatarPath {
      loadHeaderAvatar(rawPath: path, authToken: header.authToken ?? "")
    }

    let textX = avatar.frame.maxX + 12
    let textW = max(60, width - textX - 16)

    let titleLabel = UILabel()
    titleLabel.text = header.title
    titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
    titleLabel.textColor = isDark ? .white : .label
    titleLabel.lineBreakMode = .byTruncatingTail
    container.addSubview(titleLabel)

    if let sub = header.subtitle {
      let subLabel = UILabel()
      subLabel.text = sub
      subLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
      subLabel.textColor = isDark
        ? UIColor.white.withAlphaComponent(0.62)
        : UIColor.secondaryLabel
      subLabel.lineBreakMode = .byTruncatingTail
      titleLabel.frame = CGRect(x: textX, y: 12, width: textW, height: 20)
      subLabel.frame = CGRect(x: textX, y: 33, width: textW, height: 16)
      container.addSubview(subLabel)
    } else {
      titleLabel.frame = CGRect(x: textX, y: 0, width: textW, height: height)
    }

    return container
  }

  private func loadHeaderAvatar(rawPath: String, authToken: String) {
    let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }

    if let cached = Self.avatarCache.object(forKey: trimmed as NSString) {
      headerAvatarView?.setImage(cached)
      return
    }

    if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://"),
       let url = URL(string: trimmed) {
      var request = URLRequest(url: url)
      if !authToken.isEmpty {
        request.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
      }
      avatarTask = URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
        guard let self = self,
              let data = data,
              let image = UIImage(data: data) else { return }
        Self.avatarCache.setObject(image, forKey: trimmed as NSString)
        DispatchQueue.main.async {
          self.headerAvatarView?.setImage(image)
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
      headerAvatarView?.setImage(image)
    }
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

  func animateOpen() {
    UIView.animate(
      withDuration: 0.38,
      delay: 0,
      usingSpringWithDamping: 0.80,
      initialSpringVelocity: 0.55,
      options: [.allowUserInteraction, .beginFromCurrentState]
    ) {
      self.dimView.alpha = 1
      self.cardContainer.transform = .identity
      self.cardContainer.alpha = 1
    }
  }

  func animateClose(completion: (() -> Void)? = nil) {
    guard !isClosing else { return }
    isClosing = true

    UIView.animate(
      withDuration: 0.24,
      delay: 0,
      usingSpringWithDamping: 0.92,
      initialSpringVelocity: 0.2,
      options: [.beginFromCurrentState]
    ) {
      self.dimView.alpha = 0
      self.cardContainer.transform = CGAffineTransform(scaleX: 0.25, y: 0.25)
      self.cardContainer.alpha = 0
    } completion: { _ in
      self.removeFromSuperview()
      if let completion = completion {
        completion()
      } else {
        self.onDismiss?()
      }
    }
  }

  func dismissImmediate() {
    isClosing = true
    removeFromSuperview()
    onDismiss?()
  }

  @objc private func handleBackdropTap() {
    animateClose()
  }
}

// MARK: - Popup Menu Row Button

private final class PopupMenuRowButton: UIControl {
  var onTap: ((String) -> Void)?
  private let item: LiquidGlassMenuItem
  private let hasCheckableColumn: Bool
  private let isDark: Bool

  private let highlightView = UIView()
  private let checkView = UIImageView()
  private let iconBadgeView = UIView()
  private let iconView = UIImageView()
  private let titleLabel = UILabel()
  private let subtitleLabel = UILabel()
  private let badgeLabel = UILabel()
  private let badgeContainer = UIView()
  private let chevronView = UIImageView()

  init(item: LiquidGlassMenuItem, hasCheckableColumn: Bool, isDark: Bool) {
    self.item = item
    self.hasCheckableColumn = hasCheckableColumn
    self.isDark = isDark
    super.init(frame: .zero)

    isEnabled = item.isEnabled
    alpha = (item.isEnabled && !item.isMuted) ? 1.0 : 0.42
    layer.cornerRadius = 18
    layer.cornerCurve = .continuous
    clipsToBounds = true

    highlightView.backgroundColor = isDark
      ? UIColor.white.withAlphaComponent(0.12)
      : UIColor.black.withAlphaComponent(0.06)
    highlightView.alpha = 0
    highlightView.isUserInteractionEnabled = false
    addSubview(highlightView)

    let fgColor: UIColor = item.isDestructive
      ? .systemRed
      : (isDark ? .white : .label)

    if hasCheckableColumn {
      checkView.image = item.isSelected
        ? UIImage(
            systemName: "checkmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
          )
        : nil
      checkView.tintColor = fgColor
      checkView.contentMode = .scaleAspectFit
      checkView.isUserInteractionEnabled = false
      addSubview(checkView)
    }

    let customIconColor = item.iconColorArgb.map(Self.colorFromArgb)
    if let badgeColor = customIconColor, item.iconBadge {
      iconBadgeView.backgroundColor = badgeColor.withAlphaComponent(isDark ? 0.24 : 0.14)
      iconBadgeView.layer.cornerRadius = 17
      iconBadgeView.layer.borderColor = badgeColor.withAlphaComponent(isDark ? 0.34 : 0.22).cgColor
      iconBadgeView.layer.borderWidth = 0.6
      iconBadgeView.isUserInteractionEnabled = false
      addSubview(iconBadgeView)

      iconView.image = UIImage(
        systemName: item.sfSymbol,
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
      )
      iconView.tintColor = badgeColor
      iconView.contentMode = .scaleAspectFit
      iconView.isUserInteractionEnabled = false
      iconBadgeView.addSubview(iconView)
    } else {
      iconBadgeView.isHidden = true
      iconView.image = UIImage(
        systemName: item.sfSymbol,
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)
      )
      iconView.tintColor = customIconColor ?? fgColor
      iconView.contentMode = .scaleAspectFit
      iconView.isUserInteractionEnabled = false
      addSubview(iconView)
    }

    titleLabel.text = item.title
    titleLabel.font = .systemFont(
      ofSize: item.iconBadge ? 17 : 16,
      weight: item.isSelected ? .semibold : (item.iconBadge ? .medium : .regular)
    )
    titleLabel.textColor = fgColor
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.isUserInteractionEnabled = false
    addSubview(titleLabel)

    if let sub = item.subtitle {
      subtitleLabel.text = sub
      subtitleLabel.font = .systemFont(ofSize: 12, weight: .regular)
      subtitleLabel.textColor = isDark
        ? UIColor.white.withAlphaComponent(0.6)
        : UIColor.secondaryLabel
      subtitleLabel.lineBreakMode = .byTruncatingTail
      subtitleLabel.isUserInteractionEnabled = false
      addSubview(subtitleLabel)
    }

    if let badge = item.badge {
      badgeContainer.backgroundColor = isDark
        ? UIColor.white.withAlphaComponent(0.14)
        : UIColor.black.withAlphaComponent(0.07)
      badgeContainer.layer.cornerRadius = 10
      badgeContainer.isUserInteractionEnabled = false
      badgeLabel.text = badge
      badgeLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
      badgeLabel.textColor = isDark
        ? UIColor.white.withAlphaComponent(0.82)
        : UIColor.secondaryLabel
      badgeLabel.textAlignment = .center
      badgeContainer.addSubview(badgeLabel)
      addSubview(badgeContainer)
    }

    if item.showChevron {
      chevronView.image = UIImage(
        systemName: "chevron.right",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
      )
      chevronView.tintColor = isDark
        ? UIColor.white.withAlphaComponent(0.35)
        : UIColor.tertiaryLabel
      chevronView.contentMode = .scaleAspectFit
      chevronView.isUserInteractionEnabled = false
      addSubview(chevronView)
    }

    addTarget(self, action: #selector(handleTap), for: .touchUpInside)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    highlightView.frame = bounds

    var x: CGFloat = 12
    if hasCheckableColumn {
      checkView.frame = CGRect(x: x, y: (bounds.height - 16) / 2, width: 16, height: 16)
      x += 22
    }

    if item.iconColorArgb != nil && item.iconBadge {
      let badgeSize: CGFloat = 34
      iconBadgeView.frame = CGRect(
        x: x,
        y: (bounds.height - badgeSize) / 2,
        width: badgeSize,
        height: badgeSize
      )
      iconView.frame = CGRect(
        x: (badgeSize - 19) / 2,
        y: (badgeSize - 19) / 2,
        width: 19,
        height: 19
      )
      x += badgeSize + 14
    } else {
      iconView.frame = CGRect(x: x, y: (bounds.height - 20) / 2, width: 22, height: 20)
      x += 32
    }

    var rightEdge: CGFloat = bounds.width - 12
    if item.showChevron {
      chevronView.frame = CGRect(
        x: rightEdge - 10,
        y: (bounds.height - 14) / 2,
        width: 10,
        height: 14
      )
      rightEdge -= 18
    }

    if let badge = item.badge {
      let size = (badge as NSString).size(withAttributes: [.font: badgeLabel.font as Any])
      let bw = max(22, ceil(size.width) + 12)
      let bh: CGFloat = 20
      badgeContainer.frame = CGRect(
        x: rightEdge - bw,
        y: (bounds.height - bh) / 2,
        width: bw,
        height: bh
      )
      badgeLabel.frame = badgeContainer.bounds
      rightEdge -= (bw + 8)
    }

    let textW = max(40, rightEdge - x)
    if item.subtitle != nil {
      titleLabel.frame = CGRect(x: x, y: 8, width: textW, height: 20)
      subtitleLabel.frame = CGRect(x: x, y: 29, width: textW, height: 15)
    } else {
      titleLabel.frame = CGRect(x: x, y: 0, width: textW, height: bounds.height)
    }
  }

  override var isHighlighted: Bool {
    didSet {
      UIView.animate(withDuration: isHighlighted ? 0.08 : 0.2) {
        self.highlightView.alpha = (self.isHighlighted && !self.item.isMuted) ? 1 : 0
      }
    }
  }

  @objc private func handleTap() {
    if !item.isMuted {
      UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    onTap?(item.id)
  }

  private static func colorFromArgb(_ argb: Int) -> UIColor {
    let a = CGFloat((argb >> 24) & 0xFF) / 255.0
    let r = CGFloat((argb >> 16) & 0xFF) / 255.0
    let g = CGFloat((argb >> 8) & 0xFF) / 255.0
    let b = CGFloat(argb & 0xFF) / 255.0
    return UIColor(red: r, green: g, blue: b, alpha: a)
  }
}

// MARK: - Circular Avatar Helper

private final class MenuAvatarCircleView: UIView {
  private let imageView = UIImageView()
  private let initialsLabel = UILabel()

  init(size: CGFloat) {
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
    let palette: [UIColor] = [
      UIColor(red: 0.20, green: 0.56, blue: 0.96, alpha: 1),
      UIColor(red: 0.21, green: 0.72, blue: 0.52, alpha: 1),
      UIColor(red: 0.62, green: 0.42, blue: 0.94, alpha: 1),
      UIColor(red: 0.92, green: 0.52, blue: 0.24, alpha: 1),
      UIColor(red: 0.85, green: 0.34, blue: 0.54, alpha: 1),
    ]
    backgroundColor = palette[abs(name.hashValue) % palette.count]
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
}
