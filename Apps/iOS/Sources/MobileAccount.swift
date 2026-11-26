import PhotosUI
import SwiftUI
import WebKit

@MainActor final class WebSession {
  static let shared = WebSession()
  let dataStore = WKWebsiteDataStore.nonPersistent()
  func prepare(api: API) async {
    for (name, value) in api.cookies {
      var properties: [HTTPCookiePropertyKey: Any] = [
        .domain: ".bilibili.com", .path: "/", .name: name, .value: value, .secure: "TRUE",
      ]
      if name == "SESSDATA" { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
      if let cookie = HTTPCookie(properties: properties) {
        await dataStore.httpCookieStore.setCookie(cookie)
      }
    }
  }
  func reset() {
    dataStore.removeData(
      ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast,
      completionHandler: {})
  }
}
@MainActor @Observable final class MobileWebNavigation {
  weak var webView: WKWebView?
  var canGoBack = false
  var canGoForward = false
  func update(_ web: WKWebView) {
    canGoBack = web.canGoBack
    canGoForward = web.canGoForward
  }
}
struct MobileOfficialWeb: UIViewRepresentable {
  let target: WebTarget
  @Bindable var store: Store
  @Binding var error: String?
  @Binding var loading: Bool
  let navigation: MobileWebNavigation
  func makeCoordinator() -> Coordinator {
    Coordinator(store: store, error: $error, loading: $loading, navigation: navigation)
  }
  func makeUIView(context: Context) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = WebSession.shared.dataStore
    config.defaultWebpagePreferences.preferredContentMode = .desktop
    let web = WKWebView(frame: .zero, configuration: config)
    web.customUserAgent = API.userAgent
    web.navigationDelegate = context.coordinator
    web.allowsBackForwardNavigationGestures = true
    navigation.webView = web
    config.websiteDataStore.httpCookieStore.add(context.coordinator)
    context.coordinator.task = Task { @MainActor in
      await WebSession.shared.prepare(api: store.api)
      guard !Task.isCancelled else { return }
      web.load(URLRequest(url: target.url))
    }
    return web
  }
  func updateUIView(_ view: WKWebView, context: Context) {}
  static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
    coordinator.task?.cancel()
    view.stopLoading()
    view.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
    view.navigationDelegate = nil
  }
  @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
    let store: Store
    var generation: UUID
    @Binding var error: String?
    @Binding var loading: Bool
    var task: Task<Void, Never>?
    let navigation: MobileWebNavigation
    init(
      store: Store, error: Binding<String?>, loading: Binding<Bool>, navigation: MobileWebNavigation
    ) {
      self.navigation = navigation
      self.store = store
      generation = store.api.authenticationGeneration
      _error = error
      _loading = loading
    }
    func webView(
      _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
      decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
      guard let url = action.request.url else {
        decisionHandler(.cancel)
        return
      }
      if action.targetFrame?.isMainFrame == false && url.scheme == "https" {
        decisionHandler(.allow)
        return
      }
      if url.scheme == "about" {
        decisionHandler(.allow)
        return
      }
      guard url.scheme == "https", let host = url.host?.lowercased(),
        host == "bilibili.com" || host.hasSuffix(".bilibili.com") || host == "biligame.com"
          || host.hasSuffix(".biligame.com")
      else {
        if action.navigationType == .linkActivated {
          error = "这个链接无法在验证面板打开，可返回使用二维码登录。"
        }
        loading = false
        decisionHandler(.cancel)
        return
      }
      if action.targetFrame == nil {
        webView.load(action.request)
        decisionHandler(.cancel)
      } else {
        decisionHandler(.allow)
      }
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
      loading = true
      error = nil
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      loading = false
      self.navigation.update(webView)
      cookiesDidChange(in: webView.configuration.websiteDataStore.httpCookieStore)
    }
    func webView(
      _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
      withError failure: Error
    ) {
      if (failure as NSError).code != NSURLErrorCancelled {
        loading = false
        error = failure.localizedDescription
      }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError failure: Error)
    {
      if (failure as NSError).code != NSURLErrorCancelled {
        loading = false
        error = failure.localizedDescription
        self.navigation.update(webView)
      }
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
      self.navigation.update(webView)
    }
    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
      cookieStore.getAllCookies { [weak self] cookies in
        Task { @MainActor in
          guard let self, self.store.api.authenticationGeneration == self.generation else { return }
          let auth: Set<String> = [
            "SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5", "sid",
          ]
          var webCookies: [String: String] = [:]
          for cookie in cookies
          where (cookie.domain == ".bilibili.com" || cookie.domain == "bilibili.com")
            && (cookie.expiresDate.map { $0 > Date() } ?? true) {
            if auth.contains(cookie.name) { webCookies[cookie.name] = cookie.value }
            else if API.interactionCookieNames.contains(cookie.name) {
              self.store.api.cookies[cookie.name] = cookie.value
            }
          }
          // Cookie observers can fire while WebKit is still importing the session.
          guard webCookies["SESSDATA"] != nil, webCookies["bili_jct"] != nil,
            webCookies["DedeUserID"] != nil,
            webCookies != self.store.api.cookies.filter({ auth.contains($0.key) }) else { return }
          do {
            try self.store.api.saveWebLogin(webCookies)
            self.store.clearAccountRestorationMessage()
            self.generation = self.store.api.authenticationGeneration
            let savedGeneration = self.generation
            let mid = Int(webCookies["DedeUserID"]!)!
            self.store.account = Account(name: "已登录", mid: mid, face: "")
            self.store.actions.clear(); self.store.inbox.clear(); self.store.accountHistory.reset()
            self.store.historySync.reset(); self.store.favoriteRevision += 1
            if let profile = try? await self.store.api.nav(),
              self.store.api.authenticationGeneration == savedGeneration {
              self.store.account = profile
            }
            guard self.store.api.authenticationGeneration == savedGeneration else { return }
            self.store.loginCompletion = UUID()
          } catch { self.error = error.localizedDescription }
        }
      }
    }
  }
}
struct MobileWebPage: View {
  @Bindable var store: Store
  let target: WebTarget
  var closeTitle = "完成"
  @State private var error: String?
  @State private var navigation = MobileWebNavigation()
  @State private var loading = true
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    MobileSheetNavigationStack {
      VStack {
        if let error {
          MobileError(text: error) {
            self.error = nil
            navigation.webView?.reload()
          }
        }
        if loading { ProgressView("正在加载官方页面").padding(12) }
        MobileOfficialWeb(
          target: target, store: store, error: $error, loading: $loading, navigation: navigation)
      }.navigationTitle(target.title).navigationBarTitleDisplayMode(.inline).toolbar {
        ToolbarItem(placement: .topBarTrailing) { Button(closeTitle, sheetSymbol: "checkmark") { dismiss() } }
        ToolbarItemGroup(placement: .bottomBar) {
          Button {
            navigation.webView?.goBack()
          } label: {
            Image(systemName: "chevron.left")
          }
          .disabled(!navigation.canGoBack).accessibilityLabel("网页上一页")
          Button {
            navigation.webView?.goForward()
          } label: {
            Image(systemName: "chevron.right")
          }
          .disabled(!navigation.canGoForward).accessibilityLabel("网页下一页")
          Spacer()
          Button {
            navigation.webView?.reload()
          } label: {
            Image(systemName: "arrow.clockwise")
          }
          .accessibilityLabel("刷新网页")
        }
      }
    }
  }
}
struct MobileLogin: View {
  @Bindable var store: Store
  @State private var web = false
  @Environment(\.scenePhase) private var loginPhase
  @State private var saving = false
  @State private var saveMessage: String?
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    MobileSheetNavigationStack {
      ScrollView {
        VStack(spacing: 14) {
          Text("使用哔哩哔哩 App 扫码并确认。也可以保存二维码，在哔哩哔哩扫一扫中从相册选择。").font(.callout)
            .foregroundStyle(.secondary).multilineTextAlignment(.center)
          ZStack {
            RoundedRectangle(cornerRadius: AppMetrics.panelRadius).fill(.white)
            if let image = store.qrImage {
              Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit()
                .padding(16).opacity(store.loginExpired ? 0.15 : 1)
            } else if !store.loginExpired { ProgressView() }
            if store.loginExpired { Button("刷新二维码") { store.refreshQR() }.buttonStyle(.appGlassButton) }
          }.frame(width: 220, height: 220).accessibilityIdentifier("login-qr")
          Text(store.loginStatus).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            .accessibilityIdentifier("login-status")
          Button(saving ? "正在保存…" : "保存二维码到相册") { Task { await saveQR() } }
            .buttonStyle(.appGlassProminent).disabled(store.qrImage == nil || store.loginExpired || saving)
          if let saveMessage { Text(saveMessage).font(.caption).foregroundStyle(.secondary) }
          Text("登录信息仅保存在本机钥匙串。取消后保留原登录。").font(.caption).foregroundStyle(.secondary)
          DisclosureGroup("其他登录方式") {
            VStack(spacing: 12) {
              Button("使用网页登录") { store.closeLogin(); web = true }.buttonStyle(.appGlassButton)
              Text("网页登录使用网页投币通道；如遇非法访问，请使用上方扫码登录获取客户端授权。")
                .font(.caption).foregroundStyle(.secondary)
            }.padding(.top, 12)
          }
        }.padding(24)
      }.navigationTitle("登录").navigationBarTitleDisplayMode(.inline).toolbar {
        Button("关闭", sheetSymbol: "xmark") { dismiss() }
      }
      .sheet(isPresented: $web, onDismiss: {
        if !store.loginExpired && store.qrImage == nil { store.refreshQR() }
      }) {
        MobileWebPage(store: store,
          target: WebTarget(url: URL(string: "https://passport.bilibili.com/login")!, title: "官方登录"))
      }
      .onChange(of: store.loginCompletion) { dismiss() }
      .onChange(of: loginPhase) { _, phase in
        guard !web else { return }
        if phase == .active { store.resumeLogin() } else { store.pauseLogin() }
      }
    }
  }
  private func saveQR() async {
    guard let image = store.qrImage, !store.loginExpired, !saving else { return }
    saving = true; saveMessage = nil
    defer { saving = false }
    let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
    guard status == .authorized || status == .limited else {
      saveMessage = "未获得相册添加权限。可以截图保存，或在系统设置中允许添加照片。"
      return
    }
    // Include the QR quiet zone in the saved image, just as in the on-screen card.
    let qr = UIImage(cgImage: image)
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: qr.size.width + 64, height: qr.size.height + 64))
    let framed = renderer.image { context in
      UIColor.white.setFill(); context.fill(CGRect(origin: .zero, size: CGSize(width: qr.size.width + 64, height: qr.size.height + 64)))
      context.cgContext.interpolationQuality = .none
      qr.draw(at: CGPoint(x: 32, y: 32))
    }
    do {
      try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.creationRequestForAsset(from: framed) }
      saveMessage = "已保存。请在二维码过期前，用哔哩哔哩扫一扫选择这张图片。"
    } catch { saveMessage = error.localizedDescription }
  }
}
struct MobileAccount: View {
  @Bindable var store: Store
  private var navigation = NavigationCustomization()
  var body: some View {
    List {
      Section {
        if let account = store.account {
          CreatorBadge(store: store, mid: account.mid, name: account.name, avatar: account.face, size: 58)
            .padding(.vertical, 8)
        } else {
          Button {
            store.login()
          } label: {
            Label(store.restoring ? "恢复登录中" : "登录哔哩哔哩", systemImage: "person.crop.circle")
          }.disabled(store.restoring)
        }
      }
      if let message = store.accountRestoreMessage {
        Section {
          Text(message).font(.footnote).foregroundStyle(.secondary)
          if store.accountNeedsRetry {
            Button("重试登录状态检查") { Task { await store.refreshAccount() } }
              .accessibilityIdentifier("retry-account-restoration")
          }
        }
      }
      if navigation.preferences.visible.contains(where: \.isLibrary) {
        Section("我的资料库") { MobileLibraryLinks(store: store) }
      }
      Section {
        NavigationLink("设置", systemImage: "gearshape") { MobileSettings(store: store) }
        if store.account != nil {
          Button("账户信息") {
            store.webTarget = WebTarget(
              url: URL(string: "https://account.bilibili.com/account/home")!, title: "账户信息")
          }
        }
      }
      Section("官方服务") {
        Link("番剧", destination: URL(string: "https://www.bilibili.com/anime/")!)
        Link("直播", destination: URL(string: "https://live.bilibili.com/")!)
        Link("创作中心", destination: URL(string: "https://member.bilibili.com/platform/home")!)
      }
      if store.account != nil {
        Section {
          Button("重新登录") { store.login() }
          Button("退出登录", role: .destructive) { store.logout() }
        }
      }
    }.navigationTitle("我的")
  }
}
struct MobileLibrary: View {
  @Bindable var store: Store
  var body: some View {
    List { Section { MobileLibraryLinks(store: store) } }.navigationTitle("资料库")
  }
}
struct MobileLibraryLinks: View {
  @Bindable var store: Store
  private var navigation = NavigationCustomization()
  var body: some View {
    ForEach(navigation.preferences.visible.filter(\.isLibrary)) { page in
      NavigationLink { MobileLibraryDestination(store: store, page: page) } label: {
        Label(page.title, systemImage: page.symbol)
      }.accessibilityIdentifier("library-\(page.rawValue)")
    }
  }
}
struct MobileLibraryDestination: View {
  @Bindable var store: Store
  let page: StartPage
  var body: some View {
    switch page {
    case .history: MobileHistory(store: store)
    case .favorites: MobileFavorites(store: store)
    case .downloads: MobileDownloadsPage(store: store)
    case .later:
      MobileVideoList(title: "稍后再看", store: store) { page in
        page == 1 ? try await store.api.later() : []
      }
    default: MobileAccount(store: store)
    }
  }
}
struct MobileFavorites: View {
  @Bindable var store: Store
  @State private var folders: [FavoriteFolder] = []
  @State private var error: String?
  @State private var loading = false
  @State private var generation = UUID()
  var body: some View {
    List {
      if store.account == nil { Button("登录后查看收藏") { store.login() } }
      ForEach(folders) { folder in
        NavigationLink {
          MobileVideoList(title: folder.title, store: store) { page in
            try await store.api.favorites(folder.id, page: page)
          }
        } label: {
          Label {
            HStack {
              VStack(alignment: .leading, spacing: 4) {
                Text(folder.title)
                Text(folder.isPrivate ? "私密" : "公开").font(.caption).foregroundStyle(.secondary)
              }
              Spacer()
              Text("\(folder.count)").foregroundStyle(.secondary)
            }
          } icon: {
            Image(systemName: folder.isPrivate ? "lock" : "folder")
          }
        }
      }
      if loading { ProgressView("正在加载收藏夹") }
      if store.account != nil && folders.isEmpty && !loading && error == nil {
        ContentUnavailableView(
          "还没有收藏夹", systemImage: "folder",
          description: Text("可以在视频的收藏面板中新建收藏夹。"))
      }
      if let error { MobileError(text: error) { Task { await load() } } }
    }.navigationTitle("收藏").task(id: store.account?.mid) { await load() }.refreshable {
      await load()
    }.task(id: store.favoriteRevision) { if store.favoriteRevision > 0 { await load() } }
  }
  private func load() async {
    generation = UUID()
    let token = generation
    guard let account = store.account else {
      loading = false
      folders = []
      error = nil
      return
    }
    loading = true
    error = nil
    let owner = store.api.authenticationGeneration
    defer { if token == generation { loading = false } }
    do {
      let result = try await store.api.favoriteFolders(account.mid)
      try Task.checkCancellation()
      guard token == generation, owner == store.api.authenticationGeneration else { return }
      folders = result
    } catch {
      if token == generation && owner == store.api.authenticationGeneration
        && !(error is CancellationError)
      {
        self.error = error.localizedDescription
      }
    }
  }
}
struct MobileHistory: View {
  @Bindable var store: Store
  @State private var local = false
  @State private var query = ""
  @State private var unfinishedOnly = false
  @State private var removal: AccountHistoryEntry?
  private var rows: [AccountHistoryEntry] {
    AccountHistoryEntry.merged(
      remote: local ? [] : store.accountHistory.items, local: store.history, accountID: store.owner)
      .filter { $0.matches(query: query, unfinishedOnly: unfinishedOnly) }
  }
  var body: some View {
    List {
      Picker("来源", selection: $local) {
        Text("账号与本机").tag(false)
        Text("仅本机").tag(true)
      }.pickerStyle(.segmented)
      Toggle("只看未看完", isOn: $unfinishedOnly)
      ForEach(rows) { entry in
        Button {
          store.open(entry.video.bvid, initialCID: entry.cid > 0 ? entry.cid : nil)
        } label: {
          HStack(spacing: 12) {
            Thumbnail(url: entry.video.cover).frame(width: 120, height: 68).clipShape(
              .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 7) {
              Text(entry.video.title).lineLimit(2)
              Text((entry.isLocal ? "本机 | " : "账号 | ") + entry.progressLabel)
                .font(.caption).foregroundStyle(.secondary)
            }
          }
        }.buttonStyle(.plain)
          .swipeActions {
            if local { Button("移除本机记录", systemImage: "trash") { removal = entry }.tint(.red) }
          }
      }
      if !local {
        if store.accountHistory.loading { ProgressView() }
        if let error = store.accountHistory.error {
          MobileError(text: error) {
            Task { await store.accountHistory.load(api: store.api, refresh: true) }
          }
        }
        if store.accountHistory.hasMore && !store.accountHistory.loading && store.api.signedIn {
          Button("加载更多记录") { Task { await store.accountHistory.load(api: store.api) } }
        }
      }
      if rows.isEmpty
        && (local || (!store.accountHistory.loading && store.accountHistory.error == nil))
      {
        ContentUnavailableView(
          "暂无观看记录", systemImage: "clock",
          description: Text("播放过的视频会显示在这里。"))
      }
    }.navigationTitle("观看记录")
      .searchable(text: $query, prompt: "标题、UP 主或 BV 号")
      .confirmationDialog("移除这条本机观看记录？", isPresented: Binding(
        get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal) { entry in
          Button("移除本机记录", role: .destructive) {
            store.history.removeAll { $0.video.bvid == entry.video.bvid &&
              ($0.accountID == nil || $0.accountID == "guest" || $0.accountID == store.owner) }
            if let data = try? JSONEncoder().encode(store.history) {
              UserDefaults.standard.set(data, forKey: "history")
            }
          }
        }.task(id: store.account?.mid) {
      if store.account != nil { await store.accountHistory.loadIfNeeded(api: store.api) }
    }.refreshable {
      if !local && store.account != nil {
        await store.accountHistory.load(api: store.api, refresh: true)
      }
    }
  }
}
struct MobileProfile: View {
  @Bindable var store: Store
  let mid: Int
  private struct Lookup: Equatable {
    let mid: Int
    let session: UUID
  }
  private var lookup: Lookup { Lookup(mid: mid, session: store.api.authenticationGeneration) }
  @State private var loadedFor: Lookup?
  @State private var profile: Profile?
  @State private var error: String?
  @State private var loading = false
  @State private var videos = VideoListModel()
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        if let p = profile, loadedFor == lookup {
          VStack(spacing: 12) {
            MobileAvatar(url: p.face).frame(width: 76, height: 76)
            Text(p.name).font(.title2.bold()).multilineTextAlignment(.center)
            UIDLabel(mid: p.mid)
            if !p.bio.isEmpty {
              Text(p.bio).font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            }
            HStack(spacing: 16) {
              statistic("关注", count: p.following)
              statistic("粉丝", count: p.fans)
              statistic("投稿", count: p.videos)
            }
            PlaybackFollowButton(store: store, mid: mid, compact: false)
          }.frame(maxWidth: .infinity).padding(.vertical, 12)
        }
        if loading { ProgressView("正在加载用户资料").frame(maxWidth: .infinity) }
        if let error { MobileError(text: error) { Task { await loadProfile() } } }
        Text("投稿").font(.title3.bold())
        MobileVideoGrid(videos: videos.items, store: store)
        if videos.loading { ProgressView("正在加载投稿").frame(maxWidth: .infinity) }
        if let error = videos.error {
          MobileError(text: error) {
            Task { await loadVideos(reset: videos.items.isEmpty || !videos.hasMore) }
          }
        }
        if !videos.loading && videos.items.isEmpty && videos.error == nil {
          ContentUnavailableView("暂无投稿", systemImage: "play.rectangle")
        }
        if videos.hasMore && !videos.loading && !videos.items.isEmpty {
          Button("加载更多投稿") { Task { await loadVideos() } }
            .buttonStyle(.appGlassButton).frame(maxWidth: .infinity)
        }
      }.padding(16)
    }.modifier(FeedScrollReader()).navigationTitle(loadedFor == lookup ? profile?.name ?? "个人主页" : "个人主页").navigationBarTitleDisplayMode(.inline)
      .task(id: lookup) {
        if loadedFor != lookup {
          loadedFor = lookup
          profile = nil
          videos = VideoListModel()
          error = nil
          loading = false
        }
        async let header: () = profile == nil ? loadProfile() : ()
        async let feed: () = videos.loadedAt == nil ? loadVideos(reset: true) : ()
        _ = await (header, feed)
      }
      .refreshable {
        async let relation: () = refreshRelation()
        async let header: () = loadProfile()
        async let feed: () = loadVideos(reset: true)
        _ = await (header, feed, relation)
      }
  }
  private func refreshRelation() async {
    guard let account = store.account, account.mid != mid else { return }
    let key = CreatorFollowLookup(viewer: account.mid, session: store.api.authenticationGeneration, mid: mid)
    await store.creatorFollows.refresh(key, store: store)
  }
  private func statistic(_ title: String, count: Int) -> some View {
    VStack(spacing: 4) {
      Text(compactCount(count)).font(.headline).monospacedDigit()
      Text(title).font(.caption).foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity)
  }
  private func loadProfile() async {
    let request = lookup
    guard loadedFor == request, !loading else { return }
    loading = true
    error = nil
    defer { if loadedFor == request { loading = false } }
    do {
      let result = try await store.api.profile(mid)
      try Task.checkCancellation()
      guard loadedFor == request else { return }
      profile = result
    } catch {
      if loadedFor == request, !(error is CancellationError) { self.error = error.localizedDescription }
    }
  }
  private func loadVideos(reset: Bool = false) async {
    await videos.load(reset: reset) { page in try await store.api.profileVideos(mid, page: page) }
  }
}
private struct DuoBarSettings: View {
  @AppStorage(DuoBarPage.playback.rawValue) private var playbackPlacement = DuoBarPlacement.side
  @AppStorage(DuoBarPage.other.rawValue) private var otherPlacement = DuoBarPlacement.side

