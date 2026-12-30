import Flutter
import UIKit

// MARK: - Factory & Registration

final class LiquidGlassComposerShellFactory: NSObject, FlutterPlatformViewFactory {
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
    return LiquidGlassComposerShellPlatformView(
      frame: frame,
      viewId: viewId,
      arguments: args,
      messenger: messenger
    )
  }
}

// MARK: - PlatformView Wrapper

final class LiquidGlassComposerShellPlatformView: NSObject, FlutterPlatformView {
  private let containerView: LiquidGlassComposerShellView
  private let channel: FlutterMethodChannel

  init(
    frame: CGRect,
    viewId: Int64,
    arguments args: Any?,
    messenger: FlutterBinaryMessenger
  ) {
    self.containerView = LiquidGlassComposerShellView(frame: frame)
    self.channel = FlutterMethodChannel(
      name: "com.shis.securecalc/liquid_glass_composer_shell_\(viewId)",
      binaryMessenger: messenger
    )
    super.init()

    if let params = args as? [String: Any] {
      containerView.applyState(params)
    }

    containerView.onPlusTap = { [weak self] in
      self?.channel.invokeMethod("onPlusTap", arguments: nil)
    }
    containerView.onGifTap = { [weak self] in
      self?.channel.invokeMethod("onGifTap", arguments: nil)
    }
    containerView.onCameraTap = { [weak self] in
      self?.channel.invokeMethod("onCameraTap", arguments: nil)
    }
    containerView.onSendTap = { [weak self] in
      self?.channel.invokeMethod("onSendTap", arguments: nil)
    }
    containerView.onCancelBanner = { [weak self] in
      self?.channel.invokeMethod("onCancelBanner", arguments: nil)
    }
    containerView.onTextChanged = { [weak self] text in
      self?.channel.invokeMethod("onTextChanged", arguments: ["text": text])
    }
    containerView.onFocusChanged = { [weak self] focused in
      self?.channel.invokeMethod("onFocusChanged", arguments: ["focused": focused])
    }
    containerView.onHeightChanged = { [weak self] pillHeight in
      self?.channel.invokeMethod("onHeightChanged", arguments: ["pillHeight": pillHeight])
    }
    containerView.onVoiceDown = { [weak self] point in
      self?.channel.invokeMethod("onVoiceDown", arguments: ["x": point.x, "y": point.y])
    }
    containerView.onVoiceMove = { [weak self] point in
      self?.channel.invokeMethod("onVoiceMove", arguments: ["x": point.x, "y": point.y])
    }
    containerView.onVoiceUp = { [weak self] in
      self?.channel.invokeMethod("onVoiceUp", arguments: nil)
    }
    containerView.onVoiceCancel = { [weak self] in
      self?.channel.invokeMethod("onVoiceCancel", arguments: nil)
    }
    containerView.onVoiceTogglePause = { [weak self] in
      self?.channel.invokeMethod("onVoiceTogglePause", arguments: nil)
    }
    containerView.onVoiceSend = { [weak self] in
      self?.channel.invokeMethod("onVoiceSend", arguments: nil)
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
      case "focus":
        self.containerView.focusInput()
        result(nil)
      case "unfocus":
        self.containerView.unfocusInput()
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

// MARK: - Full Native iOS 26 Apple Liquid Glass Chat Composer

private final class LiquidGlassComposerShellView: UIView, UITextViewDelegate {
  // Outbound callbacks
  var onPlusTap: (() -> Void)?
  var onGifTap: (() -> Void)?
  var onCameraTap: (() -> Void)?
  var onSendTap: (() -> Void)?
  var onCancelBanner: (() -> Void)?
  var onTextChanged: ((String) -> Void)?
  var onFocusChanged: ((Bool) -> Void)?
  var onHeightChanged: ((CGFloat) -> Void)?
  var onVoiceDown: ((CGPoint) -> Void)?
  var onVoiceMove: ((CGPoint) -> Void)?
  var onVoiceUp: (() -> Void)?
  var onVoiceCancel: (() -> Void)?
  var onVoiceTogglePause: (() -> Void)?
  var onVoiceSend: (() -> Void)?

  // Layout & State
  private var isDark: Bool = false
  private var useDarkChrome: Bool = false
  private var accentColorInt: Int = Int(bitPattern: 0xFF007AFF)
  private var sendColorInt: Int = Int(bitPattern: 0xFF007AFF)
  private var sendForegroundColorInt: Int = Int(bitPattern: 0xFFFFFFFF)
  private var glassTintColorInt: Int? = nil
  private var circleSize: CGFloat = 48
  private var gap: CGFloat = 10
  private var cornerRadius: CGFloat = 24
  private var extraTop: CGFloat = 0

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

  private var sendUIColor: UIColor {
    Self.colorFromARGB(sendColorInt)
  }

  private var sendForegroundUIColor: UIColor {
    Self.colorFromARGB(sendForegroundColorInt)
  }

  private var resolvedGlassTintUIColor: UIColor? {
    guard let val = glassTintColorInt else { return nil }
    return Self.colorFromARGB(val)
  }
  private var menuOpen: Bool = false
  private var gifOpen: Bool = false
  private var isEditingMessage: Bool = false
  private var voiceState: String = "idle"
  private var currentText: String = ""
  private var reportedPillHeight: CGFloat = 48
  private var currentPillHeight: CGFloat = 48
  private var lastLaidOutWidth: CGFloat = 0

  // Banner (reply / edit) state
  private var hasBanner: Bool = false
  private var bannerVisible: Bool = false
  private var bannerKind: String = "reply"
  private var bannerTitle: String = ""
  private var bannerSubtitle: String = ""
  private var bannerThumbnailPath: String = ""
  private let bannerHeight: CGFloat = 54
  private let bannerGap: CGFloat = 8

  // Voice state
  private var voiceElapsedMs: Int = 0
  private var voiceIsPaused: Bool = false
  private var voiceDragDx: CGFloat = 0
  private var voiceCancelProgress: CGFloat = 0
  private var voiceLockProgress: CGFloat = 0
  private var voiceLevels: [CGFloat] = []

  // Native Liquid Glass Host & Bubbles
  private let hostEffectView = UIVisualEffectView(effect: nil)
  private let replyBubbleView = ComposerGlassCapsuleView(isCircle: false, scalesOnTouch: false)
  private let plusBubbleView = ComposerGlassCapsuleView(isCircle: true, scalesOnTouch: true)
  private let pillBubbleView = ComposerGlassCapsuleView(isCircle: false, scalesOnTouch: false)
  private let lockBubbleView = ComposerGlassCapsuleView(isCircle: false, scalesOnTouch: false)

  // + / x icon
  private let plusIconView = UIImageView()

  // Reply/Edit Banner Contents
  private let replyBadgeView = UIView()
  private let replyBadgeIconView = UIImageView()
  private let replyThumbView = UIImageView()
  private let replyTitleLabel = UILabel()
  private let replySubtitleLabel = UILabel()
  private let replyCloseButton = ComposerSpringButton()
  private let replyCloseIconView = UIImageView()

  // Idle Row Contents
  private let idleContainer = UIView()
  private let textView = UITextView()
  private let placeholderLabel = UILabel()
  private let gifButton = ComposerSpringButton()
  private let gifBadgeView = UIView()
  private let gifTextLabel = UILabel()
  private let gifKeyboardIconView = UIImageView()
  private let cameraButton = ComposerSpringButton()
  private let cameraIconView = UIImageView()
  private let trailingTouchView = ComposerVoiceControl()
  private let sendCircleView = UIView()
  private let sendGlowLayer = CALayer()
  private let trailingIconView = UIImageView()
  private var isSendMode: Bool = false
  private var suppressNextTextDelegate: Bool = false

  // Voice Holding Row Contents
  private let holdContainer = UIView()
  private let holdMicIconView = UIImageView()
  private let holdTimerLabel = UILabel()
  private let holdSlideStack = UIView()
  private let holdSlideLabel = UILabel()
  private let holdSlideChevron = UIImageView()

  // Lock Pill Contents
  private let lockIconView = UIImageView()
  private let lockChevronView = UIImageView()

  // Voice Locked Row Contents
  private let lockedContainer = UIView()
  private let lockedWaveView = ComposerWaveformView()
  private let lockedTimerLabel = UILabel()
  private let lockedPauseButton = ComposerSpringButton()
  private let lockedPauseSquare = UIView()
  private let lockedPauseMicView = UIImageView()
  private let lockedSendButton = ComposerSpringButton()
  private let lockedSendIconView = UIImageView()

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
      container.spacing = gap
      hostEffectView.effect = container
    }
    addSubview(hostEffectView)

    setupReplyBubble()
    setupPlusBubble()
    setupPillBubble()
    setupLockBubble()

    applyAppearance()
    updatePlusIcon(animated: false)
    updateSendMode(animated: false)
    updateVoiceVisibility(animated: false)
  }

  private func setupReplyBubble() {
    replyBubbleView.alpha = 0
    replyBubbleView.isHidden = true
    hostEffectView.contentView.addSubview(replyBubbleView)

    replyBadgeView.layer.cornerRadius = 11
    replyBadgeView.layer.cornerCurve = .continuous
    replyBadgeView.isUserInteractionEnabled = false
    replyBubbleView.bodyView.addSubview(replyBadgeView)

    replyBadgeIconView.contentMode = .scaleAspectFit
    replyBadgeIconView.isUserInteractionEnabled = false
    replyBadgeView.addSubview(replyBadgeIconView)

    replyThumbView.contentMode = .scaleAspectFill
    replyThumbView.clipsToBounds = true
    replyThumbView.layer.cornerRadius = 10
    replyThumbView.layer.cornerCurve = .continuous
    replyThumbView.isHidden = true
    replyThumbView.isUserInteractionEnabled = false
    replyBubbleView.bodyView.addSubview(replyThumbView)

    replyTitleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
    replyTitleLabel.lineBreakMode = .byTruncatingTail
    replyTitleLabel.isUserInteractionEnabled = false
    replyBubbleView.bodyView.addSubview(replyTitleLabel)

    replySubtitleLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
    replySubtitleLabel.lineBreakMode = .byTruncatingTail
    replySubtitleLabel.isUserInteractionEnabled = false
    replyBubbleView.bodyView.addSubview(replySubtitleLabel)

    replyCloseButton.layer.cornerRadius = 13
    replyCloseButton.onTap = { [weak self] in
      self?.onCancelBanner?()
    }
    replyCloseIconView.image = UIImage(
      systemName: "xmark",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
    )
    replyCloseIconView.contentMode = .scaleAspectFit
    replyCloseIconView.isUserInteractionEnabled = false
    replyCloseButton.addSubview(replyCloseIconView)
    replyBubbleView.bodyView.addSubview(replyCloseButton)
  }

  private func setupPlusBubble() {
    plusBubbleView.onTap = { [weak self] in
      self?.onPlusTap?()
    }
    plusIconView.contentMode = .scaleAspectFit
    plusIconView.isUserInteractionEnabled = false
    plusBubbleView.bodyView.addSubview(plusIconView)
    hostEffectView.contentView.addSubview(plusBubbleView)
  }

  private func setupPillBubble() {
    pillBubbleView.isUserInteractionEnabled = true
    hostEffectView.contentView.addSubview(pillBubbleView)

    // 1. Idle Container
    idleContainer.backgroundColor = .clear
    pillBubbleView.bodyView.addSubview(idleContainer)

    textView.delegate = self
    textView.backgroundColor = .clear
    textView.font = .systemFont(ofSize: 16.5, weight: .regular)
    textView.textContainerInset = UIEdgeInsets(top: 9.5, left: 12, bottom: 9.5, right: 4)
    textView.textContainer.lineFragmentPadding = 0
    textView.isScrollEnabled = false
    textView.showsVerticalScrollIndicator = false
    textView.autocapitalizationType = .sentences
    textView.autocorrectionType = .yes
    textView.returnKeyType = .default
    idleContainer.addSubview(textView)

    placeholderLabel.text = "Message"
    placeholderLabel.font = .systemFont(ofSize: 16.5, weight: .regular)
    placeholderLabel.isUserInteractionEnabled = false
    idleContainer.addSubview(placeholderLabel)

    gifButton.onTap = { [weak self] in
      self?.onGifTap?()
    }
    gifBadgeView.layer.cornerRadius = 5
    gifBadgeView.layer.borderWidth = 1.5
    gifBadgeView.isUserInteractionEnabled = false
    gifButton.addSubview(gifBadgeView)

    gifTextLabel.text = "GIF"
    gifTextLabel.font = .systemFont(ofSize: 9, weight: .heavy)
    gifTextLabel.textAlignment = .center
    gifTextLabel.isUserInteractionEnabled = false
    gifBadgeView.addSubview(gifTextLabel)

    gifKeyboardIconView.image = UIImage(
      systemName: "keyboard",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
    )
    gifKeyboardIconView.contentMode = .scaleAspectFit
    gifKeyboardIconView.alpha = 0
    gifKeyboardIconView.isUserInteractionEnabled = false
    gifButton.addSubview(gifKeyboardIconView)
    idleContainer.addSubview(gifButton)

    cameraButton.onTap = { [weak self] in
      self?.onCameraTap?()
    }
    cameraIconView.image = UIImage(
      systemName: "camera.fill",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
    )
    cameraIconView.contentMode = .scaleAspectFit
    cameraIconView.isUserInteractionEnabled = false
    cameraButton.addSubview(cameraIconView)
    idleContainer.addSubview(cameraButton)

    sendCircleView.isUserInteractionEnabled = false
    sendCircleView.layer.cornerRadius = 18
    sendCircleView.alpha = 0
    sendGlowLayer.backgroundColor = UIColor.systemBlue.cgColor
    sendGlowLayer.cornerRadius = 18
    sendGlowLayer.shadowColor = UIColor.systemBlue.cgColor
    sendGlowLayer.shadowOpacity = 0.35
    sendGlowLayer.shadowRadius = 8
    sendGlowLayer.shadowOffset = CGSize(width: 0, height: 2)
    sendCircleView.layer.insertSublayer(sendGlowLayer, at: 0)
    trailingTouchView.addSubview(sendCircleView)

    trailingIconView.contentMode = .center
    trailingIconView.isUserInteractionEnabled = false
    trailingTouchView.addSubview(trailingIconView)

    trailingTouchView.onTapSend = { [weak self] in
      self?.onSendTap?()
    }
    trailingTouchView.onVoiceDown = { [weak self] pt in
      self?.onVoiceDown?(pt)
    }
    trailingTouchView.onVoiceMove = { [weak self] pt in
      self?.onVoiceMove?(pt)
    }
    trailingTouchView.onVoiceUp = { [weak self] in
      self?.onVoiceUp?()
    }
    trailingTouchView.onVoiceCancel = { [weak self] in
      self?.onVoiceCancel?()
    }
    idleContainer.addSubview(trailingTouchView)

    // 2. Voice Holding Container
    holdContainer.backgroundColor = .clear
    holdContainer.alpha = 0
    holdContainer.isHidden = true
    holdContainer.isUserInteractionEnabled = false
    pillBubbleView.bodyView.addSubview(holdContainer)

    holdMicIconView.image = UIImage(
      systemName: "mic.fill",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
    )
    holdMicIconView.tintColor = .systemRed
    holdMicIconView.contentMode = .scaleAspectFit
    holdContainer.addSubview(holdMicIconView)

    holdTimerLabel.font = .monospacedDigitSystemFont(ofSize: 18, weight: .regular)
    holdTimerLabel.text = "0:00"
    holdContainer.addSubview(holdTimerLabel)

    holdSlideStack.backgroundColor = .clear
    holdContainer.addSubview(holdSlideStack)

    holdSlideLabel.text = "Slide to cancel"
    holdSlideLabel.font = .systemFont(ofSize: 15, weight: .regular)
    holdSlideStack.addSubview(holdSlideLabel)

    holdSlideChevron.image = UIImage(
      systemName: "chevron.left",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
    )
    holdSlideChevron.contentMode = .scaleAspectFit
    holdSlideStack.addSubview(holdSlideChevron)

    // 3. Voice Locked Container
    lockedContainer.backgroundColor = .clear
    lockedContainer.alpha = 0
    lockedContainer.isHidden = true
    pillBubbleView.bodyView.addSubview(lockedContainer)

    lockedContainer.addSubview(lockedWaveView)

    lockedTimerLabel.font = .monospacedDigitSystemFont(ofSize: 13.5, weight: .medium)
    lockedTimerLabel.textAlignment = .right
    lockedTimerLabel.text = "0:00"
    lockedContainer.addSubview(lockedTimerLabel)

    lockedPauseButton.layer.cornerRadius = 16
    lockedPauseButton.onTap = { [weak self] in
      self?.onVoiceTogglePause?()
    }
    lockedPauseSquare.backgroundColor = .systemRed
    lockedPauseSquare.layer.cornerRadius = 2.5
    lockedPauseSquare.isUserInteractionEnabled = false
    lockedPauseButton.addSubview(lockedPauseSquare)

    lockedPauseMicView.image = UIImage(
      systemName: "mic.fill",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
    )
    lockedPauseMicView.tintColor = .systemRed
    lockedPauseMicView.contentMode = .scaleAspectFit
    lockedPauseMicView.isHidden = true
    lockedPauseMicView.isUserInteractionEnabled = false
    lockedPauseButton.addSubview(lockedPauseMicView)
    lockedContainer.addSubview(lockedPauseButton)

    lockedSendButton.backgroundColor = .systemBlue
    lockedSendButton.layer.cornerRadius = 18
    lockedSendButton.onTap = { [weak self] in
      self?.onVoiceSend?()
    }
    lockedSendIconView.image = UIImage(
      systemName: "arrow.up",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 16.5, weight: .semibold)
    )
    lockedSendIconView.tintColor = .white
    lockedSendIconView.contentMode = .center
    lockedSendIconView.isUserInteractionEnabled = false
    lockedSendButton.addSubview(lockedSendIconView)
    lockedContainer.addSubview(lockedSendButton)
  }

