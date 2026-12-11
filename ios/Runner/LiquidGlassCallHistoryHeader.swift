import Flutter
import UIKit

// MARK: - Factory & Registration

final class LiquidGlassCallHistoryHeaderFactory: NSObject, FlutterPlatformViewFactory {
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
    return LiquidGlassCallHistoryHeaderPlatformView(
      frame: frame,
      viewId: viewId,
      arguments: args,
      messenger: messenger
    )
  }
}

// MARK: - PlatformView Wrapper

final class LiquidGlassCallHistoryHeaderPlatformView: NSObject, FlutterPlatformView {
  private let containerView: LiquidGlassCallHistoryHeaderView
  private let channel: FlutterMethodChannel

  init(
    frame: CGRect,
    viewId: Int64,
    arguments args: Any?,
    messenger: FlutterBinaryMessenger
  ) {
    self.containerView = LiquidGlassCallHistoryHeaderView(frame: frame)
    self.channel = FlutterMethodChannel(
      name: "com.shis.securecalc/liquid_glass_call_history_header_\(viewId)",
      binaryMessenger: messenger
    )
    super.init()

    if let params = args as? [String: Any] {
      containerView.applyState(params)
    }

    containerView.onFilterChanged = { [weak self] filter in
      self?.channel.invokeMethod("onFilterChanged", arguments: ["filter": filter])
    }
    containerView.onSelectModeRequested = { [weak self] in
      self?.channel.invokeMethod("onSelectModeRequested", arguments: nil)
    }
    containerView.onClearAllRequested = { [weak self] in
      self?.channel.invokeMethod("onClearAllRequested", arguments: nil)
    }
    containerView.onSelectAllToggle = { [weak self] in
      self?.channel.invokeMethod("onSelectAllToggle", arguments: nil)
    }
    containerView.onDoneSelection = { [weak self] in
      self?.channel.invokeMethod("onDoneSelection", arguments: nil)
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

// MARK: - Native iOS Liquid Glass Call History Header

private final class LiquidGlassCallHistoryHeaderView: UIView {
  var onFilterChanged: ((String) -> Void)?
  var onSelectModeRequested: (() -> Void)?
  var onClearAllRequested: (() -> Void)?
  var onSelectAllToggle: (() -> Void)?
  var onDoneSelection: (() -> Void)?

  // State
  private var filter: String = "all" // "all" | "missed"
  private var isDark: Bool = false
  private var isSelectionMode: Bool = false
  private var selectedCount: Int = 0
  private var totalCount: Int = 0
  private var missedCount: Int = 0
  private var allFilteredSelected: Bool = false
  private var userName: String = "Profile"
  private var avatarPath: String = ""
  private var authToken: String = ""
  private var topInset: CGFloat = 0

  // Glass host
  private let hostEffectView = UIVisualEffectView(effect: nil)

  // Normal mode pills
  private let editPill = CallHeaderGlassCapsule()
  private let editLabel = UILabel()

  private let segmentedControl = LiquidGlassSegmentedPill(items: ["All", "Missed"])

  private let filterPill = CallHeaderGlassCapsule()
  private let filterIconView = UIImageView()
  private let filterBadgeContainer = UIView()
  private let filterBadgeLabel = UILabel()

  // Selection mode pills
  private let selectAllPill = CallHeaderGlassCapsule()
  private let selectAllLabel = UILabel()

  private let selectionCountPill = CallHeaderGlassCapsule()
  private let selectionCountLabel = UILabel()

  private let donePill = CallHeaderGlassCapsule()
  private let doneLabel = UILabel()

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

    hostEffectView.backgroundColor = .clear
    hostEffectView.isOpaque = false
    hostEffectView.clipsToBounds = false
    if #available(iOS 26.0, *) {
      let container = UIGlassContainerEffect()
      container.spacing = 10
      hostEffectView.effect = container
    }
    addSubview(hostEffectView)

    // 1. Edit Pill
    editPill.onTap = { [weak self] in
      self?.openEditMenu()
    }
    editLabel.text = "Edit"
    editLabel.font = .systemFont(ofSize: 16.5, weight: .medium)
    editLabel.textAlignment = .center
    editPill.bodyView.addSubview(editLabel)
    hostEffectView.contentView.addSubview(editPill)

    // 2. Center Liquid Glass Segmented Pill (All | Missed)
    segmentedControl.onSelectIndex = { [weak self] index in
      let nextFilter = index == 1 ? "missed" : "all"
      guard let self = self else { return }
      if self.filter != nextFilter {
        self.filter = nextFilter
        self.updateFilterBadgeVisibility()
        self.onFilterChanged?(nextFilter)
      }
    }
    hostEffectView.contentView.addSubview(segmentedControl)

    // 3. Filter Circle Button
    filterPill.onTap = { [weak self] in
      self?.openFilterMenu()
    }
    filterIconView.image = UIImage(
      systemName: "line.3.horizontal.decrease",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
    )
    filterIconView.contentMode = .scaleAspectFit
    filterPill.bodyView.addSubview(filterIconView)

    filterBadgeContainer.backgroundColor = .systemBlue
    filterBadgeContainer.layer.cornerCurve = .continuous
    filterBadgeContainer.isHidden = true
    filterBadgeLabel.text = "1"
    filterBadgeLabel.font = .systemFont(ofSize: 11, weight: .bold)
    filterBadgeLabel.textColor = .white
    filterBadgeLabel.textAlignment = .center
    filterBadgeContainer.addSubview(filterBadgeLabel)
    filterPill.addSubview(filterBadgeContainer)
    hostEffectView.contentView.addSubview(filterPill)

    // 4. Selection Mode Controls
    selectAllPill.onTap = { [weak self] in
      self?.onSelectAllToggle?()
    }
    selectAllLabel.font = .systemFont(ofSize: 15, weight: .semibold)
    selectAllLabel.textAlignment = .center
    selectAllPill.bodyView.addSubview(selectAllLabel)
    hostEffectView.contentView.addSubview(selectAllPill)

    selectionCountLabel.font = .systemFont(ofSize: 14.5, weight: .semibold)
    selectionCountLabel.textAlignment = .center
    selectionCountPill.bodyView.addSubview(selectionCountLabel)
    hostEffectView.contentView.addSubview(selectionCountPill)

    donePill.onTap = { [weak self] in
      self?.onDoneSelection?()
    }
    doneLabel.text = "Done"
    doneLabel.font = .systemFont(ofSize: 16, weight: .semibold)
    doneLabel.textAlignment = .center
    doneLabel.textColor = .systemBlue
    donePill.bodyView.addSubview(doneLabel)
    hostEffectView.contentView.addSubview(donePill)

    applyAppearance()
    updateModeVisibility()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 0, bounds.height > 0 else { return }

    hostEffectView.frame = bounds

    let pillHeight: CGFloat = 44
    let safeTop = max(topInset, safeAreaInsets.top)
    let rowY = max(4, min(bounds.height - pillHeight - 16, safeTop + 4))
    let sideMargin: CGFloat = 16

    // Normal mode layout
    let editTextWidth = ceil(("Edit" as NSString).size(withAttributes: [.font: editLabel.font as Any]).width)
    let editWidth = max(66, editTextWidth + 30)
    editPill.frame = CGRect(x: sideMargin, y: rowY, width: editWidth, height: pillHeight)
    editPill.setNeedsLayout()
    editPill.layoutIfNeeded()
    editLabel.frame = editPill.bodyView.bounds

    let filterSize: CGFloat = 44
    filterPill.frame = CGRect(
      x: bounds.width - sideMargin - filterSize,
      y: rowY,
      width: filterSize,
      height: filterSize
    )
    filterPill.setNeedsLayout()
    filterPill.layoutIfNeeded()
    filterIconView.frame = CGRect(
      x: (filterSize - 20) / 2,
      y: (filterSize - 20) / 2,
      width: 20,
      height: 20
    )
    filterBadgeContainer.frame = CGRect(x: filterSize - 15, y: -3, width: 18, height: 18)
    filterBadgeContainer.layer.cornerRadius = 9
    filterBadgeLabel.frame = filterBadgeContainer.bounds

    let maxSegmentSpace = max(140, filterPill.frame.minX - editPill.frame.maxX - 20)
    let segmentWidth = min(172, maxSegmentSpace)
    let segmentX = (bounds.width - segmentWidth) / 2
    let clampedSegmentX = max(
      editPill.frame.maxX + 10,
      min(filterPill.frame.minX - segmentWidth - 10, segmentX)
    )
    segmentedControl.frame = CGRect(
      x: clampedSegmentX,
      y: rowY,
      width: segmentWidth,
      height: pillHeight
    )

    // Selection mode layout
    let selectAllText = allFilteredSelected ? "Deselect All" : "Select All"
    selectAllLabel.text = selectAllText
    let selectAllTextW = ceil((selectAllText as NSString).size(withAttributes: [.font: selectAllLabel.font as Any]).width)
    let selectAllW = max(92, selectAllTextW + 26)
    selectAllPill.frame = CGRect(x: sideMargin, y: rowY, width: selectAllW, height: pillHeight)
    selectAllPill.setNeedsLayout()
    selectAllPill.layoutIfNeeded()
    selectAllLabel.frame = selectAllPill.bodyView.bounds

    let doneTextW = ceil(("Done" as NSString).size(withAttributes: [.font: doneLabel.font as Any]).width)
    let doneW = max(68, doneTextW + 28)
    donePill.frame = CGRect(
      x: bounds.width - sideMargin - doneW,
      y: rowY,
      width: doneW,
      height: pillHeight
    )
    donePill.setNeedsLayout()
    donePill.layoutIfNeeded()
    doneLabel.frame = donePill.bodyView.bounds

    let countText = "\(selectedCount) Selected"
    selectionCountLabel.text = countText
    let countTextW = ceil((countText as NSString).size(withAttributes: [.font: selectionCountLabel.font as Any]).width)
    let countMaxW = max(90, donePill.frame.minX - selectAllPill.frame.maxX - 16)
    let countW = min(countMaxW, max(96, countTextW + 26))
    let countX = max(
      selectAllPill.frame.maxX + 8,
      min(donePill.frame.minX - countW - 8, (bounds.width - countW) / 2)
    )
    selectionCountPill.frame = CGRect(x: countX, y: rowY, width: countW, height: pillHeight)
    selectionCountPill.setNeedsLayout()
    selectionCountPill.layoutIfNeeded()
    selectionCountLabel.frame = selectionCountPill.bodyView.bounds
  }

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    let activeViews: [UIView] = isSelectionMode
      ? [selectAllPill, donePill]
      : [editPill, segmentedControl, filterPill]
    for sub in activeViews where !sub.isHidden && sub.alpha > 0.01 {
      let converted = sub.convert(point, from: self)
      if sub.bounds.contains(converted) {
        return true
      }
    }
    return false
  }

