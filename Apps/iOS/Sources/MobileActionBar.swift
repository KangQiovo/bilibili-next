import SwiftUI

struct MobileActionBar: View {
  @Bindable var store: Store
  let detail: Detail
  let interact: (String) -> Void
  @State private var tripleProgress: CGFloat = 0
  @State private var privateShare: VideoShareTarget?
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase
  private var model: VideoActionsModel { store.actions }
  private var identity: String { "\(detail.aid):\(store.api.authenticationGeneration)" }
  private var disabled: Bool {
    detail.aid <= 0 || model.operation != nil || (store.account != nil && (model.loading || model.relation == nil))
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: textSize.isAccessibilitySize ? 3 : 5), spacing: 12) {
        Button {
          if store.account == nil { store.login() }
          else { Task { await model.toggleLike(api: store.api) } }
        } label: {
          actionLabel("点赞", count: model.counts.likes,
            icon: model.relation?.liked == true ? "hand.thumbsup.fill" : "hand.thumbsup",
            active: model.relation?.liked == true, animateTriple: true)
        }.buttonStyle(MobileTriplePressStyle(progress: $tripleProgress) {
          guard store.account != nil else { tripleProgress = 0; store.login(); return }
          Task { _ = await model.sendTriple(api: store.api); tripleProgress = 0 }
        }).disabled(disabled).id(identity)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(model.relation?.liked == true ? "已点赞" : "点赞")
          .accessibilityValue(String(model.counts.likes))
          .accessibilityAddTraits(.isButton)
          .accessibilityIdentifier("video-like")
          .accessibilityHint("轻点点赞，按住 1.2 秒三连，最多投 \(detail.copyright == 2 ? 1 : 2) 枚硬币，松开取消")
          .accessibilityAction(named: "一键三连") { interact("triple") }
        Button { interact("coin") } label: {
          actionLabel("投币", count: model.counts.coins, icon: "c.circle",
            active: (model.relation?.coins ?? 0) > 0, animateTriple: true)
        }.disabled(model.operation != nil || model.loading).accessibilityIdentifier("video-coin")
        Button { interact("favorite") } label: {
          actionLabel("收藏", count: model.counts.favorites,
            icon: model.isFavorited ? "star.fill" : "star", active: model.isFavorited, animateTriple: true)
        }.disabled(model.operation != nil).accessibilityIdentifier("video-favorite")
        Menu {
          Button("发给私信", systemImage: "bubble.left.and.bubble.right") {
            if store.account == nil { store.login() }
            else { privateShare = VideoShareTarget(url: shareLink) }
          }.accessibilityIdentifier("video-share-private")
          ShareLink("在其他应用中分享", item: shareLink)
          Button("复制链接", systemImage: "link") { UIPasteboard.general.url = shareLink }
        } label: {
          actionLabel("分享", count: model.counts.shares, icon: "square.and.arrow.up")
        }.accessibilityIdentifier("video-share")
        Menu {
          Button("稍后再看") { Task { await addLater(detail.video, store: store) } }
          Button("刷新互动状态") { Task { await refresh() } }
            .disabled(model.loading || model.operation != nil)
        } label: {
          Image(systemName: "ellipsis").frame(maxWidth: .infinity, minHeight: 54).contentShape(Rectangle())
        }.accessibilityLabel("更多视频操作")
      }.buttonStyle(.plain).foregroundStyle(.primary)
      if tripleProgress > 0 || model.operation == "triple" {
        Text(model.operation == "triple" ? "正在三连…" : "按住三连 | 最多 \(detail.copyright == 2 ? 1 : 2) 枚，松开取消")
          .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("triple-progress")
      } else if let notice = model.notice {
        Text(notice).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("interaction-notice")
      }
      if let error = model.error {
        VStack(alignment: .leading, spacing: 8) {
          Text(error).font(.caption).foregroundStyle(.secondary)
          HStack {
            Button("刷新状态") { Task { await refresh() } }
            if model.needsVerification || store.api.appCoinAuthorization != nil {
              Button("重新登录") { store.login() }
            }
            Link("在网页打开", destination: VideoShareLink.make(bvid: detail.video.bvid, page: 1, seconds: nil))
          }.font(.caption).buttonStyle(.appGlassButton).disabled(model.loading || model.operation != nil)
        }
      } else if model.notice != nil && model.relation == nil {
        Button("刷新状态") { Task { await refresh() } }.buttonStyle(.appGlassButton)
      }
    }.sheet(item: $privateShare) { target in
      MobileVideoShareSheet(store: store, detail: detail, url: target.url)
    }.onChange(of: identity) { tripleProgress = 0; privateShare = nil }
      .onChange(of: scenePhase) { if scenePhase != .active { tripleProgress = 0 } }
      .onDisappear { tripleProgress = 0 }
      .task(id: identity) { await refresh() }
  }
  private var shareLink: URL {
    VideoShareLink.make(bvid: detail.video.bvid,
      page: detail.pages.first { $0.id == store.playback.selectedCID }?.number ?? 1,
      seconds: store.playback.positionSeconds)
  }
  private func refresh() async { await model.load(detail: detail, accountID: store.account?.mid, api: store.api) }
  private func actionLabel(_ title: String, count: Int, icon: String, active: Bool = false,
                           animateTriple: Bool = false) -> some View {
    VStack(spacing: 6) {
      Image(systemName: icon).font(.system(size: 20)).frame(height: 24)
        .foregroundStyle(active ? biliPink : .primary)
        .symbolEffect(.bounce, value: animateTriple && model.notice == "已三连")
        .symbolEffectsRemoved(reduceMotion)
      Text(count > 0 ? compactCount(count) : title).font(.caption).monospacedDigit().lineLimit(1)
    }.frame(maxWidth: .infinity, minHeight: 54).contentShape(.rect(cornerRadius: AppMetrics.itemRadius))
      .overlay {
        if animateTriple && tripleProgress > 0 {
          RoundedRectangle(cornerRadius: AppMetrics.itemRadius).trim(from: 0, to: tripleProgress)
            .stroke(biliPink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).allowsHitTesting(false)
        }
      }.accessibilityElement(children: .ignore).accessibilityLabel(title + "，" + String(count))
  }
}

