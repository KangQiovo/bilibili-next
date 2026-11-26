#if DEBUG
  import Foundation
  import SwiftUI
  import UIKit

  /// Synthetic UI scenarios. This session intercepts every request; no real account is read or written.
  final class MobileUIFixture: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var feedLoads: [String: Int] = [:]
    private static var readKinds: Set<String> = []
    private static var failed = false
    private static var loginPollFailed = false
    private static var qrRequests = 0
    private static var coins = ProcessInfo.processInfo.arguments.contains("--qa-coins-full") ? 2 : 0
    private static var liked = false
    private static var favorited = false
    private static let followLock = NSLock()
    private static var fixtureFollows: Set<Int> = []
    private static var failedFollowRead = false
    private static var failedFollowWrite = false

    private static func formFields(_ request: URLRequest) -> [URLQueryItem] {
      var body = request.httpBody ?? Data()
      if body.isEmpty, let input = request.httpBodyStream {
        input.open()
        defer { input.close() }
        var bytes = [UInt8](repeating: 0, count: 512)
        while body.count < 16_384 {
          let count = input.read(&bytes, maxLength: bytes.count)
          if count <= 0 { break }
          body.append(contentsOf: bytes.prefix(count))
        }
      }
      var form = URLComponents()
      form.percentEncodedQuery = String(data: body, encoding: .utf8)
      return form.queryItems ?? []
    }

    private static func followResponse(for request: URLRequest, path: String) -> (Int, String, [String: Any]) {
      let cookie = request.value(forHTTPHeaderField: "Cookie") ?? ""
      guard cookie.contains("DedeUserID=1"), cookie.contains("SESSDATA=fixture") else {
        return (-101, "测试账号未登录", [:])
      }
      if path == "/x/relation" {
        let target = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "fid" }
        guard request.httpMethod == "GET", let mid = Int(target?.value ?? ""), mid > 0 else {
          return (-400, "无效的关注查询", [:])
        }
        return followLock.withLock {
          if ProcessInfo.processInfo.arguments.contains("--qa-follow-errors") && !failedFollowRead {
            failedFollowRead = true
            return (-500, "测试读取失败", [:])
          }
          return (0, "", ["mid": mid, "attribute": fixtureFollows.contains(mid) ? 2 : 0])
        }
      }
      let fields = formFields(request)
      func field(_ name: String) -> String? { fields.first { $0.name == name }?.value }
      guard request.httpMethod == "POST", field("csrf") == "fixture",
        let mid = Int(field("fid") ?? ""), mid > 1, let action = field("act"), ["1", "2"].contains(action)
      else { return (-400, "无效的关注请求", [:]) }
      return followLock.withLock {
        if ProcessInfo.processInfo.arguments.contains("--qa-follow-errors") && !failedFollowWrite {
          failedFollowWrite = true
          return (-500, "测试写入失败", [:])
        }
        if action == "1" { fixtureFollows.insert(mid) } else { fixtureFollows.remove(mid) }
        return (0, "", [:])
      }
    }

    private static let downloadsDirectory = FileManager.default.temporaryDirectory
      .appendingPathComponent("BiliGlass-QA-Downloads-\(UUID().uuidString)", isDirectory: true)
    private static let downloadFileContents = Data("isolated download UI fixture".utf8)
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("--qa-ui") }
    static var viewerID: Int? {
      let args = ProcessInfo.processInfo.arguments
      if args.contains("--qa-follow-guest") { return nil }
      return args.contains("--qa-follow-self") ? 11 : 1
    }
    static var downloadsEnabled: Bool {
      enabled && ProcessInfo.processInfo.arguments.contains("--qa-downloads")
    }
    private static func downloadFiles(_ name: String) -> [URL] {
      ["mp4", "danmaku.json", "xml"].map {
        downloadsDirectory.appendingPathComponent("\(name).\($0)")
      }
    }
    @MainActor static func makeDownloads() -> Downloads {
      precondition(downloadsEnabled)
      let downloads = Downloads(storageDirectory: downloadsDirectory)
      do {
        let samples: [(String, String, Bool?)] = [
          ("cache", "批量测试缓存", true), ("export", "批量测试外部导出", false),
          ("legacy-export", "批量测试旧导出", nil),
        ]
        downloads.saved = try samples.map { name, title, cached in
          let files = downloadFiles(name)
          for file in files { try downloadFileContents.write(to: file, options: .atomic) }
          return SavedDownload(
            id: UUID(), video: Video(bvid: name, title: title, cover: "", author: "本地测试", duration: 10, views: 0),
            cid: 1, quality: "1080P", path: files[0].path, date: .now,
            cached: cached, danmakuPath: files[1].path)
        }
        let pending = DownloadJob(
          video: Video(bvid: "pending", title: "批量测试暂停任务", cover: "", author: "本地测试", duration: 10, views: 0),
          cid: 1, qn: 80, folder: downloadsDirectory.appendingPathComponent("MediaCache"), cached: true)
        pending.cancelled = true
        pending.status = "已暂停"
        downloads.jobs = [pending]
        precondition(downloads.persist(), "Unable to persist isolated download UI fixture")
      } catch {
        preconditionFailure("Unable to prepare isolated download UI fixture: \(error)")
      }
      return downloads
    }
    @MainActor static func downloadState(_ downloads: Downloads) -> String {
      // Observe the message too, so failed operations refresh the disk evidence.
      _ = downloads.message
      let cacheFiles = downloadFiles("cache").filter { FileManager.default.fileExists(atPath: $0.path) }.count
      let exports = downloadFiles("export") + downloadFiles("legacy-export")
      let intactExports = exports.filter { (try? Data(contentsOf: $0)) == downloadFileContents }.count
      let indexURL = downloadsDirectory.appendingPathComponent("downloads.json")
      let index = (try? Data(contentsOf: indexURL)).flatMap { try? JSONDecoder().decode(DownloadIndex.self, from: $0) }
      return "records=\(downloads.saved.count);index=\(index?.saved.count ?? -1);cache-files=\(cacheFiles);intact-exports=\(intactExports);pending=\(downloads.jobs.filter { !$0.finished }.count)"
    }
    static var richDynamicsEnabled: Bool {
      enabled && ProcessInfo.processInfo.arguments.contains("--qa-rich-dynamics")
    }

    static var colorCoverTest: Bool { enabled && ProcessInfo.processInfo.arguments.contains("--qa-glass-covers") }

    private static var richDynamics: [[String: Any]] {
      let emote: [String: Any] = ["text": "[双色]", "size": 2, "package_id": 456,
        "gif_url": "https://i0.hdslb.com/qa/next-duo-motion"]
      let annotation: [[String: Any]] = [
        ["type": "RICH_TEXT_NODE_TYPE_TEXT", "text": "看示例动图"],
        ["type": "RICH_TEXT_NODE_TYPE_EMOJI", "text": "[双色]", "emoji": emote],
      ]
      let original: [String: Any] = ["id_str":"100", "modules":[
        "module_author":["mid":"713","name":"原动态作者"], "module_dynamic":[
          "major":["opus":["summary":["text": String(repeating: "可以展开的长文。", count: 40)]]]]]]
      let post: [String: Any] = ["id_str":"101", "basic": ["comment_id_str": "101", "comment_type": 17],
        "orig": original, "modules": [
        "module_author":["mid":714,"name":"转发作者"], "module_dynamic":[
          "desc":["text":"看示例动图[双色]", "rich_text_nodes": annotation]]]]
      guard ProcessInfo.processInfo.arguments.contains("--qa-mixed-dynamics") else { return [post] }
      return [post] + (102...119).map { id -> [String: Any] in
        var body: [String: Any] = ["desc": ["text": "动态正文 \(id)"]]
        if id == 104 {
          body["major"] = ["archive": ["bvid": "BV1xx411c7mD", "title": "动态内视频", "cover": "",
            "duration_text": "01:23", "stat": ["play": 520]]]
        } else if id == 105 {
          body["major"] = ["draw": ["items": (1...7).map { ["src": "https://i0.hdslb.com/qa/next-dynamic-picture-\($0)"] }]]
        }
        return ["id_str": String(id), "basic": ["comment_id_str": String(id), "comment_type": 17],
          "modules": ["module_author": ["mid": 1100 + id, "name": "动态作者 \(id)", "pub_time": "今天 12:00"],
            "module_dynamic": body]]
      }
    }

    static var sessionRestorationEnabled: Bool {
      ProcessInfo.processInfo.arguments.contains("--qa-session-restoration")
    }
    @MainActor static func makeSessionAPI() -> API {
      let configuration = URLSessionConfiguration.ephemeral
      configuration.protocolClasses = [MobileUIFixture.self]
      // Exercise real Keychain persistence without reading or replacing a real login.
      let api = API(loadCredentials: false, transport: URLSession(configuration: configuration),
        credentialAccount: "qa-session-restoration")
      if ProcessInfo.processInfo.arguments.contains("--qa-session-seed") {
        try! api.saveClientLogin(StoredLogin(
          cookies: ["SESSDATA": "fixture", "bili_jct": "fixture", "DedeUserID": "1"],
          appCoinAuthorization: .init(accountID: 1, accessToken: "local-app-fixture", expires: .distantFuture)))
      }
      return api
    }
    static var empty: Bool { ProcessInfo.processInfo.arguments.contains("--qa-ui-empty") }
    @MainActor static func makeAPI() -> API {
      if ProcessInfo.processInfo.arguments.contains("--qa-pinch-anchor") {
        // Write the seed to the persistent domain so the actual gesture can update it.
        UserDefaults.standard.set(260.0, forKey: "feedCardWidth")
      }
      let configuration = URLSessionConfiguration.ephemeral
      configuration.protocolClasses = [MobileUIFixture.self]
      let api = API(loadCredentials: false, transport: URLSession(configuration: configuration))
      if let viewerID {
        api.cookies = ["SESSDATA": "fixture", "bili_jct": "fixture", "DedeUserID": String(viewerID)]
      }
      if ProcessInfo.processInfo.arguments.contains("--qa-app-coins") {
        api.appCoinAuthorization = .init(accountID: 1, accessToken: "local-app-fixture",
          expires: ProcessInfo.processInfo.arguments.contains("--qa-token-expired") ? .distantPast : .distantFuture)
      }
      return api
    }
    @MainActor static func openVideo(_ visit: MobileVideoVisit, store: Store) {
      store.playback.stop()
      let first = visit.bvid == "BV1xx411c7mD"
      store.playback.detail = Detail(
        video: Video(
          bvid: visit.bvid,
          title: first ? "导航测试视频 A" : "导航测试视频 B", cover: "", author: "导航测试 UP 主",
          duration: 180, views: 100, publishedAt: Date(timeIntervalSince1970: 1_790_000_000)),
        description: "用于检查逐层返回、评论草稿和阅读位置。",
        pages: [], aid: first ? 123 : 456, ownerID: 11,
        copyright: ProcessInfo.processInfo.arguments.contains("--qa-repost") ? 2 : 1)
      if ProcessInfo.processInfo.arguments.contains("--qa-sequences") {
        let video = store.playback.detail!.video
        store.playback.detail = Detail(video: video, description: "分 P 与合集同时存在的测试视频",
          pages: [Page(id: 101, title: "第一部分", number: 1), Page(id: 102, title: "第二部分", number: 2)], aid: 123, ownerID: 11,
          collection: VideoCollection(title: "测试合集", items: [
            PlaybackQueueItem(bvid: visit.bvid, cid: 101, title: "当前视频"),
            PlaybackQueueItem(bvid: "BV1yy411c7mD", cid: 201, title: "合集下一视频")]))
      }
      store.playback.selectedCID = ProcessInfo.processInfo.arguments.contains("--qa-sequences") ? 101 : 0
      store.playback.positionSeconds = visit.resume?.position ?? 42
      store.playback.isPlaying = false
    }
    @MainActor static var image: UIImage {
      UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 800)).image { context in
        UIColor.systemBlue.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        UIColor.systemPink.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        UIColor.systemYellow.setFill()
        context.fill(CGRect(x: 600, y: 400, width: 600, height: 400))
      }
    }
    @MainActor static func captureInterface() {
      guard enabled || ProcessInfo.processInfo.arguments.contains("--qa-capture"),
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
        let window = scene.windows.first(where: \.isKeyWindow)
      else { return }
      let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
      }
      let folder = AppPaths.support.appendingPathComponent("QA")
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try? image.pngData()?.write(
        to: folder.appendingPathComponent("interface.png"), options: .atomic)
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
      Self.lock.lock()
      defer { Self.lock.unlock() }
      let path = request.url?.path ?? ""
      if Self.colorCoverTest, path.hasPrefix("/qa/glass-cover-"), let url = request.url {
        // Alternating synthetic covers make glass sampling visible without network access.
        let png = path.hasSuffix("0") ? "iVBORw0KGgoAAAANSUhEUgAAACAAAAASCAIAAAC1qksFAAAAM0lEQVR4nGP4stAIDb10MENDlKhhGLWAoAXUNQ5TzagFhC0Y+qlo6Fsw9FPR0LdgyKciACzdjI4bhhUXAAAAAElFTkSuQmCC" : "iVBORw0KGgoAAAANSUhEUgAAACAAAAASCAIAAAC1qksFAAAAM0lEQVR4nGPQPTQBDfEnX0NDlKhhGLWAoAXUNQ5TzagFhC0Y+qlo6Fsw9FPR0LdgyKciAKxmIOqG39YuAAAAAElFTkSuQmCC"
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
          headerFields: ["Content-Type": "image/png"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(base64Encoded: png)!)
        client?.urlProtocolDidFinishLoading(self)
        return
      }
      if Self.richDynamicsEnabled, path == "/qa/next-duo-motion", let url = request.url {
        let image = Data(base64Encoded: "R0lGODdhAgACAKIAAAAAAAAA//8AAP///wAAAAAAAAAAAAAAACH5BAUMAAQALAAAAAACAAIAAAMDKCoJACH5BAUhAAQALAAAAAACAAIAAAMDGBoJADs=")!
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
          headerFields: ["Content-Type": "image/gif"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: image)
        client?.urlProtocolDidFinishLoading(self)
        return
      }
      let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
      let system = query.contains { $0.name == "session_type" && $0.value == "7" }
      let populated = ProcessInfo.processInfo.arguments.contains("--qa-ui-pages")
      let retention = ProcessInfo.processInfo.arguments.contains("--qa-feed-retention")
      let page = Int(query.first { ["fresh_idx", "pn", "display_id"].contains($0.name) }?.value ?? "1") ?? 1
      let feedKey = path + (query.first { $0.name == "from_region" }?.value ?? "")
      if retention && page == 1 { Self.feedLoads[feedKey, default: 0] += 1 }
      let generation = Self.feedLoads[feedKey, default: 1]
      let count = retention ? (ProcessInfo.processInfo.arguments.contains("--qa-short-feed") ? 2 : 24) : 6
      let largeFixture = ProcessInfo.processInfo.arguments.contains("--qa-1000-cards")
        && path == "/x/web-interface/wbi/index/top/feed/rcmd"
      let fixtureCount = largeFixture ? 1000 : count
      let videos: [[String: Any]] = (1...fixtureCount).map { rawIndex in
        let index = rawIndex + (retention ? (page - 1) * count : 0)
        var video: [String: Any] = [
          "bvid": index == 1 ? "BV1xx411c7mD" : "BV1yy411c7mD\(index)",
          "title": retention ? "浏览测试 \(index) · 刷新 \(generation)" : index == 1 ? "一条很长的视频标题，用于检查多行截断、封面和上下间距" : "界面测试视频 \(index)",
          "owner": ["name": "测试 UP 主"], "duration": 180,
          "pic": Self.colorCoverTest ? "https://i0.hdslb.com/qa/glass-cover-\(index % 2)" : "",
        ]
        if ProcessInfo.processInfo.arguments.contains("--qa-recommendation-feedback") {
          video["aid"] = index
          video["track_id"] = "qa-feed-\(index)"
          video["owner"] = ["name": "测试 UP 主", "mid": 100 + index]
        }
        return video
      }
      var data: [String: Any] = [:]
      var code = 0
      var message = ""
      if ProcessInfo.processInfo.arguments.contains("--qa-showcase"), path == "/pgc/season/index/result" {
        let genre = query.first { $0.name == "season_type" }?.value ?? ""
        let page = query.first { $0.name == "page" }?.value ?? "1"
        if let id = Int(genre), page == "1" {
          let file = URL.documentsDirectory.appending(path: "QA/catalog-\(id).json")
          if let contents = try? Data(contentsOf: file),
             let json = (try? JSONSerialization.jsonObject(with: contents)) as? [String: Any] {
            data = json["data"] as? [String: Any] ?? [:]
          }
        }
      } else if ProcessInfo.processInfo.arguments.contains("--qa-showcase"), path == "/pgc/view/web/season" {
        let id = Int(query.first { $0.name == "season_id" }?.value ?? "") ?? 0
        data = ["season_id": id, "title": "目录选集测试",
                "evaluate": "在正常目录入口打开选集",
                "episodes": [["id": id, "cid": 42, "bvid": "BV1xx411c7mD", "title": "第 1 集"]]]
      } else if path == "/x/frontend/finger/spi" {
        data = ["b_3": "local-device-fixture", "b_4": "local-device-fixture-4"]
      } else if path == "/x/passport-tv-login/qrcode/auth_code" {
        Self.qrRequests += 1
        data = ["auth_code": "local-qr-fixture", "url": "https://passport.bilibili.com/fixture"]
      } else if path == "/x/passport-tv-login/qrcode/poll" {
        if ProcessInfo.processInfo.arguments.contains("--qa-login-network-loss") {
          if !Self.loginPollFailed {
            Self.loginPollFailed = true
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)); return
          }
          if Self.qrRequests > 1 {
            code = 86038; message = "测试失败：返回前台不应替换原二维码"
          } else { code = 86039 }
        } else { code = 86039 } // Never persist a synthetic login to Keychain.
      } else if path == "/x/relation" || path == "/x/relation/modify" {
        (code, message, data) = Self.followResponse(for: request, path: path)
      } else if path == "/x/web-interface/feedback/dislike",
                ProcessInfo.processInfo.arguments.contains("--qa-recommendation-feedback") {
        let fields = Self.formFields(request)
        func field(_ name: String) -> String? { fields.first { $0.name == name }?.value }
        let creatorFeedback = ProcessInfo.processInfo.arguments.contains("--qa-creator-feedback")
        let id = Int(field("id") ?? "") ?? 0
        if request.httpMethod != "POST" || field("csrf") != "fixture"
            || !(creatorFeedback ? (1...count).contains(id) : id == 1)
            || field("track_id") != "qa-feed-\(id)" || field("mid") != String(100 + id)
            || field("reason_id") != (creatorFeedback ? "4" : "1") {
          code = -400
          message = "推荐反馈请求参数不匹配"
        }
      } else if path == "/x/web-interface/archive/relation" {
        data = ["like": Self.liked, "coin": Self.coins, "favorite": Self.favorited]
      } else if path == "/x/v2/view/coin/add" || path == "/x/v2/view/like/triple" {
        if ProcessInfo.processInfo.arguments.contains("--qa-coin-timeout") {
          client?.urlProtocol(self, didFailWithError: URLError(.timedOut)); return
        }
        if ProcessInfo.processInfo.arguments.contains("--qa-coin-error") {
          code = -101; message = "请重新登录后再试"
        } else {
          if path.hasSuffix("triple") { Self.coins = 2; Self.liked = true; Self.favorited = true }
          else { Self.coins = min(2, Self.coins + 1) }
          data = ["like": Self.liked]
        }
      } else if path == "/x/web-interface/archive/like" {
        Self.liked.toggle()
      } else if path == "/x/web-interface/coin/add" || path == "/x/web-interface/archive/like/triple" {
        code = -401; message = "测试要求使用客户端授权"
      } else if populated && path == "/x/web-interface/wbi/index/top/feed/rcmd" {
        data = ["item": videos]
      } else if populated && (path == "/x/web-interface/popular" || path == "/x/v2/history/toview")
      {
        data = ["list": videos]
      } else if populated && path == "/x/web-interface/region/feed/rcmd" {
        data = ["archives": videos]
      } else if populated && path == "/pgc/season/index/result" {
        data = ["list": [["season_id": 341, "title": "本地频道示例", "cover": "", "index_show": "第 1 集"]]]
      } else if path == "/x/web-interface/card" {
        data = [
          "card": ["mid": 11, "name": "导航测试 UP 主", "sign": "这是用于界面检查的测试个人主页"], "archive_count": 1,
        ]
      } else if path == "/x/tag/archive/tags", ProcessInfo.processInfo.arguments.contains("--qa-video-tags") {
        data = ["items": [["tag_id": 37, "tag_name": "中文 C++ & 50% / #1 (BV1yy411c7mD)!"]]]
      } else if path == "/x/space/wbi/arc/search" {
        data = [
          "list": [
            "vlist": [
              ["bvid": "BV1yy411c7mD", "title": "导航测试视频 B", "author": "导航测试 UP 主", "duration": 180]
            ]
          ]
        ]
      } else if path == "/x/emote/user/panel/web" {
        data = ["packages": (1...2).map { group in
          ["id": group, "text": "表情组 \(group)", "emote": (1...60).map { index in
            ["text": "[组\(group)-\(index)]", "url": "https://i0.hdslb.com/fixture-\(group)-\(index).png"]
          }] as [String: Any]
        }]
      } else if path == "/x/v2/reply/add" {
        data = ["success_toast": "回复成功", "reply": ["rpid": 2, "root": 1,
          "member": ["mid": "1", "uname": "本地测试"], "content": ["message": "通知回复测试"], "ctime": 1_790_000_001]]
      } else if path == "/x/v2/reply/reply" {
        data = ["root": ["rpid": 1], "replies": [], "page": ["count": 0]]
      } else if path.hasPrefix("/x/v2/reply") && ProcessInfo.processInfo.arguments.contains("--qa-long-comments") {
        let replies: [[String: Any]] = (1...36).map { number in
          ["rpid": number, "member": ["mid": "\(number)", "uname": "读者 \(number)"],
           "content": ["message": "第 \(number) 条评论"], "ctime": 1_790_000_000]
        }
        data = ["cursor": ["is_end": true, "all_count": replies.count], "replies": replies]
      } else if path.hasPrefix("/x/v2/reply") {
        let links = ProcessInfo.processInfo.arguments.contains("--qa-reply-links")
        let children: [[String: Any]] = links ? [
          ["rpid": 2, "root": 1, "member": ["mid": "12", "uname": "楼中楼读者"],
           "content": ["message": "楼中楼的原文", "pictures": [["img_src": "fixture:gallery"]]]]
        ] : []
        data = [
          "cursor": ["is_end": true, "all_count": 1],
          "replies": [
            [
              "rpid": 1, "member": ["mid": "11", "uname": "导航测试 UP 主"],
              "content": ["message": links ? "https : // example . com/a?pwd=AbC#part-2\n原文[微笑] 与 https://example.org/B" : "可以实现一层一层返回吗？"],
              "ctime": 1_790_000_000, "replies": children, "rcount": children.count,
            ]
          ],
        ]
      } else if path.hasSuffix("/send_msg"), ProcessInfo.processInfo.arguments.contains("--qa-private-video-share") {
        var raw = request.httpBody ?? Data()
        if raw.isEmpty, let input = request.httpBodyStream {
          input.open()
          defer { input.close() }
          var bytes = [UInt8](repeating: 0, count: 1024)
          while raw.count < 16_384 {
            let count = input.read(&bytes, maxLength: bytes.count)
            if count <= 0 { break }
            raw.append(contentsOf: bytes.prefix(count))
          }
        }
        var form = URLComponents()
        form.percentEncodedQuery = String(data: raw, encoding: .utf8)
        func field(_ name: String) -> String? { form.queryItems?.first { $0.name == name }?.value }
        let payload = field("msg[content]").flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        if field("msg[receiver_id]") == "11", field("msg[msg_type]") == "1",
          let content = payload?["content"] as? String,
          content.contains("\nhttps://www.bilibili.com/video/BV1xx411c7mD") {
          data = ["msg_key": "shared-video-fixture"]
        } else {
          code = -400
          message = "测试分享与预期不同（字节 \(raw.count)，接收者 \(field("msg[receiver_id]") ?? "无")，类型 \(field("msg[msg_type]") ?? "无")）"
        }
      } else if path.hasSuffix("get_sessions") {
        if ProcessInfo.processInfo.arguments.contains("--qa-ui-error") && !Self.failed {
          Self.failed = true
          client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
          return
        }
        var entries: [[String: Any]] = []
        for index in 1...(system ? 2 : 8) {
          let timestamp = 1_790_000_000 - index * 3600
          let name: String
          if system {
            name = "系统通知 \(index)"
          } else if index == 1 {
            name = "很长的会话名称也需要正确对齐与换行"
          } else {
            name = "测试会话 \(index)"
          }
          let last: [String: Any] = [
            "msg_key": String(index), "msg_type": 1,
            "msg_seqno": String(index), "timestamp": timestamp,
            "content": "{\"content\":\"这是一条用于检查间距和截断的本地示例消息。\"}",
          ]
          let entry: [String: Any] = [
            "talker_id": index + (system ? 100 : 10),
            "session_type": system ? 7 : 1, "session_ts": Int64(timestamp) * 1_000_000,
            "unread_count": index == 1 ? 105 : index == 3 ? 2 : 0,
            "account_info": ["name": name], "last_msg": last,
          ]
          entries.append(entry)
        }
        data = ["session_list": Self.empty ? [] : entries, "has_more": 0]
      } else if path == "/x/msgfeed/unread" {
        data = ["reply": Self.empty || Self.readKinds.contains("reply") ? 0 : 4,
          "at": Self.empty || Self.readKinds.contains("at") ? 0 : 2,
          "like": Self.empty || Self.readKinds.contains("like") ? 0 : 12]
      } else if path.hasSuffix("single_unread") {
        data = ["follow_unread": Self.empty ? 0 : 122, "unfollow_unread": 0]
      } else if path == "/x/msgfeed/like" {
        Self.readKinds.insert("like")
        data = ["total": ["cursor": ["is_end": true], "items": Self.empty ? [] : [
          ["id": 100, "counts": 12, "like_time": 1_790_000_000,
            "users": [["mid": 11, "nickname": "示例用户"]],
            "item": ["business": "视频", "title": "我发布的视频标题", "uri": "https://www.bilibili.com/video/BV1xx411c7mD/"]],
          ["id": 101, "counts": 1, "like_time": 1_790_000_000,
            "users": [["mid": 12, "nickname": "另一位用户"]],
            "item": ["business": "评论", "title": "这里是我发表的评论。"]]
        ]]]
      } else if path.hasPrefix("/x/msgfeed/") {
        Self.readKinds.insert(String(path.split(separator: "/").last ?? ""))
        data = [
          "items": Self.empty
            ? []
            : [
              [
                "id": 1, "reply_time": 1_790_000_000,
                "user": ["mid": 11, "nickname": "示例用户"],
                "item": [
                  "subject_id": 123, "source_id": 1, "root_id": 0, "business_id": 1,
                  "source_content": "这是一条本地互动通知，展示回复正文。", "target_reply_content": "这里显示被回复的原文。",
                ],
              ]
            ],
          "cursor": ["is_end": true],
        ]
      } else if path.hasSuffix("fetch_session_msgs") {
        data = [
          "messages": [
            [
              "msg_key": "1", "msg_seqno": "1", "sender_uid": 11, "msg_type": 1,
              "timestamp": 1_790_000_000, "content": "{\"content\":\"本地会话内容\"}",
            ],
            [
              "msg_key": "2", "msg_seqno": "2", "sender_uid": 11, "msg_type": 2,
              "timestamp": 1_790_000_001, "content": "{\"url\":\"fixture:gallery\"}",
            ],
          ], "has_more": 0,
        ]
        if ProcessInfo.processInfo.arguments.contains("--qa-message-video") {
          var messages = data["messages"] as? [[String: Any]] ?? []
          messages.append([
            "msg_key": "3", "msg_seqno": "3", "sender_uid": 11, "msg_type": 7,
            "timestamp": 1_790_000_002,
            "content": "{\"source\":5,\"bvid\":\"BV1xx411c7mD\",\"title\":\"消息中的视频\"}",
          ])
          data["messages"] = messages
        }
      } else if path == "/x/polymer/web-dynamic/v1/feed/all" {
        let entries = Self.richDynamicsEnabled ? Self.richDynamics : []
        let videoOnly = query.contains { $0.name == "type" && $0.value == "video" }
        data = ["items": videoOnly ? entries.filter { DynamicEntry.parse($0)?.video != nil } : entries,
                "has_more": false]
      } else if path == "/x/v3/fav/folder/created/list-all" {
        data = [
          "list": populated
            ? [
              ["id": 1, "title": "公开收藏夹", "media_count": 6, "attr": 2],
              ["id": 2, "title": "私密收藏夹", "media_count": 6, "attr": 3],
            ] : []
        ]
      } else if path == "/x/v3/fav/resource/list" {
        data = ["medias": videos]
      } else if path == "/x/web-interface/wbi/search/type" {
        let keyword = query.first { $0.name == "keyword" }?.value ?? ""
        if keyword == "失败" {
          client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
          return
        }
        if ProcessInfo.processInfo.arguments.contains("--qa-video-tags"),
          query.contains(where: { $0.name == "search_type" && $0.value == "video" })
        {
          // Decode the keyword as an HTTP form query to catch a lost literal plus.
          var form = URLComponents()
          form.percentEncodedQuery = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
            .percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
          let term = form.queryItems?.first { $0.name == "keyword" }?.value ?? ""
          data = ["result": (1...18).map { index in
            ["bvid": String(format: "BV%010d", index), "title": "标签搜索结果 \(index) " + term]
          }]
        } else {
          data = [
            "result": Self.empty
              ? [] : [["mid": 11, "uname": "搜索用户 " + keyword, "usign": "本地用户搜索结果", "fans": 42]]
          ]
        }
      } else if path == "/x/web-interface/nav" {
        if Self.sessionRestorationEnabled {
          if ProcessInfo.processInfo.arguments.contains("--qa-session-offline") {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return
          }
          if ProcessInfo.processInfo.arguments.contains("--qa-session-expired")
            || !(request.value(forHTTPHeaderField: "Cookie") ?? "").contains("SESSDATA=fixture") {
            code = -101
          }
        }
        data = ["mid": 1, "uname": "本地测试", "isLogin": true, "money": 10.0 - Double(Self.coins)]
        if ProcessInfo.processInfo.arguments.contains("--qa-video-tags") {
          data["wbi_img"] = [
            "img_url": "https://example.invalid/7cd084941338484aae1ad9425b84077c.png",
            "sub_url": "https://example.invalid/4932caff0ff746eab6f01bf08b70ac45.png",
          ]
        }
      }
      let response = HTTPURLResponse(
        url: request.url!, statusCode: 200, httpVersion: nil,
        headerFields: ["Content-Type": "application/json"])!
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(
        self,
        didLoad: (try? JSONSerialization.data(withJSONObject: ["code": code, "message": message, "data": data])) ?? Data())
      client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
  }

  /// Visible only in the isolated downloads fixture, exposing actual disk state to UI tests.
  struct MobileUIDownloadProbe: View {
    @Bindable var downloads: Downloads
    var body: some View {
      Text(MobileUIFixture.downloadState(downloads))
        .font(.system(size: 8, design: .monospaced)).padding(3)
        .background(.ultraThinMaterial)
        .accessibilityIdentifier("qa-download-state")
        .allowsHitTesting(false)
    }
  }
#endif