  // MARK: - State Sync from Flutter

  func applyState(_ params: [String: Any]) {
    let newFilter = (params["filter"] as? String) ?? filter
    let newIsDark = (params["isDark"] as? Bool) ?? isDark
    let newIsSelection = (params["isSelectionMode"] as? Bool) ?? isSelectionMode
    let newSelectedCount = max(0, (params["selectedCount"] as? Int) ?? selectedCount)
    let newTotalCount = max(0, (params["totalCount"] as? Int) ?? totalCount)
    let newMissedCount = max(0, (params["missedCount"] as? Int) ?? missedCount)
    let newAllSelected = (params["allFilteredSelected"] as? Bool) ?? allFilteredSelected
    let newUserName = (params["userName"] as? String) ?? userName
    let newAvatarPath = (params["avatarPath"] as? String) ?? avatarPath
    let newAuthToken = (params["authToken"] as? String) ?? authToken
    let newTopInset = CGFloat((params["topInset"] as? Double) ?? Double(topInset))

    let themeChanged = newIsDark != isDark
    let modeChanged = newIsSelection != isSelectionMode
    let layoutChanged =
      abs(newTopInset - topInset) > 0.5 ||
      newAllSelected != allFilteredSelected ||
      newSelectedCount != selectedCount

    filter = newFilter
    isDark = newIsDark
    isSelectionMode = newIsSelection
    selectedCount = newSelectedCount
    totalCount = newTotalCount
    missedCount = newMissedCount
    allFilteredSelected = newAllSelected
    userName = newUserName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? "Profile"
      : newUserName
    avatarPath = newAvatarPath
    authToken = newAuthToken
    topInset = newTopInset

    let segIndex = (filter == "missed") ? 1 : 0
    segmentedControl.setSelectedIndex(segIndex, animated: window != nil)
    updateFilterBadgeVisibility()

    if themeChanged {
      applyAppearance()
    }
    if modeChanged {
      updateModeVisibility()
    }
    if layoutChanged || modeChanged {
      setNeedsLayout()
    }
  }

