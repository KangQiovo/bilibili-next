import AVKit
import SwiftUI

/// Read the orientation UIKit actually applied to the player's own scene. This also
/// respects the system rotation lock and a window's supported orientations.
private struct MobilePlayerWindowReader: UIViewControllerRepresentable {
  let didRotate: (UIWindow, UIInterfaceOrientation) -> Void

  final class WindowController: UIViewController {
    var didRotate: ((UIWindow, UIInterfaceOrientation) -> Void)?
    private var reported: UIInterfaceOrientation = .unknown

    override func loadView() {
      view = UIView()
      view.isUserInteractionEnabled = false
      #if DEBUG
      if #available(iOS 27.1, *), DuoDevice.isSupported, DuoPostureProbe.enabled {
        view.addInteraction(UIHingeInteraction { _, update in
          let status: String
          switch update.hinge?.status {
          case .closed: status = "closed"
          case .partiallyOpen: status = "partiallyOpen"
          case .fullyOpen: status = "fullyOpen"
          default: status = "unavailable"
          }
          DuoPostureProbe.shared.nativeHinge = status
        })
      }
      #endif
    }

    override func viewDidLayoutSubviews() {
      super.viewDidLayoutSubviews()
      #if DEBUG
      if DuoPostureProbe.enabled { DuoPostureProbe.shared.canvas = view }
      #endif
      guard let window = view.window, let direction = window.windowScene?.effectiveGeometry.interfaceOrientation,
        direction != .unknown, direction != reported else { return }
      reported = direction
      DispatchQueue.main.async { [weak self, weak window] in
        guard let self, let window, self.viewIfLoaded?.window === window,
          window.windowScene?.effectiveGeometry.interfaceOrientation == direction else { return }
        self.didRotate?(window, direction)
      }
    }
  }

  func makeUIViewController(context: Context) -> WindowController { WindowController() }

  func updateUIViewController(_ controller: WindowController, context: Context) {
    controller.didRotate = didRotate
  }
}

/// The same native picture surface is mounted throughout inline and immersive playback.
struct MobileVideoPlayer: View {
  @Environment(\.columnNavigation) private var columns
  @Environment(\.formAllowsAutomaticFullscreen) private var formAllowsAutomaticFullscreen
  @Bindable var store: Store
  @Bindable var visit: MobileVideoVisit
  @State private var orientationSide: BookControlSide = .right
  @State private var isLandscape = false
  @State private var enteredByRotation = false
  @State private var suppressRotation = false
  @State private var isOnScreen = false

  private func allowsAutomaticFullscreen(in window: UIWindow) -> Bool {
    guard UIDevice.current.userInterfaceIdiom == .phone, !columns, formAllowsAutomaticFullscreen else { return false }
    if window.bounds.width >= 700 && window.bounds.height >= 480 { return false }
    if #available(iOS 27.1, *) {
      if window.reservedRegions(kind: .division).contains(where: \.isActive) { return false }
      if min(window.bounds.width, window.bounds.height) >= 460 { return false }
    }
    return true
  }

  var body: some View {
    MobileVideoSurface(store: store, visit: visit, orientationSide: orientationSide, toggleFullscreen: toggle)
      .background(MobilePlayerWindowReader(didRotate: rotationChanged))
      .statusBarHidden(visit.isImmersive || visit.expandsInlineVideo)
      .onAppear { isOnScreen = true }
      .onDisappear { isOnScreen = false }
      .onChange(of: store.showPlayer) {
        if !store.showPlayer {
          visit.expandsInlineVideo = false
          if visit.isImmersive { leave() }
        }
      }
  }

  private func rotationChanged(in window: UIWindow, to direction: UIInterfaceOrientation) {
    guard isOnScreen, store.showPlayer else { return }
    isLandscape = direction.isLandscape
    if direction.isLandscape { orientationSide = direction == .landscapeRight ? .left : .right }
    store.orientationDiagnostics = ["interface": String(direction.rawValue), "device": String(UIDevice.current.orientation.rawValue)]
    if direction.isPortrait { suppressRotation = false }
    guard allowsAutomaticFullscreen(in: window) else { return }
    if direction.isPortrait {
      if enteredByRotation { leave() }
    } else if direction.isLandscape && !suppressRotation && !visit.isImmersive && !visit.expandsInlineVideo {
      enteredByRotation = true
      visit.isImmersive = true
    }
  }

  private func toggle() {
    if visit.isImmersive {
      suppressRotation = isLandscape
      leave()
      return
    }
    enteredByRotation = false
    visit.expandsInlineVideo = false
    visit.showsImmersiveInformation = false
    visit.isImmersive = true
  }

  private func leave() {
    visit.showsImmersiveInformation = false
    visit.isImmersive = false
    enteredByRotation = false
    store.playback.endTemporarySpeed()
  }
}

private enum PlaybackTool: String, Identifiable {
  case quality = "清晰度", speed = "倍速", more = "播放器设置", danmaku = "弹幕设置"
  var id: Self { self }
}

private let mobilePlaybackRates: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 2, 3]

private extension Streams {
  var selectableQualities: [Int] { Set(videos.map(\.id)).sorted(by: >) }
}

struct InlinePlaybackOptions: View {
  let store: Store
  @Binding var danmaku: Bool
  let showDetails: () -> Void

