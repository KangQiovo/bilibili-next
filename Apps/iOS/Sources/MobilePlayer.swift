import AVKit
import SwiftUI
import UIKit
import MediaPlayer

@MainActor @Observable final class MobilePiPSession {
  var controller: AVPictureInPictureController?
  var pendingController: AVPictureInPictureController?
  var retainedHost: UIViewController?
  var retainedDelegate: NSObject?
  func bind(_ next: AVPictureInPictureController) {
    if controller?.isPictureInPictureActive == true { pendingController = next }
    else { controller = next }
  }
  func stopped() {
    retainedHost = nil
    retainedDelegate = nil
    if let pendingController { controller = pendingController; self.pendingController = nil }
  }
  func toggle() {
    guard let controller else { return }
    if controller.isPictureInPictureActive { controller.stopPictureInPicture() }
    else { controller.startPictureInPicture() }
  }
}

struct MobileNativePlayer: UIViewControllerRepresentable {
  @Bindable var store: Store
  var pip: MobilePiPSession? = nil
  var fullscreen = false
  var onSwipeDown: (() -> Void)? = nil
  var onSingleTap: ((CGPoint) -> Void)? = nil
  var gestureLayout: CGRect? = nil
  var touchLocked = false
  @AppStorage("danmakuEnabled") private var enabled = true
  @AppStorage("danmakuOpacity") private var opacity = 0.85
  @AppStorage("danmakuScale") private var scale = 1.0
  @AppStorage("danmakuArea") private var area = 0.5
  @AppStorage("automaticPictureInPicture") private var automaticPiP = true
  func makeCoordinator() -> Coordinator { Coordinator(store: store) }
  func makeUIViewController(context: Context) -> UIViewController {
    let controller = UIViewController()
    let surface = VideoLayerView()
    controller.view = surface
    #if DEBUG
    if DuoPostureProbe.enabled { DuoPostureProbe.shared.attached(surface) }
    #endif
    surface.backgroundColor = .black
    surface.videoLayer.player = store.playback.player
    surface.videoLayer.videoGravity = .resizeAspect
    let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.holdSpeed(_:)))
    hold.minimumPressDuration = 0.35
    hold.allowableMovement = 20
    hold.delegate = context.coordinator
    surface.addGestureRecognizer(hold)
    let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panVideo(_:)))
    pan.maximumNumberOfTouches = 1
    pan.delegate = context.coordinator
    surface.addGestureRecognizer(pan)
    let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap))
    doubleTap.numberOfTapsRequired = 2
    let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.singleTap(_:)))
    context.coordinator.pictureTap = singleTap
    singleTap.require(toFail: doubleTap)
    surface.addGestureRecognizer(doubleTap)
    surface.addGestureRecognizer(singleTap)
    surface.addSubview(context.coordinator.volumeView)
    context.coordinator.onSwipeDown = onSwipeDown
    context.coordinator.onSingleTap = onSingleTap
    context.coordinator.fullscreen = fullscreen
    surface.accessibilityHint = "双击播放或暂停，横向拖动调整进度，全屏左侧滑动调亮度、右侧调音量，中间下滑返回，长按临时加速"
    surface.accessibilityIdentifier = "video-player"
    context.coordinator.ready = surface.videoLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak store] _, change in
      let rendered = change.newValue ?? false
      Task { @MainActor in store?.playback.renderedFrame = rendered }
    }
    if let picture = AVPictureInPictureController(playerLayer: surface.videoLayer) {
      picture.canStartPictureInPictureAutomaticallyFromInline = automaticPiP
      picture.delegate = context.coordinator
      context.coordinator.picture = picture
      context.coordinator.session = pip
      context.coordinator.host = controller
      Task { @MainActor in pip?.bind(picture) }
    }
    let canvas = context.coordinator.canvas
    canvas.onSpecialStatus = { [weak store] scripts, layers, unsupported in
      // Avoid invalidating SwiftUI every display refresh when the counts are unchanged.
      Task { @MainActor in
        if store?.specialScripts != scripts { store?.specialScripts = scripts }
        if store?.specialLayers != layers { store?.specialLayers = layers }
        if store?.unsupportedScripts != unsupported { store?.unsupportedScripts = unsupported }
      }
    }
    do {
      let overlay = controller.view!
      canvas.frame = overlay.bounds
      canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      overlay.addSubview(canvas)
      let caption = context.coordinator.caption
      caption.translatesAutoresizingMaskIntoConstraints = false
      overlay.addSubview(caption)
      let boost = context.coordinator.boost
      boost.translatesAutoresizingMaskIntoConstraints = false
      overlay.addSubview(boost)
      let preview = context.coordinator.seekPreview
      preview.translatesAutoresizingMaskIntoConstraints = false
      overlay.addSubview(preview)
      NSLayoutConstraint.activate([
        preview.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
        preview.centerYAnchor.constraint(equalTo: overlay.centerYAnchor),
        preview.leadingAnchor.constraint(greaterThanOrEqualTo: overlay.leadingAnchor, constant: 12),
        preview.trailingAnchor.constraint(lessThanOrEqualTo: overlay.trailingAnchor, constant: -12),
        caption.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
        caption.leadingAnchor.constraint(greaterThanOrEqualTo: overlay.leadingAnchor, constant: 16),
        caption.trailingAnchor.constraint(lessThanOrEqualTo: overlay.trailingAnchor, constant: -16),
        caption.bottomAnchor.constraint(equalTo: overlay.bottomAnchor, constant: -54),
        boost.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
        boost.topAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.topAnchor, constant: 54),
      ])
    }
    canvas.onPerformance = { [weak store] fps, cost in store?.danmakuPerformance = ["fps": fps, "meanRenderMS": cost] }
    canvas.onRenderStatus = { [weak store] planned, visible in
      Task { @MainActor in
        guard let store else { return }
        if store.plannedDanmaku != planned { store.plannedDanmaku = planned }
        if store.visibleDanmaku != visible { store.visibleDanmaku = visible }
      }
    }
    canvas.player = store.playback.player
    return controller
  }
  func updateUIViewController(_ controller: UIViewController, context: Context) {
    context.coordinator.picture?.canStartPictureInPictureAutomaticallyFromInline = automaticPiP
    context.coordinator.onSwipeDown = onSwipeDown
    context.coordinator.onSingleTap = onSingleTap
    context.coordinator.fullscreen = fullscreen
    let handler = context.coordinator
    if handler.gestureLayout != gestureLayout || handler.touchLocked != touchLocked {
      handler.gestureLayout = gestureLayout
      handler.touchLocked = touchLocked
      handler.cancelPan()
      handler.store.playback.endTemporarySpeed()
      for gesture in controller.view.gestureRecognizers ?? [] {
        gesture.isEnabled = false
        gesture.isEnabled = !touchLocked || gesture === handler.pictureTap
      }
      handler.canvas.isUserInteractionEnabled = !touchLocked
    }
    if UIApplication.shared.applicationState != .active { context.coordinator.cancelPan() }
    context.coordinator.canvas.configure(items: store.danmaku.items, enabled: enabled, opacity: opacity, scale: scale, area: area, playing: store.playback.isPlaying, fullscreen: fullscreen)
    context.coordinator.caption.text = store.extras.text(at: store.playback.positionSeconds)
    context.coordinator.caption.isHidden = context.coordinator.caption.text?.isEmpty != false
    context.coordinator.boost.text = "  \(store.playback.boostLabel)  "
    context.coordinator.boost.isHidden = !store.playback.isBoosting
  }
  static func dismantleUIViewController(_ controller: UIViewController, coordinator: Coordinator) {
    coordinator.ready = nil
    coordinator.canvas.stop()
    coordinator.cancelPan()
    coordinator.onSwipeDown = nil
    coordinator.store.playback.endTemporarySpeed()
    if coordinator.picture?.isPictureInPictureActive != true {
      (controller.view as? VideoLayerView)?.videoLayer.player = nil
    }
  }
  @MainActor final class Coordinator: NSObject, @preconcurrency AVPictureInPictureControllerDelegate, UIGestureRecognizerDelegate {
    var picture: AVPictureInPictureController?
    weak var session: MobilePiPSession?
    weak var host: UIViewController?
    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
      session?.retainedHost = host
      session?.retainedDelegate = self
    }
    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
      session?.stopped()
    }
    let store: Store
    let canvas = MobileDanmakuCanvas()
    let caption: UILabel = {
      let label = UILabel()
      label.numberOfLines = 0
      label.font = .preferredFont(forTextStyle: .subheadline)
      label.textColor = .white
      label.backgroundColor = UIColor.black.withAlphaComponent(0.65)
      label.textAlignment = .center
      label.layer.cornerRadius = 6
      label.clipsToBounds = true
      label.isHidden = true
      return label
    }()
    var ready: NSKeyValueObservation?
    let boost: UILabel = {
      let label = UILabel()
      label.font = .preferredFont(forTextStyle: .caption1)
      label.textColor = .white
      label.backgroundColor = UIColor.black.withAlphaComponent(0.7)
      label.layer.cornerRadius = 10
      label.clipsToBounds = true
      label.isHidden = true
      label.accessibilityIdentifier = "temporary-speed-indicator"
      return label
    }()
    var onSwipeDown: (() -> Void)?
    var onSingleTap: ((CGPoint) -> Void)?
    weak var pictureTap: UITapGestureRecognizer?
    var fullscreen = false
    var gestureLayout: CGRect?
    var touchLocked = false
    let volumeView = MPVolumeView(frame: CGRect(x: -1000, y: 0, width: 100, height: 40))
    private var adjustment: String?
    private var initialLevel: Float = 0
    @objc func singleTap(_ gesture: UITapGestureRecognizer) {
      onSingleTap?(gesture.location(in: gesture.view))
    }
    @objc func doubleTap() { store.playback.togglePlayback() }
    private var panAxis: NSLayoutConstraint.Axis?
    private var seekStart = 0.0
    private var seekDuration = 0.0
    private var seekTarget = 0.0
    private var seekItem: AVPlayerItem?
    let seekPreview: UILabel = {
      let label = UILabel()
      label.font = .monospacedDigitSystemFont(ofSize: 19, weight: .semibold)
      label.textColor = .white
      label.backgroundColor = UIColor.black.withAlphaComponent(0.8)
      label.textAlignment = .center
      label.layer.cornerRadius = 10
      label.clipsToBounds = true
      label.isHidden = true
      label.accessibilityIdentifier = "gesture-seek-preview"
      return label
    }()
    private var canSeek: Bool {
      store.playback.durationSeconds.isFinite && store.playback.durationSeconds > 0
        && store.playback.positionSeconds.isFinite && !store.playback.loading
        && store.playback.player.currentItem?.status == .readyToPlay
    }
    func cancelPan() {
      panAxis = nil
      adjustment = nil
      seekItem = nil
      seekPreview.isHidden = true
    }
    @objc func panVideo(_ gesture: UIPanGestureRecognizer) {
      guard let view = gesture.view else { cancelPan(); return }
      switch gesture.state {
      case .began:
        store.playback.endTemporarySpeed()
        let velocity = gesture.velocity(in: view)
        panAxis = abs(velocity.x) > abs(velocity.y) ? .horizontal : .vertical
        if panAxis == .horizontal {
          guard canSeek else { cancelPan(); return }
          seekStart = max(0, min(store.playback.positionSeconds, store.playback.durationSeconds))
          seekDuration = store.playback.durationSeconds
          seekTarget = seekStart
          seekItem = store.playback.player.currentItem
          seekPreview.isHidden = false
        } else if fullscreen {
          let fraction = gesture.location(in: view).x / max(1, view.bounds.width)
          adjustment = fraction < 0.35 ? "亮度" : fraction > 0.65 ? "音量" : nil
          if let adjustment {
            initialLevel = adjustment == "亮度" ? Float(view.window?.screen.brightness ?? 0.5) : AVAudioSession.sharedInstance().outputVolume
            seekPreview.isHidden = false
          }
        }
      case .changed:
        if let adjustment {
          let level = max(0, min(1, initialLevel - Float(gesture.translation(in: view).y / max(1, view.bounds.height))))
          if adjustment == "亮度" { view.window?.screen.brightness = CGFloat(level) }
          else if let slider = volumeView.subviews.compactMap({ $0 as? UISlider }).first {
            slider.setValue(level, animated: false)
            slider.sendActions(for: .valueChanged)
          }
          seekPreview.text = "  \(adjustment) \(Int(level * 100))%  "
          return
        }
        guard panAxis == .horizontal else { return }
        guard canSeek, seekItem === store.playback.player.currentItem else { cancelPan(); return }
        let delta = Double(gesture.translation(in: view).x / max(1, view.bounds.width)) * min(120, seekDuration)
        seekTarget = max(0, min(seekDuration, seekStart + delta))
        let seconds = Int((seekTarget - seekStart).rounded())
        seekPreview.text = "  \(clock(seekTarget)) / \(clock(seekDuration))  \(seconds >= 0 ? "+" : "")\(seconds) 秒  "
      case .ended:
        defer { cancelPan() }
        guard UIApplication.shared.applicationState == .active else { return }
        if panAxis == .horizontal {
          guard canSeek, seekItem === store.playback.player.currentItem,
            abs(gesture.translation(in: view).x) > 12 else { return }
          store.playback.seek(to: seekTarget)
        } else if panAxis == .vertical && adjustment == nil {
          let travel = gesture.translation(in: view)
          if travel.y > 72 && travel.y > abs(travel.x) * 1.3 { onSwipeDown?() }
        }
      case .cancelled, .failed: cancelPan()
      default: break
      }
    }
    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
      guard let pan = gesture as? UIPanGestureRecognizer, let view = pan.view else { return true }
      guard UIApplication.shared.applicationState == .active, !store.playback.isBoosting else { return false }
      func editing(_ view: UIView) -> Bool {
        if view.isFirstResponder && (view is UITextField || view is UITextView) { return true }
        return view.subviews.contains(where: editing)
      }
      if let window = view.window, editing(window) { return false }
      let velocity = pan.velocity(in: view)
      // Leave the leading edge to the page's back gesture.
      if !fullscreen && pan.location(in: view).x < 24 && velocity.x > 0 { return false }
      if abs(velocity.x) > abs(velocity.y) * 1.3 { return canSeek }
      if fullscreen && abs(velocity.y) > abs(velocity.x) * 1.3 { return true }
      return velocity.y > abs(velocity.x) * 1.3 && onSwipeDown != nil
    }
    init(store: Store) { self.store = store }
    @objc func holdSpeed(_ gesture: UILongPressGestureRecognizer) {
      switch gesture.state {
      case .began:
        if store.playback.beginTemporarySpeed() {
          boost.text = "  \(store.playback.boostLabel)  "
          boost.isHidden = false
          UIImpactFeedbackGenerator(style: .light).impactOccurred()
          store.writeGestureQA("began")
        }
      case .ended, .cancelled, .failed:
        store.playback.endTemporarySpeed()
        boost.isHidden = true
        store.writeGestureQA("ended")
      default: break
      }
    }
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
      var view = touch.view
      while let current = view {
        if current is UIControl { return false }
        view = current.superview
      }
      return true
    }
    func gestureRecognizer(
      _ gesture: UIGestureRecognizer,
      shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { !(gesture is UIPanGestureRecognizer) && !(other is UIPanGestureRecognizer) }
    func pictureInPictureController(_ controller: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
      store.showPlayer = true
      completionHandler(true)
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
      session?.stopped()
      store.message = "画中画：" + error.localizedDescription
    }
  }
}
struct MiniVideo: UIViewRepresentable {
  let player: AVPlayer
  func makeUIView(context: Context) -> VideoLayerView {
    let view = VideoLayerView()
    view.videoLayer.player = player
    view.videoLayer.videoGravity = .resizeAspect
    return view
  }
  func updateUIView(_ view: VideoLayerView, context: Context) { view.videoLayer.player = player }
  static func dismantleUIView(_ view: VideoLayerView, coordinator: ()) {
    view.videoLayer.player = nil
  }
}
final class VideoLayerView: UIView {
  override class var layerClass: AnyClass { AVPlayerLayer.self }
  var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
struct MobileMiniPlayer: View {
  @Bindable var store: Store
  var body: some View {
    HStack(spacing: 10) {
      Button {
        store.showPlayer = true
      } label: {
        HStack {
          MiniVideo(player: store.playback.player).frame(width: 72, height: 42).background(.black)
            .clipShape(.rect(cornerRadius: 8))
          Text(store.playback.detail?.video.title ?? "准备播放").font(.caption.weight(.medium))
            .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
        }
      }.buttonStyle(.plain).accessibilityIdentifier("mini-player-open")
      Button {
        store.playback.togglePlayback()
      } label: {
        Image(systemName: store.playback.isPlaying ? "pause.fill" : "play.fill")
          .frame(width: 44, height: 44).contentShape(Rectangle())
      }.accessibilityLabel("播放或暂停")
      Button {
        store.closePlayback()
      } label: {
        Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
      }.accessibilityLabel("关闭播放器")
    }.padding(.horizontal, 16).padding(.vertical, 8)
  }
}
private extension Store {
  @discardableResult
  func submitMobileDanmaku(aid: Int, cid: Int) async -> Bool {
    guard aid > 0, cid > 0, playback.detail?.aid == aid, playback.selectedCID == cid,
          danmaku.canSubmitMessage else { return false }
    guard account != nil else { login(); return false }
    return await danmaku.send(aid: aid, api: api, player: playback.player, matchingCID: cid)
  }
}

private struct DanmakuFieldAppearance: ViewModifier {
  let focused: Bool