  private func applyAppearance() {
    let style: UIUserInterfaceStyle = isDark ? .dark : .light
    overrideUserInterfaceStyle = style
    hostEffectView.overrideUserInterfaceStyle = style

    editPill.applyTheme(isDark: isDark)
    filterPill.applyTheme(isDark: isDark)
    segmentedControl.applyTheme(isDark: isDark)
    selectAllPill.applyTheme(isDark: isDark)
    selectionCountPill.applyTheme(isDark: isDark)
    donePill.applyTheme(isDark: isDark)

    let fg: UIColor = isDark ? .white : .label
    editLabel.textColor = fg
    filterIconView.tintColor = fg
    selectAllLabel.textColor = .systemBlue
    selectionCountLabel.textColor = fg
    doneLabel.textColor = .systemBlue
  }

  private func updateModeVisibility() {
    editPill.isHidden = isSelectionMode
    segmentedControl.isHidden = isSelectionMode
    filterPill.isHidden = isSelectionMode

    selectAllPill.isHidden = !isSelectionMode
    selectionCountPill.isHidden = !isSelectionMode
    donePill.isHidden = !isSelectionMode
  }

  private func updateFilterBadgeVisibility() {
    filterBadgeContainer.isHidden = (filter != "missed")
  }

  // MARK: - Native Liquid Glass Menus