  var body: some View {
    picker("Duo 播放页栏位", selection: $playbackPlacement, identifier: "duo-playback-bar-placement")
    picker("Duo 其他页面栏位", selection: $otherPlacement, identifier: "duo-other-bar-placement")
  }

  private func picker(_ label: LocalizedStringKey, selection: Binding<DuoBarPlacement>, identifier: String) -> some View {
    Picker(label, selection: selection) {
      Text("顶部横栏").tag(DuoBarPlacement.top)
      Text("侧边竖栏").tag(DuoBarPlacement.side)
    }.pickerStyle(.menu).accessibilityIdentifier(identifier)
  }
}

struct MobileSettings: View {
  @AppStorage("interfaceAnimations") private var interfaceAnimations = true
  @Bindable var store: Store
  @AppStorage("appearance") private var appearance = "system"
  @AppStorage("autoPlay") private var autoPlay = true
  @AppStorage("autoPlayParts") private var autoParts = true
  @AppStorage("autoPlayNext") private var autoNext = false
  @AppStorage("backgroundPlayback") private var backgroundPlayback = true
  @AppStorage("automaticPictureInPicture") private var automaticPiP = true
  @AppStorage("showRelatedVideos") private var showRelatedVideos = true
  @AppStorage("recommendationBlockedKeywords") private var blockedKeywords = ""
  @AppStorage("continuePlaybackOnReturn") private var continuePlaybackOnReturn = true
  @AppStorage("displayCreatorUID") private var displayUID = true
  @AppStorage("offerURLRepairs") private var repairs = true
  @AppStorage("replyLinkAction") private var linkAction = ReplyLinkAction.ask
  @AppStorage("rememberPosition") private var remember = true
  @AppStorage("syncWatchHistory") private var sync = true
  @AppStorage("videoThreads") private var threads = 4
  @AppStorage("bufferSeconds") private var buffer = 15.0
  @AppStorage("continuousPreload") private var preload = true
  @AppStorage("preloadDiskGB") private var disk = 8
  @AppStorage("videoCodecPreference") private var codec = "hevc"
  @AppStorage("downloadThreads") private var downloadThreads = 4
  @AppStorage("simultaneousDownloads") private var downloadTasks = 1
  @AppStorage("downloadDanmaku") private var downloadDanmaku = true
  @AppStorage("danmakuEnabled") private var danmaku = true
  @AppStorage("danmakuOpacity") private var opacity = 0.85
  @AppStorage("danmakuScale") private var scale = 1.0
  @AppStorage("danmakuArea") private var area = 0.5
  @State private var clearHistory = false
  @State private var cacheNotice: String?
  var body: some View {
    Form {
      Section("外观") {
        if DuoDevice.isSupported { DuoBarSettings() }
        Toggle("界面动画", isOn: $interfaceAnimations)
        Picker("颜色模式", selection: $appearance) {
          Text("跟随系统").tag("system")
          Text("浅色").tag("light")
          Text("深色").tag("dark")
        }
      }
      Section("首页与导航") {
        BrowsePreferenceFields()
        RecommendationKeywordField(keywords: $blockedKeywords)
        MobileFeedPreferences()
        Toggle("显示 UID", isOn: $displayUID).accessibilityIdentifier("display-creator-uid")
      }
      Section("评论") {
        Picker("点击评论链接", selection: $linkAction) {
          ForEach(ReplyLinkAction.allCases) { action in Text(action.title).tag(action) }
        }.accessibilityIdentifier("reply-link-policy")
        Toggle("识别被打断的网址", isOn: $repairs)
      }
      Section("播放") {
        Picker("首选编码", selection: $codec) {
          ForEach(VideoCodecPreference.allCases) { Text($0.title).tag($0.rawValue) }
        }
        .settingDescription("同一画质优先使用所选编码。缺少对应视频流或播放失败时会自动回退。AV1 需要硬件支持。下次打开视频或切换画质生效。\n" + VideoCodecPreference.hardwareDecodeSummary + "具体解码方式由系统播放器选择。")
        Toggle("自动播放", isOn: $autoPlay)
        Toggle("返回时继续小窗播放", isOn: $continuePlaybackOnReturn)
          .accessibilityIdentifier("continue-playback-on-return")
          .settingDescription("关闭后，收起播放页或切换侧栏页面会停止当前视频。退出全屏仍返回播放页。")
        Toggle("后台播放", isOn: $backgroundPlayback)
          .onChange(of: backgroundPlayback) { store.updateBackgroundPlayback() }
        Toggle("离开应用时自动画中画", isOn: $automaticPiP)
          .accessibilityIdentifier("automatic-picture-in-picture")
          .settingDescription("关闭后仍可在播放器菜单中手动打开画中画。后台音频由「后台播放」单独控制。")
        Toggle("显示相关推荐", isOn: $showRelatedVideos)
        Toggle("分 P 自动连播", isOn: $autoParts)
          .settingDescription("按当前视频的分 P 顺序播放。单集循环优先于连播。")
        Toggle("合集与播放列表自动连播", isOn: $autoNext)
          .settingDescription("当前视频的最后一 P 结束后，进入合集或播放列表中的下一个视频。")
        Toggle("记住观看位置", isOn: $remember)
        Toggle("同步观看进度到账号", isOn: $sync)
        Stepper("视频加载并发：\(threads)", value: $threads, in: 1...32)
          .settingDescription("此值为并发上限。起播及切换画质先使用最多 4 路，出画后按传输情况逐步增加。")
        VStack(alignment: .leading) {
          Text("前向缓冲：\(Int(buffer)) 秒")
          Slider(value: $buffer, in: 5...120, step: 5)
        }
      }
      Section("预读") {
        Toggle("持续预读到片尾", isOn: $preload)
          .settingDescription("与电脑版共用 CDN 自动择优、备用源、并发分块、断线恢复与磁盘预读。预读会增加流量和存储占用，打开新视频或切换清晰度后生效。")
        Stepper("临时缓存上限：\(disk) GB", value: $disk, in: 1...32)
      }
      Section("下载") {
        Stepper("每个下载的连接数：\(downloadThreads)", value: $downloadThreads, in: 1...32)
          .settingDescription("下载使用与电脑版相同的并发传输、分块校验和断点恢复。")
        Stepper("同时下载任务：\(downloadTasks)", value: $downloadTasks, in: 1...3)
          .settingDescription("下载任务在前台运行。系统挂起应用后，任务可能暂停。")
        Toggle("同时保存弹幕", isOn: $downloadDanmaku)
      }
      Section("弹幕") {
        Toggle("显示弹幕", isOn: $danmaku)
        VStack(alignment: .leading) {
          Text("不透明度")
          Slider(value: $opacity, in: 0.1...1)
        }
        VStack(alignment: .leading) {
          Text("文字大小")
          Slider(value: $scale, in: 0.5...2)
        }
        VStack(alignment: .leading) {
          Text("显示区域")
          Slider(value: $area, in: 0.2...1)
        }
        NavigationLink("过滤与滚动设置") { MobileDanmakuSettings(presentedAsSheet: false) }
      }
      Section("迁移") { SettingsTransferButtons() }
      Section("本机数据") {
        VStack(alignment: .leading, spacing: 5) {
          Button("清理封面缓存") {
            Task {
              await ThumbnailCache.shared.clear()
              cacheNotice = "已清理封面缓存"
            }
          }
          if let cacheNotice {
            Text(cacheNotice).font(.caption).foregroundStyle(.secondary)
          }
        }
        Button("清空本机观看记录", role: .destructive) { clearHistory = true }
      }
      Section {
        NavigationLink("关于") { MobileAbout() }
          .accessibilityIdentifier("settings-about")
      }
    }.navigationTitle("设置").modifier(DuoToolbarOrientation()).confirmationDialog(
      "清空本机观看记录？", isPresented: $clearHistory, titleVisibility: .visible
    ) {
      Button("清空", role: .destructive) {
        store.history = []
        store.persist()
      }
    } message: {
      Text("不会删除账号历史。")
    }
  }
}