  func body(content: Content) -> some View {
    content
      .textFieldStyle(.plain)
      .font(.body)
      .foregroundStyle(.primary)
      .tint(biliPink)
      .padding(.horizontal, 14)
      .padding(.vertical, 8)
      .frame(minHeight: 44)
      .background(biliPink.opacity(focused ? 0.12 : 0.06), in: .capsule)
      .overlay {
        Capsule().strokeBorder(biliPink.opacity(focused ? 1 : 0.55), lineWidth: focused ? 2 : 1)
          .allowsHitTesting(false)
      }
  }
}

/// Reports the keyboard overlap in the local coordinate space of this reader.
struct PlaybackKeyboardCoverage: UIViewRepresentable {
  let update: (CGRect?) -> Void

  final class Reader: UIView {
    var update: ((CGRect?) -> Void)?
    private var previous: CGRect?
    private var screenKeyboard: CGRect?
    private var windowSizeAtNotification: CGSize?

    override init(frame: CGRect) {
      super.init(frame: frame)
      keyboardLayoutGuide.followsUndockedKeyboard = true
      keyboardLayoutGuide.usesBottomSafeArea = false
      // The system can present or move its keyboard without relaying out this
      // view. Frame notifications include the input method's candidate bar.
      let events = [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardDidChangeFrameNotification,
                    UIResponder.keyboardDidHideNotification]
      for name in events {
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: name, object: nil)
      }
      let marker = UILayoutGuide()
      addLayoutGuide(marker)
      NSLayoutConstraint.activate([
        marker.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
        marker.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.bottomAnchor),
        marker.leadingAnchor.constraint(equalTo: keyboardLayoutGuide.leadingAnchor),
        marker.trailingAnchor.constraint(equalTo: keyboardLayoutGuide.trailingAnchor)
      ])
    }
    required init?(coder: NSCoder) { nil }
    deinit { NotificationCenter.default.removeObserver(self) }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      screenKeyboard = nil
      windowSizeAtNotification = nil
      setNeedsLayout()
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      if windowSizeAtNotification != window?.bounds.size { screenKeyboard = nil }
      publishCoverage()
    }

    @objc private func keyboardChanged(_ note: Notification) {
      guard let window else { return }
      if let screen = note.object as? UIScreen, screen !== window.screen { return }
      windowSizeAtNotification = window.bounds.size
      if note.name == UIResponder.keyboardDidHideNotification {
        screenKeyboard = .zero
      } else {
        screenKeyboard = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
      }
      publishCoverage()
    }
    private func publishCoverage() {
      guard let window else { return }
      let guide = keyboardLayoutGuide.layoutFrame.intersection(bounds)
      let notified = screenKeyboard.map { convert($0, from: window.screen.coordinateSpace).intersection(bounds) }
      let coverage = notified ?? guide
      let overlap: CGRect? = coverage.isNull || coverage.isEmpty ? nil : coverage
      guard previous != overlap else { return }
      previous = overlap
      DispatchQueue.main.async { [weak self] in
        guard let self, self.window != nil, previous == overlap else { return }
        update?(overlap)
      }
    }
  }

  func makeUIView(context: Context) -> Reader { Reader() }
  func updateUIView(_ reader: Reader, context: Context) { reader.update = update }
}