  var body: some View {
    let playback = store.playback
    let streams = playback.streams
    Menu {
      Menu {
        if let streams, !streams.selectableQualities.isEmpty, !playback.isOffline {
          Picker("清晰度", selection: Binding(get: { playback.selectedQuality }, set: {
            playback.selectQuality($0, api: store.api)
          })) {
            ForEach(streams.selectableQualities, id: \.self) { quality in
              Text(streams.names[quality] ?? String(quality)).tag(quality)
                .accessibilityIdentifier("player-inline-quality-\(quality)")
            }
          }.pickerStyle(.inline)
        } else {
          Text(playback.loading ? "播放地址准备中" : "暂无可切换的清晰度")
            .accessibilityIdentifier("player-inline-quality-unavailable")
        }
      } label: {
        Label("清晰度", systemImage: "display")
      }.accessibilityIdentifier("player-inline-option-quality")

      Menu {
        Picker("弹幕", selection: $danmaku) {
          Text("开启弹幕").tag(true).accessibilityIdentifier("player-inline-danmaku-on")
          Text("关闭弹幕").tag(false).accessibilityIdentifier("player-inline-danmaku-off")
        }.pickerStyle(.inline)
      } label: {
        Label("弹幕", systemImage: "text.rectangle")
      }.accessibilityIdentifier("player-inline-option-danmaku")

      Menu {
        Picker("倍速", selection: Binding(get: { Double(playback.speed) }, set: { playback.setSpeed(Float($0)) })) {
          ForEach(mobilePlaybackRates, id: \.self) { rate in
            Text("\(rate.formatted())×").tag(rate)
          }
        }.pickerStyle(.inline)
      } label: {
        Label("倍速", systemImage: "speedometer")
      }.accessibilityIdentifier("player-inline-option-speed")

      Button("播放详情", systemImage: "waveform.path.ecg", action: showDetails)
        .accessibilityIdentifier("player-playback-details")
    } label: {
      Label("播放选项", systemImage: "slider.horizontal.3")
    }
    .accessibilityIdentifier("player-inline-options")
  }
}

private struct ControlLayoutID: Equatable {
  let video: CGRect
  let controls: CGRect
  let immersive: Bool
  let information: Bool
}

private struct PlaybackVisibility: Equatable {
  let event: Int
  let shouldHide: Bool
}

private extension EnvironmentValues {
  @Entry var seatTileHeight: CGFloat? = nil
  @Entry var usesInlineDockColors = false
}

private struct PlaybackControlInk: ViewModifier {
  @Environment(\.usesInlineDockColors) private var usesPageColors
  let shadow: CGFloat

  func body(content: Content) -> some View {
    content.foregroundStyle(usesPageColors ? Color.primary : .white)
      .shadow(radius: usesPageColors ? 0 : shadow)
  }
}

/// A tile belongs to the button label so its entire painted rectangle responds to a tap.
private struct SeatTile: ViewModifier {
  @Environment(\.seatTileHeight) private var height
  var interactive = true
  func body(content: Content) -> some View {
    if let height {
      content.frame(minWidth: 0, maxWidth: .infinity).frame(height: height)
        .appGlassEffect(.regular.interactive(interactive), in: .rect(cornerRadius: 14))
        .contentShape(.rect)
    } else { content }
  }
}

/// Only the text moves. Read the installed app's primary icon from its bundle
/// so the console uses the same artwork as the Home Screen.
private struct SeatPlaybackTitle: View {
  let text: String
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.scenePhase) private var scene
  @State private var textWidth: CGFloat = 0
  @State private var start = Date.now

  private var label: some View {
    Text(verbatim: text).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
      .lineLimit(1).fixedSize()
  }

  var body: some View {
    HStack(spacing: 7) {
      MobileBrandIcon(size: 24)
      GeometryReader { area in
        let overflow = max(0, textWidth - area.size.width)
        if reduceMotion || voiceOver {
          ScrollView(.horizontal) { label }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .frame(maxHeight: .infinity, alignment: .leading)
        } else {
          TimelineView(.animation(minimumInterval: 1 / 24, paused: overflow < 1 || scene != .active)) { tick in
            label.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
              .offset(x: -distance(at: tick.date, overflow: overflow))
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
          .onChange(of: overflow) { start = .now }
        }
      }.clipped()
    }
    .onChange(of: text) { start = .now }
    .onChange(of: scene) { if scene == .active { start = .now } }
    .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: text))
    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("player-seat-title")
  }

  private func distance(at date: Date, overflow: CGFloat) -> CGFloat {
    guard overflow >= 1 else { return 0 }
    let speed = 26.0, pause = 1.5
    let seconds = Double(overflow) / speed
    let phase = max(0, date.timeIntervalSince(start)).truncatingRemainder(dividingBy: 2 * (pause + seconds))
    if phase < pause { return 0 }
    if phase < pause + seconds { return CGFloat((phase - pause) * speed) }
    if phase < 2 * pause + seconds { return overflow }
    return max(0, overflow - CGFloat((phase - 2 * pause - seconds) * speed))
  }
}

/// Measure the editor, including any explanation, before placing the same
/// native movie surface. Both placements are resolved in one layout pass.
private struct PlaybackStageLayout: Layout {
  let size: CGSize
  let picture: CGRect
  let videoPane: CGRect
  let editorPane: CGRect
  let keyboardCoverage: CGRect?

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { size }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard let movie = subviews.first else { return }
    var shown = picture
    if subviews.count == 2 {
      let editor = subviews[1]
      let coverage = keyboardCoverage?.offsetBy(dx: editorPane.minX, dy: editorPane.minY)
      let panes = SeatConsoleGeometry.editingPanes(in: editorPane, keyboard: coverage)
      var chosen: (editor: CGRect, film: CGRect)?
      for pane in panes {
        let width = max(0, pane.width - 16)
        let measured = editor.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let bottom = max(pane.minY, pane.maxY - 2)
        let top = max(pane.minY, bottom - measured.height)
        let card = CGRect(x: pane.midX - width / 2, y: top, width: width, height: bottom - top)
        let film = SeatConsoleGeometry.picture(picture, in: videoPane.intersection(pane), aboveEditorAt: top - 2)
        if film.height > (chosen?.film.height ?? -1) + 0.5 {
          chosen = (card, film)
        }
      }
      if let chosen {
        shown = chosen.film
        editor.place(at: CGPoint(x: bounds.minX + chosen.editor.midX, y: bounds.minY + chosen.editor.minY),
                     anchor: .top, proposal: ProposedViewSize(chosen.editor.size))
      } else {
        shown = .zero
        editor.place(at: bounds.origin, proposal: .zero)
      }
    }
    movie.place(at: CGPoint(x: bounds.minX + shown.midX, y: bounds.minY + shown.midY),
                anchor: .center, proposal: ProposedViewSize(shown.size))
  }
}