private struct MobileAbout: View {
  var body: some View {
    List {
      Section {
        LabeledContent("版本", value: versionLabel)
          .accessibilityIdentifier("about-version")
        projectLink("原项目 | wzk112", name: "Bilibili-NEXT", repository: "wzk112/Bilibili-NEXT")
          .accessibilityIdentifier("about-upstream-project")
        projectLink("二改项目 | KangQiovo", name: "bilibili-next", repository: "KangQiovo/bilibili-next")
          .accessibilityIdentifier("about-local-project")
        NavigationLink("更新日志") { MobileChangelog() }
          .accessibilityIdentifier("about-changelog")
        NavigationLink("开源许可") {
          ScrollView {
            Text(licenses).font(.caption.monospaced()).textSelection(.enabled).padding()
          }.navigationTitle("开源许可")
        }.accessibilityIdentifier("about-licenses")
        NavigationLink("声明") { MobileProjectStatement() }
          .accessibilityIdentifier("about-statement")
      }
    }
    .navigationTitle("关于").navigationBarTitleDisplayMode(.inline)
  }

  private var versionLabel: String {
    let bundle = Bundle.main
    let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    guard let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String else { return version }
    return "\(version)（build \(build)）"
  }

  private func projectLink(_ attribution: String, name: String, repository: String) -> some View {
    Link(destination: URL(string: "https://github.com")!.appendingPathComponent(repository)) {
      LabeledContent {
        Text(verbatim: name).foregroundStyle(.tint)
      } label: {
        Text(verbatim: attribution).foregroundStyle(.primary)
      }
    }
  }

