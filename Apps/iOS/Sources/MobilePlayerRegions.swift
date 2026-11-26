import AVFoundation
import Darwin
import SwiftUI

enum DuoDevice {
  static let isSupported: Bool = {
    guard #available(iOS 27.1, *) else { return false }
    #if targetEnvironment(simulator)
    let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]
    #else
    var system = utsname()
    guard uname(&system) == 0 else { return false }
    let model = withUnsafeBytes(of: system.machine) { bytes in
      String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
    #endif
    return model == "iPhone19,4"
  }()
}

extension EnvironmentValues {
  @Entry var duoBarPage: DuoBarPage = .other
  @Entry var usesDuoSideToolbar = false
  @Entry var formAllowsAutomaticFullscreen = true
  @Entry var hasLowerPlaybackPane = false
  @Entry var showsInlinePictureProgress = true
  @Entry var usesStackedPortraitControls = false
  @Entry var playbackPageBackground: Color = .black
  @Entry var fullscreenControlBounds: CGRect? = nil
  @Entry var inlineVideoTopInset: CGFloat? = nil
  @Entry var usesInlinePlaybackMenu = false
  @Entry var usesBottomPlaybackDock = false
}

struct DuoToolbarOrientation: ViewModifier {
  @AppStorage(DuoBarPage.playback.rawValue) private var playbackPlacement = DuoBarPlacement.side
  @AppStorage(DuoBarPage.other.rawValue) private var otherPlacement = DuoBarPlacement.side
  var page: DuoBarPage = .other
  var immersive = false
  func body(content: Content) -> some View {
    if #available(iOS 27.1, *), DuoDevice.isSupported {
      let placement = page == .playback ? playbackPlacement : otherPlacement
      content
        .environment(\.duoBarPage, page)
        .environment(\.usesDuoSideToolbar, !immersive && placement == .side)
        .toolbarVerticalBehavior(immersive || placement == .top ? .disabled : .automatic)
    } else { content }
  }
}

/// Sheets create their own navigation bar. Use the presenting page's preference
/// even when its player has temporarily hidden the underlying controls.
struct MobileSheetNavigationStack<Content: View>: View {
  @Environment(\.duoBarPage) private var page
  @ViewBuilder var content: () -> Content

  var body: some View {
    NavigationStack { content().modifier(DuoToolbarOrientation(page: page)) }
  }
}

extension ToolbarItemPlacement {
  // A leading item can remain on the canvas when the system moves trailing
  // actions to the Duo rail. Keep the sheet's actions together on that device.
  static func duoSheetAction(_ standard: Self) -> Self {
    DuoDevice.isSupported ? .topBarTrailing : standard
  }
}

/// Duo's vertical system toolbar can leave text-only actions on the canvas.
/// Its icon representation keeps the action in the rail with its accessibility name.
struct MobileSheetActionLabel: View {
  let title: String
  let systemImage: String
  @Environment(\.usesDuoSideToolbar) private var usesSide

  var body: some View {
    if usesSide {
      Label(title, systemImage: systemImage).labelStyle(.iconOnly)
    } else {
      Text(title)
    }
  }
}

extension Button where Label == MobileSheetActionLabel {
  init(_ title: String, sheetSymbol: String, action: @escaping () -> Void) {
    self.init(action: action) { MobileSheetActionLabel(title: title, systemImage: sheetSymbol) }
  }
}

/// These are always two children of the same Layout. A geometry change only
/// moves the existing AVPlayerLayer and scroll view, including any text focus.
private struct PlaybackPaneLayout: Layout {
  let primary: CGRect
  let secondary: CGRect
  let size: CGSize
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { size }
  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    for (view, rect) in zip(subviews, [primary, secondary]) {
      view.place(at: CGPoint(x: bounds.minX + rect.midX, y: bounds.minY + rect.midY),
                 anchor: .center, proposal: ProposedViewSize(rect.size))
    }
  }
}

@available(iOS 27.1, *)
private struct PlaybackArrangementStyle: ArrangementViewStyle {
  let layout: PlaybackPaneLayout
  func makeBody(configuration: Configuration) -> some View {
    layout { configuration.primary; configuration.secondary }
  }
}