  private func openEditMenu() {
    guard let hostWindow = window else { return }
    let anchorRect = editPill.convert(editPill.bounds, to: hostWindow)

    let header = LiquidGlassMenuHeader(
      title: userName,
      subtitle: nil,
      avatarPath: avatarPath.isEmpty ? nil : avatarPath,
      authToken: authToken.isEmpty ? nil : authToken
    )
    let items = [
      LiquidGlassMenuItem(
        id: "select",
        title: "Select",
        sfSymbol: "checkmark.circle",
        isEnabled: totalCount > 0
      )
    ]

    LiquidGlassPopupMenuPresenter.show(
      in: hostWindow,
      anchorRect: anchorRect,
      header: header,
      items: items,
      isDark: isDark,
      preferredWidth: 228,
      alignment: .left
    ) { [weak self] selectedId in
      if selectedId == "select" {
        self?.onSelectModeRequested?()
      }
    }
  }

  private func openFilterMenu() {
    guard let hostWindow = window else { return }
    let anchorRect = filterPill.convert(filterPill.bounds, to: hostWindow)

    var items: [LiquidGlassMenuItem] = [
      LiquidGlassMenuItem(
        id: "all",
        title: "Calls",
        sfSymbol: "phone",
        isSelected: filter == "all",
        isCheckable: true
      ),
      LiquidGlassMenuItem(
        id: "missed",
        title: "Missed",
        sfSymbol: "phone.down",
        badge: missedCount > 0 ? "\(missedCount)" : nil,
        isSelected: filter == "missed",
        isCheckable: true
      ),
    ]

    if totalCount > 0 {
      items.append(
        LiquidGlassMenuItem(
          id: "clear_all",
          title: "Clear All",
          sfSymbol: "trash",
          isDestructive: true,
          dividerBefore: true
        )
      )
    }

    LiquidGlassPopupMenuPresenter.show(
      in: hostWindow,
      anchorRect: anchorRect,
      header: nil,
      items: items,
      isDark: isDark,
      preferredWidth: 215,
      alignment: .right
    ) { [weak self] selectedId in
      guard let self = self, let selectedId = selectedId else { return }
      switch selectedId {
      case "all", "missed":
        if self.filter != selectedId {
          self.filter = selectedId
          self.segmentedControl.setSelectedIndex(selectedId == "missed" ? 1 : 0, animated: true)
          self.updateFilterBadgeVisibility()
          self.onFilterChanged?(selectedId)
        }
      case "clear_all":
        self.onClearAllRequested?()
      default:
        break
      }
    }
  }
}