struct MobileVideoSurface: View {
  @Bindable var store: Store
  @Bindable var visit: MobileVideoVisit
  let orientationSide: BookControlSide
  @State private var bookSide: BookControlSide?
  let toggleFullscreen: () -> Void
  @State private var visible = true
  @State private var locked = false
  @State private var interaction = 0
  @State private var preview: Double?
  @State private var activeTool: PlaybackTool?
  @State private var seatComposing = false
  @State private var adjustingSeatLevel = false
  @State private var seatKeyboardCoverage: CGRect?
  @Environment(\.scenePhase) private var scene
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.fullscreenControlBounds) private var fullscreenControlBounds
  @Environment(\.inlineVideoTopInset) private var inlineVideoTopInset
  @Environment(\.usesInlinePlaybackMenu) private var usesInlinePlaybackMenu
  @Environment(\.usesBottomPlaybackDock) private var usesBottomPlaybackDock
  @Environment(\.colorScheme) private var pageScheme
  @Environment(\.playbackPageBackground) private var pageBackground
  @Environment(\.showsInlinePictureProgress) private var showsInlinePictureProgress
  @Environment(\.usesStackedPortraitControls) private var usesStackedPortraitControls
  @ScaledMetric(relativeTo: .body) private var portraitRowHeight: CGFloat = 48
  @Environment(\.dynamicTypeSize) private var typeSize
  @AppStorage("danmakuEnabled") private var danmaku = true
  @AppStorage("seatVideoReflectionEnabled") private var showSeatReflection = true

  private var showsControlPanel: Bool { visible && !locked }
  private var playing: Bool { store.playback.isPlaying }
  private var duration: Double {
    let value = store.playback.durationSeconds
    return value.isFinite ? max(0, value) : 0
  }
  private var canSeek: Bool { duration > 0 && !store.playback.loading }
  private var hideControls: PlaybackVisibility {
    if locked {
      return PlaybackVisibility(event: interaction, shouldHide: visible && scene == .active && !voiceOver)
    }
    return PlaybackVisibility(event: interaction, shouldHide: visible && playing
      && !store.playback.loading && !store.playback.buffering && !visit.expandsInlineVideo
      && (visit.isImmersive || (!DuoDevice.isSupported && !usesBottomPlaybackDock))
      && !voiceOver && scene == .active && activeTool == nil && preview == nil && !adjustingSeatLevel && !seatComposing
      && !visit.showsImmersiveInformation && !store.playback.isBoosting)
  }

  var body: some View {
    GeometryReader { geometry in
      let window = CGRect(origin: .zero, size: geometry.size)
      let regions = FullscreenPlayerRegions(geometry: geometry, showingInformation: visit.showsImmersiveInformation,
                                            usesDuoSeatLayout: visit.isImmersive && DuoDevice.isSupported,
                                            safeBounds: fullscreenControlBounds, fittedPicture: pictureFrame(in: window),
                                            portraitControlRowHeight: visit.isImmersive && visible && !locked ? min(72, max(44, portraitRowHeight)) : nil,
                                            bookSide: bookSide, orientationSide: orientationSide)
      let docked = !visit.isImmersive && usesBottomPlaybackDock && window.height >= 176
      let dock = CGRect(x: 0, y: window.maxY - 88, width: window.width, height: 88)
      let inlineVideo = docked ? CGRect(x: 0, y: 0, width: window.width, height: dock.minY) : window
      let watching = visit.isImmersive ? regions.video : inlineVideo
      let frame = pictureFrame(in: watching, pinToTop: inlineVideoTopInset != nil && !visit.isImmersive)
      let controls = visit.isImmersive ? regions.controls : docked ? dock : inlineControlFrame(picture: frame, window: window)
      let seat = visit.isImmersive && regions.mode == .portraitSeat
      let upper = regions.mediaPane.intersection(fullscreenControlBounds ?? regions.mediaPane)
      let editing = seat && seatComposing && showsControlPanel && !upper.isNull && !upper.isEmpty
      let identity = ControlLayoutID(video: frame, controls: controls, immersive: visit.isImmersive,
                                     information: visit.showsImmersiveInformation)
      ZStack(alignment: .topLeading) {
        pageBackground.contentShape(Rectangle())
          .onTapGesture { point in tapPicture(at: point, in: regions) }
          .accessibilityHidden(true)
        if visit.isImmersive && visit.showsImmersiveInformation {
          Color.black.positioned(in: regions.mediaPane).allowsHitTesting(false).accessibilityHidden(true)
        } else if let top = inlineVideoTopInset, top > 0 && !visit.isImmersive {
          Color.black.positioned(in: CGRect(x: 0, y: 0, width: window.width, height: top))
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        PlaybackStageLayout(size: window.size, picture: frame, videoPane: watching,
                            editorPane: upper, keyboardCoverage: seatKeyboardCoverage) {
          MobileNativePlayer(store: store, pip: store.mobilePiP, fullscreen: visit.isImmersive,
            onSwipeDown: { if visit.isImmersive { toggleFullscreen() } else { store.returnFromPlayer() } },
            onSingleTap: { point in
              tapPicture(at: CGPoint(x: frame.minX + point.x, y: frame.minY + point.y), in: regions)
            }, gestureLayout: controls, touchLocked: locked)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { playbackStatus }
          if editing {
            SeatDanmakuComposer(store: store, onClose: closeSeatComposer)
              .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .bottom)))
          }
        }
        .interfaceAnimation(editing, animation: .easeInOut(duration: 0.2))
        if editing {
          PlaybackKeyboardCoverage { seatKeyboardCoverage = $0 }
            .positioned(in: upper).allowsHitTesting(false).accessibilityHidden(true)
        }
        if seat && showSeatReflection && !reduceMotion && store.playback.renderedFrame {
          let lowerPane = CGRect(x: 0, y: regions.controls.minY, width: window.width,
                                 height: max(0, window.maxY - regions.controls.minY))
          if !lowerPane.isEmpty && !frame.isEmpty {
            let height = min(frame.height, lowerPane.height)
            let reflecting = scene == .active && !showsControlPanel
            SeatVideoReflection(item: store.playback.player.currentItem, isPlaying: playing,
                                isVisible: reflecting, videoHeight: frame.height)
              .frame(width: frame.width, height: height)
              .position(x: frame.midX, y: height / 2)
              .frame(width: lowerPane.width, height: lowerPane.height, alignment: .topLeading)
              .clipped()
              .positioned(in: lowerPane)
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          }
        }
        if visit.isImmersive {
          if visible {
            immersiveControls(regions, identity: identity)
              .environment(\.colorScheme, visit.showsImmersiveInformation && !locked ? pageScheme : .dark)
              .environment(\.usesInlineDockColors, visit.showsImmersiveInformation && !locked)
              .interfaceAnimation(seatComposing, animation: .easeInOut(duration: 0.2))
              .transition(.identity)
          }
        } else if visible && !visit.expandsInlineVideo {
          if docked {
            inlineTransportDock(identity)
              .positioned(in: controls)
          } else {
            inlineControls(identity)
              .positioned(in: controls)
          }
        }
      }
      .onChange(of: orientationSide) { bookSide = nil }
      .onChange(of: visit.isImmersive && regions.mode == .side) { _, side in
        if !side { bookSide = nil }
      }
      .onChange(of: seat) {
        if seat {
          if !locked { wakeControls() }
        } else {
          seatComposing = false
          seatKeyboardCoverage = nil
          adjustingSeatLevel = false
        }
      }
      #if DEBUG
      .task(id: identity) {
        guard visit.isImmersive, DuoPostureProbe.enabled || ProcessInfo.processInfo.arguments.contains("--qa-fixture") else { return }
        let regionsFromSystem = FullscreenPlayerRegions.obstructions(in: geometry)
        let record = "canvas=\(geometry.frame(in: .global)) safe=\(String(describing: fullscreenControlBounds)) " +
          "division=\(regionsFromSystem.divisions) occlusion=\(regionsFromSystem.occlusions) " +
          "watching=\(watching) picture=\(frame)"
        let log = URL.documentsDirectory.appending(path: "QA/viewport.txt")
        try? record.write(to: log, atomically: true, encoding: .utf8)
      }
      #endif
      .onChange(of: playing) {
        if !playing && !locked && !seat && !visit.expandsInlineVideo { visible = true }
      }
      .onChange(of: visit.expandsInlineVideo) {
        if !visit.isImmersive { visible = !visit.expandsInlineVideo }
      }
      .onChange(of: identity) { old, new in
        preview = nil
        activeTool = nil
        if old.immersive != new.immersive { visible = true; locked = false }
      }
    }
    .task(id: hideControls) {
      guard hideControls.shouldHide else { return }
      do { try await Task.sleep(for: .seconds(locked || !visit.isImmersive ? 3 : 7)) } catch { return }
      if hideControls.shouldHide { visible = false }
    }
    .onChange(of: voiceOver) { if voiceOver && locked { visible = true } }
    .onChange(of: store.playerControlsRevision) { wakeControls() }
    .onChange(of: store.playback.selectedCID) { closeSeatComposer() }
    .onChange(of: scene) { if scene != .active { preview = nil; store.playback.endTemporarySpeed() } }
    .sheet(item: $activeTool) { tool in
      if tool == .danmaku { MobileDanmakuSettings() }
      else { toolsSheet(tool) }
    }
  }

  private func inlineControlFrame(picture: CGRect, window: CGRect) -> CGRect {
    let spansWindow = usesStackedPortraitControls && picture.height > picture.width
    let x = spansWindow ? window.minX : picture.minX
    let width = spansWindow ? window.width : picture.width
    let safeTop = max(picture.minY, inlineVideoTopInset ?? picture.minY)
    let top = min(safeTop, max(picture.minY, picture.maxY - 88))
    return CGRect(x: x, y: top, width: width, height: picture.maxY - top)
  }

  private func pictureFrame(in bounds: CGRect, pinToTop: Bool = false) -> CGRect {
    _ = store.playback.actualSize
    let dimensions = store.playback.player.currentItem?.presentationSize ?? .zero
    guard bounds.width > 0, bounds.height > 0 else { return bounds }
    let known = dimensions.width.isFinite && dimensions.height.isFinite && dimensions.width > 0 && dimensions.height > 0
    let fitted = AVMakeRect(aspectRatio: known ? dimensions : CGSize(width: 16, height: 9), insideRect: bounds)
    return pinToTop ? fitted.offsetBy(dx: 0, dy: bounds.minY - fitted.minY) : fitted
  }

  private func wakeControls() {
    if !locked && !visit.expandsInlineVideo { visible = true }
    interaction += 1
  }

  private func tapPicture(at point: CGPoint, in regions: FullscreenPlayerRegions) {
    #if DEBUG
    if DuoPostureProbe.observesSystem { DuoPostureProbe.shared.pictureTaps += 1 }
    #endif
    if locked {
      visible = true
      interaction += 1
      return
    }
    guard !visit.showsImmersiveInformation else { return }
    if seatComposing {
      closeSeatComposer()
      return
    }
    if visit.isImmersive, let side = regions.bookSide(at: point) {
      guard preview == nil else { return }
      let previous = regions.bookSide(at: CGPoint(x: regions.controls.midX, y: regions.controls.midY))
      bookSide = side
      if previous != side {
        wakeControls()
        return
      }
    }
    if !visit.isImmersive && DuoDevice.isSupported {
      visit.expandsInlineVideo.toggle()
      visible = !visit.expandsInlineVideo
    } else {
      visible.toggle()
    }
    interaction += 1
  }

  @ViewBuilder private var playbackStatus: some View {
    if let error = store.playback.error {
      VStack {
        Text(error).font(.caption).lineLimit(3)
        if !locked { Button("重试播放") { store.playback.retry(api: store.api) } }
      }.padding(8).foregroundStyle(.white).background(.black.opacity(0.74), in: .rect(cornerRadius: 8))
    } else if store.playback.loading || store.playback.buffering {
      ProgressView(store.playback.loading ? store.playback.loadingMessage : "正在缓冲…")
        .font(.caption).foregroundStyle(.white).tint(.white).allowsHitTesting(false)
    }
  }

  @ViewBuilder private func immersiveControls(_ regions: FullscreenPlayerRegions, identity: ControlLayoutID) -> some View {
    let zone = regions.controls
    if locked {
      lockButton.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .positioned(in: regions.mode == .portraitSeat ? zone : regions.headerTrailing)
    } else if visit.showsImmersiveInformation {
      informationToolbar(in: regions.headerLeading, compact: regions.tools.isEmpty)
      if !regions.tools.isEmpty {
        adaptiveToolRow {
          mediaTools(tiled: false)
        } trailing: {
          navigationTools
        }
        .buttonStyle(.plain).foregroundStyle(.primary).background(pageBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player-information-tools")
        .positioned(in: regions.tools)
      }
      progress(identity)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(pageBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player-information-timeline")
        .positioned(in: zone)
    } else {
      // Top actions are placed independently so they never straddle a division.
      if regions.mode != .portraitSeat {
        HStack(spacing: 6) { backButton; title }
          .padding(.trailing, regions.headerLeading == regions.headerTrailing ? 48 : 0)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
          .positioned(in: regions.headerLeading)
        lockButton.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
          .positioned(in: regions.headerTrailing)
      }
      if regions.mode == .portraitSeat {
        seatConsole(in: zone, identity: identity)
      } else if regions.mode == .portrait {
        let row = zone.height / 3
        VStack(spacing: 0) {
          transport.frame(height: row)
          progress(identity).frame(height: row)
          toolsRow.frame(height: row)
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player-portrait-controls")
        .positioned(in: zone)
      } else {
        VStack(spacing: 0) {
          Spacer(minLength: 0)
          transport
          Spacer(minLength: 0)
          progress(identity)
          toolsRow
        }
        .padding(.horizontal, 8).padding(.top, min(48, zone.height * 0.18))
        .padding(.bottom, 4)
        .positioned(in: zone)
      }
    }
  }

  private func informationToolbar(in rect: CGRect, compact: Bool) -> some View {
    ScrollView(.horizontal) {
      HStack(spacing: 3) {
        informationTransport
        if compact {
          mediaTools(tiled: false)
          navigationTools
        }
      }
      .padding(.horizontal, 4)
      .buttonStyle(.plain).foregroundStyle(.primary)
    }
    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    .defaultScrollAnchor(.leading, for: .alignment)
    .dynamicTypeSize(...(rect.height >= 66 ? DynamicTypeSize.accessibility5 : .accessibility2))
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .background(pageBackground)
    .accessibilityIdentifier("player-information-toolbar")
    .positioned(in: rect)
  }

  @ViewBuilder private var informationTransport: some View {
    skip(-10, large: false).frame(width: 44)
    playButton(large: false)
    skip(10, large: false).frame(width: 44)
    lockButton
  }

  private func seatConsole(in zone: CGRect, identity: ControlLayoutID) -> some View {
    let metrics = SeatConsoleGeometry(size: zone.size, accessibilityText: typeSize.isAccessibilitySize)
    let gap = SeatConsoleGeometry.gap
    return ScrollView {
      AppGlassContainer(spacing: 0) {
        VStack(spacing: gap) {
          if !seatComposing {
            HStack(spacing: gap) {
              icon("gearshape.fill", label: "播放器设置", id: "player-tools") { activeTool = .more }
                .frame(width: metrics.headerButtonWidth)
              HStack(spacing: 0) {
                backButton.frame(width: 44)
                SeatPlaybackTitle(text: store.playback.detail?.video.title ?? "")
                  .padding(.trailing, 8)
              }
              .environment(\.seatTileHeight, nil)
              .modifier(SeatTile(interactive: false))
              lockButton.frame(width: metrics.headerButtonWidth)
            }.environment(\.seatTileHeight, metrics.headerHeight)
          }
          HStack(spacing: gap) {
            SeatLevelSlider(.brightness, onEditingChanged: changeSeatLevel)
              .frame(width: metrics.headerButtonWidth)
            seatTransport(height: metrics.transportHeight)
            SeatLevelSlider(.volume, onEditingChanged: changeSeatLevel)
              .frame(width: metrics.headerButtonWidth)
          }.frame(height: metrics.transportHeight)
          progress(identity).padding(.horizontal, 12).modifier(SeatTile(interactive: false))
            .environment(\.seatTileHeight, metrics.progressHeight)
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: gap), count: metrics.toolColumns),
                    spacing: gap) {
            mediaTools(tiled: true)
            icon("square.and.pencil", label: "发弹幕", id: "player-seat-compose") {
              seatComposing = true
              wakeControls()
            }
            immersiveNavigationTools
          }
          .buttonStyle(.plain).foregroundStyle(.white)
          .environment(\.seatTileHeight, metrics.toolHeight)
        }
        .padding(SeatConsoleGeometry.inset)
      }
    }
    .scrollBounceBehavior(.basedOnSize)
    .environment(\.colorScheme, .dark)
    .accessibilityIdentifier("player-seat-console")
    .positioned(in: zone)
  }

  private func closeSeatComposer() {
    seatComposing = false
    seatKeyboardCoverage = nil
    wakeControls()
  }

  private func changeSeatLevel(_ active: Bool) {
    adjustingSeatLevel = active
    if !active { wakeControls() }
  }

  private func seatTransport(height: CGFloat) -> some View {
    HStack(spacing: 0) {
      skip(-10, large: true)
      playButton(large: true)
      skip(10, large: true)
    }
    .frame(height: height)
    .appGlassEffect(.regular, in: .rect(cornerRadius: 20))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("player-main-controls")
  }

  private var title: some View {
    Text(store.playback.detail?.video.title ?? "").lineLimit(1)
      .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
      .frame(minHeight: 44, alignment: .leading).shadow(radius: 3)
      .accessibilityAddTraits(.isHeader)
  }

  private var backButton: some View {
    icon("chevron.left", label: "返回播放页", id: "player-fullscreen-back", action: toggleFullscreen)
  }
  private var lockButton: some View {
    icon(locked ? "lock.fill" : "lock.open", label: locked ? "解锁触控" : "锁定触控",
         id: "player-touch-lock") {
      locked.toggle()
      activeTool = nil
      preview = nil
      visible = true
      interaction += 1
    }
  }

  private func icon(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
    Button {
      interaction += 1
      action()
    } label: {
      Image(systemName: symbol).font(.body.weight(.semibold))
        .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
        .modifier(SeatTile())
    }.buttonStyle(.plain).modifier(PlaybackControlInk(shadow: visit.showsImmersiveInformation ? 0 : 2))
      .accessibilityLabel(label).accessibilityIdentifier(id)
  }

  private func playButton(large: Bool) -> some View {
    Button {
      interaction += 1
      store.playback.togglePlayback()
    } label: {
      Image(systemName: playing ? "pause.fill" : "play.fill")
        .font(large ? .title.bold() : .title3.bold())
        .frame(minWidth: 44, maxWidth: large ? .infinity : nil,
               minHeight: large ? 60 : 44, maxHeight: large ? .infinity : nil)
        .contentShape(.rect)
        .modifier(SeatTile())
    }.buttonStyle(.plain).modifier(PlaybackControlInk(shadow: visit.showsImmersiveInformation ? 0 : 3))
      .accessibilityLabel("播放或暂停").accessibilityValue(playing ? "正在播放" : "已暂停")
      .accessibilityIdentifier("player-play-pause")
  }

  private var transport: some View {
    HStack(spacing: 6) {
      skip(-10, large: false)
      playButton(large: false).frame(maxWidth: .infinity)
      skip(10, large: false)
    }.frame(maxWidth: .infinity)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("player-main-controls")
  }

  private func skip(_ seconds: Int, large: Bool) -> some View {
    Button {
      interaction += 1
      store.playback.seek(to: min(duration, max(0, store.playback.positionSeconds + Double(seconds))))
    } label: {
      Image(systemName: seconds < 0 ? "gobackward.10" : "goforward.10")
        .font(large ? .title2 : .title3)
        .frame(minWidth: large ? 44 : nil, maxWidth: .infinity, minHeight: large ? 60 : 44,
               maxHeight: large ? .infinity : nil)
        .contentShape(.rect)
        .modifier(SeatTile())
    }.buttonStyle(.plain).modifier(PlaybackControlInk(shadow: visit.showsImmersiveInformation ? 0 : 3)).disabled(!canSeek)
      .accessibilityLabel(seconds < 0 ? "快退十秒" : "快进十秒")
      .accessibilityIdentifier(seconds < 0 ? "player-skip-back" : "player-skip-forward")
  }

  private func progress(_ identity: ControlLayoutID) -> some View {
    HStack(spacing: 6) {
      if identity.controls.width >= 290 {
        Text(clock(preview ?? store.playback.positionSeconds)).font(.caption.monospacedDigit())
      }
      PlaybackScrubber(position: store.playback.positionSeconds, duration: duration, enabled: canSeek && !locked,
                       layout: identity, active: scene == .active, item: store.playback.player.currentItem,
                       preview: { preview = $0 }, commit: { seconds in
                         interaction += 1
                         #if DEBUG
                         if DuoPostureProbe.enabled {
                           DuoPostureProbe.shared.committedScrubs += 1
                           DuoPostureProbe.shared.lastScrubTarget = seconds
                         }
                         #endif
                         store.playback.seek(to: seconds)
                       })
        .frame(minWidth: 56, maxWidth: .infinity).frame(height: 44)
      if identity.controls.width >= 340 { Text(clock(duration)).font(.caption.monospacedDigit()) }
    }.modifier(PlaybackControlInk(shadow: visit.showsImmersiveInformation ? 0 : 2))
  }

  private var toolsRow: some View {
    adaptiveToolRow {
      mediaTools(tiled: false)
    } trailing: {
      navigationTools
    }
    .buttonStyle(.plain).foregroundStyle(.white).shadow(radius: 2)
  }

  private func adaptiveToolRow<Leading: View, Trailing: View>(
    inset: CGFloat = 4, @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing
  ) -> some View {
    let media = leading()
    let actions = trailing()
    return ViewThatFits(in: .horizontal) {
      if !typeSize.isAccessibilitySize {
        HStack(spacing: 0) {
          HStack(spacing: 4) { media }.fixedSize(horizontal: true, vertical: false)
          Spacer(minLength: 44)
          HStack(spacing: 4) { actions }.fixedSize(horizontal: true, vertical: false)
        }.padding(.horizontal, inset)
      }
      ScrollView(.horizontal) {
        HStack(spacing: 4) {
          media
          actions
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, inset)
      }
      .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
      .defaultScrollAnchor(.leading, for: .alignment)
    }
    .fixedSize(horizontal: false, vertical: true)
  }

  @ViewBuilder private func mediaTools(tiled: Bool) -> some View {
    qualityAndDanmaku(tiled: tiled)
    speedButton(tiled: tiled)
  }

  @ViewBuilder private func qualityAndDanmaku(tiled: Bool) -> some View {
    let quality = store.playback.streams?.names[store.playback.selectedQuality] ?? "清晰度"
    Button { activeTool = .quality } label: {
      toolLabel(quality, fallback: "slider.horizontal.3", tiled: tiled)
    }.accessibilityLabel("清晰度").accessibilityValue(quality).accessibilityIdentifier("player-quality")
    icon(danmaku ? "text.rectangle.fill" : "text.rectangle", label: danmaku ? "关闭弹幕" : "开启弹幕",
         id: "player-danmaku-toggle") { danmaku.toggle(); wakeControls() }
      .accessibilityValue(danmaku ? "已开启" : "已关闭")
      .accessibilityHint("切换视频画面上的弹幕")
  }

  private func speedButton(tiled: Bool) -> some View {
    let speed = "\(Double(store.playback.speed).formatted())×"
    return Button { activeTool = .speed } label: {
      toolLabel(speed, fallback: "speedometer", tiled: tiled)
    }.accessibilityLabel("倍速").accessibilityValue(speed).accessibilityIdentifier("player-speed")
  }

  @ViewBuilder private var navigationTools: some View {
    icon("ellipsis", label: "播放器设置", id: "player-tools") { activeTool = .more }
    immersiveNavigationTools
  }

  @ViewBuilder private var immersiveNavigationTools: some View {
    if visit.isImmersive {
      if !visit.showsImmersiveInformation {
        icon("bubble.left.and.bubble.right", label: "查看评论", id: "player-open-comments") { showInformation(section: 1) }
          .accessibilityHint("打开视频评论区")
      }
      icon("arrow.down.right.and.arrow.up.left", label: "退出全屏",
           id: "player-fullscreen-toggle", action: toggleFullscreen)
    }
  }

  private func toolLabel(_ value: String, fallback: String, tiled: Bool) -> some View {
    Group {
      if tiled {
        ViewThatFits(in: .horizontal) {
          Text(value).fixedSize().padding(.horizontal, 4)
          Image(systemName: fallback)
        }
      } else { Text(value).lineLimit(1) }
    }
    .font(.subheadline).frame(minWidth: 44, minHeight: 44)
    .modifier(SeatTile()).contentShape(.rect)
  }

  private func inlineTransportDock(_ identity: ControlLayoutID) -> some View {
    VStack(spacing: 0) {
      progress(identity).padding(.horizontal, 12)
      adaptiveToolRow(inset: 6) {
        playButton(large: false)
        if !usesInlinePlaybackMenu { qualityAndDanmaku(tiled: false) }
      } trailing: {
        if !usesInlinePlaybackMenu { speedButton(tiled: false) }
        navigationTools
        inlineFullscreenButton
      }
      .buttonStyle(.plain)
    }
    .foregroundStyle(.primary)
    .background(pageBackground)
    .environment(\.usesInlineDockColors, true)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("player-inline-bottom-controls")
  }

  private var inlineFullscreenButton: some View {
    icon("arrow.up.left.and.arrow.down.right", label: "全屏",
         id: "player-fullscreen-toggle", action: toggleFullscreen)
  }

  private func inlineControls(_ identity: ControlLayoutID) -> some View {
    VStack(spacing: 0) {
      if usesInlinePlaybackMenu {
        HStack {
          Spacer(minLength: 0)
          navigationTools
        }.padding(.horizontal, 4).buttonStyle(.plain).foregroundStyle(.white).shadow(radius: 2)
      } else {
        toolsRow.shadow(color: .black.opacity(0.8), radius: 1, y: 1)
      }
      Spacer(minLength: 0)
      HStack(spacing: 4) {
        if showsInlinePictureProgress {
          playButton(large: false)
          progress(identity)
        } else {
          Spacer(minLength: 0)
        }
        inlineFullscreenButton
      }.padding(.horizontal, 4)
        .background {
          LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false)
        }
    }
  }

  private func showInformation(section: Int) {
    activeTool = nil
    visit.section = section
    visit.showsImmersiveInformation = true
    visible = true
  }

  private func toolsSheet(_ tool: PlaybackTool) -> some View {
    MobileSheetNavigationStack {
      List {
        switch tool {
        case .quality:
          if let streams = store.playback.streams {
            ForEach(streams.selectableQualities, id: \.self) { quality in
              Button(streams.names[quality] ?? String(quality)) {
                store.playback.selectQuality(quality, api: store.api); activeTool = nil
              }
            }
          } else { Text("播放地址准备中") }
        case .speed:
          ForEach(mobilePlaybackRates, id: \.self) { speed in
            Button("\(speed.formatted())×") { store.playback.setSpeed(Float(speed)); activeTool = nil }
          }
        case .more, .danmaku:
          Button("弹幕设置") { activeTool = .danmaku }
          if tool == .more && DuoDevice.isSupported {
            Toggle("座椅模式视频倒影", isOn: $showSeatReflection)
              .tint(biliPink)
              .accessibilityIdentifier("seat-video-reflection-toggle")
          }
          Button("画中画") { store.mobilePiP.toggle(); activeTool = nil }
            .disabled(store.mobilePiP.controller?.isPictureInPicturePossible != true)
          if visit.isImmersive && !visit.showsImmersiveInformation {
            Button("查看视频简介") { showInformation(section: 0) }
            Button("查看评论") { showInformation(section: 1) }
          }
          if let detail = store.playback.detail, detail.pages.count > 1 {
            Section("分 P") {
              ForEach(detail.pages, id: \.id) { page in
                Button(page.title) {
                  store.playback.selectPage(page.id, api: store.api, resume: 0); activeTool = nil
                }
              }
            }
          }
          Section("字幕") {
            Button("关闭字幕") { Task { await store.extras.selectSubtitle("", api: store.api) }; activeTool = nil }
            ForEach(store.extras.subtitles) { track in
              Button(track.title) { Task { await store.extras.selectSubtitle(track.id, api: store.api) }; activeTool = nil }
            }
          }
          if !store.extras.chapters.isEmpty {
            Section("章节") {
              ForEach(store.extras.chapters) { chapter in
                Button(chapter.title) { store.playback.seek(to: chapter.start); activeTool = nil }
              }
            }
          }
        }
      }.tint(.primary)
        .navigationTitle(tool.rawValue).toolbar { Button("完成", sheetSymbol: "checkmark") { activeTool = nil } }
    }.presentationDetents([.medium, .large])
  }
}