extension FullscreenPlayerRegions {
  @MainActor init(geometry: GeometryProxy, showingInformation: Bool, usesDuoSeatLayout: Bool, safeBounds: CGRect?, fittedPicture: CGRect,
                  portraitControlRowHeight: CGFloat? = nil, bookSide: BookControlSide? = nil,
                  orientationSide: BookControlSide = .right) {
    let obstructions = Self.obstructions(in: geometry)
    self.init(size: geometry.size, divisions: obstructions.divisions,
              occlusions: obstructions.occlusions, showingInformation: showingInformation, safeBounds: safeBounds, fittedPicture: fittedPicture,
              videoAspect: fittedPicture.height > 0 ? fittedPicture.width / fittedPicture.height : 16 / 9,
              portraitControlRowHeight: portraitControlRowHeight, usesDuoSeatLayout: usesDuoSeatLayout,
              bookSide: bookSide, orientationSide: orientationSide)
  }

  @MainActor static func obstructions(in geometry: GeometryProxy) -> (divisions: [CGRect], occlusions: [CGRect]) {
    #if DEBUG
    if DuoPostureProbe.injectsRegions {
      return (DuoPostureProbe.shared.divisions(in: geometry.size), [])
    }
    #endif
    if #available(iOS 27.1, *) {
      return (geometry.reservedRegions(kind: .division).filter(\.isActive).map(\.frame),
              geometry.reservedRegions(kind: .occlusion).filter(\.isActive).map(\.frame))
    }
    return ([], [])
  }
}

struct MobilePlayerRegions<Video: View, Information: View>: View {
  let geometry: GeometryProxy
  let aspect: CGFloat
  let immersive: Bool
  let expandsInlineVideo: Bool
  let showingInformation: Bool
  let safeBounds: CGRect?
  let inlineLayoutHeight: CGFloat?
  @Environment(\.dynamicTypeSize) private var textSize
  @ViewBuilder var video: () -> Video
  @ViewBuilder var information: () -> Information

  var body: some View {
    let size = geometry.size
    let obstructions = FullscreenPlayerRegions.obstructions(in: geometry)
    let inlineSize = CGSize(width: size.width, height: inlineLayoutHeight ?? size.height)
    let inline = PlayerRegionGeometry(size: inlineSize, aspect: aspect, largeText: textSize.isAccessibilitySize,
                                      divisions: obstructions.divisions,
                                      occlusions: inlineLayoutHeight == nil ? obstructions.occlusions : [],
                                      compactLandscapeColumns: true)
    let viewing = FullscreenPlayerRegions(size: size, divisions: obstructions.divisions,
                                          occlusions: obstructions.occlusions, showingInformation: showingInformation,
                                          safeBounds: safeBounds, videoAspect: aspect)
    let hidden = immersive && !showingInformation
    let lowerTransportVisible = !immersive && (viewing.mode == .portraitSeat || viewing.mode == .lower)
    let focused = expandsInlineVideo && size.height > size.width && obstructions.divisions.isEmpty
      ? InlineVideoExpansion(size: size, aspect: aspect) : nil
    let detail = inlineLayoutHeight == nil ? inline.information
      : CGRect(x: inline.information.minX, y: inline.information.minY, width: inline.information.width,
               height: max(0, size.height - inline.information.minY))
    let layout = PlaybackPaneLayout(primary: immersive ? CGRect(origin: .zero, size: size) : focused?.video ?? inline.video,
                                    secondary: immersive && !hidden ? viewing.information : focused?.information ?? detail,
                                    size: size)
    let panel = information()
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .environment(\.hasLowerPlaybackPane, lowerTransportVisible)
      .allowsHitTesting(!hidden).accessibilityHidden(hidden).opacity(hidden ? 0 : 1)
    Group {
      if #available(iOS 27.1, *) {
        ArrangementView {
          video().frame(maxWidth: .infinity, maxHeight: .infinity)
        } secondary: {
          panel
        }
        .arrangementViewStyle(PlaybackArrangementStyle(layout: layout))
      } else {
        layout {
          video().frame(maxWidth: .infinity, maxHeight: .infinity)
          panel
        }
      }
    }
    .environment(\.showsInlinePictureProgress, !lowerTransportVisible)
      .environment(\.usesStackedPortraitControls, !immersive && inline.usesStackedPortraitControls)
      .environment(\.usesBottomPlaybackDock, !immersive && inline.information.minX > inline.video.minX)
      .environment(\.formAllowsAutomaticFullscreen,
                  obstructions.divisions.isEmpty && min(size.width, size.height) < 460)
  }
}

/// Seat posture leaves the lower panel reachable while the picture remains
/// above the physical division. The inline transport uses the shared player.
struct LowerPlaybackTransport: View {
  @Environment(\.hasLowerPlaybackPane) private var enabled
  @Bindable var store: Store
  @State private var dragPosition: Double?