  private func setupLockBubble() {
    lockBubbleView.alpha = 0
    lockBubbleView.isHidden = true
    lockBubbleView.isUserInteractionEnabled = false
    hostEffectView.contentView.addSubview(lockBubbleView)

    lockIconView.image = UIImage(
      systemName: "lock.open",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
    )
    lockIconView.contentMode = .scaleAspectFit
    lockBubbleView.bodyView.addSubview(lockIconView)

    lockChevronView.image = UIImage(
      systemName: "chevron.up",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
    )
    lockChevronView.contentMode = .scaleAspectFit
    lockBubbleView.bodyView.addSubview(lockChevronView)
  }

  // MARK: - Hit Testing

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    if bannerVisible && !replyBubbleView.isHidden && replyBubbleView.alpha > 0.05 {
      let pt = replyBubbleView.convert(point, from: self)
      if replyBubbleView.bounds.contains(pt) { return true }
    }
    if plusBubbleView.isUserInteractionEnabled && !plusBubbleView.isHidden && plusBubbleView.alpha > 0.05 {
      let pt = plusBubbleView.convert(point, from: self)
      if plusBubbleView.bounds.contains(pt) { return true }
    }
    if !pillBubbleView.isHidden && pillBubbleView.alpha > 0.05 {
      let pt = pillBubbleView.convert(point, from: self)
      if pillBubbleView.bounds.contains(pt) { return true }
    }
    return false
  }

  // MARK: - Layout

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 0, bounds.height > 0 else { return }

    let widthChanged = abs(bounds.width - lastLaidOutWidth) > 0.5
    lastLaidOutWidth = bounds.width

    hostEffectView.frame = bounds

    let cSize = max(36, min(circleSize, bounds.width))
    let resolvedGap = max(0, gap)
    let isHolding = (voiceState == "holding")
    let pillHeight = isHolding ? cSize : max(cSize, currentPillHeight)

    let bottomRowY = max(extraTop, bounds.height - pillHeight)

    // 1. Reply / Edit Glass Banner (full width above [+] [Message] row)
    let replyY = bottomRowY - bannerGap - bannerHeight
    replyBubbleView.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: bannerHeight)
    replyBubbleView.center = CGPoint(x: bounds.width / 2, y: replyY + bannerHeight / 2)
    replyBubbleView.updateCornerRadius(20, capsuleThreshold: 40)
    layoutReplyBannerContents(width: bounds.width, height: bannerHeight)

    // 2. Left + / x Glass Circle (anchored to bottom-left of composer row)
    let plusCenter = CGPoint(x: cSize / 2, y: bounds.height - cSize / 2)
    plusBubbleView.bounds = CGRect(x: 0, y: 0, width: cSize, height: cSize)
    plusBubbleView.center = plusCenter
    plusIconView.bounds = CGRect(x: 0, y: 0, width: 22, height: 22)
    plusIconView.center = CGPoint(x: cSize / 2, y: cSize / 2)

    // 3. Right Capsule Pill (expands full-width during voice hold)
    let pillX: CGFloat = isHolding ? 0 : (cSize + resolvedGap)
    let pillWidth = max(cSize, bounds.width - pillX)
    pillBubbleView.bounds = CGRect(x: 0, y: 0, width: pillWidth, height: pillHeight)
    pillBubbleView.center = CGPoint(x: pillX + pillWidth / 2, y: bottomRowY + pillHeight / 2)
    pillBubbleView.updateCornerRadius(cornerRadius, capsuleThreshold: cSize + 4)

    layoutIdleContents(pillWidth: pillWidth, pillHeight: pillHeight)
    layoutHoldContents(pillWidth: pillWidth, pillHeight: pillHeight)
    layoutLockedContents(pillWidth: pillWidth, pillHeight: pillHeight)

    // 4. Floating Lock Pill above trailing edge during voice hold
    let lockW: CGFloat = 44
    let lockH: CGFloat = 112
    lockBubbleView.bounds = CGRect(x: 0, y: 0, width: lockW, height: lockH)
    lockBubbleView.center = CGPoint(
      x: bounds.width - 4 - lockW / 2,
      y: bottomRowY - 12 - lockH / 2
    )
    lockBubbleView.updateCornerRadius(22, capsuleThreshold: 200)
    lockIconView.frame = CGRect(x: (lockW - 22) / 2, y: 18, width: 22, height: 22)
    lockChevronView.frame = CGRect(x: (lockW - 18) / 2, y: 50, width: 18, height: 18)

    if widthChanged && !(textView.text ?? "").isEmpty {
      DispatchQueue.main.async { [weak self] in
        self?.recomputeTextHeight(notify: true)
      }
    }
  }

  private func layoutReplyBannerContents(width: CGFloat, height: CGFloat) {
    let leftSize: CGFloat = 34
    let leftX: CGFloat = 10
    let leftY = (height - leftSize) / 2
    replyBadgeView.frame = CGRect(x: leftX, y: leftY, width: leftSize, height: leftSize)
    replyBadgeIconView.frame = CGRect(x: 8, y: 8, width: 18, height: 18)
    replyThumbView.frame = CGRect(x: leftX, y: leftY, width: leftSize, height: leftSize)

    let closeSize: CGFloat = 26
    let closeX = width - 12 - closeSize
    replyCloseButton.frame = CGRect(
      x: closeX,
      y: (height - closeSize) / 2,
      width: closeSize,
      height: closeSize
    )
    replyCloseIconView.frame = CGRect(x: 7, y: 7, width: 12, height: 12)

    let textX = leftX + leftSize + 10
    let textW = max(40, closeX - textX - 10)
    replyTitleLabel.frame = CGRect(x: textX, y: 9, width: textW, height: 16)
    replySubtitleLabel.frame = CGRect(x: textX, y: 27, width: textW, height: 18)
  }

  private func layoutIdleContents(pillWidth: CGFloat, pillHeight: CGFloat) {
    idleContainer.frame = CGRect(x: 0, y: 0, width: pillWidth, height: pillHeight)

    let trailSize: CGFloat = 36
    let auxSize: CGFloat = 34
    let btnGap: CGFloat = 2
    let rightPad: CGFloat = 6
    let trailY = pillHeight - rightPad - trailSize
    let auxY = pillHeight - 7 - auxSize

    let trailX = pillWidth - rightPad - trailSize
    trailingTouchView.bounds = CGRect(x: 0, y: 0, width: trailSize, height: trailSize)
    trailingTouchView.center = CGPoint(x: trailX + trailSize / 2, y: trailY + trailSize / 2)
    sendCircleView.bounds = CGRect(x: 0, y: 0, width: trailSize, height: trailSize)
    sendCircleView.center = CGPoint(x: trailSize / 2, y: trailSize / 2)
    sendGlowLayer.frame = sendCircleView.bounds
    trailingIconView.bounds = CGRect(x: 0, y: 0, width: trailSize, height: trailSize)
    trailingIconView.center = CGPoint(x: trailSize / 2, y: trailSize / 2)

    let camX = trailX - btnGap - auxSize
    cameraButton.bounds = CGRect(x: 0, y: 0, width: auxSize, height: auxSize)
    cameraButton.center = CGPoint(x: camX + auxSize / 2, y: auxY + auxSize / 2)
    cameraIconView.frame = CGRect(x: 6, y: 6, width: 22, height: 22)

    let gifX = camX - btnGap - auxSize
    gifButton.bounds = CGRect(x: 0, y: 0, width: auxSize, height: auxSize)
    gifButton.center = CGPoint(x: gifX + auxSize / 2, y: auxY + auxSize / 2)
    gifBadgeView.bounds = CGRect(x: 0, y: 0, width: 26, height: 18)
    gifBadgeView.center = CGPoint(x: auxSize / 2, y: auxSize / 2)
    gifTextLabel.frame = gifBadgeView.bounds
    gifKeyboardIconView.bounds = CGRect(x: 0, y: 0, width: 24, height: 24)
    gifKeyboardIconView.center = CGPoint(x: auxSize / 2, y: auxSize / 2)

    let textLeft: CGFloat = 4
    let textRight = isSendMode ? (trailX - 6) : (gifX - 2)
    let textW = max(40, textRight - textLeft)
    let textH = max(40, pillHeight - 8)
    textView.frame = CGRect(x: textLeft, y: (pillHeight - textH) / 2, width: textW, height: textH)
    placeholderLabel.frame = CGRect(
      x: textLeft + 12,
      y: 4,
      width: max(40, textW - 16),
      height: 40
    )
  }

  private func layoutHoldContents(pillWidth: CGFloat, pillHeight: CGFloat) {
    holdContainer.frame = CGRect(x: 0, y: 0, width: pillWidth, height: pillHeight)
    holdMicIconView.frame = CGRect(x: 16, y: (pillHeight - 22) / 2, width: 22, height: 22)
    holdTimerLabel.frame = CGRect(x: 46, y: (pillHeight - 26) / 2, width: 64, height: 26)

    let slideW = max(120, pillWidth - 130)
    holdSlideStack.frame = CGRect(x: 112, y: 0, width: slideW, height: pillHeight)
    let textSize = ("Slide to cancel" as NSString).size(
      withAttributes: [.font: holdSlideLabel.font as Any]
    )
    let totalW = textSize.width + 18
    let startX = max(8, (slideW - totalW) / 2)
    holdSlideLabel.frame = CGRect(
      x: startX,
      y: (pillHeight - 22) / 2,
      width: textSize.width + 2,
      height: 22
    )
    holdSlideChevron.frame = CGRect(
      x: holdSlideLabel.frame.maxX + 4,
      y: (pillHeight - 14) / 2,
      width: 12,
      height: 14
    )
  }

  private func layoutLockedContents(pillWidth: CGFloat, pillHeight: CGFloat) {
    lockedContainer.frame = CGRect(x: 0, y: 0, width: pillWidth, height: pillHeight)
    let sendSize: CGFloat = 36
    let pauseSize: CGFloat = 32
    let sendX = pillWidth - 6 - sendSize
    let pauseX = sendX - 6 - pauseSize
    let timerW: CGFloat = 42
    let timerX = pauseX - 8 - timerW
    let waveX: CGFloat = 14
    let waveW = max(32, timerX - waveX - 8)

    lockedWaveView.frame = CGRect(x: waveX, y: (pillHeight - 22) / 2, width: waveW, height: 22)
    lockedTimerLabel.frame = CGRect(x: timerX, y: (pillHeight - 20) / 2, width: timerW, height: 20)
    lockedPauseButton.frame = CGRect(
      x: pauseX,
      y: (pillHeight - pauseSize) / 2,
      width: pauseSize,
      height: pauseSize
    )
    lockedPauseSquare.frame = CGRect(x: 11, y: 11, width: 10, height: 10)
    lockedPauseMicView.frame = CGRect(x: 8, y: 8, width: 16, height: 16)

    lockedSendButton.bounds = CGRect(x: 0, y: 0, width: sendSize, height: sendSize)
    lockedSendButton.center = CGPoint(x: sendX + sendSize / 2, y: pillHeight / 2)
    lockedSendIconView.frame = lockedSendButton.bounds
  }

  // MARK: - State Sync From Flutter

  func applyState(_ params: [String: Any]) {
    let newIsDark = (params["isDark"] as? Bool) ?? isDark
    let newUseDarkChrome = (params["useDarkChrome"] as? Bool) ?? newIsDark
    let newAccentColor = (params["accentColor"] as? Int) ?? accentColorInt
    let newSendColor = (params["sendColor"] as? Int) ?? sendColorInt
    let newSendFgColor = (params["sendForegroundColor"] as? Int) ?? sendForegroundColorInt
    let newGlassTintColor = (params["glassTintColor"] as? Int) ?? glassTintColorInt
    let newCircleSize = CGFloat((params["circleSize"] as? Double) ?? Double(circleSize))
    let newGap = CGFloat((params["gap"] as? Double) ?? Double(gap))
    let newCornerRadius = CGFloat((params["cornerRadius"] as? Double) ?? Double(cornerRadius))
    let newExtraTop = CGFloat((params["extraTop"] as? Double) ?? Double(extraTop))
    let newMenuOpen = (params["menuOpen"] as? Bool) ?? menuOpen
    let newGifOpen = (params["gifOpen"] as? Bool) ?? gifOpen
    let newIsEditing = (params["isEditing"] as? Bool) ?? isEditingMessage
    let newVoiceState = (params["voiceState"] as? String) ?? voiceState
    let newText = (params["text"] as? String) ?? currentText

    let newHasBanner = (params["hasBanner"] as? Bool) ?? false
    let newBannerKind = (params["bannerKind"] as? String) ?? bannerKind
    let newBannerTitle = (params["bannerTitle"] as? String) ?? ""
    let newBannerSubtitle = (params["bannerSubtitle"] as? String) ?? ""
    let newBannerThumb = (params["bannerThumbnailPath"] as? String) ?? ""

    let newElapsedMs = (params["voiceElapsedMs"] as? Int) ?? voiceElapsedMs
    let newVoicePaused = (params["voiceIsPaused"] as? Bool) ?? voiceIsPaused
    let newDragDx = CGFloat((params["voiceDragDx"] as? Double) ?? Double(voiceDragDx))
    let newCancelProgress = CGFloat((params["voiceCancelProgress"] as? Double) ?? Double(voiceCancelProgress))
    let newLockProgress = CGFloat((params["voiceLockProgress"] as? Double) ?? Double(voiceLockProgress))
    if let rawLevels = params["voiceLevels"] as? [Double] {
      voiceLevels = rawLevels.map { CGFloat($0) }
    }

    let themeChanged =
      newIsDark != isDark ||
      newUseDarkChrome != useDarkChrome ||
      newAccentColor != accentColorInt ||
      newSendColor != sendColorInt ||
      newSendFgColor != sendForegroundColorInt ||
      newGlassTintColor != glassTintColorInt
    let gapChanged = abs(newGap - gap) > 0.25
    let sizeChanged = abs(newCircleSize - circleSize) > 0.25 || gapChanged || abs(newExtraTop - extraTop) > 0.25
    let menuChanged = newMenuOpen != menuOpen
    let gifChanged = newGifOpen != gifOpen
    let editingChanged = newIsEditing != isEditingMessage
    let voiceChanged = newVoiceState != voiceState
    let bannerChanged = newHasBanner != hasBanner
    let bannerContentChanged =
      newBannerKind != bannerKind ||
      newBannerTitle != bannerTitle ||
      newBannerSubtitle != bannerSubtitle ||
      newBannerThumb != bannerThumbnailPath

    isDark = newIsDark
    useDarkChrome = newUseDarkChrome
    accentColorInt = newAccentColor
    sendColorInt = newSendColor
    sendForegroundColorInt = newSendFgColor
    glassTintColorInt = newGlassTintColor
    circleSize = newCircleSize
    gap = newGap
    cornerRadius = newCornerRadius
    extraTop = newExtraTop
    menuOpen = newMenuOpen
    gifOpen = newGifOpen
    isEditingMessage = newIsEditing
    voiceState = newVoiceState
    hasBanner = newHasBanner
    bannerKind = newBannerKind
    bannerTitle = newBannerTitle
    bannerSubtitle = newBannerSubtitle
    bannerThumbnailPath = newBannerThumb
    voiceElapsedMs = newElapsedMs
    voiceIsPaused = newVoicePaused
    voiceDragDx = newDragDx
    voiceCancelProgress = newCancelProgress
    voiceLockProgress = newLockProgress

    if newText != textView.text {
      suppressNextTextDelegate = true
      textView.text = newText
      suppressNextTextDelegate = false
      currentText = newText
      recomputeTextHeight(notify: false)
    }
    placeholderLabel.isHidden = !(textView.text?.isEmpty ?? true)
    placeholderLabel.text = isEditingMessage ? "Edit message" : "Message"

    if #available(iOS 26.0, *), gapChanged {
      let container = UIGlassContainerEffect()
      container.spacing = gap
      hostEffectView.effect = container
    }

    if themeChanged {
      applyAppearance()
    }

    if sizeChanged {
      setNeedsLayout()
    }

    if bannerChanged || bannerContentChanged {
      updateBannerContent()
    }
    if bannerChanged {
      animateBanner(visible: hasBanner)
    }

    if gifChanged {
      updateGifButtonIcon(animated: window != nil)
    }

    if menuChanged || voiceChanged {
      updatePlusIcon(animated: window != nil)
    }

    if voiceChanged {
      updateVoiceVisibility(animated: window != nil)
    }

    updateVoiceDetails()
    updateSendMode(animated: window != nil || editingChanged)
  }

  func focusInput() {
    if !textView.isFirstResponder {
      textView.becomeFirstResponder()
    }
  }

  func unfocusInput() {
    if textView.isFirstResponder {
      textView.resignFirstResponder()
    }
  }

  // MARK: - UITextViewDelegate

  func textViewDidBeginEditing(_ textView: UITextView) {
    onFocusChanged?(true)
  }

  func textViewDidEndEditing(_ textView: UITextView) {
    onFocusChanged?(false)
  }

  func textView(
    _ textView: UITextView,
    shouldChangeTextIn range: NSRange,
    replacementText text: String
  ) -> Bool {
    if text == ". ", range.length == 1,
       let ns = textView.text as NSString?,
       range.location + range.length <= ns.length,
       ns.substring(with: range) == " " {
      let mutable = NSMutableString(string: ns)
      mutable.replaceCharacters(in: range, with: "  ")
      textView.text = mutable as String
      textView.selectedRange = NSRange(location: range.location + 2, length: 0)
      textViewDidChange(textView)
      return false
    }
    return true
  }

  func textViewDidChange(_ textView: UITextView) {
    let val = textView.text ?? ""
    placeholderLabel.isHidden = !val.isEmpty
    currentText = val
    recomputeTextHeight(notify: true)
    updateSendMode(animated: true)
    if !suppressNextTextDelegate {
      onTextChanged?(val)
    }
  }

  private func recomputeTextHeight(notify: Bool) {
    let textWidth = max(60, textView.bounds.width > 0 ? textView.bounds.width : (bounds.width - circleSize - gap - 110))
    let fitted = textView.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude))
    let minH = circleSize
    let maxH: CGFloat = 128
    let desired = max(minH, min(maxH, ceil(fitted.height) + 8))
    let shouldScroll = (ceil(fitted.height) + 8) > maxH
    if textView.isScrollEnabled != shouldScroll {
      textView.isScrollEnabled = shouldScroll
    }
    if abs(desired - currentPillHeight) > 0.5 {
      currentPillHeight = desired
      if window != nil {
        UIView.animate(
          withDuration: 0.16,
          delay: 0,
          options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
          self.setNeedsLayout()
          self.layoutIfNeeded()
        }
      } else {
        setNeedsLayout()
      }
      if notify {
        if abs(desired - reportedPillHeight) > 0.5 {
          reportedPillHeight = desired
          onHeightChanged?(desired)
        }
      } else {
        reportedPillHeight = desired
      }
    }
  }

  // MARK: - Animations & Visual States

  private func applyAppearance() {
    let effectiveDark = useDarkChrome
    let style: UIUserInterfaceStyle = effectiveDark ? .dark : .light
    overrideUserInterfaceStyle = style
    hostEffectView.overrideUserInterfaceStyle = style

    let tint = resolvedGlassTintUIColor
    replyBubbleView.applyTheme(isDark: effectiveDark, cornerRadius: 20, tintColor: tint)
    plusBubbleView.applyTheme(isDark: effectiveDark, cornerRadius: circleSize / 2, tintColor: tint)
    pillBubbleView.applyTheme(isDark: effectiveDark, cornerRadius: cornerRadius, tintColor: tint)
    lockBubbleView.applyTheme(isDark: effectiveDark, cornerRadius: 22, tintColor: tint)

    let primaryFg: UIColor = effectiveDark ? UIColor.white.withAlphaComponent(0.95) : UIColor.label
    let controlFg: UIColor = effectiveDark ? UIColor.white.withAlphaComponent(0.80) : UIColor.black.withAlphaComponent(0.64)
    let hintFg: UIColor = effectiveDark ? UIColor.white.withAlphaComponent(0.40) : UIColor.black.withAlphaComponent(0.36)
    let accent = accentUIColor
    let sendBg = sendUIColor
    let sendFg = sendForegroundUIColor

    plusIconView.tintColor = primaryFg

    // Reply banner colors
    replyBadgeView.backgroundColor = accent.withAlphaComponent(effectiveDark ? 0.24 : 0.14)
    replyBadgeIconView.tintColor = accent
    replyTitleLabel.textColor = accent
    replySubtitleLabel.textColor = effectiveDark ? UIColor.white.withAlphaComponent(0.72) : UIColor.black.withAlphaComponent(0.60)
    replyCloseButton.backgroundColor = effectiveDark ? UIColor.white.withAlphaComponent(0.14) : UIColor.black.withAlphaComponent(0.08)
    replyCloseIconView.tintColor = effectiveDark ? UIColor.white.withAlphaComponent(0.82) : UIColor.black.withAlphaComponent(0.58)

    // Idle text & controls
    textView.textColor = primaryFg
    textView.tintColor = accent
    textView.keyboardAppearance = effectiveDark ? .dark : .light
    placeholderLabel.textColor = hintFg

    gifBadgeView.layer.borderColor = controlFg.cgColor
    gifTextLabel.textColor = controlFg
    gifKeyboardIconView.tintColor = controlFg
    cameraIconView.tintColor = controlFg

    // Send circle & glow color react to bubble accent
    sendCircleView.backgroundColor = sendBg
    sendGlowLayer.backgroundColor = sendBg.cgColor
    sendGlowLayer.shadowColor = sendBg.cgColor
    lockedSendButton.backgroundColor = sendBg
    lockedSendIconView.tintColor = sendFg

    // Voice hold / lock / locked colors
    holdTimerLabel.textColor = primaryFg
    holdSlideLabel.textColor = effectiveDark ? UIColor.white.withAlphaComponent(0.58) : UIColor.black.withAlphaComponent(0.48)
    holdSlideChevron.tintColor = holdSlideLabel.textColor
    lockIconView.tintColor = controlFg
    lockChevronView.tintColor = controlFg

    lockedTimerLabel.textColor = effectiveDark ? UIColor.white.withAlphaComponent(0.76) : UIColor.black.withAlphaComponent(0.58)
    lockedPauseButton.backgroundColor = UIColor.systemRed.withAlphaComponent(effectiveDark ? 0.22 : 0.14)
    lockedWaveView.isDark = effectiveDark
    lockedWaveView.setNeedsDisplay()

    updateSendAppearance()
  }

  private func updateSendAppearance() {
    if isSendMode {
      let iconName = isEditingMessage ? "checkmark" : "arrow.up"
      trailingIconView.image = UIImage(
        systemName: iconName,
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 16.5, weight: .semibold)
      )
      trailingIconView.tintColor = sendForegroundUIColor
    } else {
      trailingIconView.image = UIImage(
        systemName: "mic.fill",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 18.5, weight: .medium)
      )
      trailingIconView.tintColor = useDarkChrome
        ? UIColor.white.withAlphaComponent(0.80)
        : UIColor.black.withAlphaComponent(0.64)
    }
  }

  private func updateSendMode(animated: Bool) {
    let wantSend = isEditingMessage || !(textView.text ?? "").isEmpty
    trailingTouchView.isSendMode = wantSend

    let modeChanged = (wantSend != isSendMode)
    isSendMode = wantSend
    updateSendAppearance()

    guard modeChanged || !animated else { return }

    let applyTransforms = {
      if wantSend {
        self.cameraButton.transform = CGAffineTransform(translationX: 36, y: 0).scaledBy(x: 0.42, y: 0.42)
        self.cameraButton.alpha = 0
        self.gifButton.transform = CGAffineTransform(translationX: 72, y: 0).scaledBy(x: 0.42, y: 0.42)
        self.gifButton.alpha = 0
        self.sendCircleView.alpha = 1
        self.sendCircleView.transform = .identity
      } else {
        self.cameraButton.transform = .identity
        self.cameraButton.alpha = 1
        self.gifButton.transform = .identity
        self.gifButton.alpha = 1
        self.sendCircleView.alpha = 0
        self.sendCircleView.transform = CGAffineTransform(scaleX: 0.65, y: 0.65)
      }
      self.cameraButton.isUserInteractionEnabled = !wantSend
      self.gifButton.isUserInteractionEnabled = !wantSend
      self.setNeedsLayout()
      self.layoutIfNeeded()
    }

    if animated {
      if wantSend {
        self.trailingIconView.transform = CGAffineTransform(scaleX: 0.68, y: 0.68)
      }
      UIView.animate(
        withDuration: 0.34,
        delay: 0,
        usingSpringWithDamping: 0.72,
        initialSpringVelocity: 0.4,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        applyTransforms()
        self.trailingIconView.transform = .identity
      }
    } else {
      applyTransforms()
    }
  }

  private func updateBannerContent() {
    replyTitleLabel.text = bannerTitle
    replySubtitleLabel.text = bannerSubtitle

    let symbolName = bannerKind == "edit" ? "pencil" : "arrowshape.turn.up.left.fill"
    replyBadgeIconView.image = UIImage(
      systemName: symbolName,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
    )

    if !bannerThumbnailPath.isEmpty, let img = UIImage(contentsOfFile: bannerThumbnailPath) {
      replyThumbView.image = img
      replyThumbView.isHidden = false
      replyBadgeView.isHidden = true
    } else {
      replyThumbView.image = nil
      replyThumbView.isHidden = true
      replyBadgeView.isHidden = false
    }
  }

  private func animateBanner(visible: Bool) {
    bannerVisible = visible
    if visible {
      replyBubbleView.isHidden = false
      setNeedsLayout()
      layoutIfNeeded()
      replyBubbleView.transform = CGAffineTransform(translationX: 0, y: 24).scaledBy(x: 0.96, y: 0.96)
      replyBubbleView.alpha = 0
      UIView.animate(
        withDuration: 0.36,
        delay: 0,
        usingSpringWithDamping: 0.82,
        initialSpringVelocity: 0.4,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        self.replyBubbleView.transform = .identity
        self.replyBubbleView.alpha = 1
      }
    } else {
      UIView.animate(
        withDuration: 0.20,
        delay: 0,
        options: [.curveEaseIn, .beginFromCurrentState]
      ) {
        self.replyBubbleView.transform = CGAffineTransform(translationX: 0, y: 18).scaledBy(x: 0.96, y: 0.96)
        self.replyBubbleView.alpha = 0
      } completion: { _ in
        if !self.bannerVisible {
          self.replyBubbleView.isHidden = true
          self.replyBubbleView.transform = .identity
        }
      }
    }
  }

  private func updateGifButtonIcon(animated: Bool) {
    let apply = {
      self.gifBadgeView.alpha = self.gifOpen ? 0 : 1
      self.gifBadgeView.transform = self.gifOpen ? CGAffineTransform(scaleX: 0.65, y: 0.65) : .identity
      self.gifKeyboardIconView.alpha = self.gifOpen ? 1 : 0
      self.gifKeyboardIconView.transform = self.gifOpen ? .identity : CGAffineTransform(scaleX: 0.65, y: 0.65)
    }
    if animated {
      UIView.animate(
        withDuration: 0.18,
        delay: 0,
        options: [.allowUserInteraction, .beginFromCurrentState],
        animations: apply
      )
    } else {
      apply()
    }
  }

  private func updatePlusIcon(animated: Bool) {
    let isLocked = (voiceState == "locked")
    let symbolName = isLocked ? "xmark" : "plus"
    let pointSize: CGFloat = isLocked ? 18 : 20
    let weight: UIImage.SymbolWeight = isLocked ? .semibold : .medium
    let nextImage = UIImage(
      systemName: symbolName,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
    )
    let targetTransform: CGAffineTransform = (!isLocked && menuOpen)
      ? CGAffineTransform(rotationAngle: .pi / 4)
      : .identity

    if animated {
      UIView.transition(
        with: plusIconView,
        duration: 0.18,
        options: [.transitionCrossDissolve, .allowUserInteraction]
      ) {
        self.plusIconView.image = nextImage
      }
      UIView.animate(
        withDuration: 0.24,
        delay: 0,
        usingSpringWithDamping: 0.80,
        initialSpringVelocity: 0.3,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        self.plusIconView.transform = targetTransform
      }
    } else {
      plusIconView.image = nextImage
      plusIconView.transform = targetTransform
    }
  }

  private func updateVoiceVisibility(animated: Bool) {
    let isHolding = (voiceState == "holding")
    let isLocked = (voiceState == "locked")
    let isIdle = !isHolding && !isLocked

    if isHolding {
      holdContainer.isHidden = false
      lockBubbleView.isHidden = false
      startHoldMicBlink()
    } else {
      stopHoldMicBlink()
    }
    if isLocked {
      lockedContainer.isHidden = false
    }
    if isIdle {
      idleContainer.isHidden = false
    }

    plusBubbleView.isUserInteractionEnabled = !isHolding

    let apply = {
      self.plusBubbleView.alpha = isHolding ? 0 : 1
      self.plusBubbleView.transform = isHolding ? CGAffineTransform(scaleX: 0.45, y: 0.45) : .identity
      self.idleContainer.alpha = isIdle ? 1 : 0
      self.holdContainer.alpha = isHolding ? 1 : 0
      self.lockedContainer.alpha = isLocked ? 1 : 0
      self.lockBubbleView.alpha = isHolding ? 1 : 0
      self.lockBubbleView.transform = isHolding ? .identity : CGAffineTransform(translationX: 0, y: 16).scaledBy(x: 0.85, y: 0.85)
      self.setNeedsLayout()
      self.layoutIfNeeded()
    }

    if animated {
      UIView.animate(
        withDuration: 0.26,
        delay: 0,
        usingSpringWithDamping: 0.84,
        initialSpringVelocity: 0.3,
        options: [.allowUserInteraction, .beginFromCurrentState],
        animations: apply
      ) { _ in
        self.idleContainer.isHidden = !isIdle
        self.holdContainer.isHidden = !isHolding
        self.lockedContainer.isHidden = !isLocked
        self.lockBubbleView.isHidden = !isHolding
      }
    } else {
      apply()
      idleContainer.isHidden = !isIdle
      holdContainer.isHidden = !isHolding
      lockedContainer.isHidden = !isLocked
      lockBubbleView.isHidden = !isHolding
    }
  }

  private func updateVoiceDetails() {
    let totalSec = max(0, voiceElapsedMs / 1000)
    let formatted = String(format: "%d:%02d", totalSec / 60, totalSec % 60)
    holdTimerLabel.text = formatted
    lockedTimerLabel.text = formatted

    holdSlideStack.transform = CGAffineTransform(translationX: voiceDragDx * 0.5, y: 0)
    holdSlideStack.alpha = max(0, min(1, 1 - voiceCancelProgress))

    let lockName = voiceLockProgress > 0.85 ? "lock.fill" : "lock.open"
    lockIconView.image = UIImage(
      systemName: lockName,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
    )
    lockChevronView.alpha = max(0, min(1, 1 - voiceLockProgress))

    lockedPauseSquare.isHidden = voiceIsPaused
    lockedPauseMicView.isHidden = !voiceIsPaused
    lockedWaveView.isPaused = voiceIsPaused
    lockedWaveView.levels = voiceLevels
  }

  private func startHoldMicBlink() {
    if holdMicIconView.layer.animation(forKey: "blink") != nil { return }
    let anim = CABasicAnimation(keyPath: "opacity")
    anim.fromValue = 1.0
    anim.toValue = 0.28
    anim.duration = 0.65
    anim.autoreverses = true
    anim.repeatCount = .infinity
    holdMicIconView.layer.add(anim, forKey: "blink")
  }

  private func stopHoldMicBlink() {
    holdMicIconView.layer.removeAnimation(forKey: "blink")
    holdMicIconView.alpha = 1
  }
}

