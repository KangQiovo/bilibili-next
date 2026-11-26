import ImageIO
import SwiftUI

let biliPink = Color(red: 0.86, green: 0.24, blue: 0.43)
extension View {
  func appGlass(_ radius: CGFloat = AppMetrics.panelRadius) -> some View {
    padding(12).background(.regularMaterial, in: .rect(cornerRadius: radius))
  }
}
struct Thumbnail: View {
  let url: String
  var mode: ContentMode = .fill
  var placeholder = "play.rectangle"
  @State private var image: CGImage?
  var body: some View {
    GeometryReader { geometry in
      Group {
        if let image {
          Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: mode)
        } else {
          Rectangle().fill(.quaternary).overlay {
            Image(systemName: placeholder).foregroundStyle(.secondary)
          }
        }
      }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
    }.task(id: url) {
      image = nil
      guard let target = BiliImageURL.parse(url),
        let result = try? await ThumbnailCache.shared.thumbnail(target), !Task.isCancelled
      else { return }
      image = result
    }
  }
}
struct MobileVideoCard: View {
  let video: Video
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Thumbnail(url: video.cover).aspectRatio(16 / 9, contentMode: .fit).clipShape(
        .rect(cornerRadius: AppMetrics.mediaRadius)
      )
      .overlay(alignment: .bottom) {
        HStack {
          Label(compactCount(video.views), systemImage: "play.fill")
            .accessibilityLabel("\(compactCount(video.views)) 次播放")
          Spacer(minLength: 4)
          Text(clock(Double(video.duration))).monospacedDigit()
        }.font(.caption2).foregroundStyle(.white).padding(7)
          .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
          .clipShape(.rect(cornerRadius: AppMetrics.mediaRadius))
      }
      Text(video.title).font(.subheadline.weight(.medium)).lineLimit(2)
        .frame(maxWidth: .infinity, alignment: .leading)
      Text(video.author).lineLimit(1).font(.caption).foregroundStyle(.secondary)
      if let date = video.publishedAt {
        Text(date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits)))
          .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
          .accessibilityLabel("投稿日期：" + date.formatted(.dateTime.year().month().day()))
      }
    }.padding(UIDevice.current.userInterfaceIdiom == .pad ? 8 : 0)
      .background {
        if UIDevice.current.userInterfaceIdiom == .pad {
          RoundedRectangle(cornerRadius: AppMetrics.panelRadius).fill(.regularMaterial)
        }
      }.contentShape(Rectangle())
  }
}
func clock(_ raw: Double) -> String {
  let s = raw.isFinite ? Int(max(0, raw)) : 0
  return s >= 3600
    ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    : String(format: "%d:%02d", s / 60, s % 60)
}
struct MobileError: View {
  let text: String
  var retry: (() -> Void)? = nil
  var body: some View {
    VStack(spacing: 12) {
      Label(text, systemImage: "exclamationmark.circle").font(.callout).textSelection(.enabled)
      if let retry { Button("重试", action: retry).buttonStyle(.appGlassButton) }
    }.frame(maxWidth: .infinity).padding(20).background(
      .regularMaterial, in: .rect(cornerRadius: AppMetrics.panelRadius))
  }
}
@MainActor @Observable final class VideoListModel {
  let scroll = BrowsePosition()
  var returnRevision = 0
  var items: [Video] = []
  var loading = false
  var hasMore = true
  var error: String?
  private var page = 0
  private var generation = UUID()
  private(set) var loadedAt: Date?
  func load(reset: Bool = false, loader: @MainActor (Int) async throws -> [Video]) async {
    if reset {
      generation = UUID()
      loading = false
      hasMore = true
    }
    guard !loading, hasMore else { return }
    let token = generation
    let next = reset ? 1 : page + 1
    loading = true
    error = nil
    defer { if token == generation { loading = false } }
    do {
      let rows = try await loader(next)
      try Task.checkCancellation()
      guard token == generation else { return }
      let unique = Video.deduplicated(rows, excluding: reset ? [] : Set(items.map(\.bvid)))
      if !reset && unique.isEmpty && !rows.isEmpty {
        error = "本页没有新内容，可重新刷新"
        hasMore = false
        return
      }
      items = reset ? unique : items + unique
      if reset { loadedAt = Date(); scroll.reset() }
      page = next
      hasMore = !rows.isEmpty
    } catch {
      if token == generation && !(error is CancellationError) {
        self.error = error.localizedDescription
      }
    }
  }
}
struct MobileVideoGrid: View {
  let videos: [Video]
  @Bindable var store: Store
  var featured = false
  var onRecommendationFeedback: ((Video, Int) -> Void)? = nil
  var body: some View {
    AdaptiveVideoGrid(videos: videos, store: store, featured: featured,
                      onRecommendationFeedback: onRecommendationFeedback)
  }
}
@MainActor func addLater(_ video: Video, store: Store) async {
  guard store.account != nil else {
    store.login()
    return
  }
  do {
    let aid: Int
    if let known = video.aid {
      aid = known
    } else {
      aid = try await store.api.detail(video.bvid).aid
    }
    _ = try await store.api.post("/x/v2/history/toview/add", ["aid": String(aid)])
    store.message = "已加入稍后再看"
  } catch { store.message = error.localizedDescription }
}
struct MobileVideoList: View {
  @Environment(\.isHomeFeed) private var isHomeFeed
  @Environment(\.insideMobilePlayer) private var insidePlayer
  var featured: Bool
  let title: String
  var refreshOnReturn: Bool
  var showsNavigationTitle: Bool
  @Bindable var store: Store
  let loader: @MainActor (Int) async throws -> [Video]
  @State private var model: VideoListModel
  @State private var pulling = false
  @AppStorage("autoLoadMore") private var autoLoadMore = true
  @AppStorage("recommendationBlockedKeywords") private var blockedKeywords = ""
  init(
    title: String, store: Store, model: VideoListModel? = nil, refreshOnReturn: Bool = false,
    showsNavigationTitle: Bool = true, featured: Bool = false,
    loader: @escaping @MainActor (Int) async throws -> [Video]
  ) {
    self.title = title
    self.refreshOnReturn = refreshOnReturn
    self.showsNavigationTitle = showsNavigationTitle
    self.featured = featured
    self.store = store
    self.loader = loader
    _model = State(initialValue: model ?? VideoListModel())
  }
  var body: some View {
    let visibleItems = refreshOnReturn ? model.items.excludingRecommendationKeywords(blockedKeywords) : model.items
    ScrollView {
      LazyVStack(spacing: 20) {
        MobileVideoGrid(videos: visibleItems, store: store, featured: featured,
          onRecommendationFeedback: refreshOnReturn ? { video, reason in
            Task { await recommendationFeedback(video, reason: reason) }
          } : nil)
        if model.loading && !pulling { ProgressView("正在加载").padding() }
        if let error = model.error {
          MobileError(text: error) {
            Task { await model.load(reset: model.items.isEmpty || !model.hasMore, loader: loader) }
          }
        }
        if visibleItems.isEmpty && !model.loading && model.error == nil {
          ContentUnavailableView(model.items.isEmpty ? "暂无内容" : "当前推荐均已被关键词过滤",
                                 systemImage: "play.rectangle")
        }
        if model.loadedAt != nil && model.hasMore && !model.loading && model.error == nil {
          Button("加载更多") { Task { await model.load(loader: loader) } }.buttonStyle(.appGlassButton).padding()
            .onAppear { if autoLoadMore && !visibleItems.isEmpty { Task { await model.load(loader: loader) } } }
        }
      }.padding(16).background {
        MobileFeedPull(respectsPreference: isHomeFeed, pulling: $pulling) {
          await model.load(reset: true, loader: loader)
        }
      }
    }.contentMargins(.top, isHomeFeed ? 8 : 0, for: .scrollContent)
      .scrollClipDisabled(isHomeFeed)
      .scrollBounceBehavior(.always, axes: .vertical)
      .modifier(MobileRefreshIndicator(pulling: pulling))
      .modifier(FeedScrollReader())
      .environment(\.feedReadingMemory, model.scroll)
      .modifier(RememberedScroll(memory: model.scroll, tracking: (insidePlayer || !store.showPlayer) && !model.loading))
      .accessibilityIdentifier("browse-list")
      .modifier(BrowseNavigationTitle(title: title, enabled: showsNavigationTitle))
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button { Task { await model.load(reset: true, loader: loader) } } label: {
            Image(systemName: "arrow.clockwise")
              .frame(width: AppMetrics.controlHeight, height: AppMetrics.controlHeight)
              .contentShape(.rect)
          }.buttonStyle(.plain)
            .disabled(model.loading).accessibilityLabel("刷新列表")
        }
      }
      .task(id: store.homeReturnRevision) {
        let refresh = refreshOnReturn && store.isRecommendedVisible && !store.showPlayer
          && UserDefaults.standard.bool(forKey: "refreshHomeOnReturn")
          && model.returnRevision != store.homeReturnRevision
        model.returnRevision = store.homeReturnRevision
        if model.loadedAt == nil || refresh { await model.load(reset: true, loader: loader) }
      }
  }
  private func recommendationFeedback(_ video: Video, reason: Int) async {
    guard store.account != nil else { store.login(); return }
    let auth = store.api.authenticationGeneration
    do {
      let aid: Int
      if let known = video.aid, known > 0 { aid = known }
      else { aid = try await store.api.detail(video.bvid).aid }
      var owner = video.ownerID ?? 0
      if reason == 4 && owner <= 0 { owner = try await store.api.detail(video.bvid).ownerID }
      try await store.api.prepareVideoInteraction()
      guard auth == store.api.authenticationGeneration, !Task.isCancelled else { return }
      _ = try await store.api.post("/x/web-interface/feedback/dislike", [
        "app_id": "100", "platform": "5", "from_spmid": "", "spmid": "333.1007.0.0",
        "goto": "av", "id": String(aid), "mid": String(owner),
        "track_id": video.recommendationTrackID ?? "", "feedback_page": "1", "reason_id": String(reason),
      ])
      guard auth == store.api.authenticationGeneration, !Task.isCancelled else { return }
      model.items.removeAll { $0.bvid == video.bvid || (reason == 4 && owner > 0 && $0.ownerID == owner) }
      store.message = "已提交推荐反馈"
    } catch {
      if auth == store.api.authenticationGeneration && !Task.isCancelled { store.message = error.localizedDescription }
    }
  }
}
struct MobileFeedPull: View {
  var respectsPreference = true
  @AppStorage("homePullToRefresh") private var enabled = true
  @Binding var pulling: Bool
  let refresh: @MainActor () async -> Void