  var body: some View {
    if enabled {
      let duration = store.playback.durationSeconds
      let end = duration.isFinite ? max(0, duration) : 0
      let current = store.playback.positionSeconds
      HStack(spacing: 12) {
        Button {
          store.playback.togglePlayback()
        } label: {
          Image(systemName: store.playback.isPlaying ? "pause.fill" : "play.fill")
            .frame(width: 44, height: 44)
        }.accessibilityLabel(store.playback.isPlaying ? "暂停" : "播放")
          .accessibilityIdentifier("lower-player-play-pause")
        Slider(value: Binding(
          get: { dragPosition ?? min(end, max(0, current.isFinite ? current : 0)) },
          set: { dragPosition = $0 }
        ), in: 0...max(1, end)) { editing in
          if !editing, let dragPosition {
            store.playback.seek(to: dragPosition)
            self.dragPosition = nil
          }
        }.disabled(end <= 0).accessibilityLabel("播放进度")
          .accessibilityIdentifier("lower-player-progress")
      }.padding(.horizontal, 12).buttonStyle(.plain)
        .appGlassEffect(.regular, in: .capsule)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain).accessibilityIdentifier("lower-pane-transport")
    }
  }
}

#if DEBUG
/// Explicit UI-test input for geometry that the simulator cannot transition
/// via simctl. Normal runs always use the scene's real reserved regions.
@MainActor @Observable final class DuoPostureProbe {
  static let observesSystem = ProcessInfo.processInfo.arguments.contains("--qa-duo-observe")
  static let injectsRegions = !observesSystem && ProcessInfo.processInfo.arguments.contains("--qa-duo-regions")
  static let enabled = observesSystem || injectsRegions
  static let shared = DuoPostureProbe()
  enum Pose: String, CaseIterable {
    case flat, book, seat
    var title: String {
      switch self { case .flat: "平展"; case .book: "书本"; case .seat: "座椅" }
    }
  }
  var pose = Pose.flat
  var nativeHinge = "unavailable"
  @ObservationIgnored weak var surface: UIView?
  @ObservationIgnored weak var canvas: UIView?
  @ObservationIgnored weak var scrubber: UISlider?
  var pictureTaps = 0
  var startedScrubs = 0
  var cancelledScrubs = 0
  var committedScrubs = 0
  var lastScrubTarget = -1.0
  @ObservationIgnored private(set) var mounts = 0
  func attached(_ view: UIView) {
    surface = view
    mounts += 1
  }

  func divisions(in size: CGSize) -> [CGRect] {
    switch pose {
    case .flat: return []
    case .book: return [CGRect(x: size.width * 0.48, y: 0, width: 0, height: size.height)]
    case .seat: return [CGRect(x: 0, y: size.height * 0.48, width: size.width, height: 0)]
    }
  }
}