struct SeatDanmakuComposer: View {
  let store: Store
  let onClose: () -> Void
  @FocusState private var focused: Bool

  var body: some View {
    @Bindable var danmaku = store.danmaku
    VStack(alignment: .leading, spacing: 4) {
      if let status {
        Text(status).font(.footnote)
          .foregroundStyle(danmaku.sendError == nil ? Color.white.opacity(0.78) : .red)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 6)
          .accessibilityIdentifier("player-seat-danmaku-status")
      }
      HStack(spacing: 6) {
        TextField("发一条弹幕", text: $danmaku.message)
          .focused($focused).submitLabel(.send)
          .modifier(DanmakuFieldAppearance(focused: focused))
          .environment(\.colorScheme, .dark)
          .onSubmit(submit)
          .accessibilityLabel("弹幕内容").accessibilityIdentifier("player-seat-danmaku-field")

        Button(action: dismiss) {
          Image(systemName: "keyboard.chevron.compact.down")
            .frame(width: 44, height: 44).contentShape(.rect)
        }
        .accessibilityLabel("收起键盘和弹幕输入框")
        .accessibilityIdentifier("player-seat-danmaku-dismiss")

        Button(action: submit) {
          Group {
            if danmaku.sending { ProgressView().tint(.white) }
            else { Image(systemName: "paperplane.fill") }
          }
          .frame(width: 44, height: 44)
          .background(readyToSubmit ? biliPink : .white.opacity(0.12), in: .circle)
        }
        .disabled(!readyToSubmit)
        .accessibilityLabel(store.account == nil ? "登录并发送弹幕" : "发送弹幕")
        .accessibilityIdentifier("player-seat-danmaku-submit")
      }
      .font(.body.weight(.semibold)).buttonStyle(.plain)
    }
    .padding(.horizontal, 6)
    .padding(.top, 4)
    .padding(.bottom, 1)
    .foregroundStyle(.white)
    .background(.black.opacity(0.86), in: .rect(cornerRadius: 14))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("player-seat-danmaku-editor")
    .task {
      await Task.yield()
      if !Task.isCancelled { focused = true }
    }
  }

  private var hasDestination: Bool {
    (store.playback.detail?.aid ?? 0) > 0 && store.playback.selectedCID > 0
  }
  private var readyToSubmit: Bool { hasDestination && store.danmaku.canSubmitMessage }
  private var status: String? {
    if let error = store.danmaku.sendError { return error }
    if !hasDestination { return store.playback.isOffline ? "当前本地视频无法发送弹幕。" : "正在获取弹幕发送信息。" }
    if store.danmaku.message.trimmingCharacters(in: .whitespacesAndNewlines).count > 100 { return "每条弹幕最多 100 个字。" }
    if store.account == nil { return "登录后可发送弹幕。" }
    return nil
  }
  private func submit() {
    guard readyToSubmit, let aid = store.playback.detail?.aid else { return }
    let cid = store.playback.selectedCID
    Task {
      let sent = await store.submitMobileDanmaku(aid: aid, cid: cid)
      if sent && focused && store.danmaku.message.isEmpty { dismiss() }
    }
  }
  private func dismiss() {
    focused = false
    onClose()
  }
}

