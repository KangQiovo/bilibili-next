import SwiftUI
import UIKit

extension EnvironmentValues {
  @Entry var feedScrollProxy: ScrollViewProxy? = nil
  @Entry var feedReadingMemory: BrowsePosition? = nil
}

struct FeedScrollReader: ViewModifier {
  func body(content: Content) -> some View {
    ScrollViewReader { proxy in content.environment(\.feedScrollProxy, proxy) }
  }
}

struct MobileFeedPreferences: View {
  @AppStorage("feedCardWidth") private var stored = -1.0
  @AppStorage("mobileHomeColumns") private var legacy = 0
  @AppStorage("feedFeatureCards") private var featured = true

  var body: some View {
    let width = stored < 0 ? AdaptiveFeedLayout.migratedWidth(columns: legacy) : stored
    VStack(alignment: .leading, spacing: 5) {
      LabeledContent("信息流卡片宽度", value: width <= 0 || !width.isFinite ? "自动" : "\(Int(AdaptiveFeedLayout.target(width).rounded())) 点")
      Slider(value: Binding(get: { AdaptiveFeedLayout.target(width) }, set: { stored = $0 }),
             in: AdaptiveFeedLayout.widthRange, step: 5)
        .accessibilityLabel("信息流卡片宽度")
        .accessibilityValue("\(Int(AdaptiveFeedLayout.target(width))) 点")
    }
    Button("恢复自动布局") { stored = 0 }
    Toggle("推荐流混排大卡", isOn: $featured)
  }
}

private struct FeedRowKey: Hashable {
  let grid: UUID
  let firstVideo: String
}

private struct ReadingAnchor {
  let video: String
  let successor: String?
  let viewportFraction: CGFloat
}

@MainActor private final class GridMeasurements {
  weak var grid: UIView?
  let cells = NSMapTable<NSString, UIView>.strongToWeakObjects()

  var scroll: UIScrollView? {
    var ancestor = grid?.superview
    while let current = ancestor {
      if let scroll = current as? UIScrollView { return scroll }
      ancestor = current.superview
    }
    return nil
  }

  func capture(point: CGPoint?, videos: [Video]) -> ReadingAnchor? {
    guard let grid, let scroll, scroll.bounds.height > 0, scroll.window != nil else { return nil }
    let viewport = scroll.bounds
    let focus = point.map { grid.convert($0, to: scroll) }
      ?? CGPoint(x: viewport.midX, y: viewport.midY)
    var nearest: (String, CGRect, CGFloat)?
    for case let id as NSString in cells.keyEnumerator() {
      guard let cell = cells.object(forKey: id), cell.window === scroll.window else { continue }
      let rect = cell.convert(cell.bounds, to: scroll)
      guard !rect.isEmpty && rect.intersects(viewport) else { continue }
      let dx = max(rect.minX - focus.x, max(0, focus.x - rect.maxX))
      let dy = max(rect.minY - focus.y, max(0, focus.y - rect.maxY))
      let distance = dx * dx + dy * dy
      if nearest == nil || distance < nearest!.2 { nearest = (id as String, rect, distance) }
    }
    guard let (id, rect, _) = nearest, let index = videos.firstIndex(where: { $0.bvid == id }) else { return nil }
    return ReadingAnchor(video: id, successor: videos.dropFirst(index + 1).first?.bvid,
                         viewportFraction: (rect.minY - viewport.minY) / viewport.height)
  }

  func align(id: String, fraction: CGFloat) -> CGFloat? {
    guard let scroll, let cell = cells.object(forKey: id as NSString), cell.window != nil,
          cell.window === scroll.window, !cell.bounds.isEmpty else { return nil }
    let rect = cell.convert(cell.bounds, to: scroll)
    let lower = -scroll.adjustedContentInset.top
    let upper = max(lower, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
    let target = max(lower, min(upper, rect.minY - fraction * scroll.bounds.height))
    scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: target), animated: false)
    return max(0, target + scroll.adjustedContentInset.top)
  }
}

private final class FeedMarkerView: UIView {
  var registeredID: NSString?
  weak var measurements: GridMeasurements?
}

private struct GridMarker: UIViewRepresentable {
  let measurements: GridMeasurements
  let video: String?
  func makeUIView(context: Context) -> FeedMarkerView {
    let view = FeedMarkerView()
    view.isUserInteractionEnabled = false
    view.isAccessibilityElement = false
    return view
  }
  func updateUIView(_ view: FeedMarkerView, context: Context) {
    let id = video.map { $0 as NSString }
    guard view.measurements !== measurements || view.registeredID != id else { return }
    Self.unregister(view)
    view.measurements = measurements
    if let id {
      view.registeredID = id
      measurements.cells.setObject(view, forKey: id)
    } else { measurements.grid = view }
  }