// MARK: - Interactive Liquid Glass Segmented Pill (Apple Phone-App Exact UI & Hold-to-Slide Lens)

private final class LiquidGlassSegmentedPill: UIView {
  var onSelectIndex: ((Int) -> Void)?

  private let titles: [String]
  private var selectedIndex: Int = 0
  private var isDark: Bool = false
  private var isInteracting = false
  private var interactionCenterX: CGFloat = 0

  // Outer glass capsule track
  private let outerEffectView = UIVisualEffectView(effect: nil)
  private let outerTintOverlay = UIView()
  private let outerBorderLayer = CAShapeLayer()

  // Resting active pill (soft neutral gray capsule in light mode, frosted white in dark mode)
  private let restingPillView = UIView()

  // Elevated interactive pure iOS 26 Liquid Glass droplet lens (with shadow wrapper)
  private let thumbShadowHost = UIView()
  private let thumbEffectView = UIVisualEffectView(effect: nil)
  private let thumbFillView = UIView()
  private let thumbBorderLayer = CAShapeLayer()

  private let labelsHostView = UIView()
  private var labels: [UILabel] = []

  init(items: [String]) {
    self.titles = items
    super.init(frame: .zero)
    setup()
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func setup() {
    backgroundColor = .clear
    isOpaque = false
    clipsToBounds = false

    // 1. Outer glass track
    outerEffectView.clipsToBounds = true
    outerEffectView.isUserInteractionEnabled = false
    if #available(iOS 26.0, *) {
      let glass = UIGlassEffect(style: .regular)
      glass.isInteractive = true
      outerEffectView.effect = glass
      outerEffectView.cornerConfiguration = .capsule()
    } else {
      outerEffectView.layer.cornerCurve = .continuous
      outerBorderLayer.fillColor = UIColor.clear.cgColor
      outerBorderLayer.lineWidth = 0.75
      outerEffectView.layer.addSublayer(outerBorderLayer)
    }
    outerTintOverlay.isUserInteractionEnabled = false
    outerEffectView.contentView.addSubview(outerTintOverlay)
    addSubview(outerEffectView)

    // 2. Resting active capsule (inside outer track, visible when not pressed)
    restingPillView.isUserInteractionEnabled = false
    restingPillView.layer.cornerCurve = .continuous
    outerEffectView.contentView.addSubview(restingPillView)

    // 3. Elevated held/sliding Liquid Glass droplet sitting above outerEffectView
    //    so it casts a natural shadow and keeps its own 360° optical refraction rim.
    thumbShadowHost.backgroundColor = .clear
    thumbShadowHost.isOpaque = false
    thumbShadowHost.clipsToBounds = false
    thumbShadowHost.isUserInteractionEnabled = false
    thumbShadowHost.alpha = 0
    addSubview(thumbShadowHost)

    thumbEffectView.clipsToBounds = true
    thumbEffectView.isUserInteractionEnabled = false
    if #available(iOS 26.0, *) {
      let thumbGlass = UIGlassEffect(style: .regular)
      thumbGlass.isInteractive = true
      thumbEffectView.effect = thumbGlass
      thumbEffectView.cornerConfiguration = .capsule()
    } else {
      thumbEffectView.layer.cornerCurve = .continuous
      thumbBorderLayer.fillColor = UIColor.clear.cgColor
      thumbBorderLayer.lineWidth = 0.85
      thumbEffectView.layer.addSublayer(thumbBorderLayer)
    }
    thumbFillView.isUserInteractionEnabled = false
    thumbEffectView.contentView.addSubview(thumbFillView)
    thumbShadowHost.addSubview(thumbEffectView)