// MARK: - Interactive Apple Liquid Glass Capsule / Pill View

private final class ComposerGlassCapsuleView: UIView {
  var onTap: (() -> Void)? {
    didSet {
      tapGesture.isEnabled = (onTap != nil)
    }
  }

  private let isCircle: Bool
  private let scalesOnTouch: Bool
  private let effectView = UIVisualEffectView(effect: nil)
  private let tintOverlayView = UIView()
  private let fallbackBorderLayer = CAShapeLayer()
  private lazy var tapGesture = UITapGestureRecognizer(
    target: self,
    action: #selector(handleTap)
  )
  let bodyView = UIView()
  private var cornerRadius: CGFloat = 24
  private var capsuleThreshold: CGFloat = 52

  init(isCircle: Bool, scalesOnTouch: Bool) {
    self.isCircle = isCircle
    self.scalesOnTouch = scalesOnTouch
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

  func updateCornerRadius(_ cornerRadius: CGFloat, capsuleThreshold: CGFloat) {
    self.cornerRadius = cornerRadius
    self.capsuleThreshold = capsuleThreshold
    if #available(iOS 26.0, *) {
      let useCapsule = isCircle || bounds.height <= capsuleThreshold
      effectView.cornerConfiguration = useCapsule
        ? .capsule()
        : .corners(radius: .fixed(cornerRadius))
    } else {
      setNeedsLayout()
    }
  }