/// The reading position belongs to the current editing session, independently
/// of the persistent positions of the information and comments tabs.
@MainActor private final class DanmakuReadingPosition {
  enum Space { case content }
  struct Viewport: Equatable {
    var rect: CGRect
    var readingOffset: CGFloat
  }
  var row = CGRect.null
  var viewport = Viewport(rect: .null, readingOffset: 0)
  var beforeEditing: CGFloat?

  func revealRowIfNeeded(using reader: ScrollViewProxy) {
    let visible = viewport.rect
    guard !row.isNull, !visible.isEmpty,
          row.minY < visible.minY - 0.5 || row.maxY > visible.maxY + 0.5 else { return }
    reader.scrollTo("player-detail-danmaku-row")
  }
}

struct MobilePlayerContent: View {
  @Environment(\.columnNavigation) private var columns
  @Environment(\.dynamicTypeSize) private var textSize
  @AppStorage("showRelatedVideos") private var showRelatedVideos = true
  @Bindable var store: Store
  @Bindable var visit: MobileVideoVisit
  @State private var interaction: String?
  @State private var loginAfterInteraction = false
  @State private var details = false
  @State private var danmakuList = false
  @State private var danmakuSettings = false
  @FocusState private var danmakuInputFocused: Bool
  @State private var informationKeyboard: CGRect?
  @State private var danmakuReading = DanmakuReadingPosition()
  @State private var queueList: MobileQueueKind?
  @State private var openedTabletComments = false
  @Environment(\.colorScheme) private var colorScheme
  private var pageBackground: Color {
    (visit.isImmersive && !visit.showsImmersiveInformation) || colorScheme == .dark ? .black : .white
  }
  @State private var commentLocation = CommentScrollLocation()
  @AppStorage("danmakuEnabled") private var dmEnabled = true
  @AppStorage("autoPlayNext") private var autoNext = false
  @AppStorage("autoPlayParts") private var autoParts = true
  @AppStorage("loopVideo") private var loop = false
  private var active: Bool {
    store.playerNavigation.active == visit.id || store.playerNavigation.root == nil
  }
  private var displayedDetail: Detail? { active ? store.playback.detail : visit.detail }
  private var hidesChrome: Bool { visit.isImmersive || visit.expandsInlineVideo }
  var body: some View {
    Group {
      playerLayout
        .environment(\.playbackPageBackground, pageBackground)
        .background { pageBackground.ignoresSafeArea(.container) }
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .toolbar(hidesChrome ? .hidden : .visible, for: .navigationBar)
        .modifier(DuoToolbarOrientation(page: .playback, immersive: hidesChrome))
        .persistentSystemOverlays(hidesChrome ? .hidden : .automatic)
        .statusBarHidden(hidesChrome)
        .onChange(of: visit.isImmersive && !visit.showsImmersiveInformation) { _, informationHidden in
          if informationHidden {
            visit.expandsInlineVideo = false
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
          }
        }
        .task(id: store.playback.detail?.aid) {
          guard store.playerNavigation.active == visit.id || store.playerNavigation.root == nil,
            let detail = store.playback.detail, detail.aid > 0
          else { return }
          store.comments.loadIfNeeded(aid: detail.aid, api: store.api)
          #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--qa-favorites")
              || MobileFavoriteFixture.enabled
            {
              interaction = "favorite"
            }
          #endif
        }
        .task(id: "\(active ? displayedDetail?.video.bvid ?? "" : ""):\(showRelatedVideos)") {
          guard active, !store.playback.isOffline, let detail = displayedDetail else { return }
          await store.extras.loadDiscovery(detail: detail, api: store.api, includeRelated: showRelatedVideos)
        }
        .task(id: store.playback.selectedCID) {
          let cid = store.playback.selectedCID
          guard cid > 0,
            store.playerNavigation.active == visit.id || store.playerNavigation.root == nil
          else { return }
          if store.playback.isOffline {
            store.danmaku.start(
              cid: cid, api: store.api, player: store.playback.player,
              localSidecar: store.playback.localDanmaku)
          } else if let detail = displayedDetail {
            store.danmaku.start(
              cid: cid, aid: detail.aid, api: store.api, player: store.playback.player)
            async let metadata: () = store.extras.loadPlayback(detail: detail, cid: cid, api: store.api)
            async let actions: () = store.actions.load(
              detail: detail, accountID: store.account?.mid, api: store.api)
            _ = await (metadata, actions)
          }
        }
        .sheet(isPresented: $details, onDismiss: { store.playerControlsRevision += 1 }) { MobilePlaybackDetails(store: store) }
        .sheet(isPresented: $danmakuSettings) { MobileDanmakuSettings() }
        .sheet(item: $queueList) { MobileQueueList(store: store, kind: $0) }
        .sheet(isPresented: $danmakuList) {
          MobileSheetNavigationStack {
            List {
              ForEach(store.danmaku.items) { item in
                Button {
                  store.playback.seek(to: item.time)
                  danmakuList = false
                } label: {
                  HStack(alignment: .top) {
                    Text(clock(item.time)).font(.caption.monospacedDigit())
                    Text(
                      item.mode == 8
                        ? "代码弹幕 | 与电脑版相同，暂不执行"
                        : item.mode == 9
                          ? "BAS 动画弹幕"
                          : item.mode == 7 ? AdvancedDanmaku(item.text)?.text ?? "定位弹幕" : item.text
                    )
                    .lineLimit(3)
                  }
                }.foregroundStyle(.primary)
              }
            }.navigationTitle("已加载弹幕").toolbar { Button("完成", sheetSymbol: "checkmark") { danmakuList = false } }
          }
        }
        .sheet(
          item: Binding(
            get: { interaction.map { ActionTarget(name: $0) } }, set: { interaction = $0?.name }),
          onDismiss: {
            if loginAfterInteraction { loginAfterInteraction = false; store.login() }
          }
        ) { target in
          if let detail = displayedDetail {
            MobileInteractionSheet(store: store, detail: detail, kind: target.name) {
              loginAfterInteraction = true
              interaction = nil
            }
          }
        }
    }
  }
  @ToolbarContentBuilder
  private func playerToolbar(inlineOptions: Bool) -> some ToolbarContent {
    if store.playerNavigation.root?.id == visit.id || store.playerNavigation.root == nil {
      ToolbarItem(placement: .topBarLeading) {
        Button {
          store.returnFromPlayer()
        } label: {
          Image(systemName: "chevron.down")
        }.accessibilityLabel("收起播放器").accessibilityIdentifier("return-from-player")
      }
    }
    ToolbarItemGroup(placement: .topBarTrailing) {
      if store.playerNavigation.root?.id != visit.id && store.playerNavigation.root != nil {
        Button {
          store.returnFromPlayer()
        } label: {
          Image(systemName: "chevron.down")
        }
        .accessibilityLabel("收起播放器").accessibilityIdentifier("return-from-player")
      }
      if visit.section == 1, (displayedDetail?.aid ?? 0) > 0 {
        Button {
          if let top = commentLocation.headerOffset { visit.commentReading.move(to: top) }
        } label: {
          Image(systemName: "arrow.up.to.line")
        }
        .disabled(commentLocation.headerOffset == nil)
        .accessibilityLabel("回到评论顶部").accessibilityIdentifier("comments-back-to-top")
      }
      if inlineOptions {
        InlinePlaybackOptions(store: store, danmaku: $dmEnabled) { details = true }
      } else {
        Button {
          details = true
        } label: {
          Image(systemName: "waveform.path.ecg")
        }.accessibilityLabel("播放详情").accessibilityIdentifier("player-playback-details")
      }
    }
  }