struct DuoLandscapeFixtureCanvas: ViewModifier {
  func body(content: Content) -> some View {
    if DuoPostureProbe.injectsRegions && ProcessInfo.processInfo.arguments.contains("--qa-duo-wide-canvas") {
      content.aspectRatio(16.0 / 9.0, contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else { content }
  }
}

struct DuoPostureTestMenu: View {
  @Bindable var store: Store
  let size: CGSize
  private let probe = DuoPostureProbe.shared
  @State private var measurementRevision = 0
  private func objectIdentity(_ object: AnyObject?) -> String {
    object.map { String(ObjectIdentifier($0).hashValue, radix: 16) } ?? "nil"
  }
  private var canvasFrame: String {
    guard let canvas = probe.canvas, canvas.window != nil else { return "pending" }
    let frame = UIAccessibility.convertToScreenCoordinates(canvas.bounds, in: canvas)
    return [frame.minX, frame.minY, frame.width, frame.height].map { String(Double($0)) }.joined(separator: ",")
  }
  private var thumbCenters: String {
    guard let slider = probe.scrubber, slider.window != nil else { return "pending" }
    let track = slider.trackRect(forBounds: slider.bounds)
    return [slider.value, slider.minimumValue, slider.maximumValue].map { value in
      let thumb = slider.thumbRect(forBounds: slider.bounds, trackRect: track, value: value)
      let frame = UIAccessibility.convertToScreenCoordinates(thumb, in: slider)
      return "\(frame.midX),\(frame.midY)"
    }.joined(separator: ",")
  }
  private var touchRecipient: String {
    guard let slider = probe.scrubber, let window = slider.window else { return "pending" }
    let track = slider.trackRect(forBounds: slider.bounds)
    let thumb = slider.thumbRect(forBounds: slider.bounds, trackRect: track, value: slider.value)
    let point = slider.convert(CGPoint(x: thumb.midX, y: thumb.midY), to: window)
    return window.hitTest(point, with: nil).map { String(describing: type(of: $0)) } ?? "none"
  }
  private var lowerHitPath: String {
    guard let canvas = probe.canvas, let window = canvas.window else { return "pending" }
    let point = CGPoint(x: canvas.bounds.midX, y: canvas.bounds.height * 0.72)
    var recipient = window.hitTest(canvas.convert(point, to: window), with: nil)
    var path: [String] = []
    while let view = recipient, path.count < 5 {
      let gestures = (view.gestureRecognizers ?? []).map { String(describing: type(of: $0)) }
      path.append(String(describing: type(of: view)) + "[" + gestures.joined(separator: ",") + "]")
      recipient = view.superview
    }
    return path.joined(separator: ">").replacingOccurrences(of: " ", with: "_")
  }

  private var measurements: String {
    let _ = store.playback.renderedFrame
    let _ = measurementRevision
    let model = store.playback
    let viewport = probe.canvas?.bounds.size ?? .zero
    let native = probe.canvas?.window?.windowScene?.screen.nativeBounds.size ?? .zero
    let nativeDivisions: [CGRect]
    if #available(iOS 27.1, *) {
      nativeDivisions = probe.canvas?.window?.reservedRegions(kind: .division).filter(\.isActive).map(\.frame) ?? []
    } else { nativeDivisions = [] }
    let frames = nativeDivisions.map { frame in
      [frame.minX, frame.minY, frame.width, frame.height].map { String(Double($0)) }.joined(separator: ",")
    }.joined(separator: ";")
    let horizontalCount = nativeDivisions.filter { $0.width > $0.height }.count
    return [
      "pose=\(probe.pose.rawValue)", "size=\(Int(size.width))x\(Int(size.height))",
      "viewport=\(Int(viewport.width))x\(Int(viewport.height))", "nativeDisplay=\(Int(native.width))x\(Int(native.height))", "nativeDivisions=\(nativeDivisions.count)",
      "pictureTaps=\(probe.pictureTaps)", "lowerHit=\(lowerHitPath)",
      "nativeHorizontalDivisions=\(horizontalCount)", "nativeDivisionFrames=\(frames.isEmpty ? "none" : frames)", "nativeHinge=\(probe.nativeHinge)", "canvas=\(canvasFrame)", "thumb=\(thumbCenters)", "hit=\(touchRecipient)",
      "starts=\(probe.startedScrubs)", "cancels=\(probe.cancelledScrubs)",
      "scrubs=\(probe.committedScrubs)", "target=\(probe.lastScrubTarget)",
      "player=\(objectIdentity(model.player))", "item=\(objectIdentity(model.player.currentItem))",
      "surface=\(objectIdentity(probe.surface))", "mounts=\(probe.mounts)", "pip=\(objectIdentity(store.mobilePiP.controller))",
      "time=\(model.positionSeconds)", "mediaTime=\(model.player.currentTime().seconds)",
      "playing=\(model.isPlaying)", "cid=\(model.selectedCID)"
    ].joined(separator: " ")
  }
  private var probeLabel: some View {
    Text("QA 形态").font(.caption).padding(7).background(.regularMaterial, in: .capsule)
  }

  var body: some View {
    Group {
      if DuoPostureProbe.observesSystem {
        Button(action: {}) { probeLabel }.allowsHitTesting(false)
      } else {
        Menu {
          ForEach(DuoPostureProbe.Pose.allCases, id: \.self) { pose in
            Button(pose.title) { probe.pose = pose }.accessibilityIdentifier("qa-posture-" + pose.rawValue)
          }
        } label: { probeLabel }
      }
    }.accessibilityIdentifier("qa-duo-posture")
      .accessibilityValue(Text(verbatim: measurements))
      .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.timeJumpedNotification)) { event in
        if let item = event.object as? AVPlayerItem, item === store.playback.player.currentItem { measurementRevision += 1 }
      }
      .task(id: probe.pose) {
        // Sample the native thumb after SwiftUI has assigned its new panel and completed layout.
        repeat {
          do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
          measurementRevision += 1
        } while DuoPostureProbe.observesSystem
      }
  }
}
#endif
