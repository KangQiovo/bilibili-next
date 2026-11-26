import XCTest

@MainActor final class HomePostureTests: XCTestCase {
  private func launch(home: String, hidden: String = "") -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-feed-retention",
      "-startPage", home, "-hiddenNavigationItems", hidden, "-navigationItemOrder", "",
      "-showRecommended", "YES", "-showPopular", "YES", "-refreshHomeOnReturn", "YES"]
    app.launch()
    return app
  }

  func testPinchingADynamicVideoChangesDensityWithoutOpeningIt() {
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-rich-dynamics", "--qa-mixed-dynamics", "--qa-pinch-anchor",
                           "-startPage", "dynamic"]
    app.launch()
    let filter = app.segmentedControls["dynamic-type-filter"]
    if !filter.waitForExistence(timeout: 4) { app.buttons["动态"].tap() }
    filter.buttons["视频"].tap()
    let video = app.buttons["dynamic-video-104"]
    let player = app.descendants(matching: .any)["player-viewport"].firstMatch
    XCTAssertTrue(video.waitForExistence(timeout: 8))
    let expanded = video.frame
    for _ in 0..<3 where video.frame.height > expanded.height - 4 {
      video.pinch(withScale: 0.3, velocity: -1.6)
      XCTAssertFalse(player.exists, "缩小卡片后仍在动态")
    }
    let compact = video.frame
    XCTAssertLessThan(compact.height, expanded.height - 4)
    for _ in 0..<3 where video.frame.height < compact.height + 4 {
      video.pinch(withScale: 1.9, velocity: 1.8)
      XCTAssertFalse(player.exists, "放大卡片后仍在动态")
    }
    XCTAssertGreaterThan(video.frame.height, compact.height + 4)
    let attachment = XCTAttachment(string: "expanded=\(expanded) compact=\(compact) expandedAgain=\(video.frame)")
    attachment.name = "dynamic-video-pinch"
    attachment.lifetime = .keepAlways
    add(attachment)
    filter.buttons["全部"].tap()
    let feed = app.scrollViews["dynamic-feed"]
    let first = app.buttons["creator-714"]
    XCTAssertTrue(first.waitForExistence(timeout: 5))
    let startY = first.frame.minY
    let upper = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.34))
    let lower = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.72))
    lower.press(forDuration: 0.1, thenDragTo: upper)
    XCTAssertTrue(!first.isHittable || first.frame.minY < startY - 20,
                  "Creator frame moved from y=\(startY) to \(first.frame) in \(feed.frame)")
    for _ in 0..<4 where !filter.isHittable { upper.press(forDuration: 0.1, thenDragTo: lower) }
    filter.buttons["视频"].tap()
    XCTAssertTrue(video.waitForExistence(timeout: 5))
    video.tap()
    XCTAssertTrue(player.waitForExistence(timeout: 8), "正常点按可以打开视频")
  }

  func testRegionEntryDefaultsAndExplicitCatalogStartup() {
    let app = launch(home: "regions")
    XCTAssertTrue(app.buttons["刷新直播"].waitForExistence(timeout: 12))
    XCTAssertTrue(app.buttons["home-live"].isSelected)
    app.buttons["home-bangumi"].tap()
    XCTAssertTrue(app.buttons["刷新追番"].waitForExistence(timeout: 8))
    app.buttons["home-regions"].tap()
    XCTAssertTrue(app.buttons["刷新直播"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["home-live"].isSelected)
    app.terminate()

    let specific = launch(home: "cinema")
    XCTAssertTrue(specific.buttons["刷新影视"].waitForExistence(timeout: 12))
    XCTAssertTrue(specific.buttons["home-cinema"].isSelected)
    specific.terminate()

    let hidden = launch(home: "regions", hidden: "live")
    XCTAssertTrue(hidden.buttons["刷新追番"].waitForExistence(timeout: 12))
    XCTAssertTrue(hidden.buttons["home-bangumi"].isSelected)
    XCTAssertFalse(hidden.buttons["home-live"].exists)
  }

  /// Device Hub supplies the native screen and hinge changes. To opt in, set
  /// NEXT_HOME_NATIVE_POSES=1 on the runner. After applying each named pose,
  /// write the active framebuffer PNG width and height (e.g. "1398 2034")
  /// into its .ready file in the runner's Documents/HomePostures directory.
  func testLoadedHomeSurvivesAllSixNativeDuoPoses() throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["NEXT_HOME_NATIVE_POSES"] == "1",
                      "Run with the Device Hub posture controls")
    try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4",
                      "Requires iPhone Duo")
    continueAfterFailure = false
    let directory = URL.documentsDirectory.appendingPathComponent("HomePostures", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let poses = ["outer-portrait", "outer-landscape", "inner-landscape", "inner-book",
                 "inner-portrait", "inner-seat"]
    let app = launch(home: "recommend")
    let first = app.buttons["video-card-BV1xx411c7mD"]
    XCTAssertTrue(first.waitForExistence(timeout: 12))
    var coverPixels = 0

    for feed in ["recommend", "animation"] {
      if feed == "animation" {
        app.buttons["home-regions"].tap()
        XCTAssertTrue(app.buttons["刷新直播"].waitForExistence(timeout: 8))
        let animation = app.buttons["home-region-1005"]
        if !animation.isHittable { app.scrollViews["home-region-tabs"].swipeLeft() }
        animation.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 8))
      }
      XCTAssertTrue(first.label.contains("刷新 1"), first.label)
      app.buttons["home-refresh"].tap()
      let secondGeneration = NSPredicate(format: "label CONTAINS %@", "刷新 2")
      XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: secondGeneration, object: first)],
                                    timeout: 10), .completed)
      let cards = [first, app.buttons["video-card-BV1yy411c7mD2"], app.buttons["video-card-BV1yy411c7mD3"]]
      let baseline = cards.map(\.label)
      let order = feed == "recommend" ? poses : Array(poses.reversed())
      for name in order {
        let stage = feed + "-" + name
        let marker = directory.appendingPathComponent(stage + ".ready")
        if FileManager.default.fileExists(atPath: marker.path) { try FileManager.default.removeItem(at: marker) }
        try Data(stage.utf8).write(to: directory.appendingPathComponent("requested"), options: .atomic)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
          FileManager.default.fileExists(atPath: marker.path)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 150), .completed, "Awaiting Device Hub pose " + stage)
        let portrait = name.hasSuffix("portrait") || name.hasSuffix("seat")
        // XCUIApplication.frame can continue to describe the outer display while
        // the app is visible on the inner one. Use the native display capture.
        let dimensions = try String(contentsOf: marker, encoding: .utf8)
          .split(separator: " ").compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        XCTAssertEqual(dimensions.count, 2)
        let width = dimensions[0], height = dimensions[1], shortSide = min(width, height)
        XCTAssertEqual(height > width, portrait, stage)
        if coverPixels == 0 { coverPixels = shortSide }
        if name.hasPrefix("outer") {
          XCTAssertEqual(shortSide, coverPixels, stage)
        } else {
          XCTAssertGreaterThan(shortSide, coverPixels, stage)
        }
        let selected = app.buttons[feed == "recommend" ? "home-recommend" : "home-region-1005"]
        XCTAssertTrue(selected.isSelected, stage)
        XCTAssertEqual(app.buttons["home-regions"].isSelected, feed == "animation", stage)
        XCTAssertEqual(cards.map(\.label), baseline, "A shape change replaced the selected feed: " + stage)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = stage
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let result = "\(stage) framebuffer=\(width)x\(height) list=\(app.scrollViews["browse-list"].frame.size) \(baseline.joined(separator: " | "))\n"
        try result.write(to: directory.appendingPathComponent(stage + ".result"), atomically: true, encoding: .utf8)
      }
    }
  }
}