    // 4. Crisp labels overlaid above both track and lens
    labelsHostView.backgroundColor = .clear
    labelsHostView.isUserInteractionEnabled = false
    addSubview(labelsHostView)

    for title in titles {
      let label = UILabel()
      label.text = title
      label.textAlignment = .center
      label.isUserInteractionEnabled = false
      labelsHostView.addSubview(label)
      labels.append(label)
    }

    // Zero-delay long-press handles tap, press-and-hold, and continuous slide
    let touchGesture = UILongPressGestureRecognizer(target: self, action: #selector(handleTouch(_:)))
    touchGesture.minimumPressDuration = 0.0
    touchGesture.allowableMovement = .greatestFiniteMagnitude
    touchGesture.cancelsTouchesInView = true
    addGestureRecognizer(touchGesture)

    applyTheme(isDark: false)
    updateLabelStyles()
  }

  func applyTheme(isDark: Bool) {
    self.isDark = isDark
    let style: UIUserInterfaceStyle = isDark ? .dark : .light
    overrideUserInterfaceStyle = style
    outerEffectView.overrideUserInterfaceStyle = style
    thumbEffectView.overrideUserInterfaceStyle = style

    // Resting active capsule contrast (matches Apple iOS 26 light & dark screenshots)
    restingPillView.backgroundColor = isDark
      ? UIColor.white.withAlphaComponent(0.18)
      : UIColor.black.withAlphaComponent(0.085)

    thumbShadowHost.layer.shadowColor = UIColor.black.cgColor
    thumbShadowHost.layer.shadowOpacity = isDark ? 0.34 : 0.14
    thumbShadowHost.layer.shadowRadius = 11
    thumbShadowHost.layer.shadowOffset = CGSize(width: 0, height: 4)

    if #available(iOS 26.0, *) {
      let glass = UIGlassEffect(style: .regular)
      glass.isInteractive = true
      outerEffectView.effect = glass
      outerTintOverlay.backgroundColor = .clear

      // Untinted UIGlassEffect renders Apple's pure refractive chromatic droplet lens when held
      let thumbGlass = UIGlassEffect(style: .regular)
      thumbGlass.isInteractive = true
      thumbEffectView.effect = thumbGlass
      thumbFillView.backgroundColor = isDark
        ? UIColor.white.withAlphaComponent(0.03)
        : UIColor.white.withAlphaComponent(0.06)
    } else {
      outerEffectView.effect = UIBlurEffect(
        style: isDark ? .systemChromeMaterialDark : .systemChromeMaterialLight
      )
      outerTintOverlay.backgroundColor = isDark
        ? UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 0.36)
        : UIColor.white.withAlphaComponent(0.44)
      outerBorderLayer.strokeColor = (isDark
        ? UIColor.white.withAlphaComponent(0.18)
        : UIColor.white.withAlphaComponent(0.85)).cgColor

