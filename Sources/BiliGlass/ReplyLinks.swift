import Foundation

struct ReplyLink: Identifiable, Hashable {
  enum Source: Hashable {
    case literal, metadata, suggested, incomplete
  }

  let range: NSRange
  let original: String
  let originalURL: String?
  let candidateURL: String?
  let source: Source
  let changes: [String]

  init(range: NSRange, original: String, address: String?, source: Source, changes: [String]) {
    self.range = range
    self.original = original
    self.source = source
    self.changes = changes
    originalURL = source == .literal || source == .metadata ? address : nil
    candidateURL = source == .suggested ? address : nil
  }

  var address: String? { originalURL ?? candidateURL }
  var displayText: String {
    switch source {
    case .literal, .metadata: original
    case .suggested: "可能的链接 | " + original
    case .incomplete: "不完整的链接 | " + original
    }
  }
  var id: String { "\(range.location):\(range.length):\(source)" }
  var needsReview: Bool { source == .suggested || source == .incomplete }
}

enum ReplyLinks {
  static let maximumLinks = 1024
  private static let prefix = try! NSRegularExpression(
    pattern: #"(?i)(?<![A-Za-z0-9_%~-])https?[\t \u200B\uFEFF]*[:：][\t \u200B\uFEFF]*[/／][\t \u200B\uFEFF]*[/／][\t \u200B\uFEFF]*"#)
  private static let shortURL = try! NSRegularExpression(pattern: #"(?i)(?<![a-z0-9./:@-])b23\.tv/[a-z0-9_-]+(?:[?#][^\s<>，。；]*)?"#)
  private static let ellipsis = try! NSRegularExpression(
    pattern: #"(?i)(?<![\w.])[a-z0-9][a-z0-9./-]{0,250}…(?:[a-z0-9./-]{0,250})"#)
  private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
  private static let invalidURLScalars = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
  private static let invisible: Set<Character> = ["\u{200B}", "\u{200C}", "\u{200D}", "\u{FEFF}"]
  private static let separators: Set<Character> = ["。", "，", "；", "、", "！", "？", "<", ">", "\""]
  private static let pairs: [Character: Character] = ["(": ")", "[": "]", "（": "）", "【": "】", "《": "》"]
  private static let closing = Set(pairs.values)

  static func webpage(_ value: String) -> URL? {
    guard value.utf16.count <= 4096, !value.isEmpty,
      !value.unicodeScalars.contains(where: { invalidURLScalars.contains($0) }),
      let parts = URLComponents(string: value), let scheme = parts.scheme?.lowercased(),
      ["https", "http"].contains(scheme), parts.user == nil, parts.password == nil,
      let host = parts.host, !host.isEmpty, !host.contains("…"), !host.contains("\\"),
      host == "localhost" || host.contains(":") || (host.contains(".") && !host.hasPrefix(".") && !host.hasSuffix(".")),
      let url = parts.url
    else { return nil }
    return url
  }

  static func read(_ text: String, emotes: Set<String>, jumps: Any?) -> [ReplyLink] {
    guard !text.isEmpty, text.utf16.count <= 64000 else { return [] }
    guard jumps != nil || text.contains(".") || text.contains("．") || text.contains(":")
      || text.contains("：") || text.contains("…") else { return [] }
    let all = NSRange(text.startIndex..., in: text)
    // A URL after a prose label such as “地址=” is independent. A URL embedded
    // in another URL's query or path belongs to that address in its entirety.
    var starts: [NSTextCheckingResult] = []
    var previousHeaderEnd: String.Index?
    for match in prefix.matches(in: text, range: all) {
      guard let header = Range(match.range, in: text) else { continue }
      let embedded: Bool
      if let previousHeaderEnd, header.lowerBound > text.startIndex,
         "/?#&=".contains(text[text.index(before: header.lowerBound)]) {
        embedded = !text[previousHeaderEnd..<header.lowerBound].contains { $0.isWhitespace || separators.contains($0) }
      } else {
        embedded = false
      }
      if !embedded { starts.append(match) }
      previousHeaderEnd = header.upperBound
    }
    var links: [ReplyLink] = []
    var occupied = IndexSet()
    func save(_ link: ReplyLink) {
      let span = link.range.location..<NSMaxRange(link.range)
      guard !occupied.intersects(integersIn: span) else { return }
      occupied.insert(integersIn: span)
      links.append(link)
    }
    for (i, match) in starts.enumerated() {
      if links.count >= maximumLinks { break }
      let end = i + 1 < starts.count ? starts[i + 1].range.location : all.length
      guard let header = Range(match.range, in: text),
        let limit = Range(NSRange(location: end, length: 0), in: text)?.lowerBound,
        let link = explicit(in: text, header: header, end: limit, emotes: emotes)
      else { continue }
      save(link)
    }
    if let entries = jumps as? [String: [String: Any]] {
      for (label, entry) in entries.prefix(256) {
        if links.count >= maximumLinks { break }
        guard !label.isEmpty else { continue }
        let raw = entry["url"] as? String ?? entry["jump_url"] as? String ?? label
        let target = raw.hasPrefix("//") ? "https:" + raw : raw
        guard webpage(target) != nil else { continue }
        var start = text.startIndex
        while links.count < maximumLinks, start < text.endIndex, let match = text.range(of: label, options: .literal, range: start..<text.endIndex) {
          save(ReplyLink(range: NSRange(match, in: text), original: label, address: target, source: .metadata, changes: []))
          start = match.upperBound
        }
      }
    }
    for match in ellipsis.matches(in: text, range: all) {
      if links.count >= maximumLinks { break }
      guard let span = Range(match.range, in: text) else { continue }
      let raw = String(text[span])
      guard raw.contains(".") || raw.lowercased().hasSuffix("…com") else { continue }
      save(ReplyLink(range: match.range, original: raw, address: nil, source: .incomplete, changes: ["地址中有省略号，请补全后确认"]))
    }
    for match in shortURL.matches(in: text, range: all) {
      if links.count >= maximumLinks { break }
      guard let span = Range(match.range, in: text) else { continue }
      let raw = String(text[span])
      save(ReplyLink(range: match.range, original: raw, address: "https://" + raw, source: .suggested,
                     changes: ["短链未指定协议，确认后使用 HTTPS"]))
    }
    detector?.enumerateMatches(in: text, range: all) { match, _, stop in
      if links.count >= maximumLinks { stop.pointee = true; return }
      guard let match, let span = Range(match.range, in: text) else { return }
      let raw = String(text[span])
      guard raw.contains("/"), !raw.contains(":"), !raw.contains("@"), !raw.contains("…"),
        ["http", "https"].contains(match.url?.scheme?.lowercased() ?? ""), webpage("https://" + raw) != nil else { return }
      save(ReplyLink(range: match.range, original: raw, address: "https://" + raw,
        source: .suggested, changes: ["原文未指定协议，确认后使用 HTTPS"]))
    }
    return links.sorted { $0.range.location < $1.range.location }
  }

  private static func explicit(in text: String, header: Range<String.Index>, end: String.Index,
                               emotes: Set<String>) -> ReplyLink? {
    let scheme = text[header].lowercased().hasPrefix("https") ? "https://" : "http://"
    var changes: [String] = []
    func changed(_ note: String) { if !changes.contains(note) { changes.append(note) } }
    if text[header].lowercased() != scheme { changed("整理了协议分隔符") }
    var cursor = header.upperBound
    var authority = ""
    var inTail = false
    var closingBrackets: [Character] = []
    let stop = text.index(cursor, offsetBy: 4096, limitedBy: end) ?? end
    while cursor < stop {
      let c = text[cursor]
      if c.isNewline { break }
      if inTail, let closer = pairs[c] {
        closingBrackets.append(closer)
      } else if inTail, closing.contains(c) {
        guard closingBrackets.last == c else { break }
        closingBrackets.removeLast()
      } else if separators.contains(c) || c == "《" || c == "》" || c == "）" || c == "】" {
        break
      }
      if c.isWhitespace {
        if inTail { break }
        var next = text.index(after: cursor)
        while next < stop, text[next] == " " || text[next] == "\t" { next = text.index(after: next) }
        guard next < stop else { break }
        if authority.last != ".", text[next] != ".", text[next] != "．" {
          // Join a split label only if the first fragment cannot yet be a complete domain.
          let fragment = text[next..<stop].prefix(while: { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." })
          guard !authority.contains("."), !fragment.isEmpty, fragment.contains("."),
                !text[next..<stop].lowercased().hasPrefix("http") else { break }
        }
        changed("移除了主机内的空白")
        cursor = next
        continue
      }
      if !inTail, c == "[" {
        let window = text.index(cursor, offsetBy: 128, limitedBy: stop) ?? stop
        if let close = text[cursor..<window].firstIndex(of: "]") {
          let token = String(text[cursor...close])
          if emotes.contains(token) {
            changed("移除了主机内的表情 " + token)
            cursor = text.index(after: close)
            continue
          }
        }
      }
      if !inTail {
        if invisible.contains(c) {
          changed("移除了主机内的零宽字符")
          cursor = text.index(after: cursor)
          continue
        }
        if c == "．" { authority.append("."); changed("整理了主机中的全角句点") }
        else if c == "／" { authority.append("/"); inTail = true; changed("整理了路径分隔符") }
        else {
          authority.append(c)
          inTail = c == "/" || c == "?" || c == "#"
        }
      } else {
        authority.append(c)
      }
      cursor = text.index(after: cursor)
    }
    guard cursor <= end, stop == end || cursor < stop else { return nil }
    while let tail = authority.last, [",", ".", ";"].contains(tail),
          !inTail || (cursor == end && end != text.endIndex) {
      authority.removeLast()
      cursor = text.index(before: cursor)
    }
    guard !authority.isEmpty else { return nil }
    let span = header.lowerBound..<cursor
    let raw = String(text[span])
    let address = changes.isEmpty ? raw : scheme + authority
    if raw.contains("…") {
      return ReplyLink(range: NSRange(span, in: text), original: raw, address: nil, source: .incomplete,
                       changes: ["地址中有省略号，请补全后确认"])
    }
    guard webpage(address) != nil else { return nil }
    return ReplyLink(range: NSRange(span, in: text), original: raw, address: address,
                     source: changes.isEmpty ? .literal : .suggested, changes: changes)
  }
}
