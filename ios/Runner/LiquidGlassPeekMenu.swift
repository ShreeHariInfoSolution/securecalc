import Flutter
import UIKit

// MARK: - Factory & PlatformView Registration

final class LiquidGlassPeekMenuFactory: NSObject, FlutterPlatformViewFactory {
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
    return LiquidGlassPeekMenuPlatformView(
      frame: frame,
      viewId: viewId,
      arguments: args,
      messenger: messenger
    )
  }
}

final class LiquidGlassPeekMenuPlatformView: NSObject, FlutterPlatformView {
  private let containerView: LiquidGlassPeekMenuView
  private let channel: FlutterMethodChannel

  init(
    frame: CGRect,
    viewId: Int64,
    arguments args: Any?,
    messenger: FlutterBinaryMessenger
  ) {
    self.containerView = LiquidGlassPeekMenuView(frame: frame)
    self.channel = FlutterMethodChannel(
      name: "com.shis.securecalc/liquid_glass_peek_menu_\(viewId)",
      binaryMessenger: messenger
    )
    super.init()

    if let params = args as? [String: Any] {
      containerView.applyState(params)
    }

    containerView.onItemSelected = { [weak self] itemId in
      self?.channel.invokeMethod("onItemSelected", arguments: ["id": itemId])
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
      case "setDragFade":
        if let params = call.arguments as? [String: Any],
           let fade = params["fade"] as? Double {
          self.containerView.setDragFade(CGFloat(fade))
        }
        result(nil)
      case "animateClose":
        self.containerView.animateClose()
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

// MARK: - Item Model

private struct PeekMenuItem: Equatable {
  let id: String
  let title: String
  let sfSymbol: String
  let isDestructive: Bool
  let iconColorArgb: Int?
  let dividerBefore: Bool

  init?(dict: [String: Any]) {
    guard let id = dict["id"] as? String,
          let title = dict["title"] as? String else { return nil }
    self.id = id
    self.title = title
    self.sfSymbol = (dict["sfSymbol"] as? String) ?? "circle"
    self.isDestructive = (dict["isDestructive"] as? Bool) ?? false
    if let num = dict["iconColor"] as? NSNumber {
      self.iconColorArgb = num.intValue
    } else {
      self.iconColorArgb = nil
    }
    self.dividerBefore = (dict["dividerBefore"] as? Bool) ?? false
  }
}

// MARK: - Native Liquid Glass Peek Context Menu View

private final class LiquidGlassPeekMenuView: UIView {
  var onItemSelected: ((String) -> Void)?

  private var items: [PeekMenuItem] = []
  private var isDark: Bool = true
  private var needsScroll: Bool = false
  private var rowHeight: CGFloat = 42.0
  private var verticalPad: CGFloat = 6.0
  private var anchorX: CGFloat = 0.25
  private var cornerRadius: CGFloat = 26.0

  private var hasAnimatedOpen = false
  private var isClosing = false
  private var dragFade: CGFloat = 1.0
  private var lastLayoutSize: CGSize = .zero

  private let cardContainer = UIView()
  private let glassView = UIVisualEffectView(effect: nil)
  private let tintOverlayView = UIView()
  private let fallbackBorderLayer = CAShapeLayer()
  private let scrollView = PeekMenuScrollView()

  private var rowViews: [PeekMenuRowView] = []

  override init(frame: CGRect) {
    super.init(frame: frame)
    setupViews()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    setupViews()
  }

  private func setupViews() {
    backgroundColor = .clear
    isOpaque = false
    clipsToBounds = false

    cardContainer.backgroundColor = .clear
    cardContainer.clipsToBounds = false
    cardContainer.layer.shadowColor = UIColor.black.cgColor
    cardContainer.layer.shadowRadius = 28
    cardContainer.layer.shadowOffset = CGSize(width: 0, height: 12)
    addSubview(cardContainer)

    glassView.clipsToBounds = true
    cardContainer.addSubview(glassView)

    tintOverlayView.isUserInteractionEnabled = false
    tintOverlayView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    glassView.contentView.addSubview(tintOverlayView)

    scrollView.showsVerticalScrollIndicator = false
    scrollView.showsHorizontalScrollIndicator = false
    scrollView.backgroundColor = .clear
    scrollView.delaysContentTouches = false
    scrollView.onSelectIndex = { [weak self] idx in
      guard let self = self, idx >= 0, idx < self.items.count else { return }
      self.onItemSelected?(self.items[idx].id)
    }
    glassView.contentView.addSubview(scrollView)

    cardContainer.alpha = 0
    cardContainer.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil && !hasAnimatedOpen {
      hasAnimatedOpen = true
      setNeedsLayout()
      layoutIfNeeded()
      cardContainer.layer.anchorPoint = CGPoint(x: anchorX, y: 0.0)
      if bounds.width > 0 && bounds.height > 0 {
        cardContainer.layer.position = CGPoint(x: bounds.width * anchorX, y: 0)
      }
      UIView.animate(
        withDuration: 0.34,
        delay: 0.04,
        usingSpringWithDamping: 0.82,
        initialSpringVelocity: 0.45,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        self.cardContainer.transform = .identity
        self.cardContainer.alpha = self.dragFade
      }
    }
  }

  func applyState(_ params: [String: Any]) {
    let newIsDark = (params["isDark"] as? Bool) ?? isDark
    let newNeedsScroll = (params["needsScroll"] as? Bool) ?? needsScroll
    if let rh = params["rowHeight"] as? Double, rh > 20 {
      rowHeight = CGFloat(rh)
    }
    if let pv = params["verticalPad"] as? Double, pv >= 0 {
      verticalPad = CGFloat(pv)
    }
    if let ax = params["anchorX"] as? Double {
      anchorX = CGFloat(max(0.0, min(1.0, ax)))
    }
    if let cr = params["cornerRadius"] as? Double, cr >= 12 {
      cornerRadius = CGFloat(cr)
    }

    var newItems = items
    if let rawItems = params["items"] as? [[String: Any]] {
      newItems = rawItems.compactMap(PeekMenuItem.init(dict:))
    }

    let themeChanged = newIsDark != isDark
    let itemsChanged = newItems != items
    let scrollChanged = newNeedsScroll != needsScroll

    isDark = newIsDark
    needsScroll = newNeedsScroll
    items = newItems

    overrideUserInterfaceStyle = isDark ? .dark : .light
    glassView.overrideUserInterfaceStyle = isDark ? .dark : .light

    if themeChanged || glassView.effect == nil {
      applyGlassAppearance()
    }
    if itemsChanged || themeChanged || scrollChanged {
      rebuildRows()
    }
    setNeedsLayout()
  }

  func setDragFade(_ fade: CGFloat) {
    guard !isClosing else { return }
    let clamped = max(0, min(1, fade))
    dragFade = clamped
    if hasAnimatedOpen {
      cardContainer.alpha = clamped
    }
  }

  func animateClose() {
    guard !isClosing else { return }
    isClosing = true
    UIView.animate(
      withDuration: 0.18,
      delay: 0,
      options: [.curveEaseIn, .beginFromCurrentState]
    ) {
      self.cardContainer.alpha = 0
      self.cardContainer.transform = CGAffineTransform(scaleX: 0.90, y: 0.90)
    }
  }

  private func applyGlassAppearance() {
    cardContainer.layer.shadowOpacity = isDark ? 0.36 : 0.16

    if #available(iOS 26.0, *) {
      let glass = UIGlassEffect(style: .regular)
      glass.isInteractive = true
      glass.tintColor = isDark
        ? UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 0.56)
        : UIColor(red: 0.98, green: 0.98, blue: 1.0, alpha: 0.68)
      glassView.effect = glass
      glassView.cornerConfiguration = .corners(radius: .fixed(cornerRadius))
      tintOverlayView.backgroundColor = .clear
      fallbackBorderLayer.removeFromSuperlayer()
    } else {
      glassView.effect = UIBlurEffect(
        style: isDark ? .systemChromeMaterialDark : .systemChromeMaterialLight
      )
      tintOverlayView.backgroundColor = isDark
        ? UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 0.42)
        : UIColor.white.withAlphaComponent(0.52)
      glassView.layer.cornerCurve = .continuous
      glassView.layer.cornerRadius = cornerRadius
      fallbackBorderLayer.fillColor = UIColor.clear.cgColor
      fallbackBorderLayer.lineWidth = 0.75
      fallbackBorderLayer.strokeColor = (isDark
        ? UIColor.white.withAlphaComponent(0.18)
        : UIColor.white.withAlphaComponent(0.85)).cgColor
      if fallbackBorderLayer.superlayer == nil {
        glassView.layer.addSublayer(fallbackBorderLayer)
      }
    }
  }