      thumbEffectView.effect = UIBlurEffect(
        style: isDark ? .systemThinMaterialDark : .systemThinMaterialLight
      )
      thumbFillView.backgroundColor = isDark
        ? UIColor.white.withAlphaComponent(0.10)
        : UIColor.white.withAlphaComponent(0.28)
      thumbBorderLayer.strokeColor = (isDark
        ? UIColor.white.withAlphaComponent(0.32)
        : UIColor.white.withAlphaComponent(0.92)).cgColor
    }

    updateLabelStyles()
  }

  func setSelectedIndex(_ index: Int, animated: Bool) {
    let clamped = max(0, min(titles.count - 1, index))
    guard clamped != selectedIndex || !animated else { return }
    selectedIndex = clamped
    updateLabelStyles()

    if animated && bounds.width > 0 && !isInteracting {
      UIView.animate(
        withDuration: 0.38,
        delay: 0,
        usingSpringWithDamping: 0.76,
        initialSpringVelocity: 0.4,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        self.layoutThumb()
      }
    } else if !isInteracting {
      setNeedsLayout()
    }
  }

  private func updateLabelStyles() {
    for (idx, label) in labels.enumerated() {
      let active = idx == selectedIndex
      label.font = .systemFont(ofSize: 15, weight: active ? .semibold : .medium)
      label.textColor = isDark
        ? (active ? .white : UIColor.white.withAlphaComponent(0.84))
        : (active ? .label : UIColor.label.withAlphaComponent(0.88))
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 0, bounds.height > 0 else { return }

    outerEffectView.frame = bounds
    outerTintOverlay.frame = outerEffectView.contentView.bounds
    labelsHostView.frame = bounds

    if #unavailable(iOS 26.0) {
      let radius = bounds.height / 2
      outerEffectView.layer.cornerRadius = radius
      outerBorderLayer.path = UIBezierPath(
        roundedRect: outerEffectView.bounds,
        cornerRadius: radius
      ).cgPath
    }

    let count = max(1, labels.count)
    let segW = bounds.width / CGFloat(count)
    for (idx, label) in labels.enumerated() {
      label.bounds = CGRect(x: 0, y: 0, width: segW, height: bounds.height)
      label.center = CGPoint(x: CGFloat(idx) * segW + segW / 2, y: bounds.height / 2)
    }

    if !isInteracting {
      layoutThumb()
    }
  }

  private func restingCenterX(for index: Int) -> CGFloat {
    let count = max(1, titles.count)
    let inset: CGFloat = 4
    let segW = max(24, (bounds.width - inset * 2) / CGFloat(count))
    return inset + CGFloat(index) * segW + segW / 2
  }

  private func thumbSize() -> CGSize {
    let count = max(1, titles.count)
    let inset: CGFloat = 4
    let segW = max(24, (bounds.width - inset * 2) / CGFloat(count))
    let thumbH = max(24, bounds.height - inset * 2)
    return CGSize(width: segW, height: thumbH)
  }

  private func layoutThumb() {
    let size = thumbSize()
    let centerPoint = CGPoint(
      x: restingCenterX(for: selectedIndex),
      y: bounds.height / 2
    )

    restingPillView.bounds = CGRect(origin: .zero, size: size)
    restingPillView.center = centerPoint
    restingPillView.layer.cornerRadius = size.height / 2

    thumbShadowHost.bounds = CGRect(origin: .zero, size: size)
    thumbShadowHost.center = centerPoint
    thumbShadowHost.layer.shadowPath = UIBezierPath(
      roundedRect: thumbShadowHost.bounds,
      cornerRadius: size.height / 2
    ).cgPath

    thumbEffectView.frame = thumbShadowHost.bounds
    thumbFillView.frame = thumbEffectView.contentView.bounds

    if #unavailable(iOS 26.0) {
      let thumbBounds = CGRect(origin: .zero, size: size)
      thumbBorderLayer.path = UIBezierPath(
        roundedRect: thumbBounds,
        cornerRadius: size.height / 2
      ).cgPath
      thumbEffectView.layer.cornerRadius = size.height / 2
    }
  }

  private func updateActiveLabelScale(interacting: Bool) {
    for (idx, label) in labels.enumerated() {
      let shouldScale = interacting && idx == selectedIndex
      label.transform = shouldScale
        ? CGAffineTransform(scaleX: 1.06, y: 1.06)
        : .identity
    }
  }

  @objc private func handleTouch(_ recognizer: UILongPressGestureRecognizer) {
    guard bounds.width > 0 else { return }
    let count = max(1, titles.count)
    let inset: CGFloat = 4
    let segW = (bounds.width - inset * 2) / CGFloat(count)
    let minX = inset + segW / 2
    let maxX = bounds.width - inset - segW / 2

    let rawLocalX = recognizer.location(in: self).x
    let clampedX = rubberBand(value: rawLocalX, min: minX, max: maxX, limit: 10)
    let hoveredIndex = max(0, min(count - 1, Int(rawLocalX / (bounds.width / CGFloat(count)))))

    switch recognizer.state {
    case .began:
      isInteracting = true
      UIImpactFeedbackGenerator(style: .light).impactOccurred()

      layoutThumb()
      interactionCenterX = clampedX

      if hoveredIndex != selectedIndex {
        selectedIndex = hoveredIndex
        updateLabelStyles()
        onSelectIndex?(hoveredIndex)
      }

      UIView.animate(
        withDuration: 0.24,
        delay: 0,
        usingSpringWithDamping: 0.72,
        initialSpringVelocity: 0.45,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        self.restingPillView.alpha = 0
        self.thumbShadowHost.alpha = 1
        self.thumbShadowHost.transform = CGAffineTransform(scaleX: 1.18, y: 1.50)
        self.thumbShadowHost.center.x = self.interactionCenterX
        self.updateActiveLabelScale(interacting: true)
      }

    case .changed:
      interactionCenterX = clampedX
      thumbShadowHost.center.x = interactionCenterX

      if hoveredIndex != selectedIndex {
        selectedIndex = hoveredIndex
        updateLabelStyles()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onSelectIndex?(hoveredIndex)
        UIView.animate(
          withDuration: 0.18,
          delay: 0,
          options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
          self.updateActiveLabelScale(interacting: true)
        }
      }

    case .ended, .cancelled, .failed:
      isInteracting = false
      let finalIndex = hoveredIndex
      let changed = finalIndex != selectedIndex
      selectedIndex = finalIndex
      updateLabelStyles()

      let targetCenterX = restingCenterX(for: finalIndex)
      restingPillView.center.x = targetCenterX

      UIView.animate(
        withDuration: 0.36,
        delay: 0,
        usingSpringWithDamping: 0.76,
        initialSpringVelocity: 0.35,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        self.thumbShadowHost.transform = .identity
        self.thumbShadowHost.center.x = targetCenterX
        self.thumbShadowHost.alpha = 0
        self.restingPillView.alpha = 1
        self.updateActiveLabelScale(interacting: false)
      }

      if changed {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onSelectIndex?(finalIndex)
      }

    default:
      break
    }
  }

  private func rubberBand(value: CGFloat, min minVal: CGFloat, max maxVal: CGFloat, limit: CGFloat) -> CGFloat {
    if value < minVal {
      let diff = minVal - value
      return minVal - (limit * diff) / (diff + limit)
    }
    if value > maxVal {
      let diff = value - maxVal
      return maxVal + (limit * diff) / (diff + limit)
    }
    return value
  }
}