private extension View {
  func positioned(in rect: CGRect) -> some View {
    frame(width: max(0, rect.width), height: max(0, rect.height))
      .position(x: rect.midX, y: rect.midY)
  }
}

/// UIKit distinguishes a cancelled touch from a released slider. Only the
/// release commits a seek, and VoiceOver changes commit once per adjustment.
private struct PlaybackScrubber: UIViewRepresentable {
  @Environment(\.usesInlineDockColors) private var usesPageColors
  let position: Double
  let duration: Double
  let enabled: Bool
  let layout: ControlLayoutID
  let active: Bool
  let item: AVPlayerItem?
  let preview: (Double?) -> Void
  let commit: (Double) -> Void

  final class Slider: UISlider {
    var commit: ((Double) -> Void)?
    override func accessibilityIncrement() { adjust(1) }
    override func accessibilityDecrement() { adjust(-1) }
    private func adjust(_ direction: Float) {
      guard isEnabled else { return }
      value = min(maximumValue, max(0, value + direction * min(10, max(1, maximumValue / 20))))
      accessibilityValue = clock(Double(value))
      commit?(Double(value))
    }
  }

  // UIKit can route touches to private UISlider subviews without invoking a
  // subclass's UIControl tracking methods. Own the touch sequence at the
  // parent, while using the native slider for its appearance and accessibility.
  final class Surface: UIView {
    let slider = Slider()
    var pending = false
    var context: ControlLayoutID?
    weak var mediaItem: AVPlayerItem?
    var preview: ((Double?) -> Void)?