  private func rebuildRows() {
    rowViews.forEach { $0.removeFromSuperview() }
    rowViews.removeAll()

    for (index, item) in items.enumerated() {
      let row = PeekMenuRowView(
        item: item,
        index: index,
        isDark: isDark,
        enableDirectTap: needsScroll
      )
      row.onTap = { [weak self] selectedId in
        self?.onItemSelected?(selectedId)
      }
      scrollView.addSubview(row)
      rowViews.append(row)
    }
    scrollView.rowViews = rowViews
    scrollView.isScrollEnabled = needsScroll
    scrollView.alwaysBounceVertical = needsScroll
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 0 && bounds.height > 0 else { return }

    let currentAnchor = cardContainer.layer.anchorPoint
    cardContainer.bounds = bounds
    cardContainer.layer.position = CGPoint(
      x: bounds.width * currentAnchor.x,
      y: bounds.height * currentAnchor.y
    )

    glassView.frame = cardContainer.bounds
    tintOverlayView.frame = glassView.contentView.bounds
    scrollView.frame = glassView.contentView.bounds

    if #unavailable(iOS 26.0) {
      fallbackBorderLayer.path = UIBezierPath(
        roundedRect: glassView.bounds,
        cornerRadius: cornerRadius
      ).cgPath
    }