  func applyTheme(isDark: Bool, cornerRadius: CGFloat, tintColor: UIColor? = nil) {
    self.cornerRadius = cornerRadius
    let style: UIUserInterfaceStyle = isDark ? .dark : .light
    overrideUserInterfaceStyle = style
    effectView.overrideUserInterfaceStyle = style

    if #available(iOS 26.0, *) {
      let glass = UIGlassEffect(style: .regular)
      glass.isInteractive = true
      if let tintColor = tintColor {
        glass.tintColor = tintColor
      }
      effectView.effect = glass
      let useCapsule = isCircle || bounds.height <= capsuleThreshold
      effectView.cornerConfiguration = useCapsule
        ? .capsule()
        : .corners(radius: .fixed(cornerRadius))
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
      setNeedsLayout()
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    effectView.frame = bounds
    tintOverlayView.frame = effectView.contentView.bounds
    bodyView.frame = effectView.contentView.bounds
    if #available(iOS 26.0, *) {
      let useCapsule = isCircle || bounds.height <= capsuleThreshold
      effectView.cornerConfiguration = useCapsule
        ? .capsule()
        : .corners(radius: .fixed(cornerRadius))
    } else {
      let radius = isCircle ? min(bounds.width, bounds.height) / 2 : cornerRadius
      effectView.layer.cornerRadius = radius
      fallbackBorderLayer.path = UIBezierPath(
        roundedRect: bounds,
        cornerRadius: radius
      ).cgPath
    }
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesBegan(touches, with: event)
    guard scalesOnTouch, onTap != nil else { return }
    UIView.animate(
      withDuration: 0.15,
      delay: 0,
      options: [.allowUserInteraction, .beginFromCurrentState]
    ) {
      self.transform = CGAffineTransform(scaleX: 0.91, y: 0.91)
    }
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesEnded(touches, with: event)
    if scalesOnTouch { resetScale() }
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesCancelled(touches, with: event)
    if scalesOnTouch { resetScale() }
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

// MARK: - Spring Button & Voice Control Helpers

private final class ComposerSpringButton: UIView {
  var onTap: (() -> Void)?

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear
    isExclusiveTouch = true
    let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
    addGestureRecognizer(tap)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesBegan(touches, with: event)
    UIView.animate(
      withDuration: 0.12,
      delay: 0,
      options: [.allowUserInteraction, .beginFromCurrentState]
    ) {
      self.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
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
      withDuration: 0.24,
      delay: 0,
      usingSpringWithDamping: 0.72,
      initialSpringVelocity: 0.4,
      options: [.allowUserInteraction, .beginFromCurrentState]
    ) {
      self.transform = .identity
    }
  }

