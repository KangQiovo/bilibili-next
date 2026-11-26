import SwiftUI
import UIKit

struct UIDLabel: View {
  let mid: Int
  @AppStorage("displayCreatorUID") private var enabled = true

  var body: some View {
    if enabled, mid > 0 {
      Text("UID: " + String(mid))
        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        .contextMenu { Button("复制 UID") { UIPasteboard.general.string = String(mid) } }
    }
  }
}

struct CreatorBadge: View {
  let store: Store
  let mid: Int
  let name: String
  let avatar: String
  var size: CGFloat = 36
  @State private var avatarRevision = 0
  var identifier: String? = nil

  var body: some View {
    Group {
      if mid > 0 {
        MobileProfileLink(store: store, mid: mid) { label }
          .buttonStyle(.plain)
          .contextMenu {
            Button("复制 UID") { UIPasteboard.general.string = String(mid) }
            if !avatar.isEmpty { Button("重新载入头像") { avatarRevision += 1 } }
          }
      } else {
        label
      }
    }.accessibilityIdentifier(identifier ?? "creator-\(mid)")
  }

  private var label: some View {
    HStack(spacing: 9) {
      if mid > 0 || !avatar.isEmpty {
        MobileAvatar(url: avatar).id("\(avatar)-\(avatarRevision)").frame(width: size, height: size)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(name).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
        UIDLabel(mid: mid)
      }
    }.contentShape(Rectangle())
  }
}

extension Detail {
  var playbackCreatorID: Int { ownerID > 0 ? ownerID : video.ownerID ?? 0 }
}

struct PlaybackCreator: View {
  let store: Store
  let detail: Detail

  var body: some View {
    CreatorBadge(store: store, mid: detail.playbackCreatorID, name: detail.video.author,
                 avatar: detail.ownerFace, identifier: "player-author")
  }
}

struct PersonResultRow: View {
  let store: Store
  let result: SearchUser

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      CreatorBadge(store: store, mid: result.id, name: result.name, avatar: result.face, size: 50)
      if !result.bio.isEmpty {
        Text(result.bio).font(.caption).foregroundStyle(.secondary).lineLimit(2)
      }
      Text("\(result.fans) 位粉丝").font(.caption)
    }
  }
}

/// A lookup belongs to a specific authenticated session, including when the
/// same account logs out and signs in again while a request is in flight.
struct CreatorFollowLookup: Hashable {
  let viewer: Int
  let session: UUID
  let mid: Int
}

@MainActor @Observable final class MobileCreatorFollows {
  enum Relation: Equatable { case unfollowed, followed, blocked }
  struct Entry {
    var relation: Relation?
    var failure: String?
    var writing = false
    var operation: UUID?
  }
  private var entries: [CreatorFollowLookup: Entry] = [:]
  @ObservationIgnored private var reads: [CreatorFollowLookup: (id: UUID, task: Task<Void, Never>)] = [:]

  func reset() {
    for read in reads.values { read.task.cancel() }
    reads.removeAll()
    entries.removeAll()
  }
  func entry(_ lookup: CreatorFollowLookup) -> Entry { entries[lookup] ?? Entry() }

  private func valid(_ lookup: CreatorFollowLookup, store: Store) -> Bool {
    lookup.mid > 0 && lookup.mid != lookup.viewer && lookup.viewer == store.account?.mid
      && lookup.session == store.api.authenticationGeneration
  }
  private func accept(_ id: UUID, _ lookup: CreatorFollowLookup, store: Store) -> Bool {
    valid(lookup, store: store) && entries[lookup]?.operation == id
  }

  func refresh(_ lookup: CreatorFollowLookup, store: Store) async {
    guard valid(lookup, store: store), !entry(lookup).writing else { return }
    if let read = reads[lookup] { await read.task.value; return }
    let id = UUID()
    entries[lookup, default: Entry()].operation = id
    let read = Task { await self.readRelation(id, lookup: lookup, store: store) }
    reads[lookup] = (id, read)
    await read.value
  }

  private func readRelation(_ id: UUID, lookup: CreatorFollowLookup, store: Store) async {
    defer { if reads[lookup]?.id == id { reads.removeValue(forKey: lookup) } }
    guard !Task.isCancelled, accept(id, lookup, store: store) else { return }
    do {
      let response = try await store.api.request("/x/relation", ["fid": String(lookup.mid)])
      let relation: Relation
      switch response["attribute"] as? Int {
      case 0: relation = .unfollowed
      case 1, 2, 6: relation = .followed
      case 128: relation = .blocked
      default: throw BiliError(text: "服务端没有返回关注状态")
      }
      guard accept(id, lookup, store: store) else { return }
      entries[lookup] = Entry(relation: relation)
    } catch {
      guard accept(id, lookup, store: store) else { return }
      entries[lookup]?.operation = nil
      if !Task.isCancelled { entries[lookup]?.failure = error.localizedDescription }
    }
  }