    let w = bounds.width
    var y: CGFloat = verticalPad
    for (index, row) in rowViews.enumerated() {
      let hasDivider = index > 0 && index < items.count && items[index].dividerBefore
      let extraH: CGFloat = hasDivider ? 9.0 : 0.0
      row.frame = CGRect(x: 6, y: y, width: max(0, w - 12), height: rowHeight + extraH)
      y += rowHeight + extraH
    }
    let contentH = y + verticalPad
    scrollView.contentSize = CGSize(width: w, height: contentH)
    let shouldScroll = needsScroll || contentH > bounds.height + 1.0
    scrollView.isScrollEnabled = shouldScroll
    scrollView.alwaysBounceVertical = shouldScroll
    for row in rowViews {
      row.enableDirectTap = shouldScroll
    }

    lastLayoutSize = bounds.size
  }
}

// MARK: - Touch-Tracking ScrollView (WhatsApp Finger-Slide Hover Highlight)

private final class PeekMenuScrollView: UIScrollView {
  var rowViews: [PeekMenuRowView] = []
  var onSelectIndex: ((Int) -> Void)?

  private var highlightedIndex: Int?
  private var trackingHover = false
  private let selectionHaptic = UISelectionFeedbackGenerator()

  private func rowIndex(at point: CGPoint) -> Int? {
    for (idx, row) in rowViews.enumerated() {
      if row.frame.contains(point) {
        return idx
      }
    }
    return nil
  }