  @objc private func handleTap() {
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    onTap?()
  }
}

private final class ComposerVoiceControl: UIView {
  var isSendMode: Bool = false
  var onTapSend: (() -> Void)?
  var onVoiceDown: ((CGPoint) -> Void)?
  var onVoiceMove: ((CGPoint) -> Void)?
  var onVoiceUp: (() -> Void)?
  var onVoiceCancel: (() -> Void)?

  private var trackingVoice: Bool = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear
    isMultipleTouchEnabled = false
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesBegan(touches, with: event)
    guard let touch = touches.first else { return }
    UIView.animate(
      withDuration: 0.12,
      delay: 0,
      options: [.allowUserInteraction, .beginFromCurrentState]
    ) {
      self.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
    }
    if isSendMode {
      trackingVoice = false
    } else {
      trackingVoice = true
      onVoiceDown?(touch.location(in: nil))
    }
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesMoved(touches, with: event)
    guard trackingVoice, let touch = touches.first else { return }
    onVoiceMove?(touch.location(in: nil))
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesEnded(touches, with: event)
    resetScale()
    if trackingVoice {
      trackingVoice = false
      onVoiceUp?()
    } else if isSendMode, let touch = touches.first, bounds.insetBy(dx: -8, dy: -8).contains(touch.location(in: self)) {
      onTapSend?()
    }
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesCancelled(touches, with: event)
    resetScale()
    if trackingVoice {
      trackingVoice = false
      onVoiceCancel?()
    }
  }

  private func resetScale() {
    UIView.animate(
      withDuration: 0.24,
      delay: 0,
      usingSpringWithDamping: 0.72,
      initialSpringVelocity: 0.4,
      options: [.allowUserInteraction, .beginFromCurrentState]
    ) {
      self.transform = .identity
    }
  }
}