  func setFollowed(_ follow: Bool, lookup: CreatorFollowLookup, store: Store) async {
    let previous = entry(lookup)
    guard valid(lookup, store: store), !previous.writing, previous.failure == nil,
      let relation = previous.relation, relation != .blocked, (relation == .followed) != follow else { return }
    reads.removeValue(forKey: lookup)?.task.cancel()
    let id = UUID()
    entries[lookup] = Entry(relation: relation, writing: true, operation: id)
    do {
      _ = try await store.api.post("/x/relation/modify",
        ["fid": String(lookup.mid), "act": follow ? "1" : "2", "re_src": "11"])
      guard accept(id, lookup, store: store) else { return }
      entries[lookup] = Entry(relation: follow ? .followed : .unfollowed)
    } catch {
      guard accept(id, lookup, store: store) else { return }
      // A timed-out write may already have reached the server. Require a read
      // before the user can issue another write.
      entries[lookup] = Entry(relation: relation, failure: error.localizedDescription)
    }
  }
}

struct PlaybackFollowButton: View {
  let store: Store
  let mid: Int
  var compact = true
  @Environment(\.scenePhase) private var phase
  private var lookup: CreatorFollowLookup? {
    store.account.map { CreatorFollowLookup(viewer: $0.mid, session: store.api.authenticationGeneration, mid: mid) }
  }
  private struct Refresh: Equatable {
    let lookup: CreatorFollowLookup?
    let active: Bool
    let route: MobilePlayerRoute?
  }

  var body: some View {
    if mid > 0, mid != store.account?.mid {
      let key = lookup
      let visit = store.playerNavigation.current
      let visible = !compact || visit?.isImmersive != true || visit?.showsImmersiveInformation == true
      let entry = key.map { store.creatorFollows.entry($0) } ?? .init()
      let titles: (full: String, short: String) = if key == nil { ("登录后关注", "关注") }
        else if entry.writing { ("正在更新关注状态", "更新中") }
        else if entry.failure != nil { ("重试关注状态", "重试") } else {
          switch entry.relation {
          case .followed: ("已关注", "已关注")
          case .unfollowed: ("关注", "关注")
          case .blocked: ("已拉黑", "已拉黑")
          case nil: ("正在读取关注状态", "读取中")
          }
        }
      let isBusy = key != nil && entry.failure == nil && (entry.relation == nil || entry.writing)
      let tint: Color = if entry.failure != nil { .orange }
        else if entry.relation == .followed || entry.relation == .blocked { .secondary }
        else { biliPink }
      let button = Button {
        guard let key else { store.login(); return }
        Task {
          if entry.failure != nil { await store.creatorFollows.refresh(key, store: store) }
          else { await store.creatorFollows.setFollowed(entry.relation == .unfollowed, lookup: key, store: store) }
        }
      } label: {
        let content = HStack(spacing: 5) {
          if isBusy {
            ProgressView().controlSize(.small)
          } else {
            let symbol = entry.failure != nil ? "arrow.clockwise.circle" : entry.relation == .blocked ? "nosign"
              : entry.relation == .followed ? "checkmark.circle.fill" : "person.badge.plus"
            Image(systemName: symbol).foregroundStyle(tint)
          }
          Text(compact ? titles.short : titles.full)
        }
        if compact {
          content.font(.caption.weight(.semibold)).foregroundStyle(.primary)
            .padding(.horizontal, 12).padding(.vertical, 3)
            .frame(minWidth: 84, minHeight: 28)
            .background(tint.opacity(0.09), in: .capsule)
            .overlay { Capsule().strokeBorder(tint.opacity(0.30), lineWidth: 1) }
            .frame(minHeight: 44).contentShape(Rectangle())
        } else {
          content.frame(minWidth: 64, minHeight: 44)
        }
      }
      Group {
        if compact { button.buttonStyle(.plain) }
        else { button.buttonStyle(.appGlassButton) }
      }
      .disabled(key != nil && (entry.writing || (entry.failure == nil && (entry.relation == nil || entry.relation == .blocked))))
      .help(titles.full)
      .accessibilityLabel(titles.full)
      .accessibilityHint(entry.failure ?? (entry.relation == .followed ? "取消关注这位 UP 主" : ""))
      .accessibilityIdentifier(compact ? "player-follow-author" : "profile-follow-author")
      .task(id: Refresh(lookup: key, active: phase == .active && visible, route: store.playerNavigation.path.last)) {
        guard let key, phase == .active, visible else { return }
        if compact, case .profile = store.playerNavigation.path.last { return }
        await store.creatorFollows.refresh(key, store: store)
      }
    }
  }
}