  private func updateHighlight(to newIndex: Int?, haptic: Bool) {
    guard newIndex != highlightedIndex else { return }
    if let oldIdx = highlightedIndex, oldIdx < rowViews.count {
      rowViews[oldIdx].setRowHighlighted(false)
    }
    highlightedIndex = newIndex
    if let idx = newIndex, idx < rowViews.count {
      rowViews[idx].setRowHighlighted(true)
      if haptic {
        selectionHaptic.selectionChanged()
      }
    }
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    if isScrollEnabled {
      super.touchesBegan(touches, with: event)
      return
    }
    guard let touch = touches.first else { return }
    trackingHover = true
    selectionHaptic.prepare()
    let pt = touch.location(in: self)
    updateHighlight(to: rowIndex(at: pt), haptic: false)
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    if isScrollEnabled || !trackingHover {
      super.touchesMoved(touches, with: event)
      return
    }
    guard let touch = touches.first else { return }
    let pt = touch.location(in: self)
    updateHighlight(to: rowIndex(at: pt), haptic: true)
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    if isScrollEnabled || !trackingHover {
      super.touchesEnded(touches, with: event)
      return
    }
    trackingHover = false
    let pt = touches.first?.location(in: self)
    let releaseIdx = pt.flatMap { rowIndex(at: $0) }
    updateHighlight(to: nil, haptic: false)
    if let idx = releaseIdx {
      selectionHaptic.selectionChanged()
      onSelectIndex?(idx)
    }
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    if isScrollEnabled || !trackingHover {
      super.touchesCancelled(touches, with: event)
      return
    }
    trackingHover = false
    updateHighlight(to: nil, haptic: false)
  }
}

// MARK: - Row View

private final class PeekMenuRowView: UIView {
  var onTap: ((String) -> Void)?
  var enableDirectTap: Bool {
    didSet {
      tapRecognizer.isEnabled = enableDirectTap
    }
  }

  private let item: PeekMenuItem
  private let isDark: Bool
  private let hasTopDivider: Bool

  private let dividerView = UIView()
  private let highlightView = UIView()
  private let iconView = UIImageView()
  private let titleLabel = UILabel()
  private lazy var tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap))

  private static func colorFromArgb(_ argb: Int) -> UIColor {
    let a = CGFloat((argb >> 24) & 0xFF) / 255.0
    let r = CGFloat((argb >> 16) & 0xFF) / 255.0
    let g = CGFloat((argb >> 8) & 0xFF) / 255.0
    let b = CGFloat(argb & 0xFF) / 255.0
    return UIColor(red: r, green: g, blue: b, alpha: a)
  }

  init(item: PeekMenuItem, index: Int, isDark: Bool, enableDirectTap: Bool) {
    self.item = item
    self.isDark = isDark
    self.hasTopDivider = index > 0 && item.dividerBefore
    self.enableDirectTap = enableDirectTap
    super.init(frame: .zero)

    tag = index
    clipsToBounds = true

    if hasTopDivider {
      dividerView.backgroundColor = isDark
        ? UIColor.white.withAlphaComponent(0.14)
        : UIColor.black.withAlphaComponent(0.10)
      dividerView.isUserInteractionEnabled = false
      addSubview(dividerView)
    }

    highlightView.backgroundColor = isDark
      ? UIColor.white.withAlphaComponent(0.14)
      : UIColor.black.withAlphaComponent(0.08)
    highlightView.alpha = 0
    highlightView.layer.cornerRadius = 15
    highlightView.layer.cornerCurve = .continuous
    highlightView.isUserInteractionEnabled = false
    addSubview(highlightView)

    let fgColor: UIColor = item.isDestructive
      ? .systemRed
      : (isDark ? .white : .label)
    let customColor = item.iconColorArgb.map(Self.colorFromArgb)

    iconView.image = UIImage(
      systemName: item.sfSymbol,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 16.5, weight: .regular)
    )
    iconView.tintColor = customColor ?? fgColor
    iconView.contentMode = .scaleAspectFit
    iconView.isUserInteractionEnabled = false
    addSubview(iconView)

    titleLabel.text = item.title
    titleLabel.font = .systemFont(ofSize: 15.5, weight: .regular)
    titleLabel.textColor = fgColor
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.isUserInteractionEnabled = false
    addSubview(titleLabel)

    tapRecognizer.isEnabled = enableDirectTap
    addGestureRecognizer(tapRecognizer)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let topOffset: CGFloat = hasTopDivider ? 9.0 : 0.0
    if hasTopDivider {
      dividerView.frame = CGRect(x: 10, y: 4.0, width: max(0, bounds.width - 20), height: 0.5)
    }
    let rowBounds = CGRect(
      x: 0,
      y: topOffset,
      width: bounds.width,
      height: max(0, bounds.height - topOffset)
    )
    highlightView.frame = rowBounds
    iconView.frame = CGRect(
      x: 14,
      y: topOffset + (rowBounds.height - 20) / 2,
      width: 22,
      height: 20
    )
    let textX = iconView.frame.maxX + 12
    titleLabel.frame = CGRect(
      x: textX,
      y: topOffset,
      width: max(40, bounds.width - textX - 12),
      height: rowBounds.height
    )
  }

  func setRowHighlighted(_ highlighted: Bool) {
    UIView.animate(withDuration: highlighted ? 0.06 : 0.14) {
      self.highlightView.alpha = highlighted ? 1 : 0
    }
  }

  @objc private func handleTap() {
    UISelectionFeedbackGenerator().selectionChanged()
    setRowHighlighted(true)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { [weak self] in
      guard let self = self else { return }
      self.setRowHighlighted(false)
      self.onTap?(self.item.id)
    }
  }
}