    override init(frame: CGRect) {
      super.init(frame: frame)
      addSubview(slider)
      accessibilityElements = [slider]
      isMultipleTouchEnabled = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    override func layoutSubviews() {
      super.layoutSubviews()
      slider.frame = bounds
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
      guard isUserInteractionEnabled, !isHidden, alpha > 0.01, slider.isEnabled, self.point(inside: point, with: event) else { return nil }
      return self
    }
    private func displayValue(at touch: UITouch) {
      let rect = slider.trackRect(forBounds: slider.bounds)
      let start = slider.thumbRect(forBounds: slider.bounds, trackRect: rect, value: slider.minimumValue).midX
      let end = slider.thumbRect(forBounds: slider.bounds, trackRect: rect, value: slider.maximumValue).midX
      guard abs(end - start) > 0 else { return }
      let fraction = min(1, max(0, (touch.location(in: slider).x - start) / (end - start)))
      slider.value = slider.minimumValue + Float(fraction) * (slider.maximumValue - slider.minimumValue)
      slider.accessibilityValue = clock(Double(slider.value))
      preview?(Double(slider.value))
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
      guard let touch = touches.first, slider.isEnabled else { return }
      pending = true
      #if DEBUG
      if DuoPostureProbe.enabled { DuoPostureProbe.shared.startedScrubs += 1 }
      #endif
      displayValue(at: touch)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
      if pending, let touch = touches.first { displayValue(at: touch) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
      guard pending, let touch = touches.first else { return }
      displayValue(at: touch)
      let target = Double(slider.value)
      pending = false
      preview?(nil)
      slider.commit?(target)
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { cancelPreview() }
    func cancelPreview() {
      guard pending else { return }
      pending = false
      #if DEBUG
      if DuoPostureProbe.enabled { DuoPostureProbe.shared.cancelledScrubs += 1 }
      #endif
      preview?(nil)
    }
  }
  func makeUIView(context: Context) -> Surface {
    let surface = Surface()
    let slider = surface.slider
    slider.accessibilityIdentifier = "player-progress"
    slider.accessibilityLabel = "播放进度"
    return surface
  }

  func updateUIView(_ surface: Surface, context: Context) {
    let slider = surface.slider
    let ink = usesPageColors ? UIColor.label : .white
    if slider.thumbTintColor != ink {
      slider.minimumTrackTintColor = ink
      slider.maximumTrackTintColor = usesPageColors ? .systemGray : .lightGray
      slider.thumbTintColor = ink
    }
    #if DEBUG
    if DuoPostureProbe.enabled { DuoPostureProbe.shared.scrubber = slider }
    #endif
    if surface.pending && (surface.context != layout || surface.mediaItem !== item || !active || !enabled) {
      // A later touchUp for the previous panel cannot commit its old position.
      surface.preview = nil
      surface.cancelPreview()
      DispatchQueue.main.async { preview(nil) }
    }
    surface.context = layout
    surface.mediaItem = item
    surface.preview = preview
    slider.commit = commit
    slider.maximumValue = Float(max(1, duration))
    slider.isEnabled = enabled && active
    if !surface.pending { slider.value = Float(min(duration, max(0, position.isFinite ? position : 0))) }
    slider.accessibilityValue = clock(Double(slider.value))
  }

  static func dismantleUIView(_ surface: Surface, coordinator: Void) {
    surface.slider.commit = nil
    surface.preview = nil
    surface.cancelPreview()
  }
}
