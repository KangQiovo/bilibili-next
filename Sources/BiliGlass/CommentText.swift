#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI

struct CommentEmote: Hashable, Sendable {
  let token: String
  let url: URL
  let large: Bool

  let alternatives: [URL]
  let motionCandidates: Set<URL>
  let poster: URL?
  let pack: String?
  let identifier: String?
  let kind: Int?
  let width: Int?
  let height: Int?

  init?(token: String, payload: [String: Any]) {
    guard !token.isEmpty, token.count <= 128 else { return nil }
    var candidates: [URL] = []
    for key in ["webp_url", "gif_url", "icon_url", "url"] {
      if let raw = payload[key] as? String, let address = BiliImageURL.parse(raw),
        !candidates.contains(address) { candidates.append(address) }
    }
    guard let first = candidates.first else { return nil }
    self.token = token
    url = first
    alternatives = Array(candidates.dropFirst())
    motionCandidates = Set(["webp_url", "gif_url"].compactMap { (payload[$0] as? String).flatMap(BiliImageURL.parse) })
    poster = ["icon_url", "url"].compactMap { (payload[$0] as? String).flatMap(BiliImageURL.parse) }.first
    let meta = payload["meta"] as? [String: Any]
    large = (payload["size"] as? Int ?? meta?["size"] as? Int) == 2
    kind = payload["type"] as? Int
    width = payload["width"] as? Int ?? meta?["width"] as? Int
    height = payload["height"] as? Int ?? meta?["height"] as? Int
    func id(_ key: String) -> String? {
      payload[key] as? String ?? (payload[key] as? NSNumber)?.stringValue
    }
    pack = id("package_id")
    identifier = id("id")
  }

  static func parse(_ raw: Any?) -> [String: CommentEmote] {
    guard let entries = raw as? [String: [String: Any]] else { return [:] }
    var result: [String: CommentEmote] = [:]
    for (token, value) in entries.sorted(by: { $0.key < $1.key }).prefix(128) {
      result[token] = CommentEmote(token: token, payload: value)
    }
    return result
  }
  static func privateMessages(_ raw: Any?) -> [String: CommentEmote] {
    let rows = raw as? [[String: Any]] ?? []
    let entries = rows.reduce(into: [String: [String: Any]]()) { result, row in
      guard let token = row["text"] as? String else { return }
      result[token] = row
    }
    return parse(entries)
  }
}

enum CommentTextPart: Hashable, Sendable {
  case text(String)
  case emote(CommentEmote)
}

struct CommentTextContent: Hashable, Sendable {
  let message: String
  let parts: [CommentTextPart]

  init(message: String, emotes: [String: CommentEmote]) {
    self.message = message
    guard !emotes.isEmpty, message.utf16.count <= 64_000 else {
      parts = [.text(message)]; return
    }
    var result: [CommentTextPart] = []
    var start = message.startIndex
    // Tokens are delimited, so adjacent/duplicate emotes and Unicode remain intact.
    while let open = message[start...].firstIndex(of: "["),
      let close = message[open...].firstIndex(of: "]")
    {
      let end = message.index(after: close)
      let token = String(message[open..<end])
      if let emote = emotes[token] {
        if start < open { result.append(.text(String(message[start..<open]))) }
        result.append(.emote(emote))
        start = end
      } else {
        // Keep unknown bracketed text exactly as authored.
        result.append(.text(String(message[start..<end])))
        start = end
      }
    }
    if start < message.endIndex { result.append(.text(String(message[start...]))) }
    parts = result
  }
  var emotes: [CommentEmote] {
    var seen: Set<URL> = []
    return parts.compactMap {
      guard case .emote(let emote) = $0, seen.insert(emote.url).inserted else { return nil }
      return emote
    }
  }
}

extension CommentTextContent {
  var prose: DynamicProse {
    let runs: [DynamicProse.Run] = parts.map { part in
      switch part {
      case .text(let text): return .init(text)
      case .emote(let picture): return .init(picture.token, .picture(picture))
      }
    }
    return DynamicProse(source: message, runs: runs)
  }
}

struct CommentText: View {
  let content: CommentTextContent
  var copyTitle = "复制评论"
  var body: some View {
    ProseText(prose: content.prose)
      .contextMenu {
        Button(copyTitle) {
          #if os(macOS)
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(content.message, forType: .string)
          #else
          UIPasteboard.general.string = content.message
          #endif
        }
      }
  }
}
