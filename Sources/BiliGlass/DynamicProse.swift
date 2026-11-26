import Foundation

struct DynamicProse: Hashable, Sendable {
  struct Run: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
      case words, picture(CommentEmote), person(Int), target(String, URL?), unknown(String)
    }
    let text: String
    let kind: Kind
    var sourceRange: Range<Int>?
    init(_ text: String, _ kind: Kind = .words) { self.text = text; self.kind = kind }
  }

  let source: String
  let runs: [Run]
  var isEmpty: Bool { source.isEmpty && runs.allSatisfy { $0.text.isEmpty } }
  var copyText: String { source.isEmpty ? runs.map(\.text).joined() : source }

  init(source: String, runs: [Run] = []) {
    self.source = source
    self.runs = runs.isEmpty && !source.isEmpty ? [Run(source)] : runs
  }

  static func body(_ module: [String: Any]) -> Self {
    let major = module["major"] as? [String: Any]
    let opus = major?["opus"] as? [String: Any]
    for candidate in [module["desc"], opus?["summary"]] {
      guard let dictionary = candidate as? [String: Any] else { continue }
      let prose = parse(dictionary)
      if !prose.isEmpty { return prose }
    }
    return Self(source: opus?["title"] as? String ?? "")
  }

  static func parse(_ dictionary: [String: Any]) -> Self {
    let source = dictionary["text"] as? String ?? ""
    let nodes = dictionary["rich_text_nodes"] as? [[String: Any]] ?? []
    var runs: [Run] = []
    var cursor = source.startIndex
    var offset = 0
    var completeMapping = true
    var displayed: [Run] = []
    for node in nodes {
      let type = node["type"] as? String ?? ""
      let emoji = node["emoji"] as? [String: Any]
      let original = node["orig_text"] as? String ?? ""
      let text = [node["text"] as? String, original, emoji?["text"] as? String,
                  node["jump_url"] as? String].compactMap { $0 }.first { !$0.isEmpty } ?? ""
      guard !text.isEmpty else { continue }
      let kind: Run.Kind
      switch type {
      case "RICH_TEXT_NODE_TYPE_EMOJI":
        if let emoji, let image = CommentEmote(token: text, payload: emoji) { kind = .picture(image) }
        else { kind = .words }
      case "RICH_TEXT_NODE_TYPE_AT":
        kind = CreatorIdentity.number(node["rid"] ?? node["mid"]).map(Run.Kind.person) ?? .words
      case "", "RICH_TEXT_NODE_TYPE_TEXT": kind = .words
      default:
        if let url = webURL(node["jump_url"] as? String) { kind = .target(type, url) }
        else if type == "RICH_TEXT_NODE_TYPE_BV", let aid = CreatorIdentity.number(node["rid"]) {
          kind = .target(type, URL(string: "https://www.bilibili.com/video/av" + String(aid)))
        } else { kind = .unknown(type) }
      }
      var run = Run(text, kind)
      let spelling = original.isEmpty ? text : original
      if let match = source.range(of: spelling, options: .literal, range: cursor..<source.endIndex) {
        let gap = String(source[cursor..<match.lowerBound])
        if !gap.isEmpty { displayed.append(Run(gap)) }
        offset += gap.utf16.count
        run.sourceRange = offset..<(offset + spelling.utf16.count)
        offset += spelling.utf16.count
        cursor = match.upperBound
        displayed.append(run)
      } else { completeMapping = false }
      runs.append(run)
    }
    if !runs.isEmpty && completeMapping {
      if cursor < source.endIndex { displayed.append(Run(String(source[cursor...]))) }
      return Self(source: source, runs: displayed)
    }
    return Self(source: source, runs: runs)
  }

  static func webURL(_ value: String?) -> URL? {
    guard let value, !value.isEmpty else { return nil }
    let absolute = value.hasPrefix("//") ? "https:" + value : value
    guard let parts = URLComponents(string: absolute), let scheme = parts.scheme?.lowercased(),
      ["http", "https"].contains(scheme), parts.host?.isEmpty == false,
      parts.user == nil, parts.password == nil else { return nil }
    return parts.url
  }
}

struct QuotedPost {
  let id: String?
  let mid: Int
  let name: String
  let avatar: String
  let prose: DynamicProse
  let unavailable: String?

  init?(_ object: [String: Any]) {
    guard !object.isEmpty else { return nil }
    id = object["id_str"] as? String
    let modules = object["modules"] as? [String: Any]
    let author = modules?["module_author"] as? [String: Any]
    mid = CreatorIdentity.number(author?["mid"]) ?? 0
    name = author?["name"] as? String ?? ""
    avatar = author?["face"] as? String ?? ""
    let body = modules?["module_dynamic"] as? [String: Any] ?? [:]
    prose = .body(body)
    let major = body["major"] as? [String: Any]
    let none = major?["none"] as? [String: Any]
    unavailable = none?["tips"] as? String ?? (object["type"] as? String == "DYNAMIC_TYPE_NONE" ? "原动态已无法查看" : nil)
  }

  var url: URL? {
    guard let id, !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
    return URL(string: "https://t.bilibili.com/" + id)
  }
}