  var body: some View {
    if !respectsPreference {
      MobileRefreshControl(refresh: refresh)
    } else if enabled {
      MobileRefreshControl(indicatorInFeed: true) {
        pulling = true
        defer { pulling = false }
        await refresh()
      }
    }
  }
}

/// The feed owns the native spinner's row so changes to a SwiftUI scroll view's
/// internal refresh control cannot remove it while a network request is in flight.
struct MobileRefreshIndicator: ViewModifier {
  let pulling: Bool
  func body(content: Content) -> some View {
    content.safeAreaInset(edge: .top, spacing: 0) {
      if pulling {
        NativeFeedSpinner().frame(maxWidth: .infinity).frame(height: 44)
      }
    }
  }

  private struct NativeFeedSpinner: UIViewRepresentable {
    func makeUIView(context: Context) -> UIActivityIndicatorView {
      let indicator = UIActivityIndicatorView(style: .medium)
      indicator.isAccessibilityElement = true
      indicator.accessibilityLabel = "正在刷新"
      indicator.accessibilityIdentifier = "feed-pull-refresh-indicator"
      indicator.startAnimating()
      return indicator
    }
    func updateUIView(_ indicator: UIActivityIndicatorView, context: Context) {}
  }
}

/// Keep the native refresh control attached to the actual scroll view, including
/// the tablet layout where the navigation bar is hidden.
@MainActor private struct MobileRefreshControl: UIViewRepresentable {
  var indicatorInFeed = false
  var refresh: @MainActor () async -> Void
  func makeCoordinator() -> Coordinator { Coordinator(indicatorInFeed: indicatorInFeed, refresh: refresh) }
  func makeUIView(context: Context) -> Probe {
    let view = Probe()
    view.isUserInteractionEnabled = false
    view.coordinator = context.coordinator
    return view
  }
  func updateUIView(_ view: Probe, context: Context) {
    context.coordinator.refresh = refresh
    context.coordinator.attach(to: view)
  }
  static func dismantleUIView(_ view: Probe, coordinator: Coordinator) { coordinator.detach() }
  final class Probe: UIView {
    weak var coordinator: Coordinator?
    override func didMoveToWindow() { super.didMoveToWindow(); coordinator?.attach(to: self) }
    override func didMoveToSuperview() { super.didMoveToSuperview(); coordinator?.attach(to: self) }
  }
  @MainActor final class Coordinator: NSObject {
    var refresh: @MainActor () async -> Void
    private weak var scroll: UIScrollView?
    private let indicatorInFeed: Bool
    private let control = UIRefreshControl()
    private var task: Task<Void, Never>?
    private var armed = false
    private var refreshedDuringDrag = false
    init(indicatorInFeed: Bool, refresh: @escaping @MainActor () async -> Void) {
      self.refresh = refresh
      self.indicatorInFeed = indicatorInFeed
      super.init()
      control.addTarget(self, action: #selector(pulled), for: .valueChanged)
    }
    func attach(to view: UIView) {
      var ancestor = view.superview
      while let current = ancestor {
        if let target = current as? UIScrollView {
          if scroll !== target {
            detach()
            scroll = target
            target.alwaysBounceVertical = true
            target.refreshControl = control
            target.panGestureRecognizer.addTarget(self, action: #selector(dragged(_:)))
          }
          return
        }
        ancestor = current.superview
      }
    }
    func detach() {
      task?.cancel(); task = nil
      armed = false
      refreshedDuringDrag = false
      control.endRefreshing()
      scroll?.panGestureRecognizer.removeTarget(self, action: #selector(dragged(_:)))
      if scroll?.refreshControl === control { scroll?.refreshControl = nil }
      scroll = nil
    }
    // Hidden-navigation layouts can bounce without sending valueChanged on
    // current iPadOS. Observe the existing pan without replacing its delegate.
    @objc private func dragged(_ gesture: UIPanGestureRecognizer) {
      guard let scroll else { return }
      let reachedThreshold = -(scroll.contentOffset.y + scroll.adjustedContentInset.top) >= 90
      switch gesture.state {
      case .began:
        refreshedDuringDrag = false
        armed = reachedThreshold
      case .changed:
        armed = reachedThreshold
      case .ended:
        // UIKit may already be springing back when it delivers the end event.
        let shouldRefresh = armed || reachedThreshold
        armed = false
        guard shouldRefresh && !refreshedDuringDrag else {
          if task == nil { control.endRefreshing() }
          return
        }
        if !indicatorInFeed && !control.isRefreshing { control.beginRefreshing() }
        pulled()
      case .cancelled, .failed:
        armed = false
        if task == nil { control.endRefreshing() }
      default:
        armed = false
      }
    }
    @objc private func pulled() {
      guard task == nil else { return }
      // UIKit can signal more than once while the finger is down, and the pan
      // fallback can also fire on release. One gesture gets one refresh even
      // when its request finishes before the user lifts their finger.
      if let state = scroll?.panGestureRecognizer.state,
         state == .began || state == .changed || state == .ended {
        guard !refreshedDuringDrag else { return }
        refreshedDuringDrag = true
      }
      if indicatorInFeed {
        control.tintColor = .clear
        control.endRefreshing()
      }
      task = Task { [weak self] in
        guard let self else { return }
        await refresh()
        guard !Task.isCancelled else { return }
        control.endRefreshing()
        if indicatorInFeed { control.tintColor = nil }
        task = nil
      }
    }
  }
}
private struct BrowseNavigationTitle: ViewModifier {
  let title: String
  let enabled: Bool
  func body(content: Content) -> some View {
    if enabled { content.navigationTitle(title).navigationBarTitleDisplayMode(.inline) }
    else { content }
  }
}
@MainActor final class MobileHomeFeeds {
  private var models: [String: VideoListModel] = [:]
  private var order: [String] = []
  func model(for key: String) -> VideoListModel {
    order.removeAll { $0 == key }
    order.append(key)
    if let model = models[key] { return model }
    let model = VideoListModel()
    models[key] = model
    while order.count > 8 { models.removeValue(forKey: order.removeFirst()) }
    return model
  }
}
struct MobileRoot: View {
  @Bindable var store: Store
  @State private var windowSize = CGSize.zero
  @State private var selectedTab = BrowsePreferences().resolvedStart.phoneTab
  @State private var initialLibraryPage: StartPage? = BrowsePreferences().resolvedStart.isLibrary ? BrowsePreferences().resolvedStart : nil
  private var navigation = NavigationCustomization()
  @AppStorage("appearance") private var appearance = "system"
  var body: some View {
    GeometryReader { geometry in
      let tablet = UIDevice.current.userInterfaceIdiom == .pad
      let size = windowSize == .zero ? geometry.size : windowSize
      let columns = AdaptiveNavigationLayout.usesColumns(width: size.width, height: size.height, isTablet: tablet)
      let displaysPlayerColumn = columns && store.showPlayer && !store.conversationPresented
        && store.playerNavigation.showsVideoPage
      Group {
        if !store.credentialsRestored {
          ProgressView("恢复登录中").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if columns {
          MobileTabletRoot(store: store)
        } else {
          phoneTabs.modifier(MobilePlayerAccessory(store: store))
        }
      }
      .modifier(DuoToolbarOrientation(
        page: displaysPlayerColumn ? .playback : .other,
        immersive: displaysPlayerColumn && (store.playerNavigation.current?.isImmersive == true
          || store.playerNavigation.current?.expandsInlineVideo == true)))
      .modifier(MobileRootPresentation(store: store, columns: columns))
      .environment(\.columnNavigation, columns)
      .onChange(of: columns) { _, value in
        if !value {
          selectedTab = store.browseDestination.phoneTab
          initialLibraryPage = store.browseDestination.isLibrary ? store.browseDestination : nil
        }
      }
    }
    .background(MobileWindowSizeReader { windowSize = $0 })
    .background(SearchKeyboardControl().allowsHitTesting(false).accessibilityHidden(true))
    .tint(biliPink).preferredColorScheme(
      appearance == "system" ? nil : appearance == "dark" ? .dark : .light
    )
  }
  private func tabTitle(_ tab: Int) -> String {
    switch tab {
    case 0: "首页"
    case 1: "动态"
    case 2: "消息"
    case 3: "资料库"
    default: navigation.preferences.allows(.profile) ? "我的" : "设置"
    }
  }
  private func tabSymbol(_ tab: Int) -> String {
    switch tab {
    case 0: "house"
    case 1: "rectangle.stack"
    case 2: "bubble.left.and.bubble.right"
    case 3: "square.stack"
    default: navigation.preferences.allows(.profile) ? "person.crop.circle" : "gearshape"
    }
  }
  private var phoneTabs: some View {
    TabView(selection: $selectedTab) {
      ForEach(navigation.preferences.phoneTabs, id: \.self) { tab in
        Tab(tabTitle(tab), systemImage: tabSymbol(tab), value: tab) {
          NavigationStack {
            Group {
              switch tab {
              case 0:
                MobileHome(store: store)
              case 1: MobileDynamics(store: store)
              case 2: MobileInbox(store: store)
              case 3:
                MobileLibrary(store: store)
                  .navigationDestination(item: $initialLibraryPage) { MobileLibraryDestination(store: store, page: $0) }
              default:
                if navigation.preferences.allows(.profile) { MobileAccount(store: store) }
                else { MobileSettings(store: store) }
              }
            }.modifier(DuoToolbarOrientation())
          }
        }.badge(tab == 2 ? store.messageUnread.counts.total : 0)
      }
    }
    .onChange(of: navigation.preferences) {
      if !navigation.preferences.phoneTabs.contains(selectedTab) { selectedTab = navigation.preferences.resolvedStart.phoneTab }
      if let page = initialLibraryPage, !navigation.preferences.allows(page) { initialLibraryPage = nil }
      store.isRecommendedVisible = selectedTab == 0 && store.phoneHomeTab == 0
    }
    .onChange(of: selectedTab) { old, value in
      store.isRecommendedVisible = value == 0 && store.phoneHomeTab == 0
      store.browseDestination = value == 0 ? (store.phoneHomeTab == 0 ? .recommend : store.phoneHomeTab == 1 ? .popular : store.homeCatalogKind?.page ?? .regions) : value == 1 ? .dynamic : value == 2 ? .messages : value == 3 ? .history : .profile
      if old != 0 && value == 0 { store.homeReturnRevision += 1 }
    }
    .onAppear {
      store.isRecommendedVisible = selectedTab == 0 && store.phoneHomeTab == 0
      #if DEBUG
        if MobileUIFixture.enabled && ProcessInfo.processInfo.arguments.contains("--qa-inbox") {
          selectedTab = 2
        }
      #endif
    }

  }
}
private struct MobileRootPresentation: ViewModifier {
  @Bindable var store: Store
  let columns: Bool
  func body(content: Content) -> some View {
    content
      .fullScreenCover(item: Binding(get: { store.liveRoom }, set: { value in
        if value == nil { store.liveRoom?.stop() }
        store.liveRoom = value
      })) { model in
        CatalogLivePlayer(store: store, model: model)
          .modifier(DuoToolbarOrientation(page: .playback, immersive: model.fullscreen))
          .persistentSystemOverlays(model.fullscreen ? .hidden : .automatic)
      }
      .fullScreenCover(
        isPresented: Binding(
          get: {
            !columns && store.showPlayer
              && !store.conversationPresented
          },
          set: { if !columns && !store.conversationPresented && !$0 { store.returnFromPlayer() } }),
        onDismiss: { store.playback.saveCurrentProgress() }
      ) {
        MobilePlayerPage(store: store)
      }
      .sheet(
        isPresented: Binding(
          get: { store.showLogin && !store.showPlayer && !store.conversationPresented },
          set: { store.showLogin = $0 }),
        onDismiss: { store.closeLogin() }
      ) { MobileLogin(store: store) }
      .sheet(
        item: Binding(
          get: { store.showPlayer || store.conversationPresented ? nil : store.webTarget },
          set: { store.webTarget = $0 })
      ) { target in MobileWebPage(store: store, target: target) }
      .alert(
        "提示",
        isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })
      ) {
        Button("好", role: .cancel) { store.message = nil }
      } message: {
        Text(store.message ?? "")
      }
  }
}
/// Keep the native search drawer, clear action and submit handling. While
/// editing, its leading magnifier becomes a keyboard-only dismissal button.
private struct SearchKeyboardControl: UIViewRepresentable {
  final class Observer: UIView {
    private weak var field: UISearchTextField?
    private var previousView: UIView?
    private var previousMode: UITextField.ViewMode = .never
    private let button = UIButton(type: .system)