// MARK: - Native Liquid Glass Reaction Bar (Capsule Pill)

final class LiquidGlassReactionBarFactory: NSObject, FlutterPlatformViewFactory {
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
    return LiquidGlassReactionBarPlatformView(
      frame: frame,
      viewId: viewId,
      arguments: args,
      messenger: messenger
    )
  }
}

final class LiquidGlassReactionBarPlatformView: NSObject, FlutterPlatformView {
  private let containerView: LiquidGlassReactionBarView
  private let channel: FlutterMethodChannel

  init(
    frame: CGRect,
    viewId: Int64,
    arguments args: Any?,
    messenger: FlutterBinaryMessenger
  ) {
    self.containerView = LiquidGlassReactionBarView(frame: frame)
    self.channel = FlutterMethodChannel(
      name: "com.shis.securecalc/liquid_glass_reaction_bar_\(viewId)",
      binaryMessenger: messenger
    )
    super.init()

    if let params = args as? [String: Any] {
      containerView.applyState(params)
    }

    containerView.onEmojiSelected = { [weak self] emoji in
      self?.channel.invokeMethod("onEmojiSelected", arguments: ["emoji": emoji])
    }
    containerView.onMoreTap = { [weak self] in
      self?.channel.invokeMethod("onMoreTap", arguments: nil)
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
      case "animateClose":
        self.containerView.animateClose()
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

private final class LiquidGlassReactionBarView: UIView {
  var onEmojiSelected: ((String) -> Void)?
  var onMoreTap: (() -> Void)?

  private var emojis: [String] = []
  private var currentReaction: String?
  private var isDark: Bool = true
  private var anchorX: CGFloat = 0.85

  private var hasAnimatedOpen = false
  private var isClosing = false

  private let cardContainer = UIView()
  private let glassView = UIVisualEffectView(effect: nil)
  private let tintOverlayView = UIView()
  private let fallbackBorderLayer = CAShapeLayer()
  private let itemsContainer = UIView()

  private var itemButtons: [UIControl] = []

  override init(frame: CGRect) {
    super.init(frame: frame)
    setupViews()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    setupViews()
  }

  private func setupViews() {
    backgroundColor = .clear
    isOpaque = false
    clipsToBounds = false

    cardContainer.backgroundColor = .clear
    cardContainer.clipsToBounds = false
    cardContainer.layer.shadowColor = UIColor.black.cgColor
    cardContainer.layer.shadowRadius = 22
    cardContainer.layer.shadowOffset = CGSize(width: 0, height: 8)
    addSubview(cardContainer)

    glassView.clipsToBounds = true
    cardContainer.addSubview(glassView)

    tintOverlayView.isUserInteractionEnabled = false
    tintOverlayView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    glassView.contentView.addSubview(tintOverlayView)

    itemsContainer.backgroundColor = .clear
    itemsContainer.isUserInteractionEnabled = true
    glassView.contentView.addSubview(itemsContainer)

    cardContainer.alpha = 0
    cardContainer.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil && !hasAnimatedOpen {
      hasAnimatedOpen = true
      setNeedsLayout()
      layoutIfNeeded()
      cardContainer.layer.anchorPoint = CGPoint(x: anchorX, y: 1.0)
      if bounds.width > 0 && bounds.height > 0 {
        cardContainer.layer.position = CGPoint(x: bounds.width * anchorX, y: bounds.height)
      }
      UIView.animate(
        withDuration: 0.34,
        delay: 0.02,
        usingSpringWithDamping: 0.78,
        initialSpringVelocity: 0.55,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        self.cardContainer.transform = .identity
        self.cardContainer.alpha = 1
      }
      for (idx, btn) in itemButtons.enumerated() {
        (btn as? ReactionEmojiControl)?.animatePopIn(delay: 0.04 + Double(idx) * 0.025)
      }
    }
  }

  func applyState(_ params: [String: Any]) {
    let newIsDark = (params["isDark"] as? Bool) ?? isDark
    let newCurrent = (params["currentReaction"] as? String)
    let newEmojis = (params["emojis"] as? [String]) ?? emojis
    if let ax = params["anchorX"] as? Double {
      anchorX = CGFloat(max(0.0, min(1.0, ax)))
    }

    let themeChanged = newIsDark != isDark
    let contentChanged = newEmojis != emojis || newCurrent != currentReaction

    isDark = newIsDark
    emojis = newEmojis
    currentReaction = newCurrent

    overrideUserInterfaceStyle = isDark ? .dark : .light
    glassView.overrideUserInterfaceStyle = isDark ? .dark : .light

    if themeChanged || glassView.effect == nil {
      applyGlassAppearance()
    }
    if contentChanged || themeChanged {
      rebuildItems()
    }
    setNeedsLayout()
  }

  func animateClose() {
    guard !isClosing else { return }
    isClosing = true
    UIView.animate(
      withDuration: 0.16,
      delay: 0,
      options: [.curveEaseIn, .beginFromCurrentState]
    ) {
      self.cardContainer.alpha = 0
      self.cardContainer.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
    }
  }

  private func applyGlassAppearance() {
    cardContainer.layer.shadowOpacity = isDark ? 0.36 : 0.15

    if #available(iOS 26.0, *) {
      let glass = UIGlassEffect(style: .regular)
      glass.isInteractive = true
      glass.tintColor = isDark
        ? UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 0.56)
        : UIColor(red: 0.98, green: 0.98, blue: 1.0, alpha: 0.68)
      glassView.effect = glass
      glassView.cornerConfiguration = .capsule()
      tintOverlayView.backgroundColor = .clear
      fallbackBorderLayer.removeFromSuperlayer()
    } else {
      glassView.effect = UIBlurEffect(
        style: isDark ? .systemChromeMaterialDark : .systemChromeMaterialLight
      )
      tintOverlayView.backgroundColor = isDark
        ? UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 0.42)
        : UIColor.white.withAlphaComponent(0.52)
      glassView.layer.cornerCurve = .continuous
      glassView.layer.cornerRadius = max(12, bounds.height / 2)
      fallbackBorderLayer.fillColor = UIColor.clear.cgColor
      fallbackBorderLayer.lineWidth = 0.75
      fallbackBorderLayer.strokeColor = (isDark
        ? UIColor.white.withAlphaComponent(0.18)
        : UIColor.white.withAlphaComponent(0.85)).cgColor
      if fallbackBorderLayer.superlayer == nil {
        glassView.layer.addSublayer(fallbackBorderLayer)
      }
    }
  }