  static func dismantleUIView(_ view: FeedMarkerView, coordinator: ()) { unregister(view) }

  private static func unregister(_ view: FeedMarkerView) {
    if let oldID = view.registeredID, let measurements = view.measurements,
       measurements.cells.object(forKey: oldID) === view {
      measurements.cells.removeObject(forKey: oldID)
    }
    view.registeredID = nil
  }
}

/// Each shelf measures its own content. A two-column cover shares its
/// neighbours' row height, so the next row can start immediately below it.
private struct FeedShelf: Layout {
  let row: AdaptiveFeedLayout.Row
  let columnWidth: CGFloat
  let gridWidth: CGFloat
  let textScale: CGFloat

  private func width(of slot: AdaptiveFeedLayout.Slot) -> CGFloat {
    columnWidth * CGFloat(slot.span) + AdaptiveFeedLayout.gap * CGFloat(slot.span - 1)
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    var height: CGFloat = 0
    for (view, slot) in zip(subviews, row.slots) {
      let proposal = ProposedViewSize(width: width(of: slot), height: nil)
      height = max(height, view.sizeThatFits(proposal).height)
    }
    if row.slots.allSatisfy(\.featured) {
      // A full-width feature in a two-column feed still occupies one shelf.
      height = max(height, min(columnWidth, 360) * 9 / 16 + 52 * textScale)
    }
    return CGSize(width: gridWidth, height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var x = bounds.minX
    for (view, slot) in zip(subviews, row.slots) {
      let width = width(of: slot)
      view.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                 proposal: ProposedViewSize(width: width, height: bounds.height))
      x += width + AdaptiveFeedLayout.gap
    }
  }
}

