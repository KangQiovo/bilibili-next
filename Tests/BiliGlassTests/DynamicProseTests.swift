import Foundation
import Testing
@testable import BiliGlass

struct DynamicProseTests {
  private let videoAuthor: [String: Any] = ["name": "原视频UP主", "mid": "101"]
  private let reposter: [String: Any] = ["name": "转发者", "mid": 202]

  private func videoPost(author: [String: Any], play: Any, owner: [String: Any]? = nil) -> [String: Any] {
    var archive: [String: Any] = ["bvid": "BV1xx411c7mD", "title": "原投稿", "duration_text": "1:23",
      "stat": ["play": play]]
    archive["owner"] = owner
    return ["id_str": "1", "modules": ["module_author": author, "module_dynamic": ["major": ["archive": archive]]]]
  }

  private func forward(_ original: [String: Any]) -> [String: Any] {
    ["id_str": "2", "type": "DYNAMIC_TYPE_FORWARD", "orig": original,
     "modules": ["module_author": reposter, "module_dynamic": ["desc": ["text": "转发动态"]]]]
  }

  @Test func dynamicVideoKeepsTheUploaderSeparateFromThePersonWhoRepostedIt() throws {
    let original = videoPost(author: videoAuthor, play: "520")
    let repost = try #require(DynamicEntry.parse(forward(original)))
    #expect(repost.author == "转发者" && repost.mid == 202)
    for record in [original, forward(original)] {
      let video = try #require(DynamicEntry.parse(record)?.video)
      #expect(video.author == "原视频UP主" && video.ownerID == 101)
      #expect(video.views == 520 && video.duration == 83)
    }

    let missing = try #require(DynamicEntry.parse(forward(videoPost(author: [:], play: 520)))?.video)
    #expect(missing.author.isEmpty && missing.ownerID == nil)
    var oldForward = videoPost(author: reposter, play: 520)
    oldForward["type"] = "DYNAMIC_TYPE_FORWARD"
    let noOriginal = try #require(DynamicEntry.parse(oldForward)?.video)
    #expect(noOriginal.author.isEmpty && noOriginal.ownerID == nil)
    oldForward["orig"] = original
    let withOriginal = try #require(DynamicEntry.parse(oldForward)?.video)
    #expect(withOriginal.author == "原视频UP主" && withOriginal.ownerID == 101)

    let owned = videoPost(author: videoAuthor, play: 520, owner: ["name": "稿件作者", "mid": 303])
    let video = try #require(DynamicEntry.parse(forward(owned))?.video)
    #expect(video.author == "稿件作者" && video.ownerID == 303)
  }

  @Test func partialArchiveOwnersOnlyInheritMatchingSourceIdentity() throws {
    let cases: [([String: Any], String, Int?)] = [
      (["mid": 101], "原视频UP主", 101), (["name": "原视频UP主"], "原视频UP主", 101),
      (["mid": 303], "", 303), (["name": "稿件作者"], "稿件作者", nil)
    ]
    for (owner, name, mid) in cases {
      let original = videoPost(author: videoAuthor, play: "520", owner: owner)
      let video = try #require(DynamicEntry.parse(forward(original))?.video)
      #expect(video.author == name && video.ownerID == mid)
    }
  }