    override init(frame: CGRect) {
      super.init(frame: frame)
      button.setImage(UIImage(systemName: "keyboard.chevron.compact.down"), for: .normal)
      button.frame.size = CGSize(width: 44, height: 44)
      button.accessibilityLabel = "收起键盘"
      button.accessibilityIdentifier = "search-dismiss-keyboard"
      button.addAction(UIAction { [weak self] _ in self?.field?.resignFirstResponder() }, for: .touchUpInside)
      NotificationCenter.default.addObserver(self, selector: #selector(began), name: UITextField.textDidBeginEditingNotification, object: nil)
      NotificationCenter.default.addObserver(self, selector: #selector(ended), name: UITextField.textDidEndEditingNotification, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func began(_ note: Notification) {
      guard let search = note.object as? UISearchTextField, let scene = window?.windowScene,
            search.window?.windowScene === scene, search !== field else { return }
      restore()
      field = search
      previousView = search.leftView
      previousMode = search.leftViewMode
      search.leftView = button
      search.leftViewMode = .always
    }

    @objc private func ended(_ note: Notification) {
      if let search = note.object as? UISearchTextField, search === field { restore() }
    }

    func restore() {
      if let field, field.leftView === button {
        field.leftView = previousView
        field.leftViewMode = previousMode
      }
      field = nil
      previousView = nil
    }
  }

  func makeUIView(context: Context) -> Observer { Observer() }
  func updateUIView(_ view: Observer, context: Context) {}
  static func dismantleUIView(_ view: Observer, coordinator: ()) { view.restore() }
}

private struct MobileSearchField: ViewModifier {
  @Binding var text: String
  var enabled: Bool
  func body(content: Content) -> some View {
    if enabled {
      content.searchable(
        text: $text, placement: .navigationBarDrawer(displayMode: .always),
        prompt: "关键词、BV 号或视频链接")
    } else {
      content
    }
  }
}
struct MobileSearch: View {
  @Bindable var store: Store
  var initialQuery = ""
  var showsSearchField = true
  @State private var text = ""
  @State private var query = ""
  @State private var options = SearchOptions()
  @State private var history = UserDefaults.standard.stringArray(forKey: "searchHistory") ?? []
  @State private var suggestions: [String] = []
  @State private var filters = false
  @State private var users: [SearchUser] = []
  @State private var userPage = 0
  @State private var userBusy = false
  @State private var userMore = true
  @State private var userError: String?
  @State private var userGeneration = UUID()
  var body: some View {
    Group {
      if query.isEmpty {
        List {
          if !suggestions.isEmpty {
            Section("搜索联想") {
              ForEach(suggestions, id: \.self) { term in
                Button(term) { submit(term) }.foregroundStyle(.primary)
              }
            }
          }
          if !history.isEmpty {
            Section {
              ForEach(history, id: \.self) { term in
                Button(term) { submit(term) }.foregroundStyle(.primary)
              }
              Button("清空历史", role: .destructive) {
                history = []
                UserDefaults.standard.removeObject(forKey: "searchHistory")
              }
            } header: {
              Text("搜索历史")
            }
          }
          Section { Text("输入关键词、BV 号或视频链接").foregroundStyle(.secondary) }
        }
      } else if options.users {
        List {
          ForEach(users) { user in PersonResultRow(store: store, result: user) }
          if userBusy { ProgressView("正在搜索用户") }
          if users.isEmpty && !userBusy && userError == nil {
            ContentUnavailableView.search(text: query)
          }
          if let userError {
            MobileError(text: userError) { Task { await loadUsers(reset: users.isEmpty) } }
          }
          if userMore && !userBusy { Button("加载更多用户") { Task { await loadUsers() } } }
        }.task(id: "\(query):\(options)") { await loadUsers(reset: true) }
      } else {
        MobileVideoList(title: query, store: store) { page in
          try await store.api.search(query, page: page, options: options)
        }.id("\(query):\(options)")
      }
    }.task { if query.isEmpty && !initialQuery.isEmpty { submit(initialQuery) } }
      .navigationTitle("搜索")
      .modifier(MobileSearchField(text: $text, enabled: showsSearchField))
      .onSubmit(of: .search) { submit(text) }
      .onChange(of: text) { _, value in
        if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { query = "" }
      }
      .task(id: text) {
        suggestions = []
        guard !text.isEmpty else { return }
        do {
          try await Task.sleep(for: .milliseconds(250))
          let result = try await store.api.suggestions(text)
          try Task.checkCancellation()
          suggestions = result
        } catch {}
      }
      .toolbar {
        Button {
          filters = true
        } label: {
          Image(systemName: "line.3.horizontal.decrease")
        }.accessibilityLabel("搜索筛选")
      }
      .sheet(isPresented: $filters) {
        MobileSheetNavigationStack {
          Form {
            Picker("搜索类型", selection: $options.users) {
              Text("视频").tag(false)
              Text("用户").tag(true)
            }
            Picker("排序", selection: $options.order) {
              Text("综合").tag("totalrank")
              Text("最多播放").tag("click")
              Text("最新").tag("pubdate")
              Text("最多弹幕").tag("dm")
              Text("最多收藏").tag("stow")
            }
            Picker("时长", selection: $options.duration) {
              Text("全部").tag(0)
              Text("10分钟以下").tag(1)
              Text("10–30分钟").tag(2)
              Text("30–60分钟").tag(3)
              Text("60分钟以上").tag(4)
            }
            Picker("发布", selection: $options.days) {
              Text("全部").tag(0)
              Text("最近一天").tag(1)
              Text("最近一周").tag(7)
              Text("最近半年").tag(180)
            }
          }.navigationTitle("搜索筛选").toolbar { Button("完成", sheetSymbol: "checkmark") { filters = false } }
        }.presentationDetents([.medium, .large])
      }
  }
  private func submit(_ term: String) {
    let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !term.isEmpty else { return }
    if let bvid = videoID(term) {
      text = term
      store.open(bvid)
      return
    }
    text = term
    query = term
    history.removeAll { $0 == term }
    history.insert(term, at: 0)
    history = Array(history.prefix(30))
    UserDefaults.standard.set(history, forKey: "searchHistory")
  }
  private func loadUsers(reset: Bool = false) async {
    if reset {
      userGeneration = UUID()
      userBusy = false
      userPage = 0
      users = []
      userMore = true
    }
    guard !userBusy, userMore else { return }
    let token = userGeneration
    userBusy = true
    userError = nil
    let requested = query
    defer { if token == userGeneration { userBusy = false } }
    do {
      let rows = try await store.api.searchUsers(requested, page: userPage + 1)
      try Task.checkCancellation()
      guard requested == query, token == userGeneration else { return }
      var ids = Set(reset ? [] : users.map(\.id))
      let additions = rows.filter { ids.insert($0.id).inserted }
      users = reset ? additions : users + additions
      userPage += 1
      userMore = !rows.isEmpty
    } catch {
      if token == userGeneration && !(error is CancellationError) {
        userError = error.localizedDescription
      }
    }
  }
}

extension NavigationLink where Label == SwiftUI.Label<Text, Image> {
  init(_ title: String, systemImage: String, @ViewBuilder destination: () -> Destination) {
    self.init(destination: destination) { SwiftUI.Label(title, systemImage: systemImage) }
  }
}

func compactCount(_ count: Int) -> String {
  if count >= 100_000_000 { return String(format: "%.1f亿", Double(count) / 100_000_000) }
  if count >= 10_000 { return String(format: "%.1f万", Double(count) / 10_000) }
  return String(max(0, count))
}

private struct MobilePlayerAccessory: ViewModifier {
  @Bindable var store: Store
  func body(content: Content) -> some View {
    // Keep the native accessory mounted underneath presented sheets. Dismissing
    // a video no longer removes/reinserts the tab bar's glass material.
    if #available(iOS 26.1, *) {
      content.tabViewBottomAccessory(isEnabled: store.isPlaybackOpen) {
        MobileMiniPlayer(store: store)
      }
    } else {
      content.tabViewBottomAccessory { if store.isPlaybackOpen { MobileMiniPlayer(store: store) } }
    }
  }
}