  private func rebuildItems() {
    itemButtons.forEach { $0.removeFromSuperview() }
    itemButtons.removeAll()

    for (idx, emoji) in emojis.enumerated() {
      let isSelected = (currentReaction != nil && currentReaction == emoji)
      let btn = ReactionEmojiControl(
        emoji: emoji,
        isSelected: isSelected,
        isDark: isDark
      )
      btn.onTap = { [weak self] in
        self?.onEmojiSelected?(emoji)
      }
      itemsContainer.addSubview(btn)
      itemButtons.append(btn)

      if window != nil && hasAnimatedOpen {
        btn.animatePopIn(delay: Double(idx) * 0.02)
      }
    }

    let moreBtn = ReactionMoreControl(isDark: isDark)
    moreBtn.onTap = { [weak self] in
      self?.onMoreTap?()
    }
    itemsContainer.addSubview(moreBtn)
    itemButtons.append(moreBtn)

    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 0 && bounds.height > 0 else { return }

    let currentAnchor = cardContainer.layer.anchorPoint
    cardContainer.bounds = bounds
    cardContainer.layer.position = CGPoint(
      x: bounds.width * currentAnchor.x,
      y: bounds.height * currentAnchor.y
    )

    glassView.frame = cardContainer.bounds
    tintOverlayView.frame = glassView.contentView.bounds
    itemsContainer.frame = glassView.contentView.bounds.insetBy(dx: 8, dy: 4)

    let count = itemButtons.count
    if count > 0 && itemsContainer.bounds.width > 0 && itemsContainer.bounds.height > 0 {
      let spacing: CGFloat = 2.0
      let totalSpacing = spacing * CGFloat(max(0, count - 1))
      let itemW = max(24.0, (itemsContainer.bounds.width - totalSpacing) / CGFloat(count))
      let itemH = itemsContainer.bounds.height
      for (idx, btn) in itemButtons.enumerated() {
        let x = CGFloat(idx) * (itemW + spacing)
        btn.frame = CGRect(x: x, y: 0, width: itemW, height: itemH)
      }
    }

    if #unavailable(iOS 26.0) {
      let radius = bounds.height / 2
      glassView.layer.cornerRadius = radius
      fallbackBorderLayer.path = UIBezierPath(
        roundedRect: glassView.bounds,
        cornerRadius: radius
      ).cgPath
    }
  }
}