  @Test func outerMediaKeepsPrecedenceOverAnUnrelatedOriginalArchive() throws {
    let original = videoPost(author: videoAuthor, play: "520")
    func post(major: [String: Any]) throws -> DynamicEntry {
      try #require(DynamicEntry.parse(["id_str": "2", "orig": original,
        "modules": ["module_author": reposter, "module_dynamic": ["major": major]]]))
    }
    let drawn = try post(major: ["draw": ["items": [["src": "picture"]]]])
    #expect(drawn.video == nil && drawn.pictures == ["picture"])
    let different = try post(major: ["archive": ["bvid": "BV1yy411c7mD", "stat": ["play": 28]]])
    let video = try #require(different.video)
    #expect(video.bvid == "BV1yy411c7mD" && video.views == 28)
    #expect(video.author.isEmpty && video.ownerID == nil)
  }

  @Test func dynamicVideoAcceptsNumericAndFormattedPlayCounts() throws {
    let cases: [(Any, Int)] = [
      (0, 0), (520, 520), ("520", 520), (" 1,234 ", 1_234), ("1.15万", 11_500),
      ("1.23亿", 123_000_000), ("10万+", 100_000), ("2.3萬", 23_000), ("3億", 300_000_000),
      ("--", 0), ("1万abc", 0), (true, 0), (-1, 0), ("92,23", 0), ("9223372036854775808", 0)
    ]
    for (value, expected) in cases {
      let video = try #require(DynamicEntry.parse(videoPost(author: videoAuthor, play: value))?.video)
      #expect(video.views == expected, "Unexpected view count for \(value)")
    }
  }

  @Test func parsesOrderedRunsAndRepostWithoutDroppingOriginal() throws {
    let resource: [String: Any] = ["text": "[星]", "size": 2, "id": 74, "package_id": "8",
      "webp_url": "//i0.hdslb.com/e.webp", "url": "https://i1.hdslb.com/poster.png"]
    let nodes: [[String: Any]] = [
      ["type": "RICH_TEXT_NODE_TYPE_TEXT", "text": "欢迎"],
      ["type": "RICH_TEXT_NODE_TYPE_AT", "text": "@小明", "rid": "951"],
      ["type": "RICH_TEXT_NODE_TYPE_EMOJI", "text": "[星]", "emoji": resource],
      ["type": "RICH_TEXT_NODE_TYPE_EMOJI", "text": "[星]", "emoji": resource],
      ["type": "RICH_TEXT_NODE_TYPE_WEB", "text": "站点", "jump_url": "https://example.org/?a=1&b=2"],
      ["type": "RICH_TEXT_NODE_TYPE_NEW", "orig_text": "<原文>"],
    ]
    let source = "欢迎@小明[星][星]站点<原文>"
    let original: [String: Any] = ["id_str": "123", "modules": [
      "module_author": ["mid": "419", "name": "示例作者", "face": "https://i0.hdslb.com/user.png"],
      "module_dynamic": ["desc": ["text": ""], "major": ["opus": ["summary": ["text": source, "rich_text_nodes": nodes]]]]
    ]]
    let post = try #require(DynamicEntry.parse(["id_str":"234", "modules":["module_dynamic":["desc":["text":"转发"]]], "orig":original]))
    #expect(post.prose.copyText == "转发")
    let quote = try #require(post.quotation)
    #expect(quote.mid == 419)
    #expect(quote.url?.absoluteString == "https://t.bilibili.com/123")
    #expect(quote.prose.copyText == source)
    let runs = quote.prose.runs
    #expect(runs.count == 6)
    #expect(runs[1].kind == .person(951))
    #expect(runs[2].sourceRange == 5..<8)
    #expect(runs[3].sourceRange == 8..<11)
    guard case .picture(let emote) = runs[2].kind else { Issue.record("期待内联表情"); return }
    #expect(emote.large && emote.identifier == "74" && emote.pack == "8")
    #expect(emote.url.absoluteString == "https://i0.hdslb.com/e.webp")
    #expect(emote.alternatives.first?.absoluteString == "https://i1.hdslb.com/poster.png")
    #expect(CommentEmote.parse(["[星]": resource])["[星]"] == emote)
    #expect(runs[4].kind == .target("RICH_TEXT_NODE_TYPE_WEB", URL(string:"https://example.org/?a=1&b=2")))
    #expect(runs[5].kind == .unknown("RICH_TEXT_NODE_TYPE_NEW"))
    #expect(runs[5].text == "<原文>")
  }

  @Test func unavailableImageAndUnknownOriginalKeepReadableText() {
    let prose = DynamicProse.parse(["text": "表情[无权限]", "rich_text_nodes": [
      ["text": "表情"], ["type":"RICH_TEXT_NODE_TYPE_EMOJI","text":"[无权限]","emoji":["url":"invalid:asset"]]
    ]])
    #expect(prose.copyText == "表情[无权限]")
    #expect(prose.runs.last?.kind == .words)
    #expect(QuotedPost(["type":"DYNAMIC_TYPE_NONE"])?.unavailable != nil)
    #expect(DynamicProse.webURL("javascript:alert(1)") == nil)
    #expect(DynamicProse.parse(["text":"&amp;"]).copyText == "&amp;")
  }

  // Two independently colored 2×2 frames. ImageIO encoded GIF and APNG,
  // libwebp encoded WebP. No file extension is provided to the decoder.
  @Test(arguments: [
    "UklGRoQAAABXRUJQVlA4WAoAAAACAAAAAQAAAQAAQU5JTQYAAAD/////AABBTk1GKAAAAAAAAAAAAAEAAAEAAHgAAAJWUDhMDwAAAC8BQAAABxD9j/4HIqL/AQBBTk1GKAAAAAAAAAAAAAEAAAEAAEoBAABWUDhMDwAAAC8BQAAABxDR//4HIqL/AQA=",
    "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACGFjVEwAAAACAAAAAPONk3AAAAABc1JHQgCuzhzpAAAARGVYSWZNTQAqAAAACAABh2kABAAAAAEAAAAaAAAAAAADoAEAAwAAAAEAAQAAoAIABAAAAAEAAAACoAMABAAAAAEAAAACAAAAAO0YvKoAAAAaZmNUTAAAAAAAAAACAAAAAgAAAAAAAAAAAHgD6AAApEX1ngAAABBJREFUCB1j/M8AAkxgkgEADR0BA6rT6bUAAAAaZmNUTAAAAAEAAAACAAAAAgAAAAAAAAAAAUoD6AAAL4snCQAAABdmZEFUAAAAAggdY2Rg+M/AwMAExEAAAAsfAQMosWTiAAAAAElFTkSuQmCC",
    "R0lGODdhAgACAKIAAAAAAAAA//8AAP///wAAAAAAAAAAAAAAACH5BAUMAAQALAAAAAACAAIAAAMDKCoJACH5BAUhAAQALAAAAAACAAIAAAMDGBoJADs="
  ])
  func decodesFramesDurationAndMotionFallback(_ fixture: String) throws {
    let data = try #require(Data(base64Encoded: fixture))
    let animation = try EmoteSequence(data: data, motion: true)
    #expect(animation.frames.count == 2)
    #expect(abs(animation.ends[0] - 0.12) < 0.001)
    #expect(abs(animation.ends[1] - 0.45) < 0.001)
    #expect(animation.index(at: 0.2) == 1)
    #expect(animation.index(at: 0.46) == 0)
    let first = try #require(animation.frames[0].dataProvider?.data) as Data
    let second = try #require(animation.frames[1].dataProvider?.data) as Data
    #expect(first != second)
    let poster = try EmoteSequence(data: data, motion: false)
    #expect(poster.frames.count == 1)
    #expect(poster.index(at: 9) == 0)
  }
}