  private var licenses: String {
    ["LICENSE", "BiliKit-LICENSE", "THIRD_PARTY"].compactMap { name in
      Bundle.main.url(forResource: name, withExtension: name == "THIRD_PARTY" ? "md" : "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }.joined(separator: "\n\n")
  }
}

private struct MobileChangelog: View {
  var body: some View {
    List {
      Section {
        LabeledContent("本次版本", value: "0.2.0（build 20）")
        LabeledContent("上一版本", value: "0.1.7（build 17）")
      }
      changes("推荐、动态与观看记录") {
        Text("首页标题和 Tab 的毛玻璃区域上方增加间距，Duo 竖屏继续把状态信息放在标题同一行。")
        Text("首页卡片可以滚动到底部导航和迷你播放器背后，关闭迷你播放器后可继续在原位置浏览。")
        Text("在首页或动态顶部下拉，系统转圈会显示刷新进度，一次下拉只刷新一次。在「设置 → 首页与导航」关闭「信息流下拉刷新」后，仍可以点刷新按钮。")
        Text("点首页「分区」默认打开直播。Duo 开合或旋转时，会保留当前选中的二级栏目和已加载的卡片。")
        Text("长按推荐视频可选择「不感兴趣」或减少某位 UP 主的推荐，也可在设置中按标题和 UP 主名称屏蔽关键词。动态页新增「只看视频」筛选。双指调整卡片大小后仍留在动态，可继续滚动或点视频卡播放。")
        Text("修复推荐卡长按菜单可见却点不动的问题。转发动态的视频卡会显示原 UP 主，播放量也能识别数字字符串和「万」「亿」等缩写。")
        Text("观看记录支持按标题、UP 主或 BV 号搜索，可只看未看完的视频，也可以移除单条本机记录。")
      }
      changes("播放选项") {
        Text("在 Duo 外屏或展开内屏的播放页，点三条滑杆图标打开「播放选项」。主菜单显示「清晰度」「弹幕」「倍速」「播放详情」。前三项展开后，当前设置旁有勾。点带波形图标的「播放详情」可查看视频流与播放诊断。")
        Text("画质偏好只在手动选择时更新。遇到低画质片源或自动重试后，再打开其他视频仍会优先使用之前选择的画质。")
        Text("自动画中画和相关推荐可以分别开关。系统「正在播放」会随视频更新封面，供灵动岛和锁屏播放器显示。连续加载失败后，回到前台或继续播放都可以为同一视频重新加载封面。")
        Text("修复了弹幕重复排布，以及恢复观看进度时偶尔将暂停状态计为播放进度的问题。")
      }
      changes("横屏与 Duo") {
        Text("查看图片时，关闭和分享会放在同一栏。竖栏上的勾号和横栏上的「完成」都能返回原处。视频评论图片跟随播放页设置，动态与私信图片跟随其他页面设置。")
        Text("全屏半折时，点左半屏或右半屏可把进度条、播放键和工具栏立即移到手边。两侧空间接近时，控件随横屏方向换侧。打开评论后，进度条留在视频一侧。")
        Text("横屏详情页的进度条位于工具栏上方。播放、清晰度、弹幕靠左，倍速、更多、全屏靠右。半折时两组按钮贴齐折痕左侧播放器的两端；全屏时清晰度、弹幕和倍速靠左，更多、评论和退出全屏靠右。空间不足时按钮紧排。")
        Text("折叠外屏轻点画面即可隐藏顶部控件。视频保持顶边对齐和原始比例，画面上部的横向分割线已移除。")
        Text("Duo 竖向全屏播放时，只有系统报告上、下两个可用区域才显示座椅控制台。上方播放视频，下方放置大按键。中央一行均匀排列后退十秒、播放或暂停、前进十秒。点按或上下拖动左侧太阳条调亮度，右侧扬声器条调系统音量。长按会加粗中间的条形轨道，松手时回弹。图标、百分比和按钮外框留在原位。齿轮设置在控制台左上角。")
        Text("在 Duo 内屏和外屏之间切换时，页面随窗口重新排布，并以系统材质短暂模糊过渡。开启「减少动态效果」时会直接切换。")
        Text("横屏保留普通播放控件和详情区原位弹幕输入框。弹幕框采用粉色圆边，点入时描边变粗，旁边可以收起键盘。")
        Text("在普通播放页写弹幕时，如果键盘弹出后仍能看清输入框，简介或评论就停在当前阅读位置。输入框被挡住时，页面只滚动到刚好能输入的位置。收起键盘会恢复原来的阅读位置，输入期间手动滚动过则保留新位置。")
        Text("座椅控制台的写弹幕图标与同排图标同色，弹幕开关用实心和空心区分状态。点底部的写弹幕图标，输入框在折痕上沿展开，下半屏留给系统键盘。视频优先保持原尺寸上移，空间不足时等比缩小。收起后恢复原窗口。其他形态下写弹幕时视频保持原有大小。纸飞机用于发送，键盘向下图标用于收起并保留草稿。双气泡打开评论。")
        Text("全屏时点锁头可锁定触控。其余控件立即收起，锁图标在三秒后隐藏。单击画面可再次显示锁图标，点图标解锁。暂停时也可以这样操作。")
        Text("座椅态下，收起或锁定控制面板后，下半屏立即显示视频倒影。重新打开面板时收起倒影，暂停后保留当前帧。倒影增加了轻微的雾面效果，继续使用原有取样分辨率。")
      }
      changes("设置与显示") {
        Text("功能说明和对应控件放在同一项里，上下留出间距，方便分辨。设置末尾按「迁移」「本机数据」「关于」排列。在「迁移」中可将偏好导出为 JSON 文件，再到另一台设备导入。")
        Text("搜索、评论、弹幕、私信等输入框旁新增收起键盘按钮。输入一半时也可以关闭键盘，草稿和筛选词会保留。")
        Text("界面中并列信息之间改用竖线（|）。在「关于」里可查看构建号、打开原项目或二改项目，也可通过末项「声明」了解二改来源。")
      }
    }
    .navigationTitle("更新日志").navigationBarTitleDisplayMode(.inline)
  }

  private func changes(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
    Section(title) {
      VStack(alignment: .leading, spacing: 10, content: content)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

private struct MobileProjectStatement: View {
  var body: some View {
    List {
      Section("关于本应用") {
        Text("Bilibili NEXT 是供个人学习与研究的非官方客户端。哔哩哔哩与本项目无隶属关系，亦未授权或背书。")
      }
      Section("开源与署名") {
        Text("原项目由 wzk112 维护，本版本由 KangQiovo 在其基础上修改。项目源码采用 MIT 许可，完整条款与第三方组件署名可在「开源许可」中查看。")
      }
    }
    .navigationTitle("声明").navigationBarTitleDisplayMode(.inline)
  }
}