  private var playerLayout: some View {
    GeometryReader { container in
      let pinVideo = !visit.isImmersive && container.size.height > container.size.width
        && FullscreenPlayerRegions.obstructions(in: container).divisions.isEmpty
      let inlineOptions = DuoDevice.isSupported || pinVideo
      GeometryReader { geometry in
        let safeBounds = visit.isImmersive || pinVideo ? controlsBounds(container: container, canvas: geometry) : nil
        Group {
          if UIDevice.current.userInterfaceIdiom == .pad {
            tabletPlayer(size: geometry.size, layoutHeight: pinVideo ? container.size.height : nil,
                         safeBounds: safeBounds)
          } else {
            MobilePlayerRegions(geometry: geometry, aspect: tabletVideoAspect, immersive: visit.isImmersive,
                                expandsInlineVideo: visit.expandsInlineVideo, showingInformation: visit.showsImmersiveInformation, safeBounds: safeBounds,
                                inlineLayoutHeight: pinVideo ? container.size.height : nil) {
              video
            } information: {
              informationPanel(includingHeader: true)
            }
          }
        }
        .environment(\.fullscreenControlBounds, visit.isImmersive ? safeBounds : nil)
        .environment(\.inlineVideoTopInset, pinVideo ? safeBounds?.minY : nil)
        .environment(\.usesInlinePlaybackMenu, inlineOptions)
        .background {
          PlaybackKeyboardCoverage { covered in
            let origin = geometry.frame(in: .global).origin
            informationKeyboard = covered?.offsetBy(dx: origin.x, dy: origin.y)
          }
          .allowsHitTesting(false).accessibilityHidden(true)
        }
      }
      .ignoresSafeArea(.container, edges: visit.isImmersive ? .all
                       : visit.expandsInlineVideo ? [.top, .horizontal] : pinVideo ? .top : [])
      .toolbar { playerToolbar(inlineOptions: inlineOptions) }
      .toolbarBackgroundVisibility(pinVideo ? .hidden : .automatic, for: .navigationBar)
    }
    // The media and hinge layout uses the same window before and during typing.
    // Only the information scroll and the dedicated seat editor avoid the keyboard.
    .ignoresSafeArea(.keyboard, edges: .bottom)
    #if DEBUG
    .overlay {
      if DuoPostureProbe.enabled {
        GeometryReader { geometry in
          let seatConsoleVisible = visit.isImmersive && !visit.showsImmersiveInformation
            && DuoPostureProbe.shared.pose == .seat && geometry.size.height > geometry.size.width
          DuoPostureTestMenu(store: store, size: geometry.size)
            .padding(.top, seatConsoleVisible ? max(48, geometry.safeAreaInsets.top + 8) : 0)
            .padding(.trailing, seatConsoleVisible ? 12 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: visit.isImmersive && !seatConsoleVisible ? .bottomLeading : .topTrailing)
        }
      }
    }
    .modifier(DuoLandscapeFixtureCanvas())
    #endif
    .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
      guard value.startLocation.x < 24, value.translation.width > 90,
        abs(value.translation.height) < value.translation.width * 0.5 else { return }
      if store.playerNavigation.path.isEmpty { store.returnFromPlayer() }
      else { store.playerNavigation.path.removeLast() }
    }, isEnabled: !visit.isImmersive)
  }
  // Media can reach the window edges. Interactive controls still use the safe
  // viewport supplied by this presentation, including in a resized window.
  private func controlsBounds(container: GeometryProxy, canvas: GeometryProxy) -> CGRect {
    let inset = container.safeAreaInsets
    let outer = container.frame(in: .global)
    let origin = canvas.frame(in: .global).origin
    // The navigation host can already inset its proposed bounds by the same
    // notch or Home Indicator that GeometryProxy reports. Apply each edge once.
    let proposed = outer.offsetBy(dx: -origin.x, dy: -origin.y)
    let displaySafe = CGRect(x: inset.leading, y: inset.top,
                             width: max(0, canvas.size.width - inset.leading - inset.trailing),
                             height: max(0, canvas.size.height - inset.top - inset.bottom))
    let available = proposed.intersection(displaySafe)
    return available.isNull ? .zero : available
  }
  private func tabletPlayer(size: CGSize, layoutHeight: CGFloat?, safeBounds: CGRect?) -> some View {
    let immersive = visit.isImmersive
    let aspect = tabletVideoAspect
    let watching = FullscreenPlayerRegions(size: size, divisions: [], occlusions: [],
                                          showingInformation: visit.showsImmersiveInformation, safeBounds: safeBounds,
                                          videoAspect: aspect)
    let hiddenPanel = immersive && !visit.showsImmersiveInformation
    let inlineSize = CGSize(width: size.width, height: layoutHeight ?? size.height)
    let metrics = TabletPlaybackGeometry(size: inlineSize, aspect: aspect, largeText: textSize.isAccessibilitySize)
    let wide = metrics.sideBySide
    let gap = metrics.gap
    let videoWidth = metrics.videoWidth
    let inlineWidth: CGFloat? = wide || metrics.usesStackedPortraitControls ? nil : videoWidth
    let showMetadataAboveVideo = metrics.metadataAboveVideo && !wide && layoutHeight == nil
    let layout = immersive ? AnyLayout(ZStackLayout(alignment: .topLeading)) : wide ? AnyLayout(HStackLayout(alignment: .top, spacing: gap))
      : AnyLayout(VStackLayout(spacing: gap))
    return layout {
      VStack(alignment: .leading, spacing: 12) {
        if !immersive && showMetadataAboveVideo, let detail = displayedDetail { metadata(detail) }
        videoPane(edgeAligned: layoutHeight != nil)
          .frame(width: immersive ? size.width : inlineWidth,
                    height: immersive ? size.height : wide ? nil : videoWidth / aspect)
          .frame(maxWidth: .infinity, maxHeight: wide || immersive ? .infinity : nil)
          .environment(\.usesStackedPortraitControls, !immersive && metrics.usesStackedPortraitControls)
          .environment(\.usesBottomPlaybackDock, !immersive && wide)
      }.frame(maxWidth: .infinity, alignment: .topLeading)
      informationPanel(includingHeader: !showMetadataAboveVideo || immersive)
        .frame(width: immersive && !hiddenPanel ? watching.information.width : metrics.informationFrame?.width,
               height: immersive && !hiddenPanel ? watching.information.height : metrics.informationFrame?.height)
        .offset(x: immersive && !hiddenPanel ? watching.information.minX : 0,
                y: immersive && !hiddenPanel ? watching.information.minY : 0)
        .allowsHitTesting(!hiddenPanel).accessibilityHidden(hiddenPanel).opacity(hiddenPanel ? 0 : 1)
    }
      .padding(.horizontal, immersive ? 0 : 16)
      .padding(.top, immersive || layoutHeight != nil ? 0 : 16)
      .padding(.bottom, immersive ? 0 : 16)
      .background(pageBackground)
      .onChange(of: wide, initial: true) { _, expanded in
        if expanded && !openedTabletComments { visit.section = 1; openedTabletComments = true }
      }
  }
  private var tabletVideoAspect: CGFloat {
    // actualSize changes when AVPlayer learns the presentation dimensions.
    _ = store.playback.actualSize
    let size = store.playback.player.currentItem?.presentationSize ?? .zero
    guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return 16 / 9 }
    return size.width / size.height
  }
  private func informationPanel(includingHeader: Bool) -> some View {
    GeometryReader { geometry in
      let pane = geometry.frame(in: .global)
      let area = visibleInformation(pane)
      informationContents(includingHeader: includingHeader, availableHeight: area.height)
        .frame(width: area.width, height: area.height)
        .background(pageBackground)
        .offset(x: area.minX - pane.minX, y: area.minY - pane.minY)
    }
  }

  private func visibleInformation(_ pane: CGRect) -> CGRect {
    guard let keyboard = informationKeyboard, pane.intersects(keyboard) else { return pane }
    let clear = PlayerRegionGeometry.clear(pane, of: [keyboard])
    // On a short screen the keyboard can cover the whole lower pane. Keep
    // the editor and its dismiss action reachable above it at the same width.
    if clear.height < 88 || clear.width < min(212, pane.width) {
      let height = min(88, pane.height, max(0, keyboard.minY))
      return CGRect(x: pane.minX, y: keyboard.minY - height, width: pane.width, height: height)
    }
    return clear
  }

  private func informationContents(includingHeader: Bool, availableHeight: CGFloat) -> some View {
    // Keep the close row in place during editing when there is room for
    // the header, the input row and one more 44-point row of context.
    let hasRoomForHeader = availableHeight >= 3 * 44
    return VStack(spacing: 0) {
      if visit.isImmersive && visit.showsImmersiveInformation &&
          (!danmakuInputFocused || hasRoomForHeader) {
        HStack {
          Spacer()
          Button {
            visit.showsImmersiveInformation = false
          } label: {
            Image(systemName: "xmark").font(.body.weight(.semibold))
              .frame(width: 44, height: 44).contentShape(.rect)
          }.buttonStyle(.plain)
            .accessibilityLabel(visit.section == 1 ? "关闭评论区" : "关闭视频简介")
            .accessibilityIdentifier("player-close-information")
        }.padding(.horizontal, 8).background(pageBackground)
      }
      informationScroll(includingHeader: includingHeader)
    }
  }
  private func informationScroll(includingHeader: Bool) -> some View {
    ScrollViewReader { reader in
      ScrollView {
        information(includingHeader: includingHeader)
          .padding(UIDevice.current.userInterfaceIdiom == .pad ? 0 : 16)
          // Keep the header anchored while lazy comments remeasure around the keyboard.
          .frame(maxWidth: 1280, alignment: .topLeading)
          .frame(maxWidth: .infinity, alignment: .top)
          .commentScrollContent()
          .coordinateSpace(name: DanmakuReadingPosition.Space.content)
      }.scrollDismissesKeyboard(.immediately)
        .modifier(CommentBackToTop(memory: visit.section == 1 ? visit.commentReading : visit.infoReading,
                                   playerLocation: visit.section == 1 ? commentLocation : nil,
                                   showsOverlay: visit.isImmersive))
        .safeAreaInset(edge: .bottom, spacing: 0) { LowerPlaybackTransport(store: store) }
        .environment(\.feedScrollProxy, reader)
        .id(visit.section)
        .accessibilityIdentifier("player-information")
        .onScrollGeometryChange(for: DanmakuReadingPosition.Viewport.self) { geometry in
          // A system keyboard inset can extend visibleRect beyond the pane actually on screen.
          var visible = geometry.visibleRect
          visible.size.height = min(visible.height, geometry.containerSize.height)
          // ScrollPosition uses zero at the top, including when UIKit insets the scroll content.
          return .init(rect: visible, readingOffset: max(0, geometry.contentOffset.y + geometry.contentInsets.top))
        } action: { old, viewport in
          danmakuReading.viewport = viewport
          if viewport.rect.size != old.rect.size && danmakuInputFocused && informationKeyboard != nil {
            // With no anchor SwiftUI scrolls only as far as needed to expose
            // the complete row, including the keyboard dismissal button.
            danmakuReading.revealRowIfNeeded(using: reader)
          }
        }
        .onChange(of: danmakuInputFocused) { _, focused in
          if focused {
            if danmakuReading.beforeEditing == nil { danmakuReading.beforeEditing = danmakuReading.viewport.readingOffset }
            if informationKeyboard != nil { danmakuReading.revealRowIfNeeded(using: reader) }
          } else if informationKeyboard == nil {
            restoreDanmakuReadingPosition()
          }
        }
        .onChange(of: informationKeyboard) { _, keyboard in
          if keyboard == nil { restoreDanmakuReadingPosition() }
        }
        .onScrollPhaseChange { _, phase in
          if phase == .interacting { danmakuReading.beforeEditing = nil }
        }
        .onChange(of: visit.section) { danmakuReading.beforeEditing = nil }
    }
  }

  private func restoreDanmakuReadingPosition() {
    guard let saved = danmakuReading.beforeEditing else { return }
    danmakuReading.beforeEditing = nil
    if abs(danmakuReading.viewport.readingOffset - saved) > 0.5 {
      let reading = visit.section == 1 ? visit.commentReading : visit.infoReading
      reading.move(to: saved)
    }
  }
  private var video: some View { videoPane(edgeAligned: false) }

  private func videoPane(edgeAligned: Bool) -> some View {
    Group {
      if active { MobileVideoPlayer(store: store, visit: visit) } else { pageBackground }
    }.background(pageBackground).clipShape(.rect(cornerRadius: UIDevice.current.userInterfaceIdiom == .pad && !visit.isImmersive && !edgeAligned ? AppMetrics.mediaRadius : 0))
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("player-viewport")
  }
  private func information(includingHeader: Bool) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      if store.playback.buffering && !store.playback.loading {
        Label("正在缓冲…", systemImage: "arrow.trianglehead.2.clockwise")
          .font(.caption).foregroundStyle(.secondary)
      }
      if let error = store.playback.error {
        MobileError(text: error) { store.playback.retry(api: store.api) }
      }
      if let detail = displayedDetail {
        if includingHeader { metadata(detail) }
        playbackInformation(detail)
        Picker("内容", selection: $visit.section) {
          Text("简介").tag(0)
          Text(commentTitle(detail)).tag(1)
        }.pickerStyle(.segmented)
        if visit.section == 1 && detail.aid > 0 {
          MobileComments(store: store, aid: detail.aid, model: visit.comments)
        } else {
          description(detail)
        }
      }
    }.frame(maxWidth: .infinity, alignment: .topLeading)
  }
  private func playbackInformation(_ detail: Detail) -> some View {
    VStack(alignment: .leading, spacing: 14) {
        if detail.aid > 0 {
          actionBar(detail)
          danmakuInput(detail)
        }
        playbackOptions
        if let error = store.extras.subtitleError {
          Text("字幕：" + error).font(.caption).foregroundStyle(.secondary)
        }
        if let error = store.danmaku.error ?? store.danmaku.specialError {
          Text("弹幕：" + error).font(.caption).foregroundStyle(.secondary)
        }
    }
  }
  private func metadata(_ detail: Detail) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(detail.video.title).font(columns ? .title2.bold() : .title3.bold()).textSelection(.enabled)
          .accessibilityIdentifier("player-title")
      HStack {
        PlaybackCreator(store: store, detail: detail)
        Spacer(minLength: 4)
        PlaybackFollowButton(store: store, mid: detail.playbackCreatorID)
      }
      HStack(spacing: 10) {
        if let date = detail.video.publishedAt {
          Text(date.formatted(AppDateFormat.timestamp))
            .accessibilityIdentifier("player-published-date")
        }
        if detail.video.bvid.hasPrefix("BV") {
          let aid = detail.aid > 0 ? detail.aid : detail.video.aid ?? 0
          PlaybackVideoIdentifier(bvid: detail.video.bvid, aid: aid).id(detail.video.bvid)
        }
      }.font(.caption).foregroundStyle(.secondary)
    }
  }
  private func commentTitle(_ detail: Detail) -> String {
    let count = visit.comments.hasLoadedCount ? visit.comments.count : detail.counts.replies
    return count.map { "评论 \($0)" } ?? "评论"
  }
  private struct ActionTarget: Identifiable {
    let name: String
    var id: String { name }
  }
  private var playbackOptions: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 12) {
          Menu {
            Toggle("分 P 自动连播", isOn: $autoParts)
            Toggle("合集与播放列表自动连播", isOn: $autoNext)
            Toggle("单集循环", isOn: $loop)
            if store.hasNext { Button("下一集") { store.next() } }
            Button("弹幕列表") { danmakuList = true }
            Button("弹幕设置") { danmakuSettings = true }
          } label: {
            Image(systemName: "list.bullet")
          }.accessibilityLabel("播放选项")
          if let detail = store.playback.detail, store.playback.streams != nil {
            Button {
              store.downloads.enqueue(
                video: detail.video, cid: store.playback.selectedCID,
                qn: store.playback.selectedQuality, api: store.api, cached: true)
              interaction = "download"
            } label: {
              Image(systemName: "arrow.down.circle")
            }.accessibilityLabel("下载当前视频")
          }
        }.buttonStyle(.plain).font(.subheadline.weight(.medium))
          .padding(.horizontal, 2).padding(.vertical, 6)
    }
  }
  private func actionBar(_ detail: Detail) -> some View {
    MobileActionBar(store: store, detail: detail) { authenticate($0) }
  }

  private func authenticate(_ name: String) {
    if store.account == nil { store.login() } else { interaction = name }
  }
  private func danmakuInput(_ detail: Detail) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        TextField(
          "发一条弹幕",
          text: Binding(get: { store.danmaku.message }, set: { store.danmaku.message = $0 })
        )
          .modifier(DanmakuFieldAppearance(focused: danmakuInputFocused))
          .accessibilityIdentifier("danmaku-input")
          .keyboardDismissButton("danmaku-input", focus: $danmakuInputFocused)
        Button("发送") {
          let cid = store.playback.selectedCID
          Task { await store.submitMobileDanmaku(aid: detail.aid, cid: cid) }
        }.disabled(!store.danmaku.canSubmitMessage)
      }
      .id("player-detail-danmaku-row")
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .named(DanmakuReadingPosition.Space.content))
      } action: { danmakuReading.row = $0 }
      if let error = store.danmaku.sendError {
        Text(error).font(.caption).foregroundStyle(.red)
      }
    }
  }
  private func sequenceButton(_ kind: MobileQueueKind, title: String, subtitle: String) -> some View {
    Button { queueList = kind } label: {
      HStack(spacing: 12) {
        Image(systemName: kind == .parts ? "rectangle.split.3x1" : "rectangle.stack").font(.title2)
        VStack(alignment: .leading, spacing: 6) {
          Text(title).font(.headline)
          Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
        Spacer(minLength: 4)
        Image(systemName: "chevron.right")
      }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: .rect(cornerRadius: AppMetrics.itemRadius))
    }.buttonStyle(InterfacePressStyle()).accessibilityIdentifier("sequence-" + kind.rawValue)
  }
  @ViewBuilder private func description(_ detail: Detail) -> some View {
    let subtitle = store.extras.text(at: store.playback.positionSeconds)
    if !subtitle.isEmpty {
      Text(subtitle).font(.headline).padding().frame(maxWidth: .infinity).background(
        .regularMaterial, in: .rect(cornerRadius: 12)
      ).accessibilityLabel("当前字幕：" + subtitle)
    }
    if detail.pages.count > 1 {
      sequenceButton(.parts, title: "分 P | \(detail.pages.count) P", subtitle: "当前视频的不同分段")
    }
    if let collection = detail.collection, !collection.items.isEmpty {
      sequenceButton(.collection, title: "合集 | " + collection.title, subtitle: "\(collection.items.count) 个视频")
    }
    if !store.queue.isEmpty && detail.collection == nil {
      sequenceButton(.playlist, title: "播放列表", subtitle: "\(store.queue.count) 个视频")
    }
    Text(detail.description).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
    if !store.extras.tags.isEmpty {
      ScrollView(.horizontal) {
        HStack {
          ForEach(store.extras.tags) { tag in
            NavigationLink(value: MobilePlayerRoute.tagSearch(tag.title)) {
              Text(verbatim: tag.title).font(.caption).padding(8).background(.quaternary, in: .capsule)
            }
            .buttonStyle(.plain)
            .accessibilityHint("搜索这个标签的视频")
            .accessibilityIdentifier("video-tag-\(tag.id)")
          }
        }
      }
    }
    if let error = store.extras.error {
      MobileError(text: error) {
        Task {
          await store.extras.loadDiscovery(detail: detail, api: store.api, includeRelated: showRelatedVideos, refresh: true)
        }
      }
    }
    if showRelatedVideos && !store.extras.related.isEmpty {
      Text("相关推荐").font(.headline)
      MobileVideoGrid(videos: store.extras.related, store: store)
    }
  }
}
private struct PlaybackVideoIdentifier: View {
  let bvid: String
  let aid: Int
  @State private var showsAV = false
  @State private var copyCount = 0
  @State private var copied = false