struct AdaptiveVideoGrid: View {
  let videos: [Video]
  @Bindable var store: Store
  let featured: Bool
  let onRecommendationFeedback: ((Video, Int) -> Void)?
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.feedScrollProxy) private var proxy
  @Environment(\.feedReadingMemory) private var memory
  @AppStorage("feedCardWidth") private var stored = -1.0
  @AppStorage("mobileHomeColumns") private var legacy = 0
  @AppStorage("feedFeatureCards") private var mixed = true
  @ScaledMetric(relativeTo: .subheadline) private var fontScale: CGFloat = 1
  @State private var width: CGFloat = 0
  @State private var start: Double?
  @State private var pinnedColumns: Int?
  @State private var anchor: ReadingAnchor?
  @State private var alignment: Task<Void, Never>?
  @State private var pinchTaps = FeedPinchTapGuard()
  @State private var measurements = GridMeasurements()
  @State private var namespace = UUID()

  private var storedTarget: Double {
    AdaptiveFeedLayout.target(stored < 0 ? AdaptiveFeedLayout.migratedWidth(columns: legacy) : stored)
  }

  private func columns(for target: Double, previous: Int? = nil) -> Int {
    AdaptiveFeedLayout.columns(width: width, target: target * max(1, fontScale),
                               accessibility: textSize.isAccessibilitySize, previous: previous)
  }

  private func rows(for columns: Int) -> [AdaptiveFeedLayout.Row] {
    AdaptiveFeedLayout.rows(itemCount: videos.count, columns: columns, featured: mixed && featured,
                            batch: videos.first?.bvid ?? "")
  }

  var body: some View {
    let columns = pinnedColumns ?? columns(for: storedTarget)
    let rows = rows(for: columns)
    let gap = AdaptiveFeedLayout.gap
    let unit = max(1, (width - gap * CGFloat(columns - 1)) / CGFloat(columns))
    LazyVStack(alignment: .leading, spacing: 10) {
      ForEach(rows, id: \.start) { row in
        FeedShelf(row: row, columnWidth: unit, gridWidth: width, textScale: fontScale) {
          ForEach(row.slots, id: \.index) { slot in
            card(videos[slot.index], feature: slot.featured)
          }
        }
        .id(FeedRowKey(grid: namespace, firstVideo: videos[row.start].bvid))
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(GridMarker(measurements: measurements, video: nil))
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _, nextWidth in
      guard nextWidth > 0, width != nextWidth else { return }
      let saved = width > 0 ? measurements.capture(point: nil, videos: videos) : nil
      width = nextWidth
      pinnedColumns = nil
      if let saved { restore(saved, columns: self.columns(for: storedTarget)) }
    }
    .onAppear { if stored < 0 { stored = AdaptiveFeedLayout.migratedWidth(columns: legacy) } }
    .onDisappear { alignment?.cancel() }
    .simultaneousGesture(MagnifyGesture().onChanged { value in
      pinchTaps.notePinch()
      if start == nil {
        alignment?.cancel()
        anchor = measurements.capture(point: value.startLocation, videos: videos)
        start = storedTarget
      }
      let target = AdaptiveFeedLayout.pinchWidth(start: start ?? storedTarget, magnification: value.magnification)
      let next = self.columns(for: target, previous: pinnedColumns ?? columns)
      if next != columns, let anchor { restore(anchor, columns: next) }
      pinnedColumns = next
    }.onEnded { value in
      guard let start else { return }
      let target = AdaptiveFeedLayout.pinchWidth(start: start, magnification: value.magnification)
      stored = target
      self.start = nil
      pinnedColumns = nil
      pinchTaps.notePinch()
      if let anchor { restore(anchor, columns: self.columns(for: target)) }
      self.anchor = nil
    })
  }

  private func card(_ video: Video, feature: Bool) -> some View {
    // A separate context-menu preview can intercept taps on its own menu items.
    Menu {
      if let onRecommendationFeedback {
        Button("不感兴趣", systemImage: "hand.thumbsdown") { onRecommendationFeedback(video, 1) }
        Button("不想看此 UP 主", systemImage: "person.slash") { onRecommendationFeedback(video, 4) }
      }
      Button("播放", systemImage: "play") { store.open(video.bvid) }
      Button("复制链接", systemImage: "link") { UIPasteboard.general.string = "https://www.bilibili.com/video/" + video.bvid }
      Button("稍后再看", systemImage: "text.badge.plus") { Task { await addLater(video, store: store) } }
      if let url = URL(string: "https://www.bilibili.com/video/" + video.bvid) { Link("在官网打开", destination: url) }
    } label: {
      if feature {
        VStack(alignment: .leading, spacing: 4) {
          Text(video.title).font(.headline).lineLimit(2)
          HStack(spacing: 6) {
            Text(video.author).lineLimit(1)
            Spacer(minLength: 0)
            Label(compactCount(video.views), systemImage: "play.fill").lineLimit(1)
          }.font(.caption)
        }
        .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .foregroundStyle(.white)
        .background {
          Thumbnail(url: video.cover)
            .overlay(LinearGradient(colors: [.clear, .black.opacity(0.18), .black.opacity(0.86)],
                                    startPoint: .top, endPoint: .bottom))
        }.clipShape(.rect(cornerRadius: AppMetrics.mediaRadius)).contentShape(.rect)
      } else {
        MobileVideoCard(video: video)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).contentShape(.rect)
      }
    } primaryAction: {
      if pinchTaps.allowsTap(isPinching: start != nil) { store.open(video.bvid) }
    }
    .menuIndicator(.hidden)
    .buttonStyle(InterfacePressStyle())
    .background(GridMarker(measurements: measurements, video: video.bvid))
    .accessibilityIdentifier("video-card-" + video.bvid)
  }

  private func restore(_ anchor: ReadingAnchor, columns: Int) {
    alignment?.cancel()
    guard let index = videos.firstIndex(where: { $0.bvid == anchor.video })
      ?? videos.firstIndex(where: { $0.bvid == anchor.successor }) else { return }
    let id = videos[index].bvid
    let fraction = id == anchor.video ? anchor.viewportFraction : 0
    let rows = rows(for: columns)
    guard let row = rows.first(where: { ($0.start..<($0.start + $0.count)).contains(index) }) else { return }
    let rowID = FeedRowKey(grid: namespace, firstVideo: videos[row.start].bvid)
    alignment = Task { @MainActor in
      // Wait for the lazy stack to realize its new rows and settle estimated heights.
      for attempt in 0..<5 {
        do { try await Task.sleep(for: .milliseconds(24)) } catch { return }
        if let offset = measurements.align(id: id, fraction: fraction) {
          memory?.offset = offset
          if attempt >= 2 { break }
        } else if attempt == 0 || attempt == 2 {
          proxy?.scrollTo(rowID, anchor: .center)
        }
      }
    }
  }
}