private final class ReactionEmojiControl: UIControl {
  var onTap: (() -> Void)?

  private let contentContainer = UIView()
  private let selectionPill = UIView()
  private let label = UILabel()

  override var intrinsicContentSize: CGSize {
    return CGSize(width: 40, height: 40)
  }

  init(emoji: String, isSelected: Bool, isDark: Bool) {
    super.init(frame: .zero)
    contentContainer.isUserInteractionEnabled = false
    addSubview(contentContainer)

    selectionPill.isUserInteractionEnabled = false
    selectionPill.backgroundColor = isSelected
      ? (isDark ? UIColor.white.withAlphaComponent(0.22) : UIColor.black.withAlphaComponent(0.11))
      : .clear
    selectionPill.layer.cornerRadius = 19
    contentContainer.addSubview(selectionPill)

    label.text = emoji
    label.font = .systemFont(ofSize: 26)
    label.textAlignment = .center
    label.adjustsFontSizeToFitWidth = true
    label.minimumScaleFactor = 0.75
    label.isUserInteractionEnabled = false
    contentContainer.addSubview(label)

    addTarget(self, action: #selector(touchDown), for: [.touchDown, .touchDragEnter])
    addTarget(self, action: #selector(touchUpOutside), for: [.touchCancel, .touchDragExit])
    addTarget(self, action: #selector(touchUpInside), for: .touchUpInside)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func animatePopIn(delay: TimeInterval) {
    contentContainer.transform = CGAffineTransform(scaleX: 0.5, y: 0.5)
    contentContainer.alpha = 0
    UIView.animate(
      withDuration: 0.34,
      delay: delay,
      usingSpringWithDamping: 0.68,
      initialSpringVelocity: 0.7,
      options: [.allowUserInteraction, .beginFromCurrentState]
    ) {
      self.contentContainer.transform = .identity
      self.contentContainer.alpha = 1
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    contentContainer.bounds = bounds
    contentContainer.center = CGPoint(x: bounds.midX, y: bounds.midY)

    let pillSize = min(bounds.width, bounds.height, 38.0)
    selectionPill.frame = CGRect(
      x: (bounds.width - pillSize) / 2,
      y: (bounds.height - pillSize) / 2,
      width: pillSize,
      height: pillSize
    )
    selectionPill.layer.cornerRadius = pillSize / 2
    label.frame = contentContainer.bounds
  }

  @objc private func touchDown() {
    UIView.animate(withDuration: 0.10) {
      self.contentContainer.transform = CGAffineTransform(scaleX: 1.28, y: 1.28)
    }
  }

  @objc private func touchUpOutside() {
    UIView.animate(withDuration: 0.14) {
      self.contentContainer.transform = .identity
    }
  }

  @objc private func touchUpInside() {
    UISelectionFeedbackGenerator().selectionChanged()
    UIView.animate(
      withDuration: 0.16,
      delay: 0,
      usingSpringWithDamping: 0.6,
      initialSpringVelocity: 0.8
    ) {
      self.contentContainer.transform = CGAffineTransform(scaleX: 1.45, y: 1.45)
    } completion: { _ in
      self.onTap?()
    }
  }
}

private final class ReactionMoreControl: UIControl {
  var onTap: (() -> Void)?

  private let contentContainer = UIView()
  private let circleBg = UIView()
  private let iconView = UIImageView()

  override var intrinsicContentSize: CGSize {
    return CGSize(width: 40, height: 40)
  }

  init(isDark: Bool) {
    super.init(frame: .zero)
    contentContainer.isUserInteractionEnabled = false
    addSubview(contentContainer)

    circleBg.isUserInteractionEnabled = false
    circleBg.backgroundColor = isDark
      ? UIColor.white.withAlphaComponent(0.12)
      : UIColor.black.withAlphaComponent(0.07)
    contentContainer.addSubview(circleBg)

    iconView.image = UIImage(
      systemName: "plus",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
    )
    iconView.tintColor = isDark ? UIColor.white.withAlphaComponent(0.75) : UIColor.black.withAlphaComponent(0.6)
    iconView.contentMode = .center
    iconView.isUserInteractionEnabled = false
    contentContainer.addSubview(iconView)

    addTarget(self, action: #selector(touchDown), for: [.touchDown, .touchDragEnter])
    addTarget(self, action: #selector(touchUpOutside), for: [.touchCancel, .touchDragExit])
    addTarget(self, action: #selector(touchUpInside), for: .touchUpInside)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    contentContainer.bounds = bounds
    contentContainer.center = CGPoint(x: bounds.midX, y: bounds.midY)

    let size = min(bounds.width, bounds.height, 34.0)
    circleBg.frame = CGRect(
      x: (bounds.width - size) / 2,
      y: (bounds.height - size) / 2,
      width: size,
      height: size
    )
    circleBg.layer.cornerRadius = size / 2
    iconView.frame = circleBg.frame
  }

  @objc private func touchDown() {
    UIView.animate(withDuration: 0.10) {
      self.contentContainer.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
    }
  }

  @objc private func touchUpOutside() {
    UIView.animate(withDuration: 0.14) {
      self.contentContainer.transform = .identity
    }
  }

  @objc private func touchUpInside() {
    UISelectionFeedbackGenerator().selectionChanged()
    UIView.animate(withDuration: 0.12) {
      self.contentContainer.transform = .identity
    }
    onTap?()
  }
}