  private var number: String { showsAV ? "AV\(aid)" : bvid }

  var body: some View {
    Button(action: toggleNumber) {
      HStack(spacing: 3) {
        Text(verbatim: number).lineLimit(1).minimumScaleFactor(0.7)
        if copied { Image(systemName: "checkmark").foregroundStyle(.tint) }
      }
      .frame(minHeight: 44).contentShape(.rect)
    }
    .buttonStyle(.plain)
    .contextMenu {
      Button("复制 BV 号", systemImage: "document.on.document", action: copyBV)
    }
    .accessibilityLabel(number)
    .accessibilityHint(aid > 0 ? "点按切换 BV 和 AV 号，长按打开复制菜单" : "长按打开复制菜单")
    .accessibilityAction(named: "复制 BV 号") { copyBV() }
    .accessibilityIdentifier("player-video-number")
    .sensoryFeedback(.success, trigger: copyCount)
    .task(id: copyCount) {
      guard copied else { return }
      do { try await Task.sleep(for: .seconds(1.2)); copied = false } catch {}
    }
  }

  private func toggleNumber() {
    if aid > 0 { showsAV.toggle() }
  }

  private func copyBV() {
    UIPasteboard.general.string = bvid
    copied = true
    copyCount += 1
    UIAccessibility.post(notification: .announcement, argument: "已复制 BV 号")
  }
}
enum MobileQueueKind: String, Identifiable {
  case parts, collection, playlist
  var id: String { rawValue }
}
struct MobileQueueList: View {
  @Bindable var store: Store
  let kind: MobileQueueKind
  @AppStorage("autoPlayParts") private var autoParts = true
  @AppStorage("autoPlayNext") private var autoNext = false
  private var items: [PlaybackQueueItem] {
    switch kind {
    case .parts: PlaybackSequence.parts(store.playback.detail)
    case .collection: store.playback.detail?.collection?.items ?? []
    case .playlist: store.queue
    }
  }
  private var title: String {
    switch kind {
    case .parts: "分 P"
    case .collection: "合集 | " + (store.playback.detail?.collection?.title ?? "")
    case .playlist: "播放列表"
    }
  }
  @Environment(\.dismiss) private var dismiss
  private func isCurrent(_ item: PlaybackQueueItem) -> Bool {
    item.bvid == store.playback.detail?.video.bvid
      && (kind != .parts || item.cid == store.playback.selectedCID)
  }
  var body: some View {
    MobileSheetNavigationStack {
      ScrollViewReader { proxy in
        List {
          Section {
            if kind == .parts { Toggle("分 P 自动连播", isOn: $autoParts) }
            else { Toggle("合集与播放列表自动连播", isOn: $autoNext) }
          }
          Section {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
              Button {
                if !isCurrent(item) {
                  if kind != .parts { store.queue = items }
                  store.advance(to: item)
                }
                dismiss()
              } label: {
                HStack(spacing: 12) {
                  Text(String(index + 1)).monospacedDigit().frame(minWidth: 28)
                    .foregroundStyle(.secondary)
                  VStack(alignment: .leading, spacing: 6) {
                    Text(item.title).font(.subheadline).lineLimit(3)
                    if isCurrent(item) {
                      Label("正在播放", systemImage: "waveform").font(.caption).foregroundStyle(
                        biliPink)
                    }
                  }
                  Spacer(minLength: 4)
                  if isCurrent(item) { Image(systemName: "play.fill").foregroundStyle(biliPink) }
                }.frame(minHeight: 48).contentShape(Rectangle())
              }.buttonStyle(.plain).id(item.id)
            }
          } header: {
            Text(kind == .parts ? "共 \(items.count) P" : "共 \(items.count) 个视频")
          }
        }.onAppear {
          if let current = items.first(where: isCurrent) {
            proxy.scrollTo(current.id, anchor: .center)
          }
        }
      }.navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline).toolbar { Button("完成", sheetSymbol: "checkmark") { dismiss() } }
    }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
  }
}
struct MobilePlaybackDetails: View {
  @Bindable var store: Store
  @State private var stats: [String: Int] = [:]
  @State private var network: [String: Int] = [:]
  @State private var attempts: [[String: String]] = []
  @State private var copied = false
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    MobileSheetNavigationStack {
      List {
        LabeledContent("实际分辨率", value: store.playback.actualSize)
        LabeledContent("格式", value: store.playback.sourceFormat)
        LabeledContent("实际出画", value: store.playback.renderedFrame ? "是" : "尚未确认")
          .accessibilityElement(children: .ignore).accessibilityLabel("实际出画")
          .accessibilityValue(store.playback.renderedFrame ? "是" : "尚未确认")
          .accessibilityIdentifier("rendered-frame-status")
        LabeledContent("播放位置", value: clock(store.playback.positionSeconds))
        LabeledContent("当前倍速", value: "\(Double(store.playback.player.rate).formatted())×")
        LabeledContent("长按加速", value: store.playback.isBoosting ? "进行中" : "未启用")
          .accessibilityElement(children: .ignore).accessibilityLabel("长按加速")
          .accessibilityValue(store.playback.isBoosting ? "进行中" : "未启用")
          .accessibilityIdentifier("temporary-speed-status")
        LabeledContent("高级弹幕脚本", value: String(store.specialScripts))
        LabeledContent("已加载弹幕", value: String(store.danmaku.items.count))
        LabeledContent("已排布弹幕", value: String(store.plannedDanmaku))
        LabeledContent("普通弹幕图层", value: String(store.visibleDanmaku))
          .accessibilityElement(children: .ignore).accessibilityLabel("普通弹幕图层")
          .accessibilityValue(String(store.visibleDanmaku)).accessibilityIdentifier("normal-danmaku-layer-count")
        LabeledContent("自动画中画", value: store.mobilePiP.controller?.canStartPictureInPictureAutomaticallyFromInline == true ? "开启" : "关闭")
          .accessibilityElement(children: .ignore).accessibilityLabel("自动画中画")
          .accessibilityValue(store.mobilePiP.controller?.canStartPictureInPictureAutomaticallyFromInline == true ? "开启" : "关闭")
          .accessibilityIdentifier("automatic-pip-status")
        LabeledContent("高级弹幕图层", value: String(store.specialLayers))
          .accessibilityElement(children: .ignore).accessibilityLabel("高级弹幕图层")
          .accessibilityValue(String(store.specialLayers)).accessibilityIdentifier(
            "special-layer-count")
        if store.unsupportedScripts > 0 {
          LabeledContent("暂不支持的脚本", value: String(store.unsupportedScripts))
        }
        ForEach(store.playback.routeDiagnostics.keys.filter { !$0.hasPrefix("manifest.") }.sorted(), id: \.self) { key in
          LabeledContent(key, value: store.playback.routeDiagnostics[key] ?? "")
        }
        Section("播放诊断") {
          if !store.playback.failureCode.isEmpty { LabeledContent("错误代码", value: store.playback.failureCode) }
          if let available = store.playback.routeDiagnostics["manifest.video.available"] {
            LabeledContent("可用视频流", value: available)
            LabeledContent("可用音频流", value: store.playback.routeDiagnostics["manifest.audio.available"] ?? "—")
          }
          Button(copied ? "已复制诊断信息" : "复制播放诊断") {
            Task { UIPasteboard.general.string = await store.playback.diagnosticReport(); copied = true }
          }
          Text("包含版本、播放阶段和线路错误；不包含登录凭据或完整媒体地址。")
            .font(.caption).foregroundStyle(.secondary)
        }
        ForEach(stats.keys.sorted(), id: \.self) { key in
          LabeledContent(key, value: String(stats[key] ?? 0))
        }
        Section("网络传输") {
          ForEach(network.keys.sorted(), id: \.self) { key in
            LabeledContent(key, value: String(network[key] ?? 0))
          }
        }
        Section("起播耗时（毫秒）") {
          ForEach(store.playback.startupMilliseconds.keys.sorted(), id: \.self) { key in
            LabeledContent(key, value: String(store.playback.startupMilliseconds[key] ?? 0))
          }
        }
        Section("CDN 试读记录") {
          ForEach(Array(attempts.enumerated()), id: \.offset) { _, attempt in
            VStack(alignment: .leading) {
              ForEach(attempt.keys.sorted(), id: \.self) { key in
                LabeledContent(key, value: attempt[key] ?? "")
              }
            }.font(.caption)
          }
        }
      }.navigationTitle("播放详情").toolbar { Button("完成", sheetSymbol: "checkmark") { dismiss() } }.task {
        while !Task.isCancelled {
          stats = await store.playback.transferStats()
          network = await store.playback.networkStats()
          attempts = await store.playback.cdnAttempts()
          do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
      }
    }
  }
}