// MARK: - Interactive Liquid Glass Capsule Pill

private final class CallHeaderGlassCapsule: UIView {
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
      fallbackBorderLayer.fillColor = UIColor.clear.cgColor
      fallbackBorderLayer.lineWidth = 0.75
      effectView.layer.addSublayer(fallbackBorderLayer)
    }
    addSubview(effectView)

    tintOverlayView.backgroundColor = .clear
    tintOverlayView.isUserInteractionEnabled = false
    effectView.contentView.addSubview(tintOverlayView)

    bodyView.backgroundColor = .clear
    bodyView.isOpaque = false
    effectView.contentView.addSubview(bodyView)

    tapGesture.isEnabled = false
    addGestureRecognizer(tapGesture)
  }

  func applyTheme(isDark: Bool) {
    let style: UIUserInterfaceStyle = isDark ? .dark : .light
    overrideUserInterfaceStyle = style
    effectView.overrideUserInterfaceStyle = style

    if #available(iOS 26.0, *) {
      // Leave tintColor nil so UIKit renders pure luminous Apple Liquid Glass
      // matching the bottom navigation tab bar.
      let glass = UIGlassEffect(style: .regular)
      glass.isInteractive = true
      effectView.effect = glass
      tintOverlayView.backgroundColor = .clear
    } else {
      effectView.effect = UIBlurEffect(
        style: isDark ? .systemChromeMaterialDark : .systemChromeMaterialLight
      )
      tintOverlayView.backgroundColor = isDark
        ? UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 0.36)
        : UIColor.white.withAlphaComponent(0.44)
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
      self.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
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
