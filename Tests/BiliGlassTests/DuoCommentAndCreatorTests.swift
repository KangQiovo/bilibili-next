import Foundation
import Testing
@testable import BiliGlass

struct DuoCommentAndCreatorTests {
  @Test func authorIDsUseExactPayloadFields() throws {
    let raw: [String: Any] = ["bvid": "BV1xx411c7mD", "author": "UP", "mid": "9007199254740993", "aid": 9]
    let parsed = try #require(Video.parse(raw))
    #expect(parsed.ownerID == 9_007_199_254_740_993)
    #expect(Video.parse(["bvid": "BV1xx411c7mD", "aid": 9])?.ownerID == nil)
    #expect(CreatorIdentity.number("00000123") == 123)
    #expect(CreatorIdentity.number(NSNumber(value: true)) == nil)
    #expect(CreatorIdentity.number(1.3) == nil)
    #expect(CreatorIdentity.number("-15") == nil)
    #expect(SearchUser.parse(["mid": "9007199254740993"])?.id == parsed.ownerID)
  }

  @Test func eachAddressRetainsOriginalTextQueryFragmentAndSourceRange() throws {
    let text = "🌗 https://example.org/原文?y=AbC#帧-4 https://B23.tv/X?x=9 https://example.net/Hi?a=1&b=2"
    let links = ReplyLinks.read(text, emotes: [], jumps: nil)
    try #require(links.count == 3)
    for link in links {
      #expect(link.source == .literal)
      #expect(link.address == link.original)
      #expect((text as NSString).substring(with: link.range) == link.original)
    }
    #expect(links[0].original == "https://example.org/原文?y=AbC#帧-4")
    #expect(links[1].original == "https://B23.tv/X?x=9")
  }

  @Test func labelsBracketsAndDelimitersPreserveExactDestinations() {
    let address = "https://example.org/【正式版】/x?pwd=X#Tag"
    let next = "https://example.net/a?to=https://example.cn/V#pos"
    let text = "地址=【" + address + "】、" + next
    #expect(ReplyLinks.read(text, emotes: [], jumps: nil).map(\.originalURL) == [address, next])
    #expect(ReplyLinks.read("链接=" + address, emotes: [], jumps: nil).first?.originalURL == address)
    #expect(ReplyLinks.read(address + "、" + next, emotes: [], jumps: nil).map(\.originalURL) == [address, next])
  }

  @Test func onlyTheSchemeAndHostAreNormalizedForSuggestions() throws {
    let raw = "https : ／／ ex[已知]a\u{200B}mple ． org／A_B/😀?Key=x%2Fy#T"
    let link = try #require(ReplyLinks.read(raw, emotes: ["[已知]"], jumps: nil).first)
    #expect(link.source == .suggested)
    #expect(link.needsReview)
    #expect(link.originalURL == nil)
    #expect(link.candidateURL != nil)
    #expect(link.original == raw)
    #expect(link.address == "https://example.org/A_B/😀?Key=x%2Fy#T")
    #expect(link.changes.count >= 3)
    let redirect = "https://example.org/go?target=https://second.example/ATest&key=X#T"
    #expect(ReplyLinks.read(redirect, emotes: [], jumps: nil).map(\.address) == [redirect])
    let rfcCharacters = "https://example.org/Hi()?tags=a,b;"
    #expect(ReplyLinks.read(rfcCharacters, emotes: [], jumps: nil).first?.address == rfcCharacters)
    let intact = "https://example.org/😀[已知]?q=a#X"
    #expect(ReplyLinks.read(intact, emotes: ["[已知]"], jumps: nil).first?.address == intact)
    #expect(ReplyLinks.read("https://exa mple.com/a", emotes: [], jumps: nil).first?.address == "https://example.com/a")
    #expect(ReplyLinks.read("点击 b23.tv/abc", emotes: [], jumps: nil).first?.needsReview == true)
  }

  @Test func truncationAndUnsafeSchemesRemainInert() throws {
    for text in ["example…com", "https://example.com/a…"] {
      let link = try #require(ReplyLinks.read(text, emotes: [], jumps: nil).first)
      #expect(link.source == .incomplete)
      #expect(link.address == nil)
    }
    for value in ["javascript:alert(1)", "file:///tmp/a", "ftp://example.org/a", "https://a:b@example.org/a"] {
      #expect(ReplyLinks.webpage(value) == nil)
      #expect(ReplyLinks.read(value, emotes: [], jumps: nil).isEmpty)
    }
    #expect(ReplyLinks.read("版本 1.2.3 日期 2026.11.22", emotes: [], jumps: nil).isEmpty)
    #expect(ReplyLinks.read(String(repeating: "x", count: 64001), emotes: [], jumps: nil).isEmpty)
    let repeated = String(repeating: "链", count: 2300)
    let many = ReplyLinks.read(repeated, emotes: [], jumps: ["链": ["url": "https://example.org"]])
    #expect(many.count == ReplyLinks.maximumLinks)
  }

  @Test func jumpMetadataStaysWithTheReplyAndIndependentLinkTargets() throws {
    let reply = try #require(Reply.parse([
      "rpid": 5, "member": ["mid": "9007199254740993"], "content": [
        "message": "点击入口", "jump_url": ["入口": ["url": "//example.org/Hi?a=B#z"]]
      ], "replies": [["rpid": 6, "content": ["message": "https://a.example/1，https://b.example/2"]]]
    ]))
    let tags = CreatorIdentity.mentions(in: "@真名 @未知", metadata: ["真名": "77", "另一个人": 90])
    #expect(tags.map(\.id) == [77])
    #expect(reply.mid == 9_007_199_254_740_993)
    #expect(reply.links.count == 1)
    #expect(reply.links.first?.source == .metadata)
    #expect(reply.links.first?.address == "https://example.org/Hi?a=B#z")
    #expect(reply.children.first?.links.map(\.address) == ["https://a.example/1", "https://b.example/2"])
  }
}