private struct VideoShareTarget: Identifiable {
  let url: URL
  var id: URL { url }
}

private struct MobileVideoShareSheet: View {
  let store: Store
  let detail: Detail
  let url: URL
  @Environment(\.dismiss) private var dismiss
  @State private var inbox = InboxModel()
  @State private var query = ""
  @State private var recipient: Conversation?
  @State private var sending = false
  @State private var sent = false
  @State private var error: String?

  private var recipients: [Conversation] {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return inbox.conversations.filter {
      $0.kind == 1 && !$0.system && $0.mid != store.account?.mid
        && (term.isEmpty || $0.name.localizedStandardContains(term) || String($0.mid).contains(term))
    }
  }

  var body: some View {
    MobileSheetNavigationStack {
      List {
        Section { Label(detail.video.title, systemImage: "play.rectangle").lineLimit(2) }
        Section("私信会话") {
          ForEach(recipients) { contact in
            Button {
              recipient = contact
              error = nil
              sent = false
            } label: {
              HStack(spacing: 10) {
                Thumbnail(url: contact.face, placeholder: "person.crop.circle")
                  .frame(width: 36, height: 36).clipShape(.circle)
                VStack(alignment: .leading, spacing: 3) {
                  Text(contact.name)
                  Text("UID " + String(contact.mid)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if recipient?.id == contact.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(biliPink) }
              }.contentShape(.rect)
            }.buttonStyle(.plain).disabled(sending)
              .accessibilityIdentifier("video-share-contact-\(contact.mid)")
              .accessibilityAddTraits(recipient?.id == contact.id ? .isSelected : [])
          }
          if inbox.loading { ProgressView("正在加载会话") }
          else if let failure = inbox.error {
            Text(failure).font(.footnote).foregroundStyle(.secondary)
            Button("重试") { Task { await inbox.load(api: store.api) } }
          } else if recipients.isEmpty {
            Text(query.isEmpty ? "暂无可用的私信会话" : "未找到匹配的会话").foregroundStyle(.secondary)
          }
          if inbox.hasMore && !inbox.loading {
            Button("加载更多会话") { Task { await inbox.load(api: store.api, more: true) } }
          }
        }
      }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        if let error {
          Text(error).foregroundStyle(.secondary).accessibilityIdentifier("video-share-error")
            .frame(maxWidth: .infinity).padding(12).background(.regularMaterial)
        } else if sent {
          Label("视频已发送", systemImage: "checkmark.circle").accessibilityIdentifier("video-share-succeeded")
            .frame(maxWidth: .infinity).padding(12).background(.regularMaterial)
        }
      }
      .searchable(text: $query, prompt: "搜索会话或 UID")
      .navigationTitle("发给私信").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .duoSheetAction(.cancellationAction)) {
          Button(sent ? "完成" : "关闭", sheetSymbol: "xmark") { dismiss() }.disabled(sending)
        }
        ToolbarItem(placement: .duoSheetAction(.confirmationAction)) {
          Button(sending ? "正在发送" : "发送", sheetSymbol: "paperplane") { Task { await send() } }
            .disabled(recipient == nil || sending || sent).accessibilityIdentifier("video-share-send")
        }
      }
    }.interactiveDismissDisabled(sending)
      .task(id: store.account?.mid) {
        guard store.account != nil else { dismiss(); return }
        await inbox.load(api: store.api)
      }
  }

  private func send() async {
    guard !sending, !sent, let account = store.account, let recipient else { return }
    let auth = store.api.authenticationGeneration
    sending = true
    error = nil
    defer { sending = false }
    do {
      let title = detail.video.title
      let link = url.absoluteString
      let text = title.isEmpty ? link : title + "\n" + link
      let message = try JSONSerialization.data(withJSONObject: ["content": text])
      let content = String(decoding: message, as: UTF8.self)
      let response = try await store.api.sendPrivatePayload(content, type: 1, account: account, to: recipient)
      guard auth == store.api.authenticationGeneration else { return }
      guard response["msg_key"] is NSNumber || response["msg_key"] is String else {
        throw BiliError(text: "请到会话里确认视频是否发送成功")
      }
      sent = true
    } catch {
      if auth == store.api.authenticationGeneration { self.error = error.localizedDescription }
    }
  }
}

