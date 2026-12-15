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

  init?(dict: [String: Any]) {
    guard let id = dict["id"] as? String,
          let title = dict["title"] as? String else { return nil }
    self.id = id
    self.title = title
    self.sfSymbol = (dict["sfSymbol"] as? String) ?? "circle"
    self.isDestructive = (dict["isDestructive"] as? Bool) ?? false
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
      cardContainer.layer.anchorPoint = CGPoint(x: 0.25, y: 0.0)
      if bounds.width > 0 && bounds.height > 0 {
        cardContainer.layer.position = CGPoint(x: bounds.width * 0.25, y: 0)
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
    let cornerRadius: CGFloat = 26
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
        cornerRadius: 26
      ).cgPath
    }

    let w = bounds.width
    var y: CGFloat = verticalPad
    for row in rowViews {
      row.frame = CGRect(x: 6, y: y, width: max(0, w - 12), height: rowHeight)
      y += rowHeight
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

  private let highlightView = UIView()
  private let iconView = UIImageView()
  private let titleLabel = UILabel()
  private lazy var tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap))

  init(item: PeekMenuItem, index: Int, isDark: Bool, enableDirectTap: Bool) {
    self.item = item
    self.isDark = isDark
    self.enableDirectTap = enableDirectTap
    super.init(frame: .zero)

    tag = index
    layer.cornerRadius = 15
    layer.cornerCurve = .continuous
    clipsToBounds = true

    highlightView.backgroundColor = isDark
      ? UIColor.white.withAlphaComponent(0.14)
      : UIColor.black.withAlphaComponent(0.08)
    highlightView.alpha = 0
    highlightView.isUserInteractionEnabled = false
    addSubview(highlightView)

    let fgColor: UIColor = item.isDestructive
      ? .systemRed
      : (isDark ? .white : .label)

    iconView.image = UIImage(
      systemName: item.sfSymbol,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 16.5, weight: .regular)
    )
    iconView.tintColor = fgColor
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
    highlightView.frame = bounds
    iconView.frame = CGRect(x: 14, y: (bounds.height - 20) / 2, width: 22, height: 20)
    let textX = iconView.frame.maxX + 12
    titleLabel.frame = CGRect(
      x: textX,
      y: 0,
      width: max(40, bounds.width - textX - 12),
      height: bounds.height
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