// MARK: - Live Apple Messages Style Dotted Waveform View

private final class ComposerWaveformView: UIView {
  var isDark: Bool = false
  var isPaused: Bool = false {
    didSet {
      if oldValue != isPaused { setNeedsDisplay() }
    }
  }
  var levels: [CGFloat] = [] {
    didSet { setNeedsDisplay() }
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear
    isOpaque = false
    contentMode = .redraw
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func draw(_ rect: CGRect) {
    guard rect.width > 0, rect.height > 0, let ctx = UIGraphicsGetCurrentContext() else { return }
    let barW: CGFloat = 2.5
    let barGap: CGFloat = 2.5
    let step = barW + barGap
    let count = max(1, Int(rect.width / step))

    let activeColor: UIColor = isPaused
      ? (isDark ? UIColor.white.withAlphaComponent(0.45) : UIColor.black.withAlphaComponent(0.32))
      : UIColor.systemRed.withAlphaComponent(0.84)
    let inactiveColor: UIColor = isDark
      ? UIColor.white.withAlphaComponent(0.20)
      : UIColor.black.withAlphaComponent(0.16)

    for i in 0..<count {
      let x = CGFloat(i) * step
      let levelIndex = levels.count - count + i
      let hasSample = levelIndex >= 0 && levelIndex < levels.count
      let amp = hasSample ? max(0.14, min(1.0, levels[levelIndex])) : 0.14
      let h = hasSample ? max(4, amp * rect.height) : 4
      let y = (rect.height - h) / 2
      let path = UIBezierPath(
        roundedRect: CGRect(x: x, y: y, width: barW, height: h),
        cornerRadius: barW / 2
      )
      ctx.setFillColor((hasSample ? activeColor : inactiveColor).cgColor)
      ctx.addPath(path.cgPath)
      ctx.fillPath()
    }
  }
}