private struct MobileTriplePressStyle: PrimitiveButtonStyle {
  @Binding var progress: CGFloat
  let perform: () -> Void
  func makeBody(configuration: Configuration) -> some View {
    MobileTriplePressSurface(label: configuration.label, progress: $progress,
      tap: configuration.trigger, hold: perform)
  }
}
private struct MobileTriplePressSurface<Label: View>: View {
  let label: Label
  @Binding var progress: CGFloat
  let tap: () -> Void
  let hold: () -> Void
  @State private var completed = false
  @State private var pressedAt: Date?
  @Environment(\.isEnabled) private var enabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase
  var body: some View {
    label.contentShape(Rectangle())
      .onTapGesture {
        if enabled && !completed && (pressedAt.map { Date().timeIntervalSince($0) < 0.3 } ?? true) { tap() }
      }
      .onLongPressGesture(minimumDuration: 1.2, maximumDistance: 18, perform: {
        guard enabled, !completed, scenePhase == .active else { return }
        completed = true; progress = 1; hold()
      }, onPressingChanged: { pressing in
        if pressing && enabled {
          completed = false; pressedAt = Date(); progress = 0
          withAnimation(reduceMotion ? nil : .linear(duration: 1.2)) { progress = 1 }
        } else if !completed { progress = 0 }
      })
      .accessibilityAction { if enabled { tap() } }
      .onChange(of: scenePhase) { if scenePhase != .active { completed = true; progress = 0 } }
      .onDisappear { completed = true; progress = 0 }
  }
}
