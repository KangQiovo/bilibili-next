import XCTest
import UIKit

@MainActor final class MobileSmokeTests: XCTestCase {
  private func exerciseImmersivePosture(_ pose: String, accessibilityText: Bool = false) throws {
    XCUIDevice.shared.orientation = pose == "book" ? .landscapeLeft : .portrait
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", "r1-color-check.mp4", pose == "seat" ? "--qa-duo-observe" : "--qa-duo-regions"]
    if pose == "book" { app.launchArguments.append("--qa-duo-wide-canvas") }
    if accessibilityText {
      app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    }
    app.launch()
    let posture = app.buttons["qa-duo-posture"]
    XCTAssertTrue(posture.waitForExistence(timeout: 15), "Install the local color-bar film in Documents/QA")
    func select(_ name: String) {
      posture.tap()
      app.buttons["qa-posture-" + name].tap()
    }
    func snapshot() -> [String: String] {
      let pieces = (posture.value as? String ?? "").split(separator: " ")
      return Dictionary(uniqueKeysWithValues: pieces.compactMap { field in
        let pair = field.split(separator: "=", maxSplits: 1)
        return pair.count == 2 ? (String(pair[0]), String(pair[1])) : nil
      })
    }

    if pose == "seat" { try requireSystemSeat(in: app) } else { select(pose) }
    let back = app.buttons["player-fullscreen-back"]
    if !back.exists {
      let full = app.buttons["player-fullscreen-toggle"]
      if !full.isHittable { app.otherElements["player-viewport"].firstMatch.tap() }
      XCTAssertTrue(full.waitForExistence(timeout: 5))
      full.tap()
    }
    if pose == "seat" { _ = try orientSeatCanvas(in: app, portrait: true) }
    let play = app.buttons["player-play-pause"]
    if !play.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.32)).tap() }
    XCTAssertTrue(play.waitForExistence(timeout: 6))
    if play.value as? String == "正在播放" { play.tap() }
    let paused = NSPredicate(format: "value == %@", "已暂停")
    expectation(for: paused, evaluatedWith: play); waitForExpectations(timeout: 6)
    let before = snapshot()
    for key in ["player", "item", "surface"] {
      XCTAssertNotNil(Int(before[key] ?? "", radix: 16), "Missing native object identity for \(key)")
    }
    let slider = app.sliders["player-progress"]
    XCTAssertTrue(slider.isHittable)
    if pose == "seat" { attachSeatScreen("r1-seat-control-groups", app: app) }
    else { attach("r1-" + pose + "-control-groups", app: app) }
    let values = try XCTUnwrap(before["canvas"]).split(separator: ",").compactMap { Double($0) }
    guard values.count == 4 else { return XCTFail("No measured player canvas in \(before)") }
    let canvas = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    XCTAssertGreaterThan(canvas.width, 0)
    XCTAssertGreaterThan(canvas.height, 0)
    if pose == "book" { XCTAssertGreaterThan(canvas.width, canvas.height) }
    else { XCTAssertGreaterThan(canvas.height, canvas.width) }
    let measuredSize = try XCTUnwrap(before["size"]).split(separator: "x").compactMap { Double($0) }
    guard measuredSize.count == 2 else { return XCTFail("Invalid canvas size in \(before)") }
    // The edge-to-edge film may extend beyond the navigation host's safe proposal.
    XCTAssertGreaterThanOrEqual(canvas.width + 1, measuredSize[0])
    XCTAssertGreaterThanOrEqual(canvas.height + 1, measuredSize[1])
    XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(canvas))
    if pose == "seat" {
      try verifySeatControlTiles(in: app, canvas: canvas, accessibilityText: accessibilityText)
      if accessibilityText { return }
    }
    let targets = [play, slider, app.buttons["player-skip-back"], app.buttons["player-skip-forward"]]
      + (pose == "seat" ? [back, app.buttons["player-touch-lock"], app.buttons["player-tools"]] : [])
    let frames = targets.map { ($0.identifier, $0.frame) }
    let measurements = XCTAttachment(string: "probe=\(before)\n\(frames)")
    measurements.name = "r1-" + pose + "-screen-coordinates"
    measurements.lifetime = .keepAlways
    add(measurements)
    // XCTest includes the system dock in the application frame on Duo. Use the player's
    // own on-screen origin and extent to compare complete hit targets with the hinge.
    let seam = pose == "book" ? canvas.minX + canvas.width * 0.48 : try XCTUnwrap(horizontalDivision(in: before)).midY
    for (name, frame) in frames {
      XCTAssertGreaterThan(frame.width, 0, name)
      XCTAssertGreaterThan(frame.height, 0, name)
      if pose == "book", slider.frame.midX < seam {
        XCTAssertLessThanOrEqual(frame.maxX, seam + 0.5, name)
      } else {
        XCTAssertGreaterThanOrEqual(pose == "book" ? frame.minX : frame.minY, seam - 0.5, name)
      }
      XCTAssertTrue(canvas.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(name) \(frame) outside \(canvas)")
    }
    if pose == "book" {
      let origin = app.coordinate(withNormalizedOffset: .zero)
      let picture = app.descendants(matching: .any)["video-player"].firstMatch.frame
      func tapLeaf(_ x: CGFloat) {
        origin.withOffset(CGVector(dx: x - app.frame.minX, dy: picture.minY + picture.height * 0.32 - app.frame.minY)).tap()
      }
      var moves: [String] = []
      let beganOnLeft = slider.frame.midX < seam
      for left in [!beganOnLeft, beganOnLeft, !beganOnLeft, beganOnLeft] {
        tapLeaf(canvas.minX + canvas.width * (left ? 0.25 : 0.75))
        let arrived = NSPredicate { _, _ in
          slider.exists && (left ? slider.frame.maxX <= seam + 1 : slider.frame.minX >= seam - 1)
        }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: arrived, object: nil)], timeout: 4)
        XCTAssertEqual(result, .completed, "Timeline failed to follow the tapped half: left=\(left)")
        for control in targets + [app.buttons["player-quality"], app.buttons["player-tools"]] {
          XCTAssertTrue(control.exists, control.identifier)
          XCTAssertTrue(left ? control.frame.maxX <= seam + 1 : control.frame.minX >= seam - 1, control.identifier)
        }
        XCTAssertEqual(play.value as? String, "已暂停")
        moves.append("left=\(left) slider=\(slider.frame) play=\(play.frame) movie=\(picture)")
      }
      let result = XCTAttachment(string: moves.joined(separator: "\n"))
      result.name = "book-left-right-controls"
      result.lifetime = .keepAlways
      add(result)
    }
    if pose == "book" {
      app.buttons["player-touch-lock"].tap()
      select("flat")
      let unlock = app.buttons["player-touch-lock"]
      if !unlock.exists { app.descendants(matching: .any)["video-player"].firstMatch.tap() }
      XCTAssertTrue(unlock.waitForExistence(timeout: 6))
      XCTAssertEqual(unlock.label, "解锁触控")
      unlock.tap()
      XCTAssertEqual(play.value as? String, "已暂停")
      let flat = snapshot()
      for key in ["size", "canvas", "player", "item", "surface", "mounts", "pip", "cid"] { XCTAssertEqual(before[key], flat[key], key) }
      XCTAssertEqual(flat["pose"], "flat")
      select(pose)
    }
    XCTAssertTrue(slider.isHittable)
    let ready = snapshot()
    let thumb = try XCTUnwrap(ready["thumb"]).split(separator: ",").compactMap { Double($0) }
    guard thumb.count == 6 else { return XCTFail("No on-screen slider thumb in \(ready)") }
    // A Duo can keep a second window on its sleeping cover. Synthesize the
    // drag on the window that actually contains this timeline.
    let playerWindow = app.windows.containing(.slider, identifier: "player-progress").firstMatch
    let base = playerWindow.coordinate(withNormalizedOffset: .zero)
    let origin = playerWindow.frame.origin
    func touch(_ x: Double, _ y: Double) -> XCUICoordinate {
      base.withOffset(CGVector(dx: x - origin.x, dy: y - origin.y))
    }
    let destinationX = thumb[2] + 0.55 * (thumb[4] - thumb[2])
    let destinationY = thumb[3] + 0.55 * (thumb[5] - thumb[3])
    touch(thumb[0], thumb[1]).press(forDuration: 0.15, thenDragTo: touch(destinationX, destinationY))
    let seekDeadline = Date().addingTimeInterval(8)
    var sought = snapshot()
    func nearTarget(_ field: String) -> Bool { (20...30).contains(Double(sought[field] ?? "") ?? -1) }
    while !(nearTarget("time") && nearTarget("mediaTime")), Date() < seekDeadline {
      RunLoop.current.run(until: Date().addingTimeInterval(0.1))
      sought = snapshot()
    }
    let seekEvidence = XCTAttachment(string: "Before=\(ready)\nAfter=\(sought)\nDrag from \(thumb[0]),\(thumb[1]) to \(destinationX),\(destinationY)")
    seekEvidence.name = "r1-" + pose + "-committed-seek"
    seekEvidence.lifetime = .keepAlways
    add(seekEvidence)
    XCTAssertEqual(Int(sought["starts"] ?? ""), (Int(ready["starts"] ?? "") ?? -1) + 1, "\(sought)")
    XCTAssertEqual(sought["cancels"], ready["cancels"], "\(sought)")
    XCTAssertEqual(Int(sought["scrubs"] ?? ""), (Int(ready["scrubs"] ?? "") ?? -1) + 1, "\(sought)")
    XCTAssertTrue(nearTarget("target") && nearTarget("time") && nearTarget("mediaTime"), "\(sought)")
    XCTAssertEqual(sought["playing"], "false")
    if pose == "seat" {
      let comments = app.buttons["player-open-comments"]
      if !comments.isHittable { app.buttons["player-tools"].swipeLeft() }
      XCTAssertTrue(comments.isHittable)
      comments.tap()
      let restore = app.buttons["player-close-information"]
      XCTAssertTrue(restore.waitForExistence(timeout: 6))
      restore.tap()
      XCTAssertTrue(slider.isHittable)
    }
    let after = snapshot()
    let continuity = XCTAttachment(string: "Initial=\(before)\nRestored=\(after)")
    continuity.name = "r1-" + pose + "-session-continuity"
    continuity.lifetime = .keepAlways
    add(continuity)
    for key in ["size", "canvas", "player", "item", "surface", "mounts", "pip", "cid"] { XCTAssertEqual(before[key], after[key], key) }
  }

  func testR1BookSameWindowAndPlayer() throws { try exerciseImmersivePosture("book") }
  func testR1SeatSameWindowAndPlayer() throws { try exerciseImmersivePosture("seat") }
  func testSeatConsoleTilesAtAccessibilitySize() throws { try exerciseImmersivePosture("seat", accessibilityText: true) }

  func testSeatDanmakuComposerAboveKeyboardRetainsDraft() throws {
    try verifySeatComposer(online: false)
  }

  func testPortraitVideoAndLargeTypeSeatComposerFitAboveKeyboard() throws {
    try verifySeatComposer(online: false, tallFilm: true)
  }

  func testOnlineSeatDraftWithKeyboard() throws {
    guard ProcessInfo.processInfo.environment["BILI_IOS_LIVE_TEST"] == "1" else {
      throw XCTSkip("Read-only online composer and video test")
    }
    try verifySeatComposer(online: true)
  }

  private func duoReadout(in app: XCUIApplication) -> [String: String] {
    let value = app.buttons["qa-duo-posture"].value as? String ?? ""
    return Dictionary(uniqueKeysWithValues: value.split(separator: " ").compactMap { field in
      let pair = field.split(separator: "=", maxSplits: 1)
      return pair.count == 2 ? (String(pair[0]), String(pair[1])) : nil
    })
  }

  private func horizontalDivision(in readout: [String: String]) -> CGRect? {
    (readout["nativeDivisionFrames"] ?? "").split(separator: ";").compactMap { frame -> CGRect? in
      let v = frame.split(separator: ",").compactMap { Double($0) }
      guard v.count == 4, v[2] > v[3], v[2] > 0 else { return nil }
      return CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
    }.first
  }

  private func isSystemSeat(_ value: [String: String]) -> Bool {
    let screen = value["nativeDisplay"]?.split(separator: "x").compactMap { Int($0) }.sorted()
    return screen == [2007, 2853] && value["nativeHinge"] == "partiallyOpen" && horizontalDivision(in: value) != nil
  }

  private func requireSystemSeat(in app: XCUIApplication) throws {
    guard isSystemSeat(duoReadout(in: app)) else { throw XCTSkip("Requires an active Duo inner display with a native horizontal hinge") }
  }

  private func verifySystemSeatPlacement(in app: XCUIApplication, readout: [String: String], stage: String) throws {
    let seam = try XCTUnwrap(horizontalDivision(in: readout))
    let film = app.descendants(matching: .any)["video-player"].firstMatch.frame
    let console = app.scrollViews["player-seat-console"].frame
    let placement = XCTAttachment(string: "film=\(film) hinge=\(seam) console=\(console)")
    placement.name = "native-placement-" + stage; placement.lifetime = .keepAlways; add(placement)
    XCTAssertLessThanOrEqual(film.maxY, seam.minY + 2)
    XCTAssertGreaterThanOrEqual(console.minY, seam.maxY - 2)
  }

  func testSystemSeatTracksNativeDuoTransitions() throws {
    guard ProcessInfo.processInfo.environment["BILI_DUO_NATIVE_TRANSITIONS"] == "1" else {
      throw XCTSkip("Device Hub must change the active physical Duo display and hinge posture during this test")
    }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", "r1-color-check.mp4", "--qa-duo-observe", "-interfaceAnimations", "NO", "-loopVideo", "YES"]
    app.launch()
    let monitor = app.buttons["qa-duo-posture"]
    XCTAssertTrue(monitor.waitForExistence(timeout: 15))
    let fullscreen = app.buttons["player-fullscreen-toggle"]
    XCTAssertTrue(fullscreen.waitForExistence(timeout: 10))
    fullscreen.tap()
    let play = app.buttons["player-play-pause"]
    if !play.exists { app.descendants(matching: .any)["video-player"].firstMatch.tap() }
    if play.value as? String == "正在播放" { play.tap() }
    let initial = duoReadout(in: app)
    for key in ["player", "item"] { XCTAssertNotNil(Int(initial[key] ?? "", radix: 16), key) }
    for stage in ["cover", "flat", "seat", "unfolded", "seat-again"] {
      let request = XCTAttachment(string: stage)
      request.name = "native-await-" + stage; request.lifetime = .keepAlways; add(request)
      var measured = initial
      let seatStage = stage.hasPrefix("seat")
      let ready = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
        measured = duoReadout(in: app)
        let size = measured["viewport"]?.split(separator: "x").compactMap { Int($0) } ?? []
        if stage == "cover" { return measured["nativeDisplay"] == "1398x2034" && measured["nativeHinge"] == "closed" }
        guard measured["nativeDisplay"] == "2007x2853", size.count == 2, size[1] > size[0] else { return false }
        if seatStage { return isSystemSeat(measured) }
        return measured["nativeHinge"] == "fullyOpen" && measured["nativeDivisions"] == "0"
      }, object: nil)
      XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 110), .completed, "stage=\(stage) observed=\(measured)")
      let evidence = XCTAttachment(string: measured.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
      evidence.name = "native-state-" + stage; evidence.lifetime = .keepAlways; add(evidence)
      for key in ["player", "item", "cid"] { XCTAssertEqual(initial[key], measured[key], key) }
      let seat = app.scrollViews["player-seat-console"]
      if !play.exists { app.descendants(matching: .any)["video-player"].firstMatch.tap() }
      if seatStage {
        XCTAssertTrue(seat.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["player-seat-compose"].isHittable)
        try verifySystemSeatPlacement(in: app, readout: measured, stage: stage)
      } else {
        XCTAssertFalse(seat.exists)
        XCTAssertFalse(app.buttons["player-seat-compose"].exists)
        XCTAssertTrue(app.sliders["player-progress"].exists)
      }
      attachSeatScreen("native-fullscreen-" + stage, app: app)
    }
  }

  func testSystemBookKeepsStandardTransport() throws {
    guard ProcessInfo.processInfo.environment["BILI_DUO_NATIVE_TRANSITIONS"] == "1" else {
      throw XCTSkip("Requires rotating a half-open Duo from native seat to native book")
    }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", "r1-color-check.mp4", "--qa-duo-observe", "-interfaceAnimations", "NO", "-loopVideo", "YES"]
    app.launch()
    let monitor = app.buttons["qa-duo-posture"]
    XCTAssertTrue(monitor.waitForExistence(timeout: 15))
    app.buttons["player-fullscreen-toggle"].tap()
    let play = app.buttons["player-play-pause"]
    if !play.exists { app.descendants(matching: .any)["video-player"].firstMatch.tap() }
    if play.value as? String == "正在播放" { play.tap() }
    let original = duoReadout(in: app)
    XCTAssertTrue(isSystemSeat(original), "Start the active inner display in native seat posture")
    XCTAssertTrue(app.scrollViews["player-seat-console"].waitForExistence(timeout: 5))
    try verifySystemSeatPlacement(in: app, readout: original, stage: "before-book")
    let rotate = XCTAttachment(string: "Rotate the active inner display once; keep the hinge partially open")
    rotate.name = "native-await-book"; rotate.lifetime = .keepAlways; add(rotate)
    var readout: [String: String] = [:]
    let book = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
      readout = duoReadout(in: app)
      let size = readout["viewport"]?.split(separator: "x").compactMap { Int($0) } ?? []
      return size.count == 2 && size[0] > size[1]
        && readout["nativeDisplay"] == "2007x2853" && readout["nativeHinge"] == "partiallyOpen"
        && readout["nativeDivisions"] == "1" && readout["nativeHorizontalDivisions"] == "0"
    }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [book], timeout: 85), .completed, "Expected a system book posture: \(readout)")
    let film = app.descendants(matching: .any)["video-player"].firstMatch
    let slider = app.sliders["player-progress"]
    if !slider.exists { film.tap() }
    XCTAssertTrue(slider.waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["player-open-comments"].isHittable)
    XCTAssertFalse(app.scrollViews["player-seat-console"].exists)
    XCTAssertFalse(app.buttons["player-seat-compose"].exists)
    for key in ["player", "item", "cid"] { XCTAssertEqual(original[key], readout[key], key) }
    let evidence = XCTAttachment(string: readout.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
    evidence.name = "native-state-book"; evidence.lifetime = .keepAlways; add(evidence)
    attachSeatScreen("native-fullscreen-book", app: app)
  }

  /// A Duo can expose different physical orientation axes for its cover and
  /// folded inner display. Verify the rendered viewport after rotating it.
  private func orientSeatCanvas(in app: XCUIApplication, portrait: Bool) throws -> CGRect {
    func canvas() -> CGRect {
      let values = duoReadout(in: app)["viewport"]?.split(separator: "x").compactMap { Double($0) } ?? []
      guard values.count == 2 else { return .zero }
      return CGRect(x: 0, y: 0, width: values[0], height: values[1])
    }
    func matches() -> Bool {
      let bounds = canvas()
      return min(bounds.width, bounds.height) > 100 && (portrait ? bounds.height > bounds.width : bounds.width > bounds.height)
    }
    if matches() { return canvas() }
    if ProcessInfo.processInfo.environment["BILI_DUO_ACTIVE_DISPLAY_ROTATION"] == "1" {
      let stage = XCTAttachment(string: "Please rotate the active Duo display to \(portrait ? "portrait" : "landscape")")
      stage.name = "duo-rotate-active-display-" + (portrait ? "portrait" : "landscape")
      stage.lifetime = .keepAlways; add(stage)
      let observed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in matches() }, object: nil)
      if XCTWaiter.wait(for: [observed], timeout: 55) == .completed { return canvas() }
    }
    let rotations: [UIDeviceOrientation] = portrait ? [.portrait, .landscapeLeft, .landscapeRight] : [.landscapeLeft, .landscapeRight, .portrait]
    var attempts: [String] = []
    for rotation in rotations {
      XCUIDevice.shared.orientation = rotation
      let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in matches() }, object: nil)
      if XCTWaiter.wait(for: [ready], timeout: 5) == .completed { return canvas() }
      let info = duoReadout(in: app)
      attempts.append("orientation=\(rotation.rawValue) viewport=\(info["viewport"] ?? "?") canvas=\(info["canvas"] ?? "?") size=\(info["size"] ?? "?")")
    }
    XCTFail("Duo did not expose the requested \(portrait ? "portrait" : "landscape") canvas: \(attempts)")
    throw NSError(domain: "Duo UITests", code: 1)
  }

  func testLandscapeHorizontalDivisionKeepsStandardTransport() throws {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", "r1-color-check.mp4", "--qa-duo-regions", "--qa-duo-wide-canvas",
                           "-autoPlay", "NO", "-interfaceAnimations", "NO"]
    app.launch()
    let chooser = app.buttons["qa-duo-posture"]
    XCTAssertTrue(chooser.waitForExistence(timeout: 12))
    chooser.tap()
    app.buttons["qa-posture-seat"].tap()
    if !app.buttons["player-fullscreen-back"].exists { app.buttons["player-fullscreen-toggle"].tap() }
    let frame = try orientSeatCanvas(in: app, portrait: false)
    XCTAssertGreaterThan(frame.width, frame.height)
    XCTAssertTrue(app.buttons["player-open-comments"].isHittable)
    XCTAssertTrue(app.sliders["player-progress"].isHittable)
    XCTAssertFalse(app.scrollViews["player-seat-console"].exists)
    XCTAssertFalse(app.buttons["player-seat-compose"].exists)
    XCTAssertFalse(app.descendants(matching: .any)["player-seat-brightness"].firstMatch.exists)
  }

  func testLandscapeFoldKeepsOriginalDanmakuAndPlayerAcrossRotation() throws {
    guard ProcessInfo.processInfo.environment["BILI_DUO_ACTIVE_DISPLAY_ROTATION"] == "1" else {
      throw XCTSkip("Requires rotation of the Duo's active physical display")
    }
    try verifyLandscapeFoldDanmaku(acrossRotation: true)
  }

  func testLandscapeFoldUsesOriginalDanmakuAndKeyboardDismissal() throws {
    try verifyLandscapeFoldDanmaku(acrossRotation: false)
  }

  func testBookDanmakuPreservesScrolledReadingPosition() throws {
    guard ProcessInfo.processInfo.environment["BILI_DUO_BOOK_READING_TEST"] == "1" else {
      throw XCTSkip("Requires a Duo simulator in its native landscape book posture")
    }
    try verifyLandscapeFoldDanmaku(acrossRotation: false, checkReadingPosition: true)
  }

  private func verifyLandscapeFoldDanmaku(acrossRotation: Bool, checkReadingPosition: Bool = false) throws {
    guard checkReadingPosition || ProcessInfo.processInfo.environment["BILI_IOS_LIVE_TEST"] == "1" else {
      throw XCTSkip("Read-only online test for the original video information form")
    }
    XCUIDevice.shared.orientation = .landscapeLeft
    let app = XCUIApplication()
    let nativeOrientation = checkReadingPosition || acrossRotation || ProcessInfo.processInfo.environment["BILI_DUO_NATIVE_LANDSCAPE"] == "1"
    let source = checkReadingPosition ? ["--qa-ui", "--qa-navigation"] : ["--qa-video", "BV1JpyazXEUD"]
    app.launchArguments = source + [nativeOrientation ? "--qa-duo-observe" : "--qa-duo-regions",
                                    "--qa-from-start", "-autoPlay", "NO", "-interfaceAnimations", "NO"]
    if !nativeOrientation {
      app.launchArguments.append("--qa-duo-wide-canvas")
    }
    app.launch()
    defer { XCUIDevice.shared.orientation = .portrait }
    let posture = app.buttons["qa-duo-posture"]
    XCTAssertTrue(posture.waitForExistence(timeout: 10))
    if !nativeOrientation {
      posture.tap()
      app.buttons["qa-posture-seat"].tap()
    }
    if !app.buttons["player-fullscreen-back"].exists { app.buttons["player-fullscreen-toggle"].tap() }
    let landscape = try orientSeatCanvas(in: app, portrait: false)
    XCTAssertGreaterThan(landscape.width, landscape.height)
    let openComments = app.buttons["player-open-comments"]
    XCTAssertTrue(openComments.waitForExistence(timeout: 6))
    let seat = app.scrollViews["player-seat-console"]
    XCTAssertFalse(seat.exists)
    XCTAssertFalse(app.buttons["player-seat-compose"].exists)
    XCTAssertTrue(app.sliders["player-progress"].isHittable)
    let original = duoReadout(in: app)
    if checkReadingPosition {
      XCTAssertEqual(original["nativeHinge"], "partiallyOpen")
      XCTAssertEqual(original["nativeHorizontalDivisions"], "0")
    }
    attachSeatScreen("duo-landscape-fold-standard-transport", app: app)
    openComments.tap()
    let field = app.textFields["danmaku-input"]
    XCTAssertTrue(field.waitForExistence(timeout: 8))
    let information = app.scrollViews["player-information"]
    for _ in 0..<12 where !field.isHittable {
      let delta = field.frame.midY - information.frame.midY
      let distance = min(0.72, max(0.20, abs(delta) / max(1, information.frame.height)))
      let from = delta > 0 ? 0.85 : 0.15
      let to = from + (delta > 0 ? -distance : distance)
      let start = information.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: from))
      let end = information.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: to))
      start.press(forDuration: 0.1, thenDragTo: end, withVelocity: XCUIGestureVelocity(rawValue: 110),
                  thenHoldForDuration: 0.4)
    }
    if !field.isHittable { attachSeatScreen("duo-landscape-danmaku-position", app: app) }
    XCTAssertTrue(field.isHittable, "field=\(field.frame) information=\(information.frame) viewport=\(landscape)")
    let film = app.descendants(matching: .any)["video-player"].firstMatch
    XCTAssertTrue(film.exists)
    let originalFilm = film.frame
    XCTAssertGreaterThan(originalFilm.width, 0)
    XCTAssertGreaterThan(originalFilm.height, 0)
    var originalRow: CGRect?
    if checkReadingPosition {
      let startY = field.frame.minY
      let start = information.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.76))
      let end = information.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.61))
      start.press(forDuration: 0.15, thenDragTo: end, withVelocity: XCUIGestureVelocity(rawValue: 100), thenHoldForDuration: 0.5)
      originalRow = field.frame
      XCTAssertGreaterThan(startY - field.frame.minY, 40, "Start from a partially scrolled page")
      XCTAssertTrue(field.isHittable)
      attachSeatScreen("reading-before", app: app)
    }
    field.tap()
    let keyboard = app.keyboards.firstMatch
    XCTAssertTrue(keyboard.waitForExistence(timeout: 6))
    let letter = keyboard.keys.matching(NSPredicate(format: "label MATCHES[c] %@", "[a-z]")).allElementsBoundByIndex.first { $0.isHittable }
    try XCTUnwrap(letter, "The actual landscape software keyboard should offer a hittable key").tap()
    let space = keyboard.keys.matching(NSPredicate(format: "label IN[c] %@", ["space", "空格", "空格键", "空白"])).firstMatch
    if space.exists && space.isHittable { space.tap() }
    let draft = try XCTUnwrap(field.value as? String)
    XCTAssertFalse(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    XCTAssertNotEqual(draft, field.placeholderValue)
    let dismiss = app.buttons["danmaku-input-dismiss-keyboard"]
    let writingFilm = film.frame
    let inputGeometry = XCTAttachment(string: "app=\(app.frame) viewport=\(landscape) panel=\(information.frame) field=\(field.frame) keyboard=\(keyboard.frame) dismiss=\(dismiss.exists ? dismiss.frame : .zero) visible=\(dismiss.exists && dismiss.isHittable) nativeHinge=\(original["nativeHinge"] ?? "") beforeFilm=\(originalFilm) writingFilm=\(writingFilm)")
    inputGeometry.name = "duo-landscape-original-input-frames"; inputGeometry.lifetime = .keepAlways; add(inputGeometry)
    attachSeatScreen("duo-landscape-original-input", app: app)
    XCTAssertEqual(writingFilm.width, originalFilm.width, accuracy: 1)
    XCTAssertEqual(writingFilm.height, originalFilm.height, accuracy: 1)
    if let originalRow {
      XCTAssertLessThan(originalRow.maxY, keyboard.frame.minY - 48, "The row already clears the keyboard and its candidate strip")
      XCTAssertEqual(field.frame.minY, originalRow.minY, accuracy: 1)
    }
    XCTAssertTrue(dismiss.isHittable, "Dismiss must be reachable with the original editor")
    dismiss.tap()
    let finished = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      !dismiss.exists && (!keyboard.exists || !(letter?.isHittable ?? false))
    }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 6), .completed)
    if let originalRow {
      let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
        abs(field.frame.minY - originalRow.minY) <= 1
      }, object: nil)
      XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 3), .completed)
      attachSeatScreen("reading-after", app: app)
    }
    XCTAssertEqual(field.value as? String, draft)
    XCTAssertEqual(film.frame.width, originalFilm.width, accuracy: 1)
    XCTAssertEqual(film.frame.height, originalFilm.height, accuracy: 1)
    XCTAssertFalse(app.textFields["player-seat-danmaku-field"].exists)
    app.buttons["player-close-information"].tap()
    let restored = duoReadout(in: app)
    for key in ["player", "item", "cid"] { XCTAssertEqual(original[key], restored[key], key) }
    if !acrossRotation { return }
    let portrait = try orientSeatCanvas(in: app, portrait: true)
    XCTAssertGreaterThan(portrait.height, portrait.width)
    if isSystemSeat(duoReadout(in: app)) {
      XCTAssertTrue(seat.waitForExistence(timeout: 7))
      XCTAssertTrue(app.buttons["player-seat-compose"].isHittable)
    } else {
      XCTAssertTrue(app.sliders["player-progress"].isHittable)
      XCTAssertFalse(seat.exists)
      XCTAssertFalse(app.buttons["player-seat-compose"].exists)
    }
    let rotated = duoReadout(in: app)
    for key in ["player", "item", "cid"] { XCTAssertEqual(original[key], rotated[key], key) }
    XCTAssertEqual(original["playing"], rotated["playing"])
    attachSeatScreen(isSystemSeat(duoReadout(in: app)) ? "duo-portrait-fold-seat-transport" : "duo-portrait-inside-standard-transport", app: app)
    let geometry = XCTAttachment(string: "landscape=\(landscape) portrait=\(portrait) before=\(original) after=\(rotated)")
    geometry.name = "duo-fold-orientation-and-session"; geometry.lifetime = .keepAlways; add(geometry)
  }

  /// The Duo keeps both integrated displays registered. XCTest's primary
  /// screen may be its sleeping cover while UIKit is rendering on the inside.
  private func seatDisplay(in app: XCUIApplication) -> XCUIScreenshot {
    let logical = app.frame.size
    let expected = max(logical.width, logical.height) * UIScreen.main.scale
    let captures = XCUIScreen.screens.map { $0.screenshot() }
    func sizeError(_ shot: XCUIScreenshot) -> CGFloat {
      guard let raster = shot.image.cgImage else { return .greatestFiniteMagnitude }
      return abs(CGFloat(max(raster.width, raster.height)) - expected)
    }
    return captures.min { sizeError($0) < sizeError($1) } ?? XCUIScreen.main.screenshot()
  }

  @discardableResult
  private func attachSeatScreen(_ name: String, app: XCUIApplication) -> XCUIScreenshot {
    let shot = seatDisplay(in: app)
    let attachment = XCTAttachment(screenshot: shot)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
    return shot
  }

  private func verifySeatComposer(online: Bool, tallFilm: Bool = false) throws {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    let fixture = tallFilm ? "r1-portrait-color-check.mp4" : "r1-color-check.mp4"
    let source = online ? ["--qa-video", "BV1JpyazXEUD", "--qa-from-start"] : ["--qa-fixture", fixture]
    app.launchArguments = source + ["--qa-duo-observe", "-autoPlay", "NO", "-interfaceAnimations", "NO"]
    if tallFilm {
      app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    }
    app.launch()
    let posture = app.buttons["qa-duo-posture"]
    XCTAssertTrue(posture.waitForExistence(timeout: 12))
    try requireSystemSeat(in: app)
    let movie = app.descendants(matching: .any)["video-player"].firstMatch
    XCTAssertTrue(movie.waitForExistence(timeout: 12))
    let fullscreen = app.buttons["player-fullscreen-toggle"]
    if !fullscreen.isHittable { movie.tap() }
    XCTAssertTrue(fullscreen.waitForExistence(timeout: 5))
    fullscreen.tap()
    let canvas = try orientSeatCanvas(in: app, portrait: true)
    let compose = app.buttons["player-seat-compose"]
    if !compose.isHittable { movie.tap() }
    XCTAssertTrue(compose.waitForExistence(timeout: 6))
    let play = app.buttons["player-play-pause"]
    if play.value as? String == "正在播放" { play.tap() }
    let title = app.descendants(matching: .any)["player-seat-title"].firstMatch
    let originalHeader = title.frame
    let titleRow = app.buttons["player-tools"].frame
    let film = app.descendants(matching: .any)["video-player"].firstMatch
    let originalFilm = film.frame
    if tallFilm { XCTAssertLessThan(originalFilm.width, originalFilm.height) }
    let sessionBefore = duoReadout(in: app)
    if online { attachSeatScreen("seat-online-console", app: app) }
    compose.tap()
    let field = app.textFields["player-seat-danmaku-field"]
    let submit = app.buttons["player-seat-danmaku-submit"]
    let close = app.buttons["player-seat-danmaku-dismiss"]
    let keyboard = app.keyboards.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    XCTAssertTrue(keyboard.waitForExistence(timeout: 8), "Opening the composer should focus it")
    // On a newly opened Duo display the system keyboard can present its
    // one-time QuickPath introduction over the underlying letter keys.
    let introduction = NSPredicate(format: "label IN %@", ["Continue", "继续", "繼續"])
    for owner in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
      let dismissGuide = owner.buttons.matching(introduction).firstMatch
      if dismissGuide.exists && dismissGuide.isHittable { dismissGuide.tap(); break }
    }
    attachSeatScreen("seat-keyboard-active-screen", app: app)
    let presentation = XCTAttachment(string: "titleBefore=\(titleRow) field=\(field.frame) close=\(close.frame) " +
      "submit=\(submit.frame) keyboard=\(keyboard.frame) closeHittable=\(close.isHittable) readout=\(duoReadout(in: app))")
    presentation.name = "seat-keyboard-presentation"; presentation.lifetime = .keepAlways; add(presentation)
    XCTAssertFalse(title.exists)
    XCTAssertTrue(close.exists)
    XCTAssertTrue(submit.exists)
    XCTAssertFalse(submit.isEnabled)
    if canvas.intersection(keyboard.frame).height < 150 { field.tap() }
    let hinge = try XCTUnwrap(horizontalDivision(in: duoReadout(in: app)))
    for element in [field, submit, close] {
      XCTAssertLessThanOrEqual(element.frame.maxY, hinge.minY + 1, element.identifier)
    }
    XCTAssertTrue(field.isHittable && close.isHittable, "The candidate strip must leave input and dismissal reachable")
    let editor = app.descendants(matching: .any)["player-seat-danmaku-editor"].firstMatch
    XCTAssertTrue(editor.exists)
    XCTAssertGreaterThan(film.frame.height, 0)
    XCTAssertLessThanOrEqual(film.frame.maxY, editor.frame.minY + 0.5)
    XCTAssertGreaterThanOrEqual(film.frame.minY, canvas.minY - 1)
    XCTAssertEqual(film.frame.midX, originalFilm.midX, accuracy: 1)
    XCTAssertEqual(film.frame.width / film.frame.height, originalFilm.width / originalFilm.height, accuracy: 0.008)
    XCTAssertEqual(film.frame.height, min(originalFilm.height, editor.frame.minY - canvas.minY - 2), accuracy: 2)
    for key in ["player", "item", "surface", "mounts"] {
      XCTAssertEqual(duoReadout(in: app)[key], sessionBefore[key], key)
    }
    attachSeatScreen(online ? "seat-online-keyboard" : "seat-danmaku-keyboard", app: app)
    let allKeyboards = app.keyboards.allElementsBoundByIndex
    func visibleLetter(in keyboard: XCUIElement) -> XCUIElement {
      keyboard.keys.matching(NSPredicate(format: "label MATCHES[c] %@", "[a-z]")).allElementsBoundByIndex.first {
        $0.frame.width > 0 && $0.isHittable && canvas.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY))
      } ?? keyboard.keys.matching(identifier: "q").firstMatch
    }
    let keyframes = allKeyboards.map { keyboard in
      guard canvas.intersection(keyboard.frame).height >= 150 else { return "offscreen keyboard=\(keyboard.frame)" }
      let key = visibleLetter(in: keyboard)
      return "keyboard=\(keyboard.frame) key=\(key.exists ? key.frame : .zero) hittable=\(key.exists && key.isHittable)"
    }
    let hint = app.staticTexts["player-seat-danmaku-status"]
    let record = XCTAttachment(string: "window=\(app.frame) canvas=\(canvas) hinge=\(hinge) originalFilm=\(originalFilm) editor=\(editor.frame) status=\(hint.exists ? hint.frame : .zero) input=\(field.frame) " +
      "send=\(submit.frame) close=\(close.frame) closeHittable=\(close.isHittable) fieldHittable=\(field.isHittable) film=\(film.frame) keyboards=\(keyframes)")
    record.name = online ? "seat-online-keyboard-frames" : "seat-danmaku-keyboard-frames"
    record.lifetime = .keepAlways
    add(record)
    if !keyframes.contains(where: { $0.contains("hittable=true") }) {
      let hierarchy = XCTAttachment(string: app.debugDescription)
      hierarchy.name = "seat-keyboard-hierarchy"
      hierarchy.lifetime = .keepAlways
      add(hierarchy)
    }
    let onscreen = try XCTUnwrap(allKeyboards.first { keyboard in
      guard canvas.intersection(keyboard.frame).height >= 150 else { return false }
      let key = visibleLetter(in: keyboard)
      return key.exists && key.isHittable
    }, "Software keyboard is outside the app or its keys do not receive input. \(keyframes)")
    XCTAssertLessThanOrEqual(field.frame.maxY, onscreen.frame.minY + 1)
    let rowBottom = max(field.frame.maxY, close.frame.maxY, submit.frame.maxY)
    XCTAssertEqual(rowBottom, min(hinge.minY, onscreen.frame.minY) - 3, accuracy: 2)
    let firstLetter = visibleLetter(in: onscreen)
    firstLetter.tap()
    let space = onscreen.keys.matching(NSPredicate(format: "label IN[c] %@", ["space", "空格", "空格键", "空白"])).firstMatch
    if space.exists && space.isHittable { space.tap() }
    let message = try XCTUnwrap(field.value as? String)
    XCTAssertFalse(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    XCTAssertNotEqual(message, field.placeholderValue)
    XCTAssertEqual(submit.isEnabled, online)
    if online {
      XCTAssertTrue(submit.isHittable)
      attachSeatScreen("seat-online-draft", app: app)
    }
    if !online {
      let status = app.staticTexts["player-seat-danmaku-status"]
      XCTAssertTrue(status.label.contains("本地视频"))
    }
    XCTAssertTrue(close.isHittable)
    close.tap()
    XCTAssertTrue(title.waitForExistence(timeout: 6), "Closing the editor must restore the title")
    XCTAssertFalse(field.exists)
    let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      !keyboard.exists || canvas.intersection(keyboard.frame).height < 150 || !firstLetter.exists || !firstLetter.isHittable
    }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 6), .completed)
    XCTAssertEqual(title.frame.midY, originalHeader.midY, accuracy: 2)
    XCTAssertEqual(film.frame.minY, originalFilm.minY, accuracy: 1)
    XCTAssertEqual(film.frame.minX, originalFilm.minX, accuracy: 1)
    XCTAssertEqual(film.frame.width, originalFilm.width, accuracy: 1)
    XCTAssertEqual(film.frame.height, originalFilm.height, accuracy: 1)
    for key in ["player", "item", "surface", "mounts"] {
      XCTAssertEqual(duoReadout(in: app)[key], sessionBefore[key], key)
    }
    compose.tap()
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    XCTAssertEqual(field.value as? String, message)
    let letter = visibleLetter(in: keyboard)
    XCTAssertTrue(letter.isHittable)
    letter.tap()
    XCTAssertNotEqual(field.value as? String, message, "Touching a real letter must edit the draft")
    XCTAssertTrue(close.isHittable)
    close.tap()
    XCTAssertTrue(title.waitForExistence(timeout: 5))
  }

  private func verifySeatControlTiles(in app: XCUIApplication, canvas: CGRect, accessibilityText: Bool) throws {
    func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    let panel = app.scrollViews["player-seat-console"]
    let cluster = element("player-main-controls")
    let brightness = element("player-seat-brightness")
    let volume = element("player-seat-volume")
    XCTAssertTrue(panel.exists && cluster.exists && brightness.exists && volume.exists)
    let panelFrame = panel.frame
    let transport = ["player-skip-back", "player-play-pause", "player-skip-forward"].map { app.buttons[$0] }
    let frames = transport.map(\.frame)
    let hitAreas = zip(transport, frames).map { "\($0.identifier)=\($1)" }.joined(separator: "\n")
    let measurements = XCTAttachment(string: "cluster=\(cluster.frame)\n" + hitAreas)
    measurements.name = accessibilityText ? "seat-transport-large-text-frames" : "seat-transport-frames"
    measurements.lifetime = .keepAlways
    add(measurements)
    XCTAssertTrue(canvas.insetBy(dx: -1, dy: -1).contains(panelFrame))
    let availableWidth = panelFrame.width - 16
    for frame in frames {
      XCTAssertGreaterThanOrEqual(frame.height, 43.5)
      XCTAssertGreaterThanOrEqual(frame.width, 43.5)
      XCTAssertEqual(frame.width, cluster.frame.width / 3, accuracy: 2)
      XCTAssertTrue(cluster.frame.insetBy(dx: -1, dy: -1).contains(frame))
      XCTAssertEqual(frame.midY, frames[0].midY, accuracy: 2)
    }
    for i in 1..<frames.count {
      XCTAssertGreaterThanOrEqual(frames[i].minX, frames[i-1].maxX - 1)
      XCTAssertLessThanOrEqual(frames[i].minX - frames[i-1].maxX, 2)
    }
    XCTAssertLessThanOrEqual(brightness.frame.maxX, cluster.frame.minX + 1)
    XCTAssertGreaterThanOrEqual(volume.frame.minX, cluster.frame.maxX - 1)
    XCTAssertEqual(cluster.frame.midX, panelFrame.midX, accuracy: 3)
    for level in [brightness, volume] {
      XCTAssertGreaterThan(level.frame.height, level.frame.width)
      XCTAssertTrue(level.isHittable)
      XCTAssertFalse((level.value as? String ?? "").isEmpty)
    }
    let settings = app.buttons["player-tools"]
    XCTAssertLessThan(settings.frame.midX, element("player-seat-title").frame.midX)
    XCTAssertLessThanOrEqual(settings.frame.maxY, cluster.frame.minY + 1)
    XCTAssertTrue(settings.isHittable)
    if !accessibilityText {
      let play = transport[1]
      // The 45-second fixture can reach its end while XCTest waits for the
      // presentation. Start in its first ten seconds to exercise a real drag.
      let initialTime = try XCTUnwrap(Double(duoReadout(in: app)["mediaTime"] ?? ""))
      for _ in 0..<Int(initialTime / 10) {
        transport[0].tap()
      }
      func tapPlayEdge(_ fraction: CGFloat, expecting state: String) {
        let frame = play.frame
        let window = app.windows.containing(.button, identifier: "player-play-pause").firstMatch
        let origin = window.frame.origin
        let point = CGPoint(x: frame.minX + fraction * frame.width, y: frame.midY)
        let before = duoReadout(in: app)
        window.coordinate(withNormalizedOffset: .zero)
          .withOffset(CGVector(dx: point.x - origin.x, dy: point.y - origin.y)).tap()
        let changed = XCTWaiter.wait(for: [XCTNSPredicateExpectation(
          predicate: NSPredicate(format: "value == %@", state), object: play)], timeout: 5)
        let after = duoReadout(in: app)
        let evidence = XCTAttachment(string: "innerWindow=\(window.frame) play=\(frame) touch=\(point) before=\(before) after=\(after)")
        evidence.name = "seat-play-edge-\(Int(fraction * 100))"
        evidence.lifetime = .keepAlways
        add(evidence)
        XCTAssertEqual(changed, .completed, "Expected \(state) at \(point), observed \(play.value ?? "")")
      }
      tapPlayEdge(0.15, expecting: "正在播放")
      tapPlayEdge(0.85, expecting: "已暂停")
      func seconds() -> Int {
        (app.sliders["player-progress"].value as? String ?? "").split(separator: ":")
          .reduce(0) { $0 * 60 + (Int($1) ?? 0) }
      }
      let original = seconds()
      transport[2].tap()
      XCTAssertEqual(seconds(), original + 10, accuracy: 1)
      transport[0].tap()
      XCTAssertEqual(seconds(), original, accuracy: 1)
      let originalBrightness = brightness.value as? String
      brightness.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).tap()
      let lower = try XCTUnwrap(brightness.value as? String)
      brightness.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        .press(forDuration: 0.1, thenDragTo: brightness.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)))
      let higher = try XCTUnwrap(brightness.value as? String)
      #if targetEnvironment(simulator)
      // CoreSimulator versions with no display-brightness backend report the
      // same OS value even to a direct UIScreen write. Compare to that value.
      let screen = UIScreen.main
      let saved = screen.brightness
      screen.brightness = saved > 0.5 ? 0.2 : 0.8
      let canChangeDisplay = abs(screen.brightness - saved) > 0.05
      screen.brightness = saved
      if canChangeDisplay {
        XCTAssertNotEqual(lower, higher)
      } else {
        XCTAssertEqual(higher, "\(Int((saved * 100).rounded()))%")
        XCTAssertEqual(lower, higher)
      }
      #else
      XCTAssertNotEqual(lower, higher)
      #endif
      let levels = XCTAttachment(string: "brightness before=\(originalBrightness ?? "?") lower=\(lower) " +
        "higher=\(higher) volume=\(volume.value ?? "?") left=\(brightness.frame) center=\(cluster.frame) right=\(volume.frame)")
      levels.name = "seat-live-levels"
      levels.lifetime = .keepAlways
      add(levels)
    }
    let quality = app.buttons["player-quality"]
    let end = app.buttons["player-fullscreen-toggle"]
    for _ in 0..<3 where !end.isHittable || end.frame.maxY > panel.frame.maxY - 2 {
      panel.swipeUp()
    }
    XCTAssertTrue(end.isHittable)
    XCTAssertLessThanOrEqual(end.frame.maxY, panel.frame.maxY - 1)
    let keys = ["player-quality", "player-danmaku-toggle", "player-speed", "player-seat-compose",
                "player-open-comments", "player-fullscreen-toggle"]
    for key in keys {
      let button = app.buttons[key]
      XCTAssertTrue(button.exists, key)
      XCTAssertGreaterThanOrEqual(button.frame.height, 43.5, key)
      XCTAssertGreaterThanOrEqual(button.frame.width, 43.5, key)
    }
    let compose = app.buttons["player-seat-compose"]
    let speed = app.buttons["player-speed"]
    XCTAssertTrue(compose.frame.minX >= speed.frame.maxX - 1 || compose.frame.minY >= speed.frame.maxY - 1)
    XCTAssertEqual(quality.frame.minX, panelFrame.minX + 8, accuracy: 2)
    XCTAssertEqual(end.frame.maxX, panelFrame.maxX - 8, accuracy: 2)
    if accessibilityText && availableWidth < 630 {
      XCTAssertGreaterThan(end.frame.minY, quality.frame.minY + 44)
    }
    attach(accessibilityText ? "seat-tiled-tools-accessibility" : "seat-transport-and-levels", app: app)
    if accessibilityText {
      if !settings.isHittable { panel.swipeDown() }
      XCTAssertTrue(settings.isHittable)
      settings.tap()
      XCTAssertTrue(app.buttons["完成"].waitForExistence(timeout: 5))
      app.buttons["完成"].tap()
    }
  }

  func testR1GlassOverMovingFeedWithMiniPlayer() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-feed-retention", "--qa-glass-covers",
                           "-feedCardWidth", "230", "-appearance", "light"]
    app.launch()
    let first = app.buttons["video-card-BV1xx411c7mD"]
    XCTAssertTrue(first.waitForExistence(timeout: 15))
    first.tap()
    let back = app.buttons["return-from-player"]
    XCTAssertTrue(back.waitForExistence(timeout: 8))
    back.tap()
    let mini = app.buttons["mini-player-open"]
    XCTAssertTrue(mini.waitForExistence(timeout: 8))
    let mode = app.buttons["home-recommend"]
    let before = mode.frame
    attach("r1-glass-before-scroll", app: app)
    let scroll = app.scrollViews["browse-list"]
    scroll.swipeUp(velocity: .slow)
    XCTAssertTrue(mode.isHittable)
    XCTAssertTrue(mini.isHittable)
    XCTAssertEqual(mode.frame.midY, before.midY, accuracy: 2)
    attach("r1-glass-after-scroll", app: app)
  }

  func testHomeCoversContinueBehindFloatingBottomBars() throws {
    let app = XCUIApplication()
    let scroll = app.scrollViews["browse-list"]
    let first = app.buttons["video-card-BV1xx411c7mD"]
    let close = app.buttons["关闭播放器"]
    let homeTab = app.tabBars.buttons["首页"]
    var clipped: [String] = []

    for theme in ["light", "dark"] {
      app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-feed-retention", "--qa-glass-covers",
                             "-continuePlaybackOnReturn", "YES", "-autoLoadMore", "NO",
                             "-feedCardWidth", "230", "-feedFeatureCards", "NO", "-appearance", theme, "-startPage", "recommend"]
      app.launch()
      XCTAssertTrue(first.waitForExistence(timeout: 10))
      try XCTSkipUnless(isDuoDevice && app.frame.width >= 600 && app.frame.height > app.frame.width,
                        "Requires the portrait inner Duo display and its floating system tab bar")
      XCTAssertTrue(homeTab.waitForExistence(timeout: 5))
      let header = app.buttons["home-recommend"]
      let headerY = header.frame.midY
      // XCTest captures native inner-panel pixels, including upside-down portrait.
      // Locate the first known blue-green cover using its actual on-screen frame.
      let calibration = try DuoPanePixels(screenshot: seatDisplay(in: app))
      let card = first.frame
      let cx = Int(card.midX / app.frame.width * CGFloat(calibration.width))
      let cy = Int((card.minY + card.width * 0.25) / app.frame.height * CGFloat(calibration.height))
      func cool(_ rgb: [Int]) -> Bool { max(rgb[1], rgb[2]) - rgb[0] > 60 }
      let upright = cool(calibration.pixel(cx, cy))
      XCTAssertTrue(upright || cool(calibration.pixel(calibration.width - cx - 1, calibration.height - cy - 1)))

      func verifyCovers(_ state: String) throws {
        // The wide inner display exposes the page on both sides of the system capsules.
        // A long theme-colored strip can therefore be detected independently of the glass tint.
        var bestFraction = 0.0
        for attempt in 0..<2 {
          let capture = seatDisplay(in: app)
          let pixels = try DuoPanePixels(screenshot: capture)
          let tab = homeTab.frame
          let w = app.frame.width, h = app.frame.height
          let x1 = Int(CGFloat(pixels.width) * 0.04)
          let x2 = Int(CGFloat(pixels.width) * min(0.12, (tab.minX - 6) / w))
          let y1 = Int(CGFloat(pixels.height) * tab.midY / h)
          let y2 = Int(CGFloat(pixels.height) * min(h - 8, tab.maxY + 8) / h)
          var colored = 0, samples = 0
          if x2 > x1 && y2 > y1 {
            for y in stride(from: y1, to: y2, by: 2) {
              for x in stride(from: x1, to: x2, by: 2) {
                let rgb = upright ? pixels.pixel(x, y) : pixels.pixel(pixels.width - x - 1, pixels.height - y - 1)
                if rgb.max()! - rgb.min()! > 55 { colored += 1 }
                samples += 1
              }
            }
          }
          let fraction = Double(colored) / Double(max(1, samples))
          bestFraction = max(fraction, bestFraction)
          let name = "floating-" + theme + "-" + state + "-" + String(attempt)
          let shot = XCTAttachment(screenshot: capture)
          shot.name = name; shot.lifetime = .keepAlways; add(shot)
          let measurement = XCTAttachment(string: "window=\(app.frame) feed=\(scroll.frame) tab=\(tab) sample-x=\(x1)..<\(x2) y=\(y1)..<\(y2) saturated=\(fraction)")
          measurement.name = name + "-measurement"; measurement.lifetime = .keepAlways; add(measurement)
          if fraction >= 0.15 { break }
          if attempt == 0 {
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -78)))
          }
        }
        if bestFraction < 0.15 { clipped.append("\(theme) / \(state)") }
        XCTAssertEqual(header.frame.midY, headerY, accuracy: 2)
        XCTAssertTrue(header.isHittable && homeTab.isHittable)
      }

      try verifyCovers("without-player")
      let visibleVideo = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'video-card-'"))
        .allElementsBoundByIndex.first { $0.isHittable && $0.frame.midY > headerY + 60 && $0.frame.midY < app.frame.midY }
      try XCTUnwrap(visibleVideo).tap()
      let back = app.buttons["return-from-player"]
      XCTAssertTrue(back.waitForExistence(timeout: 5))
      back.tap()
      XCTAssertTrue(close.waitForExistence(timeout: 5))
      try verifyCovers("with-player")
      close.tap()
      XCTAssertTrue(close.waitForNonExistence(timeout: 5))
      try verifyCovers("after-close")

      let more = app.buttons["加载更多"]
      for _ in 0..<8 {
        if more.exists && more.isHittable && more.frame.maxY <= homeTab.frame.minY { break }
        scroll.swipeUp()
      }
      XCTAssertTrue(more.isHittable)
      XCTAssertLessThanOrEqual(more.frame.maxY, homeTab.frame.minY)
      XCTAssertTrue(app.buttons["home-refresh"].isHittable)
      app.terminate()
    }
    XCTAssertTrue(clipped.isEmpty, "Feed clipped below the floating bars: \(clipped)")
  }

  func testR1TwoLevelNavigationAndSavedFeed() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-feed-retention", "--qa-glass-covers"]
    app.launch()
    let first = app.buttons["video-card-BV1xx411c7mD"]
    let channel = app.buttons["home-bangumi"]
    let regions = app.buttons["home-regions"]
    let header = app.descendants(matching: .any).matching(identifier: "home-glass-header").firstMatch
    XCTAssertTrue(first.waitForExistence(timeout: 15))
    XCTAssertTrue(header.exists)
    let firstLabel = first.label
    let compactHeight = header.frame.height
    XCTAssertTrue(app.buttons["home-recommend"].isSelected)
    XCTAssertFalse(channel.exists)
    XCTAssertGreaterThanOrEqual(first.frame.minY, header.frame.maxY - 1)
    attach("home-shared-glass-recommend", app: app)
    regions.tap()
    XCTAssertTrue(channel.waitForExistence(timeout: 6))
    let strip = app.scrollViews["home-region-tabs"]
    if !channel.isHittable && strip.exists { strip.swipeRight() }
    XCTAssertTrue(channel.isHittable)
    XCTAssertTrue(header.frame.contains(CGPoint(x: channel.frame.midX, y: channel.frame.midY)))
    XCTAssertGreaterThan(header.frame.height, compactHeight + 30)
    channel.tap()
    XCTAssertTrue(app.buttons["刷新追番"].waitForExistence(timeout: 8))
    XCTAssertTrue(regions.isSelected)
    XCTAssertTrue(channel.isSelected)
    attach("home-shared-glass-regions", app: app)
    app.buttons["home-popular"].tap()
    XCTAssertTrue(first.waitForExistence(timeout: 6))
    XCTAssertFalse(channel.exists)
    XCTAssertEqual(header.frame.height, compactHeight, accuracy: 2)
    regions.tap()
    XCTAssertTrue(app.buttons["刷新直播"].waitForExistence(timeout: 6))
    XCTAssertTrue(app.buttons["home-live"].isSelected)
    app.buttons["home-recommend"].tap()
    XCTAssertTrue(first.waitForExistence(timeout: 6))
    XCTAssertFalse(channel.exists)
    XCTAssertEqual(first.label, firstLabel)
  }

  func testDuoPortraitHomeSharesStatusAreaWithHeading() throws {
    guard ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" else {
      throw XCTSkip("iPhone Duo portrait status area")
    }
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-glass-covers",
                           "-duoOtherBarPlacement", "top", "-appearance", "light"]
    app.launch()
    let heading = app.staticTexts["home-heading"]
    let header = app.descendants(matching: .any)["home-glass-header"].firstMatch
    let recommend = app.buttons["home-recommend"]
    let regions = app.buttons["home-regions"]
    let refresh = app.buttons["home-refresh"]
    let search = app.buttons["搜索"].firstMatch
    let card = app.buttons["video-card-BV1xx411c7mD"]
    XCTAssertTrue(card.waitForExistence(timeout: 15))
    XCTAssertTrue(heading.exists && header.exists)
    XCTAssertLessThan(heading.frame.midY, recommend.frame.midY - 32)
    XCTAssertLessThan(heading.frame.midY - app.frame.minY, 57, "Heading should be within the system status band")
    XCTAssertEqual(recommend.frame.midY, search.frame.midY, accuracy: 2)
    XCTAssertEqual(recommend.frame.midY, refresh.frame.midY, accuracy: 2)
    XCTAssertTrue(recommend.isHittable && regions.isHittable && refresh.isHittable && search.isHittable)
    XCTAssertGreaterThanOrEqual(card.frame.minY, header.frame.maxY - 1)
    XCTAssertLessThan(card.frame.minY - app.frame.minY, 177, "The merged header should reclaim one row for the feed")
    XCTAssertFalse(app.buttons["home-bangumi"].exists)
    let record = XCTAttachment(string: "window=\(app.frame) header=\(header.frame) title=\(heading.frame) tabs=\(recommend.frame) search=\(search.frame) firstCard=\(card.frame)")
    record.name = "duo-home-merged-header-geometry"
    record.lifetime = .keepAlways
    add(record)
    attach("duo-home-merged-header", app: app)

    regions.tap()
    XCTAssertTrue(app.buttons["home-bangumi"].waitForExistence(timeout: 6))
    XCTAssertGreaterThan(app.buttons["home-bangumi"].frame.minY, recommend.frame.minY)
    attach("duo-home-merged-regions", app: app)
    recommend.tap()
    XCTAssertTrue(card.waitForExistence(timeout: 6) && search.isHittable)
    search.tap()
    XCTAssertTrue(app.navigationBars["搜索"].waitForExistence(timeout: 5) || app.textFields.firstMatch.exists)
  }

  func testCompactFeatureSharesOneShelfWithRegularCards() throws {
    let tablet = UIDevice.current.userInterfaceIdiom == .pad
    if tablet { XCUIDevice.shared.orientation = .landscapeLeft }
    defer { if tablet { XCUIDevice.shared.orientation = .portrait } }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-feed-retention", "--qa-glass-covers",
                           "-feedCardWidth", tablet ? "196" : "120", "-feedFeatureCards", "YES"]
    app.launch()
    if tablet { maximizeIPadWindow() }
    let scroll = app.scrollViews["browse-list"]
    let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "video-card-"))
    XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 15))
    let viewport = scroll.frame
    var observations: [String] = []
    var unit: CGFloat?
    for page in 0..<14 {
      // Read one accessibility snapshot so all frames describe the same scroll position.
      var nodes = [try scroll.snapshot()]
      var visible: [String: CGRect] = [:]
      while let node = nodes.popLast() {
        if node.elementType == .button, node.identifier.hasPrefix("video-card-"),
           node.frame.width > 0, node.frame.height > 0, viewport.contains(node.frame) {
          visible[node.identifier] = node.frame
        }
        nodes.append(contentsOf: node.children)
      }
      let rows = Dictionary(grouping: visible, by: { Int($0.value.minY.rounded()) })
        .sorted { $0.key < $1.key }.map { $0.value.sorted { $0.value.minX < $1.value.minX } }
      if rows.count >= 2, let narrowest = visible.values.map(\.width).min() {
        let reference = min(unit ?? narrowest, narrowest)
        unit = reference
        let columns = Int(((viewport.width - 32 + 10) / (reference + 10)).rounded())
        XCTAssertGreaterThanOrEqual(columns, tablet ? 3 : 2)
        var features: [String] = []
        var priorRowBottom: CGFloat?
        for row in rows {
          let first = row[0].value
          if let priorRowBottom { XCTAssertEqual(first.minY - priorRowBottom, 10, accuracy: 2) }
          priorRowBottom = first.maxY
          var trailing: CGFloat?
          for (id, frame) in row {
            let span = Int(((frame.width + 10) / (reference + 10)).rounded())
            XCTAssertTrue((1...2).contains(span))
            XCTAssertEqual(frame.width, CGFloat(span) * reference + CGFloat(span - 1) * 10, accuracy: 2)
            XCTAssertEqual(frame.maxY, first.maxY, accuracy: 2)
            if let trailing { XCTAssertEqual(frame.minX - trailing, 10, accuracy: 2) }
            trailing = frame.maxX
            if span == 2 { features.append(id) }
          }
        }
        let shelves = rows.map { $0.map { "\($0.key)=\($0.value)" }.joined(separator: ", ") }
        observations.append("page=\(page), columns=\(columns), regularWidth=\(reference), feature=\(features), rows=\(shelves)")
        if page == 0 { attach("home-initial-shelves", app: app) }
        if !features.isEmpty {
          // A full-width feature on a two-column feed still occupies just one compact shelf.
          let heights = visible.values.filter { abs($0.width - reference) <= 2 }.map(\.height)
          let regularHeight = try XCTUnwrap(heights.max())
          for id in features { XCTAssertLessThanOrEqual(try XCTUnwrap(visible[id]).height, regularHeight + 35) }
          let geometry = XCTAttachment(string: observations.joined(separator: "\n"))
          geometry.name = "home-measured-mixed-shelf"
          geometry.lifetime = .keepAlways
          add(geometry)
          attach("home-compact-mixed-shelves", app: app)
          return
        }
      }
      let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.77))
      let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.37))
      start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.12)
    }
    XCTFail("Could not find a visible two-column card. \(observations.joined(separator: "\n"))")
  }

  func testR1ReviewLinkAndSelectOriginalText() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation", "--qa-reply-links", "-replyLinkAction", "system"]
    app.launch()
    let comments = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "评论 ")).firstMatch
    let info = app.scrollViews["player-information"]
    let scroll = info.exists ? info : app.scrollViews.firstMatch
    for _ in 0..<6 where !comments.isHittable { scroll.swipeUp() }
    XCTAssertTrue(comments.isHittable)
    comments.tap()
    let candidate = app.buttons["reply-link-0"]
    for _ in 0..<6 where !candidate.isHittable { scroll.swipeUp() }
    XCTAssertTrue(candidate.isHittable)
    candidate.tap()
    let field = app.descendants(matching: .any).matching(identifier: "reply-address-editor").firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 6))
    XCTAssertEqual(field.value as? String, "https://example.com/a?pwd=AbC#part-2")
    app.buttons["取消"].tap()
    XCTAssertFalse(app.buttons["文字操作"].exists)
    let message = "https : // example . com/a?pwd=AbC#part-2\n原文[微笑] 与 https://example.org/B"
    let body = app.descendants(matching: .any).matching(identifier: "reply-message-1").firstMatch
    func openMenu() {
      XCTAssertTrue(body.waitForExistence(timeout: 5))
      revealIPadElement(body, scroll: scroll)
      body.press(forDuration: 0.8)
      XCTAssertTrue(app.buttons["选择复制"].waitForExistence(timeout: 5))
      XCTAssertTrue(app.buttons["复制链接"].exists)
      XCTAssertTrue(app.buttons["查看并编辑候选"].exists)
    }
    // Keep the three writes distinct so the companion simctl pbpaste check
    // can read each system clipboard value before the next gesture.
    openMenu()
    attach("r1-comment-long-press-actions", app: app)
    app.buttons["复制评论"].tap()
    XCTContext.runActivity(named: "系统剪贴板 · 复制评论") { _ in }
    openMenu()
    app.buttons["复制链接"].tap()
    XCTContext.runActivity(named: "系统剪贴板 · 复制链接") { _ in }
    openMenu()
    app.buttons["选择复制"].tap()
    let original = app.textViews["reply-selectable-original"]
    XCTAssertTrue(original.waitForExistence(timeout: 5))
    XCTAssertEqual(original.value as? String, message)
    attach("r1-comment-selection", app: app)
    // Select the first word in UIKit. The host reads the actual system
    // clipboard at the activity marker, just as it does for the two whole-value actions.
    original.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: 15, dy: 16)).doubleTap()
    original.typeKey("c", modifierFlags: .command)
    XCTContext.runActivity(named: "系统剪贴板 · 选择复制") { _ in }
    // A first-line selection can float its system edit menu over the toolbar.
    // Dismiss that menu on the blank part of the text view before closing the sheet.
    original.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.65)).tap()
    let close = app.buttons["reply-selection-close"]
    XCTAssertTrue(close.isHittable)
    close.tap()
    XCTAssertTrue(original.waitForNonExistence(timeout: 5))
    XCTAssertTrue(body.exists)
  }

  func testDynamicNestedReplyLongPressAndPicture() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-rich-dynamics", "--qa-reply-links"]
    app.launch()
    let tab = app.buttons["动态"].firstMatch
    XCTAssertTrue(tab.waitForExistence(timeout: 10))
    tab.tap()
    let open = app.buttons["dynamic-comments-101"]
    for _ in 0..<5 where !open.isHittable { app.swipeUp() }
    open.tap()
    XCTAssertTrue(app.navigationBars["动态评论"].waitForExistence(timeout: 6))
    let child = app.descendants(matching: .any).matching(identifier: "reply-message-2").firstMatch
    let sheet = app.scrollViews.firstMatch
    for _ in 0..<8 where !child.isHittable { sheet.swipeUp() }
    XCTAssertTrue(child.isHittable)
    child.press(forDuration: 0.8)
    XCTAssertTrue(app.buttons["复制评论"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["复制链接"].exists)
    app.buttons["选择复制"].tap()
    let original = app.textViews["reply-selectable-original"]
    XCTAssertTrue(original.waitForExistence(timeout: 5))
    XCTAssertEqual(original.value as? String, "楼中楼的原文")
    app.buttons["关闭"].tap()
    let photo = app.buttons["查看评论图片 1"]
    for _ in 0..<5 where !photo.isHittable { sheet.swipeUp() }
    photo.tap()
    let done = app.buttons["gallery-done"]
    XCTAssertTrue(done.waitForExistence(timeout: 5))
    done.tap()
    XCTAssertTrue(child.waitForExistence(timeout: 5))
    attach("dynamic-nested-reply-and-photo", app: app)
  }

  /// XCTest spreads its two contacts throughout the target element. Passing
  /// the entire scroll view also reaches the floating header and system tabs.
  private func unobscuredFeedCard(in app: XCUIApplication, scroll: XCUIElement) -> XCUIElement? {
    let viewport = scroll.frame
    guard let root = try? app.snapshot() else { return nil }
    var remaining = [root]
    var cards: [(String, CGRect)] = []
    var obstructions: [CGRect] = []
    var headerBottom = viewport.minY
    let mainDestinations: Set<String> = ["首页", "动态", "消息", "资料库", "我的", "设置"]
    while let node = remaining.popLast() {
      let frame = node.frame
      if node.elementType == .button {
        if node.identifier.hasPrefix("video-card-") {
          cards.append((node.identifier, frame))
        } else if mainDestinations.contains(node.label) {
          // Recent system side rails expose individual buttons without a TabBar parent.
          obstructions.append(frame)
        } else if node.identifier.hasPrefix("home-"), frame.intersects(viewport) {
          headerBottom = max(headerBottom, frame.maxY)
        }
      } else if node.elementType == .tabBar, min(frame.width, frame.height) < 150 {
        obstructions.append(frame)
      }
      remaining.append(contentsOf: node.children)
    }
    let safe = CGRect(x: viewport.minX, y: headerBottom, width: viewport.width,
                      height: max(0, viewport.maxY - headerBottom)).insetBy(dx: 2, dy: 2)
    let candidates = cards.filter { _, frame in
      frame.width >= 80 && frame.height >= 80 && safe.contains(frame)
        && !obstructions.contains(where: { frame.intersects($0) })
    }.sorted {
      hypot($0.1.midX - safe.midX, $0.1.midY - safe.midY) < hypot($1.1.midX - safe.midX, $1.1.midY - safe.midY)
    }
    for (id, _) in candidates {
      let card = app.buttons[id].firstMatch
      if card.isHittable { return card }
    }
    return nil
  }

  func testThousandCardFeedScrollingAndPinch() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-feed-retention", "--qa-1000-cards"]
    app.launch()
    let scroll = app.scrollViews["browse-list"]
    XCTAssertTrue(app.buttons["video-card-BV1xx411c7mD"].waitForExistence(timeout: 20))
    let options = XCTMeasureOptions()
    options.iterationCount = 1
    measure(metrics: [XCTClockMetric(), XCTMemoryMetric(application: app)], options: options) {
      scroll.swipeUp()
      scroll.swipeUp()
      guard let first = unobscuredFeedCard(in: app, scroll: scroll) else {
        XCTFail("No fully visible card for the inward pinch"); return
      }
      first.pinch(withScale: 0.65, velocity: -1.6)
      scroll.swipeDown()
      guard let second = unobscuredFeedCard(in: app, scroll: scroll) else {
        XCTFail("No fully visible card for the outward pinch"); return
      }
      second.pinch(withScale: 1.5, velocity: 1.6)
    }
    XCTAssertEqual(app.state, .runningForeground)
    XCTAssertTrue(scroll.isHittable)
  }

  override func setUpWithError() throws { continueAfterFailure = false }

  func testFeedbackExpandedPhoneUsesPlayerColumnsWithPhoneNavigation() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Expanded phone") }
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation", "-continuePlaybackOnReturn", "YES", "-startPage", "recommend"]
    app.launch()
    let viewport = app.descendants(matching: .any)["player-viewport"].firstMatch
    XCTAssertTrue(viewport.waitForExistence(timeout: 15))
    let information = app.scrollViews["player-information"]
    XCTAssertTrue(information.exists)
    let stacked = app.frame.width < app.frame.height
    if stacked {
      XCTAssertGreaterThanOrEqual(information.frame.minY, viewport.frame.maxY - 1)
    } else {
      XCTAssertGreaterThanOrEqual(information.frame.minX, viewport.frame.maxX - 1)
    }
    XCTAssertFalse(app.buttons["tablet-sidebar-toggle"].exists)
    attach("feedback-phone-player-window", app: app)
    app.buttons["return-from-player"].tap()
    let resume = app.buttons["home-resume-player"]
    XCTAssertTrue(resume.waitForExistence(timeout: 8))
    XCTAssertTrue(resume.isHittable)
    XCTAssertTrue(app.buttons["mini-player-open"].exists)
    attach("feedback-duo-phone-navigation", app: app)
    resume.tap()
    XCTAssertTrue(viewport.waitForExistence(timeout: 8))
    XCTAssertTrue(information.exists)

    // The Duo simulator can keep the physical outer display in portrait even after a device rotation.
    if stacked {
      app.launchArguments += ["--qa-duo-regions", "--qa-duo-wide-canvas"]
      app.launch()
      let posture = app.buttons["qa-duo-posture"]
      XCTAssertTrue(posture.waitForExistence(timeout: 10))
      posture.tap()
      app.buttons["qa-posture-book"].tap()
    }
    XCTAssertGreaterThanOrEqual(information.frame.minX, viewport.frame.maxX - 1)
    XCTAssertTrue(app.descendants(matching: .any)["player-inline-bottom-controls"].firstMatch.exists)
    attach("feedback-phone-wide-player-columns", app: app)
  }

  func testFeaturedRecommendationMenuRemovesCreatorVideo() throws {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-feed-retention", "--qa-recommendation-feedback",
                           "--qa-creator-feedback", "-startPage", "recommend", "-recommendationBlockedKeywords", "",
                           "-feedFeatureCards", "YES", "-feedCardWidth", "120", "-autoLoadMore", "NO"]
    app.launch()
    let first = app.buttons["video-card-BV1xx411c7mD"]
    XCTAssertTrue(first.waitForExistence(timeout: 12))
    let smallWidth = first.frame.width
    let feed = app.scrollViews["browse-list"]
    let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "video-card-"))
    var feature: XCUIElement?
    for _ in 0..<10 {
      feature = cards.allElementsBoundByIndex.first {
        $0.isHittable && $0.frame.width > smallWidth * 1.5 && feed.frame.contains($0.frame)
      }
      if feature != nil { break }
      feed.swipeUp(velocity: .slow)
    }
    let card = try XCTUnwrap(feature, "推荐流中应显示一张跨两列的大卡")
    let videoID = card.identifier
    card.press(forDuration: 1)
    let dislikeCreator = app.buttons["不想看此 UP 主"]
    XCTAssertTrue(dislikeCreator.waitForExistence(timeout: 6))
    dislikeCreator.tap()
    let feedback = app.alerts.firstMatch
    XCTAssertTrue(feedback.waitForExistence(timeout: 6))
    XCTAssertTrue(feedback.staticTexts["已提交推荐反馈"].exists)
    feedback.buttons.firstMatch.tap()
    XCTAssertFalse(app.buttons[videoID].exists)
  }

  func testFeedbackHomeSearchAndDynamicVideoFilter() throws {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-rich-dynamics", "--qa-mixed-dynamics",
                           "--qa-recommendation-feedback", "-startPage", "recommend", "-recommendationBlockedKeywords", "界面测试视频",
                           "-autoLoadMore", "NO"]
    app.launch()
    let first = app.buttons["video-card-BV1xx411c7mD"]
    let blocked = app.buttons["video-card-BV1yy411c7mD2"]
    XCTAssertTrue(first.waitForExistence(timeout: 12))
    XCTAssertFalse(blocked.exists)
    first.press(forDuration: 1.0)
    XCTAssertTrue(app.buttons["不想看此 UP 主"].exists)
    app.buttons["不感兴趣"].tap()
    let feedback = app.alerts.firstMatch
    XCTAssertTrue(feedback.waitForExistence(timeout: 6))
    XCTAssertTrue(feedback.staticTexts["已提交推荐反馈"].exists)
    feedback.buttons.firstMatch.tap()
    XCTAssertFalse(first.exists)
    XCTAssertTrue(app.buttons["加载更多"].exists)

    if UIDevice.current.userInterfaceIdiom == .pad {
      XCTAssertTrue(app.textFields["tablet-search"].waitForExistence(timeout: 10))
      app.buttons["tablet-nav-dynamic"].tap()
    } else {
      app.buttons["home-popular"].tap()
      XCTAssertTrue(blocked.waitForExistence(timeout: 6), "关键词仅用于推荐")
      let search = app.buttons["home-search"]
      XCTAssertTrue(search.isHittable)
      search.tap()
      let field = app.searchFields.firstMatch
      XCTAssertTrue(field.waitForExistence(timeout: 5))
      field.tap()
      field.typeText("测试\n")
      attach("feedback-search-field", app: app)
      goBack(app)
      app.buttons["动态"].tap()
    }

    let filter = app.segmentedControls["dynamic-type-filter"]
    XCTAssertTrue(filter.waitForExistence(timeout: 10))
    let textPost = app.descendants(matching: .any)["dynamic-card-101"].firstMatch
    let video = app.buttons["dynamic-video-104"]
    XCTAssertTrue(textPost.waitForExistence(timeout: 5))
    filter.buttons["视频"].tap()
    XCTAssertTrue(filter.buttons["视频"].isSelected)
    XCTAssertTrue(video.waitForExistence(timeout: 5))
    XCTAssertFalse(textPost.exists)
    filter.buttons["全部"].tap()
    XCTAssertTrue(filter.buttons["全部"].isSelected)
    XCTAssertTrue(textPost.waitForExistence(timeout: 5))
    attach("feedback-dynamic-filter", app: app)
  }

  func testFeedbackControlsAutoHideNormalDanmakuAndPiPPreference() throws {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", "gesture.mp4", "--qa-special", "-autoPlay", "YES",
      "-danmakuEnabled", "YES", "-automaticPictureInPicture", "NO"]
    app.launch()
    openPlaybackDetails(in: app, timeout: 20)
    XCTAssertTrue(waitForValue("rendered-frame-status", "是", app: app))
    XCTAssertTrue(waitForValue("automatic-pip-status", "关闭", app: app))
    let layers = app.descendants(matching: .any)["normal-danmaku-layer-count"].firstMatch
    XCTAssertTrue(layers.waitForExistence(timeout: 8))
    let drawing = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      (Int(layers.value as? String ?? "") ?? 0) > 0
    }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [drawing], timeout: 10), .completed)
    let diagnostics = XCTAttachment(string: "rendered=是 automaticPiP=关闭 visibleNormalLayers=\(layers.value as? String ?? "unknown")")
    diagnostics.name = "feedback-playback-diagnostics"
    diagnostics.lifetime = .keepAlways
    add(diagnostics)
    attach("feedback-normal-danmaku-and-pip", app: app)
    app.buttons["完成"].tap()
    let controls = app.buttons["player-play-pause"]
    XCTAssertTrue(controls.waitForExistence(timeout: 5))
    XCTAssertTrue(controls.waitForNonExistence(timeout: 7))
    attach("feedback-playing-danmaku-controls-hidden", app: app)
    app.descendants(matching: .any)["video-player"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    XCTAssertTrue(controls.waitForExistence(timeout: 3))
    controls.tap()
    XCTAssertEqual(controls.value as? String, "已暂停")
    XCTAssertFalse(controls.waitForNonExistence(timeout: 4))
    XCTAssertTrue(controls.isHittable)
    attach("feedback-paused-controls-visible", app: app)
  }

  private func openSessionAccount(_ app: XCUIApplication) {
    let tablet = app.buttons["tablet-nav-profile"]
    if tablet.waitForExistence(timeout: 3) { tablet.tap() }
    else {
      XCTAssertTrue(app.buttons["我的"].waitForExistence(timeout: 10))
      app.buttons["我的"].tap()
    }
  }

  func testSavedLoginSurvivesTerminationAndOfflineRelaunch() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-session-restoration", "--qa-session-seed"]
    app.launch()
    openSessionAccount(app)
    XCTAssertTrue(app.staticTexts["本地测试"].firstMatch.waitForExistence(timeout: 15))
    app.terminate()
    app.launchArguments = ["--qa-session-restoration", "--qa-session-offline", "-displayCreatorUID", "YES"]
    app.launch()
    openSessionAccount(app)
    XCTAssertTrue(app.staticTexts["UID: 1"].waitForExistence(timeout: 15))
    XCTAssertFalse(app.buttons["登录哔哩哔哩"].firstMatch.exists)
    XCTAssertTrue(app.buttons["retry-account-restoration"].waitForExistence(timeout: 8))
    attach("saved-login-offline-relaunch", app: app)
    app.terminate()
    app.launchArguments = ["--qa-session-restoration"]
    app.launch()
    openSessionAccount(app)
    XCTAssertTrue(app.staticTexts["本地测试"].firstMatch.waitForExistence(timeout: 15))
    XCTAssertFalse(app.buttons["retry-account-restoration"].exists)
  }

  func testConfirmedExpiredLoginRequiresSignIn() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-session-restoration", "--qa-session-seed", "--qa-session-expired"]
    app.launch()
    openSessionAccount(app)
    XCTAssertTrue(app.staticTexts["登录已失效，请重新登录。"].waitForExistence(timeout: 15))
    XCTAssertTrue(app.buttons["登录哔哩哔哩"].firstMatch.exists)
    XCTAssertFalse(app.buttons["retry-account-restoration"].exists)
  }

  private func interactionApp(_ extra: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation", "--qa-app-coins"] + extra
    app.launch()
    XCTAssertTrue(app.buttons["video-coin"].waitForExistence(timeout: 15))
    return app
  }

  func testClientCoinFlowUpdatesLimitsWithoutVerificationButtons() {
    let app = interactionApp()
    app.buttons["video-coin"].tap()
    let submit = app.buttons["submit-coins"]
    XCTAssertTrue(submit.waitForExistence(timeout: 8))
    XCTAssertTrue(submit.isEnabled)
    XCTAssertFalse(app.buttons["官方验证"].exists)
    XCTAssertFalse(app.buttons["重新登录"].exists)
    submit.tap()
    XCTAssertTrue(app.staticTexts["已投 1 枚硬币"].waitForExistence(timeout: 8))
    app.buttons["video-coin"].tap()
    XCTAssertTrue(app.buttons["submit-coins"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["coin-amount-2"].isEnabled)
    XCTAssertTrue(app.staticTexts["已投 1 枚，本次最多投 1 枚"].waitForExistence(timeout: 5))
    attach("client-coin-confirmed", app: app)
    app.buttons["submit-coins"].tap()
    XCTAssertTrue(app.buttons["video-coin"].waitForExistence(timeout: 8))
    app.buttons["video-coin"].tap()
    XCTAssertTrue(app.staticTexts["本视频已投满"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["submit-coins"].isEnabled)
  }

  func testExpiredClientLoginOpensUnifiedQRAndCancelPreservesAccount() {
    let app = interactionApp(["--qa-token-expired"])
    app.buttons["video-coin"].tap()
    XCTAssertTrue(app.buttons["submit-coins"].waitForExistence(timeout: 8))
    app.buttons["submit-coins"].tap()
    XCTAssertTrue(app.staticTexts["请重新登录后再试"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["官方验证"].exists)
    for _ in 0..<4 {
      if app.buttons["interaction-relogin"].isHittable { break }
      app.collectionViews.firstMatch.swipeUp()
    }
    app.buttons["interaction-relogin"].tap()
    XCTAssertTrue(app.buttons["保存二维码到相册"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts["使用哔哩哔哩 App 扫码，并确认登录"].waitForExistence(timeout: 8))
    attach("client-login-qr", app: app)
    app.buttons["关闭"].tap()
    XCTAssertTrue(app.buttons["video-coin"].waitForExistence(timeout: 8))
    app.buttons["video-coin"].tap()
    XCTAssertTrue(app.buttons["submit-coins"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.staticTexts["登录哔哩哔哩"].exists)
  }

  func testQRLoginRecoversNetworkLossAndBackgroundWithoutReplacingCode() {
    let app = interactionApp(["--qa-token-expired", "--qa-login-network-loss"])
    app.buttons["video-coin"].tap()
    XCTAssertTrue(app.buttons["submit-coins"].waitForExistence(timeout: 8))
    app.buttons["submit-coins"].tap()
    for _ in 0..<4 {
      if app.buttons["interaction-relogin"].isHittable { break }
      app.collectionViews.firstMatch.swipeUp()
    }
    app.buttons["interaction-relogin"].tap()
    XCTAssertTrue(app.staticTexts["连接暂时中断，正在恢复登录确认…"].waitForExistence(timeout: 8))
    let waiting = app.staticTexts["使用哔哩哔哩 App 扫码，并确认登录"]
    XCTAssertTrue(waiting.waitForExistence(timeout: 8))
    XCUIDevice.shared.press(.home)
    app.activate()
    XCTAssertTrue(waiting.waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["保存二维码到相册"].isEnabled)
    XCTAssertFalse(app.buttons["刷新二维码"].exists)
    attach("qr-login-resumed", app: app)
    app.buttons["关闭"].tap()
  }

  func testTripleHoldCancelsOnReleaseAndCompletesWithoutExtraLike() {
    let app = interactionApp()
    let like = app.buttons["video-like"]
    XCTAssertTrue(like.waitForExistence(timeout: 8))
    like.tap()
    if !app.staticTexts["已点赞"].waitForExistence(timeout: 5) { print(app.debugDescription) }
    XCTAssertTrue(app.staticTexts["已点赞"].exists)
    XCTAssertEqual(like.value as? String, "1")
    like.tap()
    XCTAssertTrue(app.staticTexts["已取消点赞"].waitForExistence(timeout: 5))
    XCTAssertEqual(like.value as? String, "0")
    like.press(forDuration: 0.6)
    XCTAssertTrue(app.staticTexts["已取消点赞"].exists)
    XCTAssertFalse(app.staticTexts["triple-progress"].exists)
    XCTAssertEqual(like.value as? String, "0")
    like.press(forDuration: 1.5)
    XCTAssertTrue(app.staticTexts["已三连"].waitForExistence(timeout: 8))
    XCTAssertEqual(app.buttons["video-like"].value as? String, "1")
    app.buttons["video-coin"].tap()
    XCTAssertTrue(app.staticTexts["本视频已投满"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["submit-coins"].isEnabled)
    attach("triple-hold-confirmed", app: app)
  }

  func testCoinTimeoutRequiresRefreshBeforeAnotherSubmission() {
    let app = interactionApp(["--qa-coin-timeout"])
    app.buttons["video-coin"].tap()
    XCTAssertTrue(app.buttons["submit-coins"].waitForExistence(timeout: 8))
    app.buttons["submit-coins"].tap()
    XCTAssertTrue(app.staticTexts["投币结果未确认，请刷新状态后再操作"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["submit-coins"].isEnabled)
    XCTAssertTrue(app.buttons["刷新状态"].isEnabled)
    XCTAssertTrue(app.buttons["重新登录"].exists)
    XCTAssertFalse(app.buttons["官方验证"].exists)
    attach("coin-uncertain-state", app: app)
  }

  func testNavigationSearchAndLocalHistory() throws {
    let app = XCUIApplication()
    app.launch()
    XCTAssertTrue(app.buttons["首页"].waitForExistence(timeout: 15))
    app.buttons["资料库"].tap()
    XCTAssertTrue(app.navigationBars["资料库"].exists)
    app.buttons["观看记录"].tap()
    XCTAssertTrue(app.navigationBars["观看记录"].waitForExistence(timeout: 5))
    attach("history", app: app)
    app.buttons["我的"].tap()
    for _ in 0..<6 {
      if app.buttons["设置"].isHittable { break }
      app.swipeUp()
    }
    app.buttons["设置"].tap()
    XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
    attach("settings", app: app)
    app.buttons["首页"].tap()
    app.buttons["搜索"].tap()
    attach("search-before-input", app: app)
    if !app.searchFields.firstMatch.waitForExistence(timeout: 5) { print(app.debugDescription) }
    XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
    app.searchFields.firstMatch.tap()
    app.searchFields.firstMatch.typeText("SwiftUI\n")
    attach("search", app: app)
  }

  func testLivePlaybackAndMiniPlayer() throws {
    guard ProcessInfo.processInfo.environment["BILI_IOS_LIVE_TEST"] == "1" else {
      throw XCTSkip("Set BILI_IOS_LIVE_TEST=1 to enable read-only live media validation")
    }
    let app = XCUIApplication()
    app.launchArguments = [
      "--qa-video", ProcessInfo.processInfo.environment["BILI_IOS_BVID"] ?? "BV1AHnB6NEhM",
    ]
    app.launch()
    openPlaybackDetails(in: app, timeout: 20)
    XCTAssertTrue(app.navigationBars["播放详情"].waitForExistence(timeout: 5))
    XCTAssertTrue(
      waitForValue("rendered-frame-status", "是", app: app, timeout: 60),
      "AVKit must report a rendered video frame"
    )
    attach("live-playback-details", app: app)
    app.buttons["完成"].tap()
    checkMiniPlayer(app)
  }

  func testMiniPlayerAcrossTabs() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-video", "BV1AHnB6NEhM"]
    app.launch()
    XCTAssertTrue(playbackDetailsEntry(in: app).waitForExistence(timeout: 20))
    checkMiniPlayer(app)
  }

  func testLongPressWithLocalFixture() throws {
    guard let fixture = ProcessInfo.processInfo.environment["BILI_IOS_FIXTURE"] else {
      throw XCTSkip(
        "Copy a local MP4 into app Documents/QA and set BILI_IOS_FIXTURE to its filename")
    }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", fixture]
    app.launch()
    openPlaybackDetails(in: app, timeout: 20)
    XCTAssertTrue(waitForValue("rendered-frame-status", "是", app: app))
    app.buttons["完成"].tap()
    let video = app.otherElements["player-viewport"].firstMatch
    XCTAssertTrue(video.waitForExistence(timeout: 5))
    video.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.35)).press(forDuration: 2)
    openPlaybackDetails(in: app)
    XCTAssertTrue(waitForValue("temporary-speed-status", "未启用", app: app))
    attach("long-press-released", app: app)
  }
  func testSpecialDanmakuWithLocalFixture() throws {
    guard let fixture = ProcessInfo.processInfo.environment["BILI_IOS_FIXTURE"] else {
      throw XCTSkip("Requires local MP4 and special.json fixtures in app Documents/QA")
    }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", fixture, "--qa-special"]
    app.launch()
    XCTAssertTrue(playbackDetailsEntry(in: app).waitForExistence(timeout: 20))
    attach("advanced-danmaku", app: app)
    openPlaybackDetails(in: app)
    let count = app.descendants(matching: .any)["special-layer-count"].firstMatch
    XCTAssertTrue(count.waitForExistence(timeout: 10))
    let rendered = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value != '0'"), object: count)
    XCTAssertEqual(XCTWaiter.wait(for: [rendered], timeout: 20), .completed)
    attach("advanced-danmaku-details", app: app)
  }

  func testDoneSavesFavoriteSelectionWithManyFolders() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-favorite-form"]
    app.launch()
    let folder = app.switches["favorite-folder-1"]
    XCTAssertTrue(folder.waitForExistence(timeout: 15))
    XCTAssertEqual(folder.value as? String, "0")
    XCTAssertTrue(folder.label.contains("私密"))
    XCTAssertTrue(app.switches["favorite-folder-2"].label.contains("公开"))
    // The row and its native UISwitch are separate accessibility elements.
    folder.switches.firstMatch.tap()
    XCTAssertEqual(folder.value as? String, "1")
    app.buttons["save-favorites"].tap()
    let closed = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == false"), object: app.buttons["save-favorites"])
    XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 5), .completed)
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "收藏，")).firstMatch.tap()
    XCTAssertTrue(folder.waitForExistence(timeout: 5))
    XCTAssertEqual(folder.value as? String, "1")
    attach("favorite-saved-and-reopened", app: app)
    app.buttons["取消"].tap()
  }
  func testMessageUnreadCountsAndLikeObjects() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-inbox"]
    app.launch()
    let likes = app.buttons["inbox-category-3"]
    XCTAssertTrue(likes.waitForExistence(timeout: 10))
    let unread = NSPredicate(format: "value == %@", "12 条未读")
    expectation(for: unread, evaluatedWith: likes)
    waitForExpectations(timeout: 8)
    XCTAssertEqual(app.buttons["inbox-category-1"].value as? String, "4 条未读")
    XCTAssertEqual(app.buttons["inbox-category-2"].value as? String, "2 条未读")
    attach("message-unread-counts", app: app)
    likes.tap()
    XCTAssertTrue(app.staticTexts["示例用户等 12 人赞了你的视频"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts["另一位用户赞了你的评论"].exists)
    XCTAssertTrue(app.staticTexts["我发布的视频标题"].exists)
    XCTAssertFalse(app.buttons["查看并回复"].exists)
    attach("message-like-objects", app: app)
    goBack(app)
    XCTAssertTrue(likes.waitForExistence(timeout: 8))
    XCTAssertEqual(likes.value as? String, "无未读")
    XCTAssertEqual(app.buttons["inbox-category-1"].value as? String, "4 条未读")
    app.buttons["inbox-category-1"].tap()
    XCTAssertTrue(app.buttons["查看并回复"].waitForExistence(timeout: 8))
    goBack(app)
    XCTAssertEqual(app.buttons["inbox-category-1"].value as? String, "无未读")
    XCTAssertEqual(app.buttons["inbox-category-2"].value as? String, "2 条未读")
  }

  func testInboxShortcutsAfterSearchAndRotation() {
    let app = XCUIApplication()
    defer { XCUIDevice.shared.orientation = .portrait }
    for largeText in [false, true] {
      app.launchArguments = ["--qa-ui", "--qa-inbox", "-appearance", "dark"]
      if largeText {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
      }
      for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
        XCUIDevice.shared.orientation = orientation
        app.launch()
        let first = app.buttons["inbox-category-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        app.buttons["搜索消息"].tap()
        XCTAssertTrue(app.textFields["搜索名称或消息"].waitForExistence(timeout: 5))
        app.buttons["取消"].tap()
        for id in ["inbox-category-1", "inbox-category-2", "inbox-category-3", "inbox-system"] {
          let button = app.buttons[id]
          // Accessibility text can put the second row below the short landscape
          // viewport on iPhone. It must remain reachable by ordinary scrolling.
          for _ in 0..<3 where !button.isHittable {
            let scroll = app.scrollViews.firstMatch
            scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.72))
              .press(forDuration: 0.05, thenDragTo: scroll.coordinate(
                withNormalizedOffset: CGVector(dx: 0.9, dy: 0.50)))
          }
          XCTAssertTrue(button.isHittable, id)
          XCTAssertGreaterThanOrEqual(button.frame.height, 75, id)
          if !largeText {
            XCTAssertGreaterThanOrEqual(button.frame.minY, app.navigationBars.firstMatch.frame.maxY, id)
          }
        }
        attach("inbox-shortcuts-\(largeText)-\(orientation.rawValue)", app: app)
        app.terminate()
      }
    }
  }

  func testInboxLayoutCategoriesAndUnreadFilter() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui"]
    app.launch()
    app.buttons["消息"].tap()
    XCTAssertTrue(app.buttons["conversation-1:11"].waitForExistence(timeout: 10))
    attach("inbox-light", app: app)
    app.buttons["inbox-filter-unread"].tap()
    XCTAssertFalse(app.buttons["conversation-1:12"].exists)
    XCTAssertTrue(app.buttons["conversation-1:11"].exists)
    app.buttons["inbox-filter-all"].tap()
    XCTAssertTrue(app.buttons["conversation-1:12"].exists)
    for kind in 1...3 {
      app.buttons["inbox-category-\(kind)"].tap()
      let expected = kind == 3 ? "示例用户等 12 人赞了你的视频" : "这里显示被回复的原文。"
      XCTAssertTrue(app.staticTexts[expected].waitForExistence(timeout: 5))
      attach("inbox-category-\(kind)", app: app)
      goBack(app)
    }
    app.buttons["inbox-system"].tap()
    XCTAssertTrue(app.staticTexts["系统通知 1"].waitForExistence(timeout: 5))
    attach("system-notifications", app: app)
    goBack(app)
    XCTAssertTrue(app.buttons["conversation-1:12"].waitForExistence(timeout: 5))
    app.buttons["conversation-1:12"].tap()
    XCTAssertTrue(app.staticTexts["本地会话内容"].waitForExistence(timeout: 5))
    attach("conversation", app: app)
    app.buttons["查看消息图片"].tap()
    let zoom = app.scrollViews["image-zoom-view"]
    XCTAssertTrue(zoom.waitForExistence(timeout: 5))
    zoom.doubleTap()
    XCTAssertTrue(waitForValue("image-zoom-view", "已放大", app: app))
    zoom.swipeLeft()
    attach("gallery-zoom-and-pan", app: app)
    zoom.doubleTap()
    XCTAssertTrue(waitForValue("image-zoom-view", "适应屏幕", app: app))
    app.buttons["完成"].tap()
  }

  func testInboxFailureRetryAndEmptyStates() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-error", "--qa-ui-empty"]
    app.launch()
    app.buttons["消息"].tap()
    XCTAssertTrue(app.buttons["重试"].waitForExistence(timeout: 10))
    attach("inbox-offline", app: app)
    app.buttons["重试"].tap()
    XCTAssertTrue(app.staticTexts["暂无私信"].waitForExistence(timeout: 5))
    app.buttons["inbox-filter-unread"].tap()
    XCTAssertTrue(app.staticTexts["没有未读消息"].exists)
    app.buttons["动态"].tap()
    XCTAssertTrue(app.staticTexts["暂无动态"].waitForExistence(timeout: 5))
    app.buttons["资料库"].tap()
    app.buttons["收藏"].tap()
    XCTAssertTrue(app.staticTexts["还没有收藏夹"].waitForExistence(timeout: 5))
    attach("favorite-empty", app: app)
  }

  func testInboxLargeTextAndSettingsNavigation() {
    let app = XCUIApplication()
    app.launchArguments = [
      "--qa-ui", "-UIPreferredContentSizeCategoryName",
      "UICTContentSizeCategoryAccessibilityXXXL", "-appearance", "dark",
    ]
    app.launch()
    app.buttons["消息"].tap()
    XCTAssertTrue(app.buttons["inbox-category-1"].waitForExistence(timeout: 10))
    attach("inbox-dark-large-text", app: app)
    app.buttons["我的"].tap()
    for _ in 0..<6 {
      if app.buttons["设置"].isHittable { break }
      app.swipeUp()
    }
    app.buttons["设置"].tap()
    for _ in 0..<8 {
      if app.buttons["过滤与滚动设置"].isHittable { break }
      app.swipeUp()
    }
    app.buttons["过滤与滚动设置"].tap()
    XCTAssertTrue(app.navigationBars["弹幕设置"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.navigationBars.count, 1)
    attach("danmaku-settings-large-text", app: app)
    goBack(app)
    XCTAssertTrue(app.navigationBars["设置"].exists)
  }

  func testUserSearchClearsStaleResultsAfterFailure() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui"]
    app.launch()
    app.buttons["首页"].tap()
    app.buttons["搜索"].tap()
    app.buttons["搜索筛选"].tap()
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "搜索类型")).firstMatch.tap()
    app.buttons["用户"].tap()
    app.buttons["完成"].tap()
    let field = app.searchFields.firstMatch
    field.tap()
    field.typeText("甲\n")
    XCTAssertTrue(app.staticTexts["搜索用户 甲"].waitForExistence(timeout: 5))
    field.tap()
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "失败\n")
    XCTAssertTrue(app.buttons["重试"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.staticTexts["搜索用户 甲"].exists)
    attach("search-error-without-stale-results", app: app)
  }

  func testPlayerReturnsThroughProfileAndPreservesComments() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation"]
    app.launch()
    XCTAssertTrue(app.staticTexts["player-title"].waitForExistence(timeout: 10))
    let comments = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "评论 "))
      .firstMatch
    for _ in 0..<5 {
      if comments.isHittable { break }
      app.swipeUp()
    }
    comments.tap()
    let draft = app.descendants(matching: .any).matching(identifier: "comment-draft").firstMatch
    for _ in 0..<5 {
      if draft.isHittable { break }
      app.swipeUp()
    }
    XCTAssertTrue(draft.waitForExistence(timeout: 5))
    draft.tap()
    if app.buttons["Continue"].exists { app.buttons["Continue"].tap() }
    draft.typeText("保留的评论草稿")
    app.swipeDown()
    let author = app.buttons["player-author"].firstMatch
    for _ in 0..<5 {
      if author.isHittable { break }
      app.swipeDown()
    }
    author.tap()
    XCTAssertTrue(app.navigationBars["导航测试 UP 主"].waitForExistence(timeout: 5))
    attach("navigation-profile", app: app)
    let next = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "导航测试视频 B")).firstMatch
    for _ in 0..<5 {
      if next.isHittable { break }
      app.swipeUp()
    }
    next.tap()
    XCTAssertTrue(app.staticTexts["player-title"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["player-title"].label, "导航测试视频 B")
    attach("navigation-video-b", app: app)
    goBack(app)
    XCTAssertTrue(app.navigationBars["导航测试 UP 主"].waitForExistence(timeout: 5))
    goBack(app)
    for _ in 0..<5 {
      if draft.exists { break }
      app.swipeUp()
    }
    XCTAssertEqual(draft.value as? String, "保留的评论草稿")
    attach("navigation-restored-comments", app: app)
    openPlaybackDetails(in: app)
    XCTAssertTrue(app.navigationBars["播放详情"].waitForExistence(timeout: 5))
    attach("navigation-restored-details", app: app)
    app.buttons["完成"].tap()
    app.buttons["收起播放器"].tap()
    XCTAssertTrue(app.buttons["关闭播放器"].waitForExistence(timeout: 5))
  }

  func testRichDynamicAuthorsAndExpandableOriginal() throws {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-rich-dynamics", "-displayCreatorUID", "YES"]
    app.launch()
    let tab = app.buttons["动态"].firstMatch
    XCTAssertTrue(tab.waitForExistence(timeout: 15))
    tab.tap()
    let author = app.buttons["creator-714"].firstMatch
    XCTAssertTrue(author.waitForExistence(timeout: 15))
    XCTAssertTrue(app.buttons["creator-713"].firstMatch.exists)
    let paragraph = app.staticTexts["看示例动图[双色]"].firstMatch
    XCTAssertTrue(paragraph.waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["展开全文"].firstMatch.waitForExistence(timeout: 5))
    app.buttons["展开全文"].firstMatch.tap()
    XCTAssertTrue(app.buttons["收起"].firstMatch.exists)
    attach("dynamic-rich-quoted-authors", app: app)
    author.press(forDuration: 1.0)
    XCTAssertTrue(app.buttons["复制 UID"].firstMatch.waitForExistence(timeout: 5))
  }

  func testLibraryAndAccountPages() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "-appearance", "light"]
    app.launch()
    attach("home", app: app)
    for name in ["热门", "分区", "推荐"] {
      app.buttons[name].tap()
      attach("home-" + name, app: app)
    }
    app.buttons["动态"].tap()
    attach("dynamics", app: app)
    app.buttons["发布动态"].tap()
    XCTAssertTrue(app.navigationBars["发布动态"].waitForExistence(timeout: 5))
    attach("dynamic-composer", app: app)
    app.buttons["取消"].tap()
    app.buttons["资料库"].tap()
    for name in ["收藏", "稍后再看", "观看记录", "下载"] {
      app.buttons[name].tap()
      XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5))
      attach("library-" + name, app: app)
      goBack(app)
    }
    app.buttons["我的"].tap()
    attach("account", app: app)
    app.buttons["设置"].tap()
    attach("settings-top", app: app)
    for _ in 0..<7 {
      if app.buttons["开源许可"].isHittable { break }
      app.swipeUp()
    }
    attach("settings-bottom", app: app)
    app.buttons["开源许可"].tap()
    XCTAssertTrue(app.navigationBars["开源许可"].waitForExistence(timeout: 5))
    attach("licenses", app: app)
  }

  func testPlayerLargeTextAndInteractionSheets() {
    let app = XCUIApplication()
    app.launchArguments = [
      "--qa-ui", "--qa-navigation", "-appearance", "dark",
      "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]
    app.launch()
    XCTAssertTrue(playbackDetailsEntry(in: app).waitForExistence(timeout: 10))
    attach("player-large-top", app: app)
    let coin = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "投币，")).firstMatch
    for _ in 0..<8 {
      if coin.isHittable { break }
      app.swipeUp()
    }
    XCTAssertTrue(coin.isHittable)
    attach("player-large-actions", app: app)
    coin.tap()
    XCTAssertTrue(app.navigationBars["投币"].waitForExistence(timeout: 5))
    attach("coin-sheet-large", app: app)
    app.buttons["完成"].tap()
    let comments = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "评论 "))
      .firstMatch
    for _ in 0..<8 {
      if comments.isHittable { break }
      app.swipeUp()
    }
    comments.tap()
    app.swipeUp()
    attach("player-large-comment-editor", app: app)
    XCTAssertTrue(
      app.descendants(matching: .any).matching(identifier: "comment-draft").firstMatch.exists)
  }

  func testCompactConversationComposerEmojiAndStableBottomBar() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "-appearance", "dark"]
    app.launch()
    XCTAssertTrue(app.buttons["消息"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.buttons.matching(identifier: "消息").count, 1)
    app.buttons["消息"].tap()
    XCTAssertTrue(app.buttons["conversation-1:12"].waitForExistence(timeout: 5))
    attach("inbox-liquid-glass-dark", app: app)
    let bottom = app.buttons["资料库"].frame.minY
    for _ in 0..<2 {
      app.buttons["conversation-1:12"].tap()
      XCTAssertTrue(app.buttons["关闭会话"].waitForExistence(timeout: 5))
      XCTAssertGreaterThan(app.navigationBars["测试会话 2"].frame.minY, app.frame.height * 0.15)
      attach("conversation-compact", app: app)
      let emoji = app.buttons["表情"].frame
      let photo = app.buttons["选择消息图片"].frame
      XCTAssertEqual(emoji.height, photo.height, accuracy: 1)
      XCTAssertEqual(emoji.width, photo.width, accuracy: 1)
      XCTAssertEqual(emoji.midY, photo.midY, accuracy: 1)
      app.buttons["表情"].tap()
      XCTAssertTrue(app.buttons["关闭表情"].waitForExistence(timeout: 5))
      attach("emoji-compact", app: app)
      app.buttons["关闭表情"].tap()
      app.buttons["关闭会话"].tap()
      XCTAssertTrue(app.buttons["conversation-1:12"].waitForExistence(timeout: 5))
      XCTAssertEqual(app.buttons.matching(identifier: "资料库").count, 1)
      XCTAssertEqual(app.buttons["资料库"].frame.minY, bottom, accuracy: 1)
    }
    app.buttons["动态"].tap()
    app.buttons["发布动态"].tap()
    XCTAssertTrue(app.navigationBars["发布动态"].waitForExistence(timeout: 5))
    XCTAssertGreaterThan(app.navigationBars["发布动态"].frame.minY, app.frame.height * 0.2)
    attach("composer-half-height", app: app)
    app.buttons["取消"].tap()
    XCTAssertEqual(app.buttons["资料库"].frame.minY, bottom, accuracy: 1)
  }

  func testEmojiPopoverDismissesKeyboardAndPreservesDraft() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "-appearance", "dark"]
    app.launch()
    XCTAssertTrue(app.buttons["消息"].waitForExistence(timeout: 10))
    app.buttons["消息"].tap()
    XCTAssertTrue(app.buttons["conversation-1:12"].waitForExistence(timeout: 5))
    app.buttons["conversation-1:12"].tap()
    let input = app.descendants(matching: .any)["message-input"].firstMatch
    XCTAssertTrue(input.waitForExistence(timeout: 5))
    input.tap()
    input.typeText("Keep this draft")
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
    app.buttons["表情"].tap()
    XCTAssertTrue(app.buttons["关闭表情"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
    attach("emoji-after-keyboard", app: app)
    app.buttons["关闭表情"].tap()
    XCTAssertEqual(input.value as? String, "Keep this draft")
    app.buttons["关闭会话"].tap()
  }

  func testVideoFromCompactConversationReturnsToConversationAndStableDock() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-message-video"]
    app.launch()
    app.buttons["消息"].tap()
    XCTAssertTrue(app.buttons["conversation-1:12"].waitForExistence(timeout: 5))
    app.buttons["conversation-1:12"].tap()
    XCTAssertTrue(app.buttons["消息中的视频"].waitForExistence(timeout: 5))
    app.buttons["消息中的视频"].tap()
    XCTAssertTrue(app.staticTexts["player-title"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["player-title"].label, "导航测试视频 A")
    app.buttons["收起播放器"].tap()
    XCTAssertTrue(app.buttons["关闭会话"].waitForExistence(timeout: 5))
    attach("video-returned-to-conversation", app: app)
    app.buttons["关闭会话"].tap()
    XCTAssertTrue(app.buttons["mini-player-open"].waitForExistence(timeout: 5))
    let bottom = app.buttons["资料库"].frame.minY
    for _ in 0..<2 {
      app.buttons["mini-player-open"].tap()
      XCTAssertTrue(app.buttons["收起播放器"].waitForExistence(timeout: 5))
      app.buttons["收起播放器"].tap()
      XCTAssertTrue(app.buttons["mini-player-open"].waitForExistence(timeout: 5))
      XCTAssertEqual(app.buttons.matching(identifier: "资料库").count, 1)
      XCTAssertEqual(app.buttons["资料库"].frame.minY, bottom, accuracy: 1)
    }
    attach("stable-dock-with-mini-player", app: app)
    app.buttons["关闭播放器"].tap()
  }

  func testNoticeOpensExactCommentAndLocalReplySheet() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui"]
    app.launch()
    app.buttons["消息"].tap()
    app.buttons["inbox-category-1"].tap()
    XCTAssertTrue(app.buttons["查看并回复"].waitForExistence(timeout: 5))
    app.buttons["查看并回复"].tap()
    XCTAssertTrue(app.staticTexts["可以实现一层一层返回吗？"].waitForExistence(timeout: 10))
    app.buttons["回复"].firstMatch.tap()
    XCTAssertTrue(app.navigationBars["回复评论"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["回复 @导航测试 UP 主"].exists)
    attach("notice-exact-reply-sheet", app: app)
    let draft = app.textViews["comment-draft"].exists ? app.textViews["comment-draft"] : app.textFields["comment-draft"]
    draft.tap()
    draft.typeText("通知回复测试")
    app.buttons["发送"].tap()
    XCTAssertTrue(app.navigationBars["评论回复"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["回复成功"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["同一条评论下的回复"].exists)
    attach("notice-sent-reply-visible", app: app)
    XCTAssertTrue(app.buttons["本地测试"].exists || app.staticTexts["本地测试"].exists)
    app.buttons["查看原页面"].tap()
    XCTAssertTrue(app.navigationBars["原页面"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.state, .runningForeground)
    app.buttons["完成"].tap()
    XCTAssertTrue(app.navigationBars["评论回复"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["回复成功"].exists)
  }

  func testFullscreenControlsAndHoldWithLocalFixture() throws {
    let fixture = ProcessInfo.processInfo.environment["BILI_IOS_FIXTURE"] ?? "gesture.mp4"
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", fixture]
    app.launch()
    openPlaybackDetails(in: app, timeout: 15)
    XCTAssertTrue(waitForValue("rendered-frame-status", "是", app: app))
    app.buttons["完成"].tap()
    // Test the full touch target, including the space outside the small icon glyph.
    app.buttons["全屏"].coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.15)).tap()
    XCTAssertTrue(app.buttons["退出全屏"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["清晰度"].exists)
    let pause = app.buttons["player-play-pause"]
    XCTAssertEqual(pause.value as? String, "正在播放")
    pause.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.15)).tap()
    XCTAssertEqual(pause.value as? String, "已暂停")
    XCTAssertTrue(app.buttons["退出全屏"].exists)
    pause.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.85)).tap()
    XCTAssertEqual(pause.value as? String, "正在播放")
    let dm = app.buttons["关闭弹幕"].exists ? app.buttons["关闭弹幕"] : app.buttons["开启弹幕"]
    let old = dm.label
    dm.tap()
    XCTAssertTrue(app.buttons[old == "关闭弹幕" ? "开启弹幕" : "关闭弹幕"].exists)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 2)
    attach("fullscreen-controls-after-hold", app: app)
    app.buttons["退出全屏"].coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.15)).tap()
    openPlaybackDetails(in: app, timeout: 5)
    XCTAssertTrue(waitForValue("temporary-speed-status", "未启用", app: app))
  }

  func testEmojiPackageSwitchResetsScroll() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui"]
    app.launch()
    app.buttons["消息"].tap()
    app.buttons["conversation-1:12"].tap()
    app.buttons["表情"].tap()
    XCTAssertTrue(app.buttons["[组1-1]"].waitForExistence(timeout: 5))
    attach("emoji-before-scroll", app: app)
    let first = app.buttons["[组1-1]"]
    first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 2)).press(forDuration: 0.1, thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -2)))
    app.buttons["emoji-package-picker"].tap()
    app.buttons["表情组 2"].tap()
    XCTAssertTrue(app.buttons["[组2-1]"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["[组2-1]"].isHittable)
    attach("emoji-new-package-top", app: app)
  }

  func testLandscapeAutomaticallyPresentsFullscreen() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else {
      throw XCTSkip("iPad uses explicit fullscreen and keeps the detail column visible on rotation.")
    }
    if ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" {
      throw XCTSkip("The installed iPhone Duo runtime does not deliver physical rotation; verify automatic fullscreen on iPhone hardware.")
    }
    let app = XCUIApplication()
    XCUIDevice.shared.orientation = .portrait
    defer { XCUIDevice.shared.orientation = .portrait }
    app.launchArguments = ["--qa-ui", "--qa-navigation"]
    app.launch()
    XCTAssertTrue(app.buttons["全屏"].waitForExistence(timeout: 10))
    app.buttons["全屏"].tap()
    let exit = app.buttons["退出全屏"]
    XCTAssertTrue(exit.waitForExistence(timeout: 8))
    XCTAssertGreaterThan(app.frame.height, app.frame.width)
    exit.tap()
    XCTAssertTrue(app.buttons["全屏"].waitForExistence(timeout: 8))
    XCTAssertGreaterThan(app.frame.height, app.frame.width)
    XCUIDevice.shared.orientation = .landscapeLeft
    XCTAssertTrue(app.buttons["退出全屏"].waitForExistence(timeout: 10))
    attach("landscape-auto-fullscreen", app: app)
    XCUIDevice.shared.orientation = .portrait
    XCTAssertTrue(app.buttons["全屏"].waitForExistence(timeout: 10))
  }

  func testIPadPlayerRotationPreservesCommentsAndExplicitFullscreen() throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad layout") }
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation"]
    app.launch()
    maximizeIPadWindow()
    let sidebarToggle = app.buttons["tablet-sidebar-toggle"]
    XCTAssertTrue(sidebarToggle.waitForExistence(timeout: 5))
    // Restore the real saved sidebar preference through UI, without fixing it via launch arguments.
    let title = app.staticTexts["player-title"]
    XCTAssertTrue(title.waitForExistence(timeout: 15))
    let surface = app.otherElements["player-viewport"].firstMatch
    XCTAssertTrue(surface.waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["全屏"].isHittable)
    XCTAssertTrue(app.buttons["显示侧栏"].isHittable)
    XCTAssertFalse(app.buttons["退出全屏"].exists)
    let info = app.scrollViews["player-information"]
    XCTAssertLessThanOrEqual(surface.frame.maxX, info.frame.minX + 1)
    XCTAssertTrue(info.frame.contains(CGPoint(x: title.frame.midX, y: title.frame.midY)))
    attach("ipad-desktop-player", app: app)
    let comments = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "评论 ")).firstMatch
    revealIPadElement(comments, scroll: info)
    comments.tap()
    let input = app.descendants(matching: .any).matching(identifier: "comment-draft").firstMatch
    revealIPadElement(input, scroll: info)
    input.tap()
    XCTAssertGreaterThan(info.frame.height, 80, "Editing a comment must keep its scroll pane visible")
    input.typeText("iPad retained draft")
    if app.buttons["Hide keyboard"].isHittable { app.buttons["Hide keyboard"].tap() }
    info.swipeDown()
    XCUIDevice.shared.orientation = .portrait
    XCTAssertTrue(input.waitForExistence(timeout: 5))
    XCTAssertEqual(input.value as? String, "iPad retained draft")
    XCTAssertGreaterThanOrEqual(info.frame.minY, surface.frame.maxY - 1)
    attach("ipad-portrait-comments", app: app)
    XCUIDevice.shared.orientation = .landscapeLeft
    revealIPadElement(input, scroll: info)
    XCTAssertEqual(input.value as? String, "iPad retained draft")
    let enterFullscreen = app.buttons["player-fullscreen-toggle"]
    XCTAssertTrue(enterFullscreen.isHittable)
    enterFullscreen.tap()
    XCTAssertTrue(app.buttons["退出全屏"].waitForExistence(timeout: 5))
    attach("ipad-explicit-fullscreen", app: app)
    app.buttons["player-open-comments"].tap()
    let close = app.buttons["player-close-information"]
    XCTAssertTrue(close.waitForExistence(timeout: 8))
    let toolbar = app.scrollViews["player-information-toolbar"]
    let timeline = app.descendants(matching: .any)["player-information-timeline"].firstMatch
    let secondary = app.descendants(matching: .any)["player-information-tools"].firstMatch
    XCTAssertTrue(toolbar.exists && timeline.exists && secondary.exists)
    XCTAssertLessThanOrEqual(toolbar.frame.maxX, info.frame.minX + 1)
    XCTAssertLessThanOrEqual(timeline.frame.maxX, info.frame.minX + 1)
    XCTAssertLessThan(toolbar.frame.maxY, timeline.frame.minY)
    XCTAssertGreaterThanOrEqual(secondary.frame.minY, timeline.frame.maxY - 1)
    XCTAssertLessThanOrEqual(secondary.frame.maxX, info.frame.minX + 1)
    let reply = app.descendants(matching: .any).matching(identifier: "reply-message-1").firstMatch
    revealIPadElement(reply, scroll: info)
    XCTAssertTrue(reply.isHittable)
    let replyText = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label CONTAINS %@", "可以实现一层一层返回吗")).firstMatch
    XCTAssertTrue(replyText.exists)
    let toggle = app.buttons["player-danmaku-toggle"]
    for _ in 0..<3 where !toggle.isHittable { secondary.swipeLeft() }
    XCTAssertTrue(secondary.frame.contains(CGPoint(x: toggle.frame.midX, y: toggle.frame.midY)))
    let before = toggle.value as? String
    XCTAssertTrue(before == "已开启" || before == "已关闭")
    toggle.tap()
    XCTAssertEqual(toggle.value as? String, before == "已开启" ? "已关闭" : "已开启")
    XCTAssertTrue(close.isHittable && reply.isHittable)
    XCTAssertFalse(app.buttons["player-open-comments"].exists)
    revealIPadElement(input, scroll: info)
    XCTAssertEqual(input.value as? String, "iPad retained draft")
    attach("ipad-fullscreen-comments-draft", app: app)
    close.tap()
    XCTAssertTrue(app.buttons["player-open-comments"].waitForExistence(timeout: 5))
    XCTAssertFalse(close.exists)
    app.buttons["退出全屏"].tap()
    XCTAssertTrue(app.buttons["全屏"].waitForExistence(timeout: 5))
    revealIPadElement(input, scroll: info)
    XCTAssertEqual(input.value as? String, "iPad retained draft")
    app.buttons["收起播放器"].tap()
    XCTAssertTrue(app.buttons["关闭播放器"].waitForExistence(timeout: 5))
    app.buttons["tablet-nav-history"].tap()
    XCTAssertTrue(app.buttons["关闭播放器"].exists)
    app.buttons["mini-player-open"].tap()
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    revealIPadElement(input, scroll: info)
    XCTAssertEqual(input.value as? String, "iPad retained draft")
  }

  func testStackedPortraitClipKeepsInlineControlsAndDetailsReachable() throws {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", "r1-portrait-color-check.mp4", "-appearance", "light"]
    app.launch()
    if UIDevice.current.userInterfaceIdiom == .pad { maximizeIPadWindow() }
    let viewport = app.descendants(matching: .any)["player-viewport"].firstMatch
    let picture = app.descendants(matching: .any)["video-player"].firstMatch
    let info = app.scrollViews["player-information"]
    let enter = app.buttons["player-fullscreen-toggle"]
    XCTAssertTrue(enter.waitForExistence(timeout: 15))
    let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      picture.exists && picture.frame.width > 0 && abs(picture.frame.height / picture.frame.width - 16 / 9) < 0.035
    }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 10), .completed)
    XCTAssertGreaterThan(try pixelCoverage(in: picture).color, 0.5)
    let film = picture.frame, canvas = viewport.frame, details = info.frame
    XCTAssertEqual(film.midX, canvas.midX, accuracy: 2)
    XCTAssertGreaterThanOrEqual(details.minY, canvas.maxY - 2)
    XCTAssertGreaterThan(details.height, film.height * 0.9)
    let options = app.buttons["player-inline-options"]
    let actionIDs = options.exists ? ["player-tools"] : ["player-quality", "player-danmaku-toggle", "player-speed", "player-tools"]
    let actions = actionIDs.map { app.buttons[$0] }
    let play = app.buttons["player-play-pause"]
    let slider = app.sliders["player-progress"]
    let metrics = XCTAttachment(string: "viewport=\(canvas) film=\(film) details=\(details) upperActions=\(actions.map(\.frame)) play=\(play.frame) seek=\(slider.frame) fullscreen=\(enter.frame)")
    metrics.name = "inline-portrait-layout"
    metrics.lifetime = .keepAlways
    add(metrics)
    attach("inline-portrait-controls-and-details", app: app)
    for action in actions {
      XCTAssertTrue(action.isHittable)
      XCTAssertGreaterThanOrEqual(action.frame.height, 43)
    }
    for (left, right) in zip(actions, actions.dropFirst()) {
      XCTAssertLessThanOrEqual(left.frame.maxX, right.frame.minX + 1)
    }
    XCTAssertTrue(play.isHittable && slider.isHittable && enter.isHittable)
    XCTAssertLessThanOrEqual(play.frame.maxX, slider.frame.minX + 1)
    XCTAssertLessThanOrEqual(slider.frame.maxX, enter.frame.minX + 1)
    XCTAssertGreaterThan(enter.frame.maxX - play.frame.minX, film.width + 20)
    if options.exists {
      XCTAssertTrue(options.isHittable)
    } else {
      let toggle = app.buttons["player-danmaku-toggle"], initial = toggle.value as? String
      XCTAssertTrue(initial == "已开启" || initial == "已关闭")
      toggle.tap()
      XCTAssertNotEqual(toggle.value as? String, initial)
      toggle.tap()
      XCTAssertEqual(toggle.value as? String, initial)
    }
  }

  func testIPadLandscapePreservesCenteredFilmAspect() throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad layout") }
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", "r1-color-check.mp4", "-appearance", "light"]
    app.launch()
    maximizeIPadWindow()
    let panel = app.descendants(matching: .any)["player-viewport"].firstMatch
    XCTAssertTrue(panel.waitForExistence(timeout: 15))
    openPlaybackDetails(in: app)
    XCTAssertTrue(waitForValue("rendered-frame-status", "是", app: app))
    app.buttons["完成"].tap()
    let playback = app.buttons["player-play-pause"]
    if playback.value as? String == "正在播放" { playback.tap() }
    panel.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.50)).tap()
    XCTAssertTrue(playback.waitForNonExistence(timeout: 5))
    let raster = try DuoPanePixels(panel)
    let (film, stripes) = try raster.measuredFilm()
    let ratio = 320.0 / 180.0
    let playbackHeight = Double(raster.height) - 88
    let width = min(Double(raster.width), playbackHeight * ratio)
    XCTAssertEqual(film.width, width, accuracy: 3)
    XCTAssertEqual(film.height, width / ratio, accuracy: 3)
    XCTAssertEqual(film.midX, CGFloat(raster.width) / 2, accuracy: 2)
    XCTAssertEqual(film.midY, playbackHeight / 2, accuracy: 2)
    XCTAssertGreaterThanOrEqual(stripes.count, 2)
    for stripe in stripes { XCTAssertEqual(Double(stripe), width / 4, accuracy: 3) }
    let evidence = XCTAttachment(string: "Panel=\(panel.frame), pixels=\(raster.width)x\(raster.height), film=\(film), stripes=\(stripes)")
    evidence.name = "ipad-centered-film-measurements"; evidence.lifetime = .keepAlways; add(evidence)
    attach("ipad-landscape-centered-film", app: app)
    panel.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.50)).tap()
    app.buttons["player-fullscreen-toggle"].tap()
    let comments = app.buttons["player-open-comments"]
    XCTAssertTrue(comments.waitForExistence(timeout: 5))
    comments.tap()
    let close = app.buttons["player-close-information"]
    XCTAssertTrue(close.waitForExistence(timeout: 5))
    let bar = app.scrollViews["player-information-toolbar"].frame
    let lower = app.descendants(matching: .any)["player-information-timeline"].firstMatch.frame
    let secondary = app.descendants(matching: .any)["player-information-tools"].firstMatch
    XCTAssertTrue(secondary.exists)
    XCTAssertGreaterThanOrEqual(secondary.frame.minY, lower.maxY - 1)
    XCTAssertFalse(app.textFields["tablet-search"].exists)
    let details = app.scrollViews["player-information"]
    let videoHeight = bar.minY - panel.frame.minY
    XCTAssertGreaterThan(videoHeight - bar.width / ratio, 20, "This wide iPad layout must leave room for a real film matte")
    let screen = try DuoPanePixels(app)
    let bounds = app.frame
    let x = (bar.midX - bounds.minX) / bounds.width
    let y = (bar.minY - 5 - bounds.minY) / bounds.height
    let matte = screen.medianRGB(x: (x - 0.02)..<(x + 0.02), y: y..<(y + 0.004))
    let paper = try DuoPanePixels(details).medianRGB(x: 0.02..<0.06, y: 0.2..<0.8)
    for channel in 0..<3 {
      XCTAssertLessThan(matte[channel], 35, "Fullscreen matte: \(matte)")
      XCTAssertGreaterThan(paper[channel], 230, "Light information pane: \(paper)")
    }
    let colors = XCTAttachment(string: "Window=\(bounds), toolbar=\(bar), timeline=\(lower), comments=\(details.frame), matteRGB=\(matte), paneRGB=\(paper)")
    colors.name = "ipad-fullscreen-matte-and-information"; colors.lifetime = .keepAlways; add(colors)
    attach("ipad-fullscreen-film-and-comments", app: app)
  }

  func testPinchPreservesFocusedVideoAndViewportPosition() throws {
    XCUIDevice.shared.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-feed-retention",
                           "--qa-pinch-anchor", "-feedFeatureCards", "NO"]
    app.launch()
    let scroll = app.scrollViews["browse-list"]
    XCTAssertTrue(scroll.waitForExistence(timeout: 15))
    XCTAssertTrue(app.buttons["video-card-BV1xx411c7mD"].waitForExistence(timeout: 10))
    scroll.swipeUp(velocity: .slow)
    let viewport = scroll.frame
    let target = try XCTUnwrap(unobscuredFeedCard(in: app, scroll: scroll))
    let identifier = target.identifier
    let before = target.frame
    app.buttons[identifier].pinch(withScale: 0.55, velocity: -1.2)
    let after = app.buttons[identifier]
    let reflowed = NSPredicate { _, _ in
      after.exists && after.frame.width < before.width * 0.86
        && abs(after.frame.minY - before.minY) < viewport.height * 0.15
    }
    let restored = XCTNSPredicateExpectation(predicate: reflowed, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 8), .completed,
                   "Focus \(identifier), before \(before), after \(after.frame), viewport \(viewport)")
    attach("feed-anchor-after-pinch", app: app)
  }

  func testIPadBrowseGridAndNavigation() throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad layout") }
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages"]
    app.launch()
    maximizeIPadWindow()
    let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "video-card-"))
    XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 15))
    XCTAssertGreaterThanOrEqual(cards.count, 4)
    XCTAssertGreaterThanOrEqual(cards.element(boundBy: 0).frame.width, 240)
    XCTAssertEqual(cards.element(boundBy: 0).frame.minY, cards.element(boundBy: 2).frame.minY, accuracy: 2)
    XCTAssertLessThan(app.buttons["tablet-nav-recommend"].frame.maxX, cards.firstMatch.frame.minX)
    attach("ipad-desktop-browse", app: app)
    app.buttons["tablet-nav-messages"].tap()
    XCTAssertTrue(app.buttons["inbox-system"].waitForExistence(timeout: 5))
    attach("ipad-desktop-inbox", app: app)
    app.buttons["tablet-nav-history"].tap()
    XCTAssertTrue(app.navigationBars["观看记录"].waitForExistence(timeout: 5))
    app.buttons["设置"].tap()
    XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
    let search = app.textFields["tablet-search"]
    search.tap()
    search.typeText("iPad\n")
    XCTAssertTrue(app.navigationBars["iPad"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["搜索筛选"].exists)
    XCTAssertFalse(app.searchFields.firstMatch.exists)
    attach("ipad-desktop-search", app: app)
  }

  func testIPadAccessibilityPlayerUsesStackedLayout() throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad layout") }
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    app.launch()
    maximizeIPadWindow()
    let info = app.scrollViews["player-information"]
    XCTAssertTrue(info.waitForExistence(timeout: 15))
    XCTAssertTrue(app.buttons["全屏"].isHittable)
    XCTAssertTrue(app.buttons["显示侧栏"].isHittable)
    revealIPadElement(app.buttons["video-favorite"], scroll: info)
    app.buttons["video-favorite"].tap()
    XCTAssertTrue(app.navigationBars["收藏"].waitForExistence(timeout: 5))
    attach("ipad-accessibility-favorites", app: app)
  }

  func testIPadNarrowWindowKeepsPlayerAndDetailsReachable() throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad layout") }
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation"]
    app.launch()
    maximizeIPadWindow()
    let info = app.scrollViews["player-information"]
    let surface = app.otherElements["player-viewport"].firstMatch
    XCTAssertTrue(info.waitForExistence(timeout: 15))
    let grabber = app.coordinate(withNormalizedOffset: CGVector(dx: 0.995, dy: 0.99))
    let target = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.86))
    grabber.press(forDuration: 0.2, thenDragTo: target)
    XCTAssertTrue(app.buttons["显示侧栏"].waitForExistence(timeout: 8))
    XCTAssertLessThan(surface.frame.width, 700)
    XCTAssertTrue(app.buttons["全屏"].isHittable)
    revealIPadElement(app.staticTexts["player-title"], scroll: info)
    attach("ipad-narrow-window", app: app)
    app.buttons["显示侧栏"].tap()
    XCTAssertTrue(app.buttons["tablet-nav-history"].waitForExistence(timeout: 5))
    app.buttons["tablet-nav-history"].tap()
    XCTAssertTrue(app.navigationBars["观看记录"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["mini-player-open"].exists)
    maximizeIPadWindow()
  }

  private func revealIPadElement(_ element: XCUIElement, scroll: XCUIElement) {
    for _ in 0..<8 {
      let viewport = scroll.frame
      let frame = element.exists ? element.frame : .null
      if !frame.isNull, element.isHittable,
         viewport.contains(CGPoint(x: frame.midX, y: frame.midY)) { return }
      let above = !frame.isNull && frame.midY < viewport.midY
      let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: above ? 0.35 : 0.75))
      let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: above ? 0.72 : 0.38))
      start.press(forDuration: 0.1, thenDragTo: end)
    }
    XCTAssertTrue(element.isHittable, "Target \(element.frame) after scrolling in \(scroll.frame)")
  }

  private func maximizeIPadWindow() {
    let window = XCUIApplication().windows.firstMatch
    let screen = UIScreen.main.bounds.size
    if window.exists {
      let size = window.frame.size
      if max(size.width, size.height) >= max(screen.width, screen.height) - 8,
         min(size.width, size.height) >= min(screen.width, screen.height) - 38 { return }
    }
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let controls = springboard.buttons["window-controls:com.wzk112.BilibiliNEXT.iOS"]
    if controls.exists && controls.isHittable {
      controls.tap()
      let zoom = springboard.buttons["Zoom-button"]
      XCTAssertTrue(zoom.waitForExistence(timeout: 5))
      zoom.tap()
    }
  }

  private func goBack(_ app: XCUIApplication) {
    if app.buttons["BackButton"].exists {
      app.buttons["BackButton"].tap()
    } else {
      app.navigationBars.buttons.firstMatch.tap()
    }
  }

  private func checkMiniPlayer(_ app: XCUIApplication) {
    app.buttons["收起播放器"].tap()
    XCTAssertTrue(app.buttons["关闭播放器"].waitForExistence(timeout: 5))
    app.buttons["资料库"].tap()
    XCTAssertTrue(app.buttons["关闭播放器"].exists)
    attach("mini-player", app: app)
    app.buttons["关闭播放器"].tap()
    XCTAssertFalse(app.buttons["关闭播放器"].exists)
  }

  func testFeedbackReturnPreferenceKeepsOrClosesMiniPlayer() {
    for keep in [true, false] {
      let app = XCUIApplication()
      app.launchArguments = ["--qa-ui", "--qa-navigation", "-continuePlaybackOnReturn", keep ? "YES" : "NO",
        "-tabletSidebarCollapsed", "NO"]
      app.launch()
      if UIDevice.current.userInterfaceIdiom == .pad { maximizeIPadWindow() }
      let back = app.buttons["return-from-player"]
      XCTAssertTrue(back.waitForExistence(timeout: 15))
      back.tap()
      XCTAssertTrue(back.waitForNonExistence(timeout: 5))
      let mini = app.buttons["mini-player-open"]
      if keep {
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        mini.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5))
      } else {
        XCTAssertFalse(mini.exists)
        XCTAssertFalse(app.buttons["关闭播放器"].exists)
      }
      attach(keep ? "return-keeps-mini-player" : "return-stops-playback", app: app)
      app.terminate()
    }
  }

  func testInlineDanmakuPreservesInformationReadingPosition() throws {
    try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone && !isDuoDevice)
    let app = XCUIApplication()
    defer { XCUIDevice.shared.orientation = .portrait }
    for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
      let visible = orientation == .portrait
      let placement = visible ? "visible" : "covered"
      XCUIDevice.shared.orientation = orientation
      app.launchArguments = ["--qa-ui", "--qa-navigation", "-interfaceAnimations", "NO"]
      app.launch()
      let movie = app.descendants(matching: .any)["video-player"].firstMatch
      XCTAssertTrue(movie.waitForExistence(timeout: 12))
      if app.buttons["player-fullscreen-back"].isHittable { app.buttons["player-fullscreen-back"].tap() }
      let info = app.scrollViews["player-information"]
      let field = app.textFields["danmaku-input"]
      let date = app.staticTexts["player-published-date"]
      XCTAssertTrue(field.waitForExistence(timeout: 6))
      XCTAssertTrue(date.exists)
      // Read a little farther down in portrait. Keep the field near the bottom
      // in landscape so this case also exercises keyboard occlusion.
      let targetY = visible ? app.frame.height * 0.47 : app.frame.height * 0.63
      let distance = min(100, max(0, field.frame.minY - targetY))
      if distance > 6 {
        let start = info.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.60))
        start.press(forDuration: 0.12, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)),
                    withVelocity: XCUIGestureVelocity(rawValue: 100), thenHoldForDuration: 0.4)
      }
      XCTAssertTrue(field.isHittable)
      let original = (row: field.frame, date: date.frame, movie: movie.frame, pane: info.frame)
      attach("reading-\(placement)-before", app: app, useFullScreen: true)
      field.tap()
      let keyboard = app.keyboards.firstMatch
      XCTAssertTrue(keyboard.waitForExistence(timeout: 8))
      let letter = keyboard.keys.matching(NSPredicate(format: "label MATCHES[c] %@", "[a-z]")).allElementsBoundByIndex.first { $0.isHittable }
      try XCTUnwrap(letter).tap()
      let space = keyboard.keys.matching(NSPredicate(format: "label IN[c] %@", ["space", "空格", "空格键", "空白"])).firstMatch
      if space.exists && space.isHittable { space.tap() }
      let draft = try XCTUnwrap(field.value as? String)
      XCTAssertFalse(draft.isEmpty)
      XCTAssertNotEqual(draft, field.placeholderValue)
      let dismiss = app.buttons["danmaku-input-dismiss-keyboard"]
      XCTAssertTrue(dismiss.isHittable)
      let writing = (row: field.frame, date: date.frame, movie: movie.frame, pane: info.frame, keyboard: keyboard.frame)
      attach("reading-\(placement)-writing", app: app, useFullScreen: true)
      dismiss.tap()
      XCTAssertTrue(keyboard.waitForNonExistence(timeout: 6))
      let restored = (row: field.frame, date: date.frame, movie: movie.frame, pane: info.frame)
      let evidence = XCTAttachment(string: "placement=\(placement) before=\(original) writing=\(writing) restored=\(restored)")
      evidence.name = "reading-\(placement)-frames"; evidence.lifetime = .keepAlways; add(evidence)
      attach("reading-\(placement)-restored", app: app, useFullScreen: true)
      XCTAssertEqual(field.value as? String, draft)
      XCTAssertEqual(writing.movie.width, original.movie.width, accuracy: 1)
      XCTAssertEqual(writing.movie.height, original.movie.height, accuracy: 1)
      XCTAssertEqual(restored.movie.width, original.movie.width, accuracy: 1)
      XCTAssertEqual(restored.movie.height, original.movie.height, accuracy: 1)
      XCTAssertEqual(restored.row.minY, original.row.minY, accuracy: 2)
      XCTAssertEqual(restored.date.minY, original.date.minY, accuracy: 2)
      XCTAssertEqual(writing.row.minY - original.row.minY, writing.date.minY - original.date.minY, accuracy: 2)
      let keyboardTop = writing.keyboard.minY
      if visible {
        XCTAssertLessThan(original.row.maxY, keyboardTop - 44)
        XCTAssertEqual(writing.row.minY, original.row.minY, accuracy: 2)
        XCTAssertEqual(writing.date.minY, original.date.minY, accuracy: 2)
      } else {
        XCTAssertGreaterThan(original.row.maxY, keyboardTop)
        let clearBottom = min(keyboardTop, writing.pane.maxY)
        XCTAssertLessThanOrEqual(writing.row.maxY, clearBottom + 1)
        // The system's Chinese candidate strip may extend up to 44 points
        // above the letter keyboard's accessibility frame.
        XCTAssertGreaterThanOrEqual(writing.row.maxY, clearBottom - 44 - 10)
      }
      app.terminate()
    }
  }

  func testScrollingToDismissDanmakuKeepsNewReadingPosition() throws {
    try verifyDanmakuAfterReadingComments(dismissByScrolling: true)
  }

  func testDanmakuDismissButtonRestoresScrolledComments() throws {
    try verifyDanmakuAfterReadingComments(dismissByScrolling: false)
  }

  private func verifyDanmakuAfterReadingComments(dismissByScrolling: Bool) throws {
    try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone && !isDuoDevice)
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation", "--qa-long-comments", "-interfaceAnimations", "NO"]
    app.launch()
    let movie = app.descendants(matching: .any)["video-player"].firstMatch
    XCTAssertTrue(movie.waitForExistence(timeout: 12))
    if app.buttons["player-fullscreen-back"].isHittable { app.buttons["player-fullscreen-back"].tap() }
    let info = app.scrollViews["player-information"]
    let comments = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "评论 ")).firstMatch
    for _ in 0..<5 where !comments.isHittable { info.swipeUp() }
    XCTAssertTrue(comments.isHittable)
    comments.tap()
    let field = app.textFields["danmaku-input"]
    for _ in 0..<4 where !field.isHittable { info.swipeDown() }
    XCTAssertTrue(field.isHittable)
    let date = app.staticTexts["player-published-date"]
    let origin = app.coordinate(withNormalizedOffset: .zero)
    func dragContentUp(startY: CGFloat, distance: CGFloat) {
      let start = origin.withOffset(CGVector(dx: info.frame.midX, dy: startY))
      start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)),
                  withVelocity: XCUIGestureVelocity(rawValue: 110), thenHoldForDuration: 0.35)
    }
    // Establish an actual, non-zero reading offset before entering the field.
    let atTop = field.frame
    dragContentUp(startY: info.frame.midY, distance: 42)
    let original = (row: field.frame, date: date.frame, movie: movie.frame)
    XCTAssertLessThan(original.row.minY, atTop.minY - 10)
    let placement = dismissByScrolling ? "manual" : "dismiss-button"
    attach("reading-\(placement)-before", app: app, useFullScreen: true)
    field.tap()
    let keyboard = app.keyboards.firstMatch
    XCTAssertTrue(keyboard.waitForExistence(timeout: 6))
    let letter = keyboard.keys.matching(NSPredicate(format: "label MATCHES[c] %@", "[a-z]")).allElementsBoundByIndex.first { $0.isHittable }
    try XCTUnwrap(letter).tap()
    let space = keyboard.keys.matching(NSPredicate(format: "label IN[c] %@", ["space", "空格", "空格键", "空白"])).firstMatch
    if space.exists && space.isHittable { space.tap() }
    let draft = try XCTUnwrap(field.value as? String)
    XCTAssertFalse(draft.isEmpty)
    XCTAssertNotEqual(draft, field.placeholderValue)
    let writing = (row: field.frame, date: date.frame, keyboard: keyboard.frame)
    XCTAssertGreaterThan(original.row.maxY, writing.keyboard.minY)
    XCTAssertLessThan(writing.row.maxY, original.row.maxY)
    attach("reading-\(placement)-writing", app: app, useFullScreen: true)
    var distance: CGFloat = 0
    if dismissByScrolling {
      let startY = writing.row.minY - 8
      distance = min(76, startY - info.frame.minY - 12)
      XCTAssertGreaterThan(distance, 35)
      dragContentUp(startY: startY, distance: distance)
    } else {
      app.buttons["danmaku-input-dismiss-keyboard"].tap()
    }
    XCTAssertTrue(keyboard.waitForNonExistence(timeout: 6))
    let after = (row: field.frame, date: date.frame, movie: movie.frame)
    let evidence = XCTAttachment(string: "placement=\(placement) atTop=\(atTop) before=\(original) writing=\(writing) drag=\(distance) after=\(after)")
    evidence.name = "reading-\(placement)-frames"; evidence.lifetime = .keepAlways; add(evidence)
    attach("reading-\(placement)-after", app: app, useFullScreen: true)
    XCTAssertEqual(field.value as? String, draft)
    if dismissByScrolling {
      XCTAssertLessThan(after.row.minY, writing.row.minY - distance / 2)
      XCTAssertEqual(after.row.minY - writing.row.minY, after.date.minY - writing.date.minY, accuracy: 2)
    } else {
      XCTAssertEqual(after.row.minY, original.row.minY, accuracy: 2)
      XCTAssertEqual(after.date.minY, original.date.minY, accuracy: 2)
    }
    XCTAssertEqual(after.movie.width, original.movie.width, accuracy: 1)
    XCTAssertEqual(after.movie.height, original.movie.height, accuracy: 1)
  }

  func testInlineDanmakuKeepsVideoSizeWithKeyboard() throws {
    let app = XCUIApplication()
    defer { XCUIDevice.shared.orientation = .portrait }
    let expectedHinge = ProcessInfo.processInfo.environment["BILI_DUO_INLINE_HINGE"]
    let orientations: [UIDeviceOrientation] = expectedHinge == nil ? [.portrait, .landscapeLeft] : [.portrait]
    for orientation in orientations {
      XCUIDevice.shared.orientation = orientation
      app.launchArguments = ["--qa-ui", "--qa-navigation", "-interfaceAnimations", "NO"]
      if expectedHinge != nil { app.launchArguments.append("--qa-duo-observe") }
      app.launch()
      let movie = app.descendants(matching: .any)["video-player"].firstMatch
      let field = app.textFields["danmaku-input"]
      XCTAssertTrue(movie.waitForExistence(timeout: 12))
      if app.buttons["player-fullscreen-back"].isHittable {
        app.buttons["player-fullscreen-back"].tap()
      }
      var nativeDescription = ""
      if let expectedHinge {
        XCTAssertTrue(app.buttons["qa-duo-posture"].waitForExistence(timeout: 5))
        let observed = duoReadout(in: app)
        let displaySizes = ["closed": "1398x2034", "fullyOpen": "2007x2853"]
        XCTAssertEqual(observed["nativeDisplay"], try XCTUnwrap(displaySizes[expectedHinge]))
        XCTAssertEqual(observed["nativeHinge"], expectedHinge)
        let size = try XCTUnwrap(observed["size"]).split(separator: "x").compactMap { Int($0) }
        XCTAssertEqual(size.count, 2)
        XCTAssertGreaterThan(size.last ?? 0, size.first ?? 0, "The active Duo display must be in portrait.")
        nativeDescription = "nativeDisplay=\(observed["nativeDisplay"] ?? "") nativeHinge=\(expectedHinge) pageSize=\(observed["size"] ?? "") "
      }
      let info = app.scrollViews["player-information"]
      for _ in 0..<6 where !field.isHittable { info.swipeUp(velocity: .slow) }
      XCTAssertTrue(field.isHittable)
      let before = movie.frame
      XCTAssertGreaterThan(min(before.width, before.height), 40)
      field.tap()
      var keyboard = app.keyboards.firstMatch
      XCTAssertTrue(keyboard.waitForExistence(timeout: 6))
      let dismiss = app.buttons["danmaku-input-dismiss-keyboard"]
      var draft: String?
      if expectedHinge != nil {
        XCTAssertTrue(field.isHittable)
        let window = app.frame
        func visibleKeyboard() -> XCUIElement? {
          app.keyboards.allElementsBoundByIndex.first { window.intersection($0.frame).height >= 150 }
        }
        if visibleKeyboard() == nil { field.tap() }
        let appears = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in visibleKeyboard() != nil }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [appears], timeout: 6), .completed)
        keyboard = try XCTUnwrap(visibleKeyboard(), "The Duo software keyboard must appear in its active display.")
        let letter = keyboard.keys.matching(NSPredicate(format: "label MATCHES[c] %@", "[a-z]")).allElementsBoundByIndex.first { $0.isHittable }
        try XCTUnwrap(letter, "The visible keyboard must accept real key input.").tap()
        let space = keyboard.keys.matching(NSPredicate(format: "label IN[c] %@", ["space", "空格", "空格键", "空白"])).firstMatch
        if space.exists && space.isHittable { space.tap() }
        let entered = try XCTUnwrap(field.value as? String)
        XCTAssertFalse(entered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertNotEqual(entered, field.placeholderValue)
        draft = entered
        XCTAssertLessThanOrEqual(field.frame.maxY, keyboard.frame.minY + 1)
      }
      let writing = movie.frame
      let frames = XCTAttachment(string: nativeDescription + "before=\(before) writing=\(writing) keyboard=\(keyboard.frame) field=\(field.frame) dismiss=\(dismiss.frame)")
      frames.name = "inline-danmaku-\(orientation.rawValue)"
      frames.lifetime = .keepAlways
      add(frames)
      XCTAssertEqual(writing.width, before.width, accuracy: 1)
      XCTAssertEqual(writing.height, before.height, accuracy: 1)
      XCTAssertTrue(dismiss.isHittable)
      if let expectedHinge { attachSeatScreen("duo-\(expectedHinge)-original-input", app: app) }
      dismiss.tap()
      XCTAssertTrue(keyboard.waitForNonExistence(timeout: 6))
      if let draft { XCTAssertEqual(field.value as? String, draft) }
      XCTAssertEqual(movie.frame.width, before.width, accuracy: 1)
      XCTAssertEqual(movie.frame.height, before.height, accuracy: 1)
      app.terminate()
    }
  }

  func testPhonePlayerUsesFullWidthAndShowsTitleBeforeDanmakuInput() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Phone layout") }
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation"]
    app.launch()
    let viewport = app.descendants(matching: .any)["player-viewport"].firstMatch
    let title = app.staticTexts["player-title"]
    let input = app.textFields["danmaku-input"]
    XCTAssertTrue(viewport.waitForExistence(timeout: 10))
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    XCTAssertTrue(input.waitForExistence(timeout: 5))
    XCTAssertEqual(viewport.frame.width, app.frame.width, accuracy: 2)
    XCTAssertGreaterThanOrEqual(title.frame.minY, viewport.frame.maxY)
    XCTAssertLessThan(title.frame.minY - viewport.frame.maxY, 36)
    XCTAssertGreaterThan(input.frame.minY, title.frame.maxY)
    attach("phone-player-full-width-title-first", app: app)
  }

  func testVideoHorizontalDragSeeksAndKeepsPauseWithLocalFixture() throws {
    let fixture = ProcessInfo.processInfo.environment["BILI_IOS_FIXTURE"] ?? "gesture.mp4"
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", fixture]
    app.launch()
    openPlaybackDetails(in: app, timeout: 15)
    XCTAssertTrue(waitForValue("rendered-frame-status", "是", app: app))
    app.buttons["完成"].tap()
    let pause = app.buttons["player-play-pause"]
    if pause.value as? String == "正在播放" { pause.tap() }
    XCTAssertEqual(pause.value as? String, "已暂停")
    let progress = app.sliders["player-progress"]
    XCTAssertTrue(progress.waitForExistence(timeout: 5))
    progress.adjust(toNormalizedSliderPosition: 0.25)
    func seconds() -> Int {
      (progress.value as? String ?? "0").split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }
    let start = seconds()
    let viewport = app.descendants(matching: .any)["player-viewport"].firstMatch
    viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 0.05,
      thenDragTo: viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.5)))
    expectation(for: NSPredicate { _, _ in seconds() > start + 1 }, evaluatedWith: progress)
    waitForExpectations(timeout: 5)
    let advanced = seconds()
    XCTAssertEqual(pause.value as? String, "已暂停")
    viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.5)).press(forDuration: 0.05,
      thenDragTo: viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)))
    expectation(for: NSPredicate { _, _ in seconds() < advanced - 1 }, evaluatedWith: progress)
    waitForExpectations(timeout: 5)
    XCTAssertEqual(pause.value as? String, "已暂停")
    XCTAssertFalse(app.staticTexts["gesture-seek-preview"].exists)
    attach("video-horizontal-seek-paused", app: app)
  }

  func testPhoneManualFullscreenKeepsDeviceOrientation() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Phone orientation") }
    XCUIDevice.shared.orientation = .portrait
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    func attachScreen(_ name: String) {
      let screenshot = XCUIScreen.main.screenshot()
      let attachment = XCTAttachment(screenshot: screenshot)
      attachment.name = name
      attachment.lifetime = .keepAlways
      add(attachment)
      print("\(name): app bounds \(app.frame), screenshot size \(screenshot.image.size), image orientation \(screenshot.image.imageOrientation.rawValue)")
    }
    func waitForSettledOrientation(landscape: Bool, control: XCUIElement) {
      var stableSince: Date?
      var lastWindow = CGRect.null
      var lastControl = CGRect.null
      expectation(for: NSPredicate { _, _ in
        let window = app.frame
        let frame = control.frame
        guard (window.width > window.height) == landscape, control.isHittable,
          !frame.isEmpty, window.contains(frame) else { stableSince = nil; return false }
        if window != lastWindow || frame != lastControl || stableSince == nil {
          lastWindow = window
          lastControl = frame
          stableSince = Date()
        }
        return Date().timeIntervalSince(stableSince!) >= 0.75
      }, evaluatedWith: control)
      waitForExpectations(timeout: 10)
    }
    app.launchArguments = ["--qa-ui", "--qa-navigation", "-continuePlaybackOnReturn", "YES"]
    app.launch()
    XCTAssertTrue(app.buttons["全屏"].waitForExistence(timeout: 10))
    app.buttons["全屏"].tap()
    XCTAssertTrue(app.buttons["退出全屏"].waitForExistence(timeout: 5))
    let exit = app.buttons["退出全屏"]
    waitForSettledOrientation(landscape: false, control: exit)
    attachScreen("manual-fullscreen-portrait-entry")
    XCUIDevice.shared.orientation = .landscapeLeft
    waitForSettledOrientation(landscape: true, control: exit)
    attachScreen("manual-fullscreen-device-landscape")
    XCUIDevice.shared.orientation = .portrait
    waitForSettledOrientation(landscape: false, control: exit)
    attachScreen("manual-fullscreen-device-portrait")
    XCUIDevice.shared.orientation = .landscapeRight
    waitForSettledOrientation(landscape: true, control: exit)
    // Start on the film between the header and the transport row. A drag
    // beginning on the play/pause button belongs to that control.
    let screen = app.frame
    let backFrame = app.buttons["player-fullscreen-back"].frame
    let lockFrame = app.buttons["player-touch-lock"].frame
    let playFrame = app.buttons["player-play-pause"].frame
    let report = XCTAttachment(string: "screen=\(screen) back=\(backFrame) lock=\(lockFrame) play=\(playFrame)")
    report.name = "manual-fullscreen-landscape-control-bounds"
    report.lifetime = .keepAlways
    add(report)
    for frame in [backFrame, lockFrame, playFrame] { XCTAssertTrue(screen.contains(frame)) }
    let headerBottom = backFrame.maxY
    let transportTop = playFrame.minY
    XCTAssertGreaterThan(transportTop - headerBottom, 8)
    let startY = ((headerBottom + transportTop) / 2 - screen.minY) / screen.height
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: startY)).press(forDuration: 0.05,
      thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)))
    XCTAssertTrue(app.buttons["退出全屏"].waitForNonExistence(timeout: 5))
    waitForSettledOrientation(landscape: true, control: app.buttons["return-from-player"])
    attachScreen("manual-fullscreen-closed-in-landscape")
    XCUIDevice.shared.orientation = .portrait
    waitForSettledOrientation(landscape: false, control: app.buttons["return-from-player"])
    XCTAssertTrue(app.buttons["return-from-player"].exists)
    attachScreen("manual-fullscreen-restored-portrait-screen-settled")
    let viewport = app.descendants(matching: .any)["player-viewport"].firstMatch
    viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).press(forDuration: 0.05,
      thenDragTo: viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
    XCTAssertTrue(app.buttons["mini-player-open"].waitForExistence(timeout: 5))
    attachScreen("swipe-return-to-mini-player")
  }

  func testIPadSidebarCanCollapseAndRestore() throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad sidebar") }
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = feedbackApp()
    let navigation = app.buttons["tablet-nav-recommend"]
    XCTAssertTrue(navigation.waitForExistence(timeout: 5))
    let list = app.scrollViews["browse-list"]
    let width = list.frame.width
    app.buttons["tablet-sidebar-toggle"].tap()
    XCTAssertTrue(navigation.waitForNonExistence(timeout: 5))
    XCTAssertGreaterThan(list.frame.width, width + 150)
    XCTAssertTrue(app.buttons["video-card-BV1xx411c7mD"].isHittable)
    attach("ipad-sidebar-collapsed", app: app)
    app.buttons["tablet-sidebar-toggle"].tap()
    XCTAssertTrue(navigation.waitForExistence(timeout: 5))
    XCTAssertEqual(list.frame.width, width, accuracy: 3)
  }

  func testFeedbackSingleAndDoubleColumnPreference() {
    XCUIDevice.shared.orientation = .portrait
    for columns in [1, 2] {
      let app = feedbackApp(columns: columns)
      let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "video-card-"))
      XCTAssertGreaterThanOrEqual(cards.count, 2)
      let first = cards.element(boundBy: 0).frame
      let second = cards.element(boundBy: 1).frame
      if columns == 1 { XCTAssertGreaterThan(second.minY, first.maxY) }
      else { XCTAssertEqual(second.minY, first.minY, accuracy: 3) }
      attach("video-grid-\(columns)-columns", app: app)
      app.terminate()
    }
  }

  private func feedbackApp(refresh: Bool = false, sequences: Bool = false, columns: Int = 0, extra: [String] = []) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-feed-retention", "-startPage", "recommend",
      "-hiddenNavigationItems", "", "-navigationItemOrder", "", "-showRecommended", "YES", "-showPopular", "YES", "-refreshHomeOnReturn", refresh ? "YES" : "NO",
      "-mobileHomeColumns", String(columns), "-continuePlaybackOnReturn", "YES"]
      + (sequences ? ["--qa-sequences"] : []) + extra
    app.launch()
    if UIDevice.current.userInterfaceIdiom == .pad { maximizeIPadWindow() }
    XCTAssertTrue(app.buttons["video-card-BV1xx411c7mD"].waitForExistence(timeout: 15))
    if UIDevice.current.userInterfaceIdiom == .pad, app.frame.width >= 900 {
      let toggle = app.buttons["tablet-sidebar-toggle"]
      XCTAssertTrue(toggle.waitForExistence(timeout: 5))
      // A launch-argument override would prevent the sidebar button from saving a new value.
      // Normalize its starting state through the same UI that this suite exercises.
      if toggle.label == "显示侧栏" { toggle.tap() }
      XCTAssertTrue(app.buttons["tablet-nav-recommend"].waitForExistence(timeout: 5))
    }
    return app
  }

  func testPullRefreshShowsNewTopItemsAndMatchesRefreshButton() {
    XCUIDevice.shared.orientation = .portrait
    for short in [false, true] {
      let app = feedbackApp(extra: ["-autoLoadMore", "NO"] + (short ? ["--qa-short-feed"] : []))
      let first = app.buttons["video-card-BV1xx411c7mD"]
      XCTAssertTrue(first.label.contains("刷新 1"))
      let scroll = app.scrollViews["browse-list"]
      scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.15)).press(forDuration: 0.1,
        thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.85)))
      let pulled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
        first.label.contains("刷新 2") && first.isHittable
      }, object: first)
      XCTAssertEqual(XCTWaiter.wait(for: [pulled], timeout: 12), .completed)
      app.buttons["刷新列表"].tap()
      let refreshed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
        first.label.contains("刷新 3") && first.isHittable
      }, object: first)
      XCTAssertEqual(XCTWaiter.wait(for: [refreshed], timeout: 12), .completed)
      attach(short ? "pull-refresh-short-list" : "pull-refresh-long-list", app: app)
      app.terminate()
    }
  }

  func testModuleControlsKeepTouchTargetsAndRowsAligned() {
    XCUIDevice.shared.orientation = .portrait
    for appearance in ["light", "dark"] {
      let app = feedbackApp(extra: ["-appearance", appearance])
      let refresh = app.buttons["刷新列表"]
      XCTAssertTrue(refresh.waitForExistence(timeout: 8))
      XCTAssertTrue(refresh.isHittable)
      XCTAssertGreaterThanOrEqual(refresh.frame.width, 44)
      XCTAssertGreaterThanOrEqual(refresh.frame.height, 44)
      XCTAssertTrue(app.frame.contains(refresh.frame))
      let first = app.buttons["video-card-BV1xx411c7mD"]
      XCTAssertTrue(first.isHittable)
      attach("module-controls-" + appearance, app: app)
      first.tap()
      let favorite = app.buttons["video-favorite"]
      if UIDevice.current.userInterfaceIdiom == .pad {
        if !favorite.isHittable {
          revealIPadElement(favorite, scroll: app.scrollViews["player-information"])
        }
      } else {
        for _ in 0..<6 where !favorite.isHittable { app.swipeUp() }
      }
      XCTAssertTrue(favorite.isHittable)
      let actions = ["video-coin", "video-favorite"].map { app.buttons[$0] }
      for control in actions {
        XCTAssertGreaterThanOrEqual(control.frame.width, 44)
        XCTAssertGreaterThanOrEqual(control.frame.height, 44)
        XCTAssertTrue(app.frame.contains(control.frame))
      }
      XCTAssertEqual(actions[0].frame.midY, actions[1].frame.midY, accuracy: 1)
      XCTAssertEqual(actions[0].frame.height, actions[1].frame.height, accuracy: 1)
      attach("module-actions-" + appearance, app: app)
      app.terminate()
    }
  }

  func testFeedbackReturnPreservesEachBrowsePosition() {
    if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = feedbackApp()
    for destination in ["推荐", "热门", "分区"] {
      if UIDevice.current.userInterfaceIdiom == .pad {
        let id = destination == "推荐" ? "recommend" : destination == "热门" ? "popular" : "regions"
        app.buttons["tablet-nav-" + id].tap()
      } else { app.buttons[destination].firstMatch.tap() }
      let scroll = app.scrollViews["browse-list"]
      XCTAssertTrue(scroll.waitForExistence(timeout: 10))
      for _ in 0..<3 { scroll.swipeUp() }
      let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "video-card-"))
      let visible = cards.allElementsBoundByIndex.filter { $0.frame.height > 0 && $0.frame.midY > 200 && $0.frame.maxY < app.frame.maxY - 160 && $0.isHittable }
      XCTAssertFalse(visible.isEmpty)
      guard let card = visible.first else { return }
      let id = card.identifier
      let y = card.frame.minY
      card.tap()
      XCTAssertTrue(app.buttons["收起播放器"].waitForExistence(timeout: 10))
      app.buttons["收起播放器"].tap()
      XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 5))
      XCTAssertTrue(app.buttons[id].isHittable)
      XCTAssertEqual(app.buttons[id].frame.minY, y, accuracy: 5)
      XCTAssertFalse(app.buttons["video-card-BV1xx411c7mD"].isHittable)
      attach("feedback-return-" + destination, app: app)
      // The list must also survive switching away from its home container.
      if UIDevice.current.userInterfaceIdiom == .pad {
        app.buttons["tablet-nav-history"].tap()
        let dest = destination == "推荐" ? "recommend" : destination == "热门" ? "popular" : "regions"
        app.buttons["tablet-nav-" + dest].tap()
      } else {
        app.buttons["资料库"].tap(); app.buttons["首页"].tap()
      }
      XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 5))
      XCTAssertEqual(app.buttons[id].frame.minY, y, accuracy: 5)
    }
  }

  func testFeedbackOptionalHomeRefreshReturnsToTop() {
    let app = feedbackApp(refresh: true)
    let scroll = app.scrollViews["browse-list"]
    scroll.swipeUp(); scroll.swipeUp()
    let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "video-card-")).allElementsBoundByIndex.first { $0.frame.height > 0 && $0.frame.midY > 200 && $0.frame.maxY < app.frame.maxY - 150 && $0.isHittable }!
    card.tap()
    XCTAssertTrue(app.buttons["收起播放器"].waitForExistence(timeout: 10))
    app.buttons["收起播放器"].tap()
    let first = app.buttons["video-card-BV1xx411c7mD"]
    XCTAssertTrue(first.waitForExistence(timeout: 10))
    let refreshed = NSPredicate(format: "label CONTAINS %@ AND hittable == true", "刷新 2")
    expectation(for: refreshed, evaluatedWith: first)
    waitForExpectations(timeout: 10)
    attach("feedback-home-refreshed", app: app)
  }

  func testFeedbackPartsCollectionAndDanmakuPlacement() {
    let app = feedbackApp(sequences: true)
    app.buttons["video-card-BV1xx411c7mD"].tap()
    let input = app.textFields["danmaku-input"]
    XCTAssertTrue(input.waitForExistence(timeout: 10))
    let viewport = app.descendants(matching: .any)["player-viewport"].firstMatch
    let title = app.staticTexts["player-title"]
    XCTAssertGreaterThanOrEqual(input.frame.minY, viewport.frame.maxY)
    XCTAssertGreaterThan(input.frame.minY, title.frame.maxY)
    let parts = app.buttons["sequence-parts"]
    for _ in 0..<5 { if parts.isHittable { break }; app.swipeUp() }
    XCTAssertTrue(parts.isHittable)
    XCTAssertTrue(app.buttons["sequence-collection"].exists)
    parts.tap()
    XCTAssertTrue(app.navigationBars["分 P"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["P2 | 第二部分"].exists)
    attach("feedback-parts-sheet", app: app)
    app.buttons["完成"].tap()
    app.buttons["sequence-collection"].tap()
    XCTAssertTrue(app.navigationBars["合集 | 测试合集"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["合集下一视频"].exists)
    attach("feedback-collection-sheet", app: app)
  }

  func testFeedbackHiddenNavigationAndHistoryStartup() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "-startPage", "history", "-showRecommended", "NO", "-showPopular", "NO"]
    app.launch()
    if UIDevice.current.userInterfaceIdiom == .pad { maximizeIPadWindow() }
    XCTAssertTrue(app.navigationBars["观看记录"].waitForExistence(timeout: 15))
    if UIDevice.current.userInterfaceIdiom == .pad {
      XCTAssertFalse(app.buttons["tablet-nav-recommend"].exists)
      XCTAssertFalse(app.buttons["tablet-nav-popular"].exists)
      app.buttons["设置"].tap()
    } else {
      app.buttons["首页"].tap()
      XCTAssertFalse(app.segmentedControls.buttons["推荐"].exists)
      XCTAssertFalse(app.segmentedControls.buttons["热门"].exists)
      app.buttons["我的"].tap(); app.buttons["设置"].tap()
    }
    XCTAssertTrue(app.switches["refresh-home-on-return"].waitForExistence(timeout: 8))
    attach("feedback-navigation-settings", app: app)
  }

  func testFeedbackCustomNavigationOrderAndSettingsRecovery() {
    if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "-startPage", "downloads",
      "-showRecommended", "YES", "-showPopular", "YES",
      "-hiddenNavigationItems", "recommend,popular,regions,live,bangumi,cinema,dynamic,history,favorites,later,profile",
      "-navigationItemOrder", "downloads,messages"]
    app.launch()
    if UIDevice.current.userInterfaceIdiom == .pad { maximizeIPadWindow() }
    XCTAssertTrue(app.navigationBars["下载"].waitForExistence(timeout: 15))
    if UIDevice.current.userInterfaceIdiom == .pad {
      XCTAssertFalse(app.buttons["tablet-nav-recommend"].exists)
      XCTAssertFalse(app.buttons["tablet-nav-history"].exists)
      XCTAssertTrue(app.buttons["tablet-nav-downloads"].exists)
      XCTAssertTrue(app.buttons["tablet-nav-messages"].exists)
      app.buttons["设置"].tap()
    } else {
      XCTAssertFalse(app.tabBars.buttons["首页"].exists)
      XCTAssertFalse(app.tabBars.buttons["动态"].exists)
      let library = app.tabBars.buttons["资料库"]
      let messages = app.tabBars.buttons["消息"]
      XCTAssertLessThan(library.frame.minX, messages.frame.minX)
      app.tabBars.buttons["设置"].tap()
    }
    XCTAssertTrue(app.switches["refresh-home-on-return"].waitForExistence(timeout: 8))
    app.buttons["自定义导航项目"].tap()
    XCTAssertTrue(app.switches["show-downloads"].waitForExistence(timeout: 5))
    attach("custom-navigation-recovery", app: app)
  }

  func testDownloadBatchManagementCancelsAndPreservesExports() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-downloads", "-startPage", "downloads",
      "-hiddenNavigationItems", "", "-navigationItemOrder", "downloads,history,favorites,later"]
    app.launch()
    if UIDevice.current.userInterfaceIdiom == .pad { maximizeIPadWindow() }
    XCTAssertTrue(app.navigationBars["下载"].waitForExistence(timeout: 15))
    let probe = app.staticTexts["qa-download-state"]
    func expectState(records: Int, cacheFiles: Int) {
      let expected = "records=\(records);index=\(records);cache-files=\(cacheFiles);intact-exports=6;pending=1"
      let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expected), object: probe)
      XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
    }
    func cancelConfirmation(action: String) {
      attach("downloads-cancel-" + action, app: app)
      let cancel = app.buttons["取消"]
      if cancel.waitForExistence(timeout: 2) { cancel.tap() }
      else {
        // Confirmation popovers can omit Cancel on either phone or tablet.
        // Use the system's dismissal target instead of assuming a device idiom.
        let dismiss = app.otherElements["PopoverDismissRegion"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 2))
        dismiss.tap()
      }
      XCTAssertTrue(app.buttons[action].waitForNonExistence(timeout: 5))
    }
    expectState(records: 3, cacheFiles: 3)
    app.buttons["downloads-selection"].tap()
    app.buttons["downloads-select-all"].tap()
    XCTAssertTrue(app.buttons["移除记录（3）"].exists)
    let delete = app.buttons["downloads-delete-selected"]
    XCTAssertEqual(delete.label, "删除缓存（1）")

    delete.tap()
    XCTAssertTrue(app.buttons["删除缓存文件"].waitForExistence(timeout: 5))
    cancelConfirmation(action: "删除缓存文件")
    expectState(records: 3, cacheFiles: 3)
    XCTAssertTrue(app.buttons["移除记录（3）"].exists)

    delete.tap()
    app.buttons["删除缓存文件"].tap()
    expectState(records: 2, cacheFiles: 0)
    XCTAssertTrue(app.buttons["移除记录（2）"].exists)
    XCTAssertFalse(delete.isEnabled)
    attach("downloads-cache-only-deleted", app: app)

    app.buttons["移除记录（2）"].tap()
    XCTAssertTrue(app.buttons["移除记录"].waitForExistence(timeout: 5))
    cancelConfirmation(action: "移除记录")
    expectState(records: 2, cacheFiles: 0)
    app.buttons["移除记录（2）"].tap()
    app.buttons["移除记录"].tap()
    expectState(records: 0, cacheFiles: 0)
    XCTAssertTrue(app.staticTexts["批量测试暂停任务"].exists)
    attach("downloads-records-removed-exports-intact", app: app)
  }

  func testTabletSidebarResetsPushedDetailWithoutExtraBack() throws {
    try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .pad)
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = feedbackApp()
    for target in ["热门", "设置"] {
      app.buttons["tablet-settings"].tap()
      XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
      let license = app.buttons["开源许可"]
      for _ in 0..<15 { if license.exists && license.isHittable { break }; app.swipeUp() }
      XCTAssertTrue(license.isHittable)
      license.tap()
      XCTAssertTrue(app.navigationBars["开源许可"].waitForExistence(timeout: 5))
      if target == "热门" { app.buttons["tablet-nav-popular"].tap() }
      else { app.buttons["tablet-settings"].firstMatch.tap() }
      if target == "热门" {
        XCTAssertTrue(app.staticTexts["tablet-page-heading"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["tablet-page-heading"].label, "热门")
      } else { XCTAssertTrue(app.navigationBars[target].waitForExistence(timeout: 5)) }
      XCTAssertFalse(app.navigationBars["开源许可"].exists)
      if target == "热门" { XCTAssertTrue(app.scrollViews["browse-list"].exists) }
      attach("tablet-sidebar-clears-detail-" + target, app: app)
    }
  }

  func testTabletHomeHeaderVisibleWithoutPullingDown() throws {
    try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .pad)
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = feedbackApp()
    for (key, title) in [("recommend", "推荐"), ("popular", "热门"), ("regions", "分区")] {
      app.buttons["tablet-nav-" + key].tap()
      let heading = app.staticTexts["tablet-page-heading"]
      XCTAssertTrue(heading.waitForExistence(timeout: 5))
      XCTAssertEqual(heading.label, title)
      attach("tablet-initial-header-" + key, app: app)
      XCTAssertTrue(heading.isHittable)
      XCTAssertGreaterThanOrEqual(heading.frame.height, 30, "Large title should be visible before pulling down")
      let first = app.buttons["video-card-BV1xx411c7mD"]
      XCTAssertTrue(first.isHittable)
      XCTAssertGreaterThanOrEqual(first.frame.minY, heading.frame.maxY)
      let scroll = app.scrollViews["browse-list"]
      scroll.swipeUp(); scroll.swipeUp()
      XCTAssertTrue(heading.isHittable)
      XCTAssertGreaterThanOrEqual(heading.frame.height, 28, "iPad title should stay visible at desktop size while scrolled")
      attach("tablet-scrolled-header-" + key, app: app)
    }
    XCUIDevice.shared.orientation = .portrait
    let heading = app.staticTexts["tablet-page-heading"]
    XCTAssertTrue(heading.waitForExistence(timeout: 5))
    XCTAssertTrue(heading.isHittable)
    attach("tablet-header-portrait", app: app)
    let search = app.textFields["tablet-search"]
    search.tap()
    search.typeText("layout")
    XCTAssertTrue(heading.isHittable)
    XCTAssertTrue(app.buttons["显示侧栏"].exists)
    attach("tablet-keyboard-stable-layout", app: app)
  }

  func testTabletShortSidebarScrollKeepsHeaderAndAccountSeparate() throws {
    try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .pad)
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = feedbackApp()
    let grabber = app.coordinate(withNormalizedOffset: CGVector(dx: 0.995, dy: 0.99))
    grabber.press(forDuration: 0.2, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.995, dy: 0.64)))
    let scroll = app.scrollViews["tablet-navigation-scroll-library"]
    XCTAssertTrue(scroll.waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["tablet-nav-recommend"].isHittable)
    scroll.swipeUp(); scroll.swipeUp()
    XCTAssertTrue(app.buttons["tablet-nav-profile"].isHittable)
    XCTAssertTrue(app.buttons["tablet-account"].isHittable)
    XCTAssertFalse(app.buttons["tablet-nav-history"].isHittable)
    attach("tablet-short-sidebar-scrolled", app: app)
    maximizeIPadWindow()
  }

  private func attach(_ name: String, app: XCUIApplication, useFullScreen: Bool = false) {
    // App-only screenshots can be cropped with stale orientation after iPad window resizing.
    let screenshot = useFullScreen || UIDevice.current.userInterfaceIdiom == .pad
      ? XCUIScreen.main.screenshot() : app.screenshot()
    let attachment = XCTAttachment(screenshot: screenshot)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
  private func playbackDetailsEntry(in app: XCUIApplication) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "identifier IN %@",
      ["player-inline-options", "player-playback-details"])).firstMatch
  }

  private var isDuoDevice: Bool {
    guard #available(iOS 27.1, *) else { return false }
    #if targetEnvironment(simulator)
    let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]
    #else
    var system = utsname()
    guard uname(&system) == 0 else { return false }
    let model = withUnsafeBytes(of: system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    #endif
    return model == "iPhone19,4"
  }

  private func openPlaybackDetails(in app: XCUIApplication, timeout: TimeInterval = 10) {
    let entry = playbackDetailsEntry(in: app)
    XCTAssertTrue(entry.waitForExistence(timeout: timeout))
    let opensMenu = entry.identifier == "player-inline-options"
    entry.tap()
    if opensMenu {
      let details = app.buttons["player-playback-details"]
      XCTAssertTrue(details.waitForExistence(timeout: 5))
      details.tap()
    }
  }

  private func verifyLocalQualityOptions(in app: XCUIApplication) {
    let options = app.buttons["player-inline-options"]
    if options.exists {
      options.tap()
      let quality = app.buttons["player-inline-option-quality"]
      XCTAssertTrue(quality.waitForExistence(timeout: 5))
      quality.tap()
      XCTAssertTrue(app.buttons["暂无可切换的清晰度"].waitForExistence(timeout: 5))
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.75)).tap()
    } else {
      let quality = app.buttons["player-quality"]
      XCTAssertTrue(quality.waitForExistence(timeout: 5) && quality.isHittable)
      quality.tap()
      let done = app.buttons["完成"]
      XCTAssertTrue(done.waitForExistence(timeout: 5))
      done.tap()
    }
  }

  private func waitForValue(
    _ id: String, _ value: String, app: XCUIApplication, timeout: TimeInterval = 20
  ) -> Bool {
    let element = app.descendants(matching: .any)[id].firstMatch
    guard element.waitForExistence(timeout: 5) else { return false }
    return XCTWaiter.wait(
      for: [
        XCTNSPredicateExpectation(
          predicate: NSPredicate(format: "value == %@", value), object: element)
      ], timeout: timeout) == .completed
  }
  func testLiveFullscreenPreservesPlaybackAndReturnsToRoom() throws {
    XCUIDevice.shared.orientation = .portrait
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-live-fixture", "r1-color-check.mp4", "-startPage", "live"]
    app.launch()
    let enter = app.buttons["live-enter-fullscreen"]
    let playback = app.buttons["live-play-pause"]
    XCTAssertTrue(enter.waitForExistence(timeout: 15))
    XCTAssertTrue(waitForValue("live-play-pause", "正在播放", app: app))
    attach("live-room-inline", app: app)
    playback.tap()
    XCTAssertTrue(waitForValue("live-play-pause", "已暂停", app: app))
    enter.tap()
    let exit = app.buttons["live-exit-fullscreen"]
    XCTAssertTrue(exit.waitForExistence(timeout: 10))
    XCTAssertTrue(waitForValue("live-play-pause", "已暂停", app: app))
    XCTAssertGreaterThan(app.frame.height, app.frame.width)
    attach("live-fullscreen-portrait-entry", app: app)
    XCUIDevice.shared.orientation = .landscapeLeft
    expectation(for: NSPredicate { _, _ in app.frame.width > app.frame.height && exit.isHittable }, evaluatedWith: app)
    waitForExpectations(timeout: 10)
    playback.tap()
    XCTAssertTrue(waitForValue("live-play-pause", "正在播放", app: app))
    attach("live-room-fullscreen", app: app)
    exit.tap()
    XCTAssertTrue(enter.waitForExistence(timeout: 10))
    XCTAssertTrue(waitForValue("live-play-pause", "正在播放", app: app))
    XCTAssertTrue(app.buttons["关闭直播间"].exists)
    XCTAssertGreaterThan(app.frame.width, app.frame.height)
    attach("live-room-returned", app: app)
  }

  func testLiveRoomNetworkFullscreenRecording() throws {
    guard ProcessInfo.processInfo.environment["BILI_LIVE_RECORD"] == "1" else {
      throw XCTSkip("Opt-in public live-room playback and fullscreen capture")
    }
    XCUIDevice.shared.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["-startPage", "live", "-hiddenNavigationItems", "", "-appearance", "dark"]
    app.launch()
    let input = app.textFields["搜索主播、标题或输入直播间号"]
    XCTAssertTrue(input.waitForExistence(timeout: 20))
    input.tap(); input.typeText("232610\n")
    let enter = app.buttons["live-enter-fullscreen"]
    XCTAssertTrue(enter.waitForExistence(timeout: 30))
    XCTAssertTrue(waitForValue("live-play-pause", "正在播放", app: app, timeout: 45))
    Thread.sleep(forTimeInterval: 6)
    attach("network-live-room-inline", app: app)
    enter.tap()
    let exit = app.buttons["live-exit-fullscreen"]
    XCTAssertTrue(exit.waitForExistence(timeout: 10))
    XCTAssertTrue(waitForValue("live-play-pause", "正在播放", app: app))
    Thread.sleep(forTimeInterval: 8)
    attach("network-live-room-fullscreen", app: app)
    exit.tap()
    XCTAssertTrue(enter.waitForExistence(timeout: 10))
    Thread.sleep(forTimeInterval: 5)
    attach("network-live-room-returned", app: app)
  }

  func testVideoTagSearchKeepsLiteralKeywordAndReturnsToOriginalVideo() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation", "--qa-video-tags"]
    app.launch()
    let tag = app.buttons["video-tag-37"]
    let information = app.scrollViews["player-information"].firstMatch
    XCTAssertTrue(information.waitForExistence(timeout: 10))
    for _ in 0..<5 {
      if tag.isHittable { break }
      information.swipeUp()
    }
    let keyword = "中文 C++ & 50% / #1 (BV1yy411c7mD)!"
    XCTAssertEqual(tag.label, keyword)
    tag.tap()
    let results = app.navigationBars[keyword]
    XCTAssertTrue(results.waitForExistence(timeout: 5))
    let first = app.buttons["video-card-BV0000000001"]
    XCTAssertTrue(first.waitForExistence(timeout: 10))
    XCTAssertTrue(first.label.contains("标签搜索结果 1 " + keyword))
    let next = app.buttons["video-card-BV0000000012"]
    let list = app.scrollViews["browse-list"].firstMatch
    for _ in 0..<8 {
      if next.isHittable { break }
      list.swipeUp()
    }
    XCTAssertTrue(next.isHittable)
    next.tap()
    XCTAssertTrue(app.staticTexts["player-title"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["player-title"].label, "导航测试视频 B")
    goBack(app)
    XCTAssertTrue(results.waitForExistence(timeout: 5))
    XCTAssertTrue(next.isHittable)
    goBack(app)
    XCTAssertTrue(tag.waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["player-title"].label, "导航测试视频 A")
  }

  func testPlaybackVideoNumberSharesDateRowAndCopiesBV() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation"]
    app.launch()
    let number = app.buttons["player-video-number"].firstMatch
    let date = app.staticTexts["player-published-date"].firstMatch
    XCTAssertTrue(number.waitForExistence(timeout: 10))
    XCTAssertEqual(number.label, "BV1xx411c7mD")
    XCTAssertLessThan(abs(date.frame.midY - number.frame.midY), 4)
    XCTAssertGreaterThanOrEqual(number.frame.minX, date.frame.maxX)
    number.tap()
    XCTAssertEqual(number.label, "AV123")
    attach("metadata-uppercase-av", app: app)
    number.tap()
    XCTAssertEqual(number.label, "BV1xx411c7mD")
    number.press(forDuration: 0.85)
    let copy = app.buttons["复制 BV 号"]
    XCTAssertTrue(copy.waitForExistence(timeout: 6))
    attach("metadata-bv-copy-menu", app: app)
    if ProcessInfo.processInfo.environment["BV_PASTEBOARD_PROBE"] == "1" {
      XCTContext.runActivity(named: "BV_MENU_OPEN_FOR_PASTEBOARD_CHECK") { _ in
        RunLoop.current.run(until: Date().addingTimeInterval(3))
      }
    }
    copy.tap()
    XCTAssertTrue(copy.waitForNonExistence(timeout: 5))
    XCTAssertEqual(number.label, "BV1xx411c7mD")
    attach("metadata-publication-and-bv", app: app)
  }

  func testDynamicCommentSheetScrollsBackToComposer() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-rich-dynamics", "--qa-long-comments"]
    app.launch()
    let tab = app.buttons["动态"].firstMatch
    XCTAssertTrue(tab.waitForExistence(timeout: 10))
    tab.tap()
    let open = app.buttons["dynamic-comments-101"]
    for _ in 0..<5 where !open.isHittable { app.swipeUp() }
    open.tap()
    XCTAssertTrue(app.navigationBars["动态评论"].waitForExistence(timeout: 6))
    let up = app.buttons["comments-back-to-top"]
    for _ in 0..<5 where !up.isHittable { app.swipeUp() }
    XCTAssertTrue(up.isHittable)
    up.tap()
    XCTAssertTrue(up.waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.buttons["最热"].isHittable)
    XCTAssertTrue(app.descendants(matching: .any)["comment-draft"].firstMatch.isHittable)
  }

  func testCommentBackToTopReturnsToSortAndComposer() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation", "--qa-long-comments"]
    app.launch()
    let info = app.scrollViews["player-information"].firstMatch
    XCTAssertTrue(info.waitForExistence(timeout: 10))
    let tab = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "评论 ")).firstMatch
    for _ in 0..<6 where !tab.isHittable { info.swipeUp() }
    tab.tap()
    let button = app.buttons["comments-back-to-top"]
    let sort = app.buttons["最热"].firstMatch
    XCTAssertTrue(button.waitForExistence(timeout: 5))
    let details = playbackDetailsEntry(in: app)
    let upFrame = button.frame, detailsFrame = details.frame
    let vertical = abs(upFrame.midY - detailsFrame.midY) > abs(upFrame.midX - detailsFrame.midX)
    let gap = vertical ? detailsFrame.minY - upFrame.maxY : detailsFrame.minX - upFrame.maxX
    XCTAssertEqual(vertical ? upFrame.midX : upFrame.midY, vertical ? detailsFrame.midX : detailsFrame.midY, accuracy: 2)
    XCTAssertGreaterThanOrEqual(gap, -1)
    XCTAssertLessThanOrEqual(gap, 16)
    for _ in 0..<3 { info.swipeUp() }
    XCTAssertTrue(button.isHittable)
    XCTAssertFalse(sort.isHittable)
    attach("comments-scrolled-with-return", app: app)
    button.tap()
    let reached = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      sort.isHittable && button.isHittable
    }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [reached], timeout: 6), .completed)
    let draft = app.descendants(matching: .any)["comment-draft"].firstMatch
    XCTAssertTrue(draft.isHittable)
    attach("comments-returned-to-top", app: app)
    openPlaybackDetails(in: app)
    XCTAssertTrue(app.navigationBars["播放详情"].waitForExistence(timeout: 5))
    app.buttons["完成"].tap()
  }

  func testIssue8CommentsKeepVideoVisible() throws {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation"]
    app.launch()
    let viewport = app.descendants(matching: .any)["player-viewport"].firstMatch
    let information = app.scrollViews["player-information"]
    XCTAssertTrue(viewport.waitForExistence(timeout: 15))
    let frame = viewport.frame
    for _ in 0..<3 { information.swipeUp() }
    XCTAssertTrue(viewport.isHittable)
    XCTAssertEqual(viewport.frame.minY, frame.minY, accuracy: 2)
    XCTAssertEqual(viewport.frame.height, frame.height, accuracy: 2)
    attach("issue-8-video-pinned-while-reading", app: app)
  }

  func testIssue8RootEdgeSwipeReturnsToList() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Phone back gesture") }
    let app = feedbackApp()
    app.buttons["video-card-BV1xx411c7mD"].tap()
    XCTAssertTrue(app.descendants(matching: .any)["player-viewport"].firstMatch.waitForExistence(timeout: 10))
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.55)).press(forDuration: 0.05,
      thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.55)))
    XCTAssertTrue(app.buttons["mini-player-open"].waitForExistence(timeout: 5))
    attach("issue-8-edge-swipe-return", app: app)
  }

  func testIssue8FullscreenDoubleTapAndBackArrow() throws {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", ProcessInfo.processInfo.environment["BILI_IOS_FIXTURE"] ?? "gesture.mp4"]
    app.launch()
    openPlaybackDetails(in: app, timeout: 15)
    XCTAssertTrue(waitForValue("rendered-frame-status", "是", app: app))
    app.buttons["完成"].tap()
    app.buttons["全屏"].tap()
    let back = app.buttons["player-fullscreen-back"]
    XCTAssertTrue(back.waitForExistence(timeout: 10))
    let surface = app.descendants(matching: .any)["video-player"].firstMatch
    surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
    XCTAssertEqual(app.buttons["player-play-pause"].value as? String, "已暂停")
    surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
    XCTAssertEqual(app.buttons["player-play-pause"].value as? String, "正在播放")
    surface.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.75)).press(forDuration: 0.05,
      thenDragTo: surface.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.3)))
    XCTAssertTrue(back.exists)
    back.tap()
    XCTAssertTrue(playbackDetailsEntry(in: app).waitForExistence(timeout: 5))
    attach("issue-8-fullscreen-gestures", app: app)
  }

}

extension MobileSmokeTests {
  /// Sample the physical screen rather than the player's view, which can itself be inset.
  /// Drawing the UIImage applies its rotation metadata before sampling logical edges.
  @discardableResult
  private func checkFittedColorFilm(_ name: String, sourceRatio: CGFloat, landscape: Bool,
                                    fittingIn area: CGRect? = nil) throws -> CGRect {
    let screenshot = XCUIScreen.main.screenshot()
    let image = screenshot.image
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let bounds = CGRect(origin: .zero, size: image.size)
    let upright = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(in: bounds) }
    let raster = try XCTUnwrap(upright.cgImage)
    let w = raster.width, h = raster.height
    XCTAssertEqual(w > h, landscape, "Unexpected screen orientation: \(w) × \(h)")
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    try bytes.withUnsafeMutableBytes { raw in
      let context = try XCTUnwrap(CGContext(data: raw.baseAddress, width: w, height: h,
        bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
      context.draw(raster, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    func color(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
      let offset = (y * w + x) * 4
      return (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
    }
    func isFilm(_ x: Int, _ y: Int) -> Bool {
      let c = color(x, y)
      return max(c.r, c.g, c.b) - min(c.r, c.g, c.b) > 65
    }
    let picture = XCTAttachment(screenshot: screenshot)
    picture.name = name
    picture.lifetime = .keepAlways
    add(picture)
    // The color bars have no encoded mattes. A majority across several
    // scan lines keeps system indicators from enlarging the film rectangle.
    let xSamples = [w*2/5, w*9/20, w/2, w*11/20, w*3/5]
    let ySamples = [h*2/5, h*9/20, h/2, h*11/20, h*3/5]
    let columns = (0..<w).filter { x in ySamples.filter { isFilm(x, $0) }.count >= 3 }
    let rows = (0..<h).filter { y in xSamples.filter { isFilm($0, y) }.count >= 3 }
    let left = try XCTUnwrap(columns.first), right = try XCTUnwrap(columns.last)
    let top = try XCTUnwrap(rows.first), bottom = try XCTUnwrap(rows.last)
    let video = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    let available = area ?? bounds
    let fitWidth = min(available.width, available.height * sourceRatio)
    let fitHeight = fitWidth / sourceRatio
    let expected = CGRect(x: available.midX - fitWidth / 2, y: available.midY - fitHeight / 2,
                          width: fitWidth, height: fitHeight)
    let reading = XCTAttachment(string: "screen=\(bounds.size) actualVideo=\(video) expectedVideo=\(expected)")
    reading.name = name + "-film-bounds"
    reading.lifetime = .keepAlways
    add(reading)
    for (actual, wanted) in [(video.minX, expected.minX), (video.maxX, expected.maxX),
                             (video.minY, expected.minY), (video.maxY, expected.maxY)] {
      XCTAssertEqual(actual, wanted, accuracy: 2, "\(name) actual \(video), expected \(expected)")
    }

    // Both fixture movies have four equally wide stripes in each half.
    // A centered zoom can look symmetric at its borders while losing source pixels.
    let palette = [(56,158,250), (216,63,61), (137,190,39), (180,75,208)]
    let width = Int(video.width)
    let scan = (left + Int(video.width * 0.06))..<(right - Int(video.width * 0.06))
    let maximumTransition = max(3, Int(ceil(video.width * 0.012)))
    // The fixture's 4:2:0 H.264 stream keeps full-resolution luma. Once
    // the neighboring colors are known, measure the edge on that channel.
    func lumaEdge(before: Int, after: Int, y: Int) throws -> CGFloat {
      func luma(_ x: Int) -> Int {
        let pixel = color(x, y)
        return 299 * pixel.r + 587 * pixel.g + 114 * pixel.b
      }
      let start = max(left, before - 5), end = min(right, after + 5)
      let from = luma(start), to = luma(end)
      XCTAssertGreaterThan(abs(to - from), 8_000, "\(name) indistinct source luma at x=\(before), y=\(y)")
      let midpoint = (from + to) / 2
      let edge = try XCTUnwrap((start...end).first { to > from ? luma($0) >= midpoint : luma($0) <= midpoint })
      return CGFloat(edge)
    }
    for y in [top + Int(video.height * 0.28), top + Int(video.height * 0.72)] {
      var previous: (index: Int, x: Int)?
      var boundaries: [CGFloat] = []
      var confident = 0
      var largestGap = 0
      for x in scan {
        let pixel = color(x, y)
        // H.264 chroma subsampling blends neighboring bars. A blue/red
        // boundary can be closer to purple than either source color.
        guard let index = palette.firstIndex(where: { p in
          max(abs(pixel.r - p.0), abs(pixel.g - p.1), abs(pixel.b - p.2)) <= 36
        }) else { continue }
        confident += 1
        if let previous {
          largestGap = max(largestGap, x - previous.x - 1)
          if index != previous.index {
            XCTAssertEqual(index, (previous.index + 1) % palette.count, "\(name) source color order")
            boundaries.append(try lumaEdge(before: previous.x, after: x, y: y))
          }
        }
        previous = (index, x)
      }
      XCTAssertLessThanOrEqual(largestGap, maximumTransition, "\(name) unidentified film pixels at y=\(y)")
      XCTAssertGreaterThanOrEqual(confident, scan.count - 5 * maximumTransition)
      XCTAssertTrue((3...4).contains(boundaries.count),
                    "\(name) expected 3–4 boundaries in the central 88% of \(width) pt, got \(boundaries)")
      for (first, next) in zip(boundaries, boundaries.dropFirst()) {
        XCTAssertEqual(next - first, expected.width / 4, accuracy: 3,
                       "\(name) source stripe width at y=\(y), boundaries=\(boundaries)")
      }
    }
    return video
  }

  func testFullscreenVideoFillsFlatDisplayEdges() throws {
    try exerciseFullscreenFilm(fixture: "r1-color-check.mp4", sourceRatio: 16 / 9, name: "fullscreen-fit-")
  }

  func testPortraitVideoFitsFlatDisplayWithoutCropping() throws {
    try exerciseFullscreenFilm(fixture: "r1-portrait-color-check.mp4", sourceRatio: 9 / 16, name: "fullscreen-fit-portrait-film-")
  }

  private func exerciseFullscreenFilm(fixture: String, sourceRatio: CGFloat, name: String) throws {
    let device = XCUIDevice.shared
    let duo = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4"
    device.orientation = .portrait
    defer { device.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", fixture, "-appearance", "light"]
    app.launch()
    let enter = app.buttons["player-fullscreen-toggle"]
    let back = app.buttons["player-fullscreen-back"]
    let play = app.buttons["player-play-pause"]
    XCTAssertTrue(enter.waitForExistence(timeout: 12), "Install \(fixture) in Documents/QA")
    // Pause the real AVPlayer, so the controls never auto-hide between gestures.
    if play.value as? String == "正在播放" { play.tap() }
    let picture = app.descendants(matching: .any)["player-viewport"].firstMatch
    XCTAssertGreaterThan(try pixelCoverage(in: picture).color, 0.15)

    let orientations: [UIDeviceOrientation] = duo ? [.portrait] : [.portrait, .landscapeLeft, .landscapeRight]
    for orientation in orientations {
      if !duo { device.orientation = orientation }
      if !back.exists { enter.tap() }
      XCTAssertTrue(back.waitForExistence(timeout: 10))
      let native = app.descendants(matching: .any)["video-player"].firstMatch
      let bottom = app.descendants(matching: .any)["player-portrait-controls"].firstMatch
      let portraitFilm = !duo && UIDevice.current.userInterfaceIdiom == .phone
        && orientation == .portrait && sourceRatio < 1
      var controlled: CGRect?
      if portraitFilm {
        XCTAssertTrue(bottom.waitForExistence(timeout: 5))
        let transport = app.descendants(matching: .any)["player-main-controls"].firstMatch
        let lock = app.buttons["player-touch-lock"]
        let headerBottom = max(back.frame.maxY, lock.frame.maxY)
        let displayed = try checkFittedColorFilm("portrait-film-with-controls", sourceRatio: sourceRatio,
                                                 landscape: false, fittingIn: native.frame)
        XCTAssertGreaterThanOrEqual(displayed.minY, headerBottom - 1)
        XCTAssertLessThanOrEqual(displayed.maxY, bottom.frame.minY + 1)
        XCTAssertEqual(displayed.midX, app.frame.midX, accuracy: 2)
        for item in [transport, app.sliders["player-progress"], app.buttons["player-quality"]] {
          XCTAssertTrue(bottom.frame.insetBy(dx: -1, dy: -1).contains(item.frame), item.identifier)
        }
        controlled = displayed
      }
      let tap = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.30))
      tap.tap()
      XCTAssertTrue(back.waitForNonExistence(timeout: 5))
      let pose = duo ? "flat" : orientation == .portrait ? "portrait" : orientation == .landscapeLeft ? "landscape-left" : "landscape-right"
      let frames = XCTAttachment(string: "app=\(app.frame) viewport=\(picture.frame) native=\(native.frame)")
      frames.name = name + pose + "-view-bounds"
      frames.lifetime = .keepAlways
      add(frames)
      let unobscured = try checkFittedColorFilm(name + pose, sourceRatio: sourceRatio,
                                               landscape: duo ? app.frame.width > app.frame.height : orientation.isLandscape)
      if let controlled {
        XCTAssertFalse(bottom.exists)
        XCTAssertGreaterThan(unobscured.height, controlled.height + 1)
        XCTAssertGreaterThan(unobscured.width, controlled.width + 1)
      }
      tap.tap()
      XCTAssertTrue(back.waitForExistence(timeout: 5))
      if let controlled {
        XCTAssertEqual(native.frame.height, controlled.height, accuracy: 2)
        let note = XCTAttachment(string: "controls visible=\(controlled) hidden=\(unobscured) bottom=\(bottom.frame)")
        note.name = "portrait-film-control-sizing"; note.lifetime = .keepAlways; add(note)
        verifyPortraitInformationTools(app: app, bottom: bottom)
      }
      back.tap()
      if !duo { device.orientation = .portrait }
      XCTAssertTrue(enter.waitForExistence(timeout: 8))
      XCTAssertTrue(app.scrollViews["player-information"].exists)
      XCTAssertGreaterThan(try pixelCoverage(in: picture).color, 0.15)
      XCTAssertLessThan(picture.frame.height, app.frame.height * 0.8)
    }
  }

  private func verifyPortraitInformationTools(app: XCUIApplication, bottom: XCUIElement) {
    let open = app.buttons["player-open-comments"]
    for _ in 0..<3 where !open.isHittable { bottom.scrollViews.firstMatch.swipeLeft() }
    XCTAssertTrue(open.isHittable)
    open.tap()
    let close = app.buttons["player-close-information"]
    XCTAssertTrue(close.waitForExistence(timeout: 5))
    let info = app.scrollViews["player-information"].firstMatch
    let timeline = app.descendants(matching: .any)["player-information-timeline"].firstMatch
    let tools = app.descendants(matching: .any)["player-information-tools"].firstMatch
    let toolbar = app.scrollViews["player-information-toolbar"]
    let toolRow = tools.exists ? tools : toolbar
    XCTAssertTrue(info.isHittable && app.sliders["player-progress"].isHittable && timeline.exists)
    let settings = toolRow.buttons["player-tools"]
    for _ in 0..<3 where !settings.isHittable { toolRow.swipeLeft() }
    XCTAssertTrue(settings.isHittable)
    attach("portrait-film-comments-and-tools", app: app)
    settings.tap()
    let done = app.navigationBars["播放器设置"].buttons["完成"]
    XCTAssertTrue(done.waitForExistence(timeout: 5))
    done.tap()
    close.tap()
    XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    XCTAssertTrue(bottom.waitForExistence(timeout: 5))
  }

  private func launchPlayerFeedbackFixture(_ posture: String) -> XCUIApplication {
    let wide = posture == "book"
    XCUIDevice.shared.orientation = wide ? .landscapeLeft : .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", "r1-color-check.mp4", "--qa-duo-regions", "-appearance", "light"]
    if wide { app.launchArguments.append("--qa-duo-wide-canvas") }
    app.launch()
    let menu = app.buttons["qa-duo-posture"]
    XCTAssertTrue(menu.waitForExistence(timeout: 15))
    menu.tap()
    app.buttons["qa-posture-" + posture].tap()
    let back = app.buttons["player-fullscreen-back"]
    if back.isHittable { back.tap() }
    let play = app.buttons[posture == "seat" ? "lower-player-play-pause" : "player-play-pause"]
    XCTAssertTrue(play.waitForExistence(timeout: 8))
    if play.label == "暂停" || play.value as? String == "正在播放" { play.tap() }
    return app
  }

  private func pixelCoverage(in element: XCUIElement) throws -> (light: Double, color: Double) {
    let image = try XCTUnwrap(element.screenshot().image.cgImage)
    let side = 64
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    try pixels.withUnsafeMutableBytes { bytes in
      let ctx = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: side, height: side,
        bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    }
    var light = 0, color = 0
    for offset in stride(from: 0, to: pixels.count, by: 4) {
      let r = Int(pixels[offset]), g = Int(pixels[offset + 1]), b = Int(pixels[offset + 2])
      let spread = max(r, g, b) - min(r, g, b)
      if min(r, g, b) >= 202 && spread <= 36 { light += 1 }
      if spread > 80 { color += 1 }
    }
    return (Double(light) / Double(side * side), Double(color) / Double(side * side))
  }

  func testFeedbackLandscapeExitRestoresLightPlayerDetails() throws {
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = launchPlayerFeedbackFixture("book")
    let info = app.scrollViews["player-information"].firstMatch
    let enter = app.buttons["player-fullscreen-toggle"]
    let exit = app.buttons["player-fullscreen-back"]
    XCTAssertTrue(info.waitForExistence(timeout: 8))
    let initialLight = try pixelCoverage(in: info).light
    XCTAssertGreaterThan(initialLight, 0.42, "Expected a light information pane before watching")
    enter.tap()
    XCTAssertTrue(exit.waitForExistence(timeout: 8))
    exit.tap()
    XCTAssertTrue(info.waitForExistence(timeout: 8))
    XCTAssertTrue(enter.isHittable)
    let restoredLight = try pixelCoverage(in: info).light
    XCTAssertGreaterThan(restoredLight, 0.42, "Restored detail background became dark")
    XCTAssertEqual(restoredLight, initialLight, accuracy: 0.20)
    let picture = app.descendants(matching: .any)["player-viewport"].firstMatch
    XCTAssertGreaterThan(try pixelCoverage(in: picture).color, 0.12, "Restored AVPlayer lost its color-bar video")
    attach("feedback-landscape-restored-light-details", app: app)
  }

  func testFeedbackPortraitCollapseKeepsOnlyLowerScrubber() throws {
    let app = launchPlayerFeedbackFixture("seat")
    let enter = app.buttons["player-fullscreen-toggle"]
    let back = app.buttons["player-fullscreen-back"]
    enter.tap()
    XCTAssertTrue(back.waitForExistence(timeout: 8))
    back.tap()
    let lower = app.sliders["lower-player-progress"]
    XCTAssertTrue(lower.waitForExistence(timeout: 8))
    XCTAssertTrue(lower.isHittable && enter.isHittable)
    XCTAssertFalse(app.sliders["player-progress"].exists)
    XCTAssertTrue(app.scrollViews["player-information"].exists)
    XCTAssertFalse(app.buttons["player-play-pause"].exists, "The lower transport already has a play button")
    let lowerPlay = app.buttons["lower-player-play-pause"]
    let poseMenu = app.buttons["qa-duo-posture"]
    XCTAssertFalse(poseMenu.frame.contains(CGPoint(x: lowerPlay.frame.midX, y: lowerPlay.frame.midY)),
                   "Fixture menu \(poseMenu.frame) overlaps lower transport \(lowerPlay.frame)")
    XCTAssertTrue(lowerPlay.isHittable, "Lower playback transport \(lowerPlay.frame) should receive touches")
    if lowerPlay.label == "暂停" { lowerPlay.tap() }
    lowerPlay.tap()
    XCTAssertTrue(app.buttons["暂停"].waitForExistence(timeout: 5))
    lowerPlay.tap()
    func mediaTime() -> Double {
      let value = app.buttons["qa-duo-posture"].value as? String ?? ""
      let field = value.split(separator: " ").first { $0.hasPrefix("mediaTime=") }
      return Double(field?.dropFirst("mediaTime=".count) ?? "") ?? -1
    }
    let duration = 45.0
    let current = mediaTime()
    guard (0...duration).contains(current) else { return XCTFail("Invalid AVPlayer time: \(current)") }
    let goal = current < duration / 2 ? 0.72 : 0.28
    let width = lower.frame.width
    let inset = min(20 / width, 0.2)
    func thumb(_ fraction: Double) -> XCUICoordinate {
      lower.coordinate(withNormalizedOffset: CGVector(dx: inset + fraction * (1 - 2 * inset), dy: 0.5))
    }
    thumb(current / duration).press(forDuration: 0.15, thenDragTo: thumb(goal))
    let seek = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      abs(mediaTime() - goal * duration) < 3
    }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [seek], timeout: 8), .completed)
    attach("feedback-portrait-single-progress", app: app)
    enter.tap()
    XCTAssertTrue(back.waitForExistence(timeout: 5))
    back.tap()
    let menu = app.buttons["qa-duo-posture"]
    menu.tap()
    app.buttons["qa-posture-flat"].tap()
    XCTAssertTrue(app.sliders["player-progress"].waitForExistence(timeout: 5))
    XCTAssertFalse(lower.exists)
  }
}

extension MobileSmokeTests {
  func testFeedbackFollowUpdatesPlayerAndProfileFromServer() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation", "--qa-ui-pages"]
    app.launch()
    let player = app.buttons["player-follow-author"]
    let profile = app.buttons["profile-follow-author"]
    func label(_ value: String, on button: XCUIElement) {
      let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", value), object: button)
      XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 10), .completed)
    }
    label("关注", on: player)
    XCTAssertGreaterThanOrEqual(player.frame.width, 84)
    XCTAssertGreaterThanOrEqual(player.frame.height, 44)
    XCTAssertGreaterThan(player.frame.width, 1.8 * player.frame.height)
    attach("playback-follow-pill-available", app: app)
    player.tap()
    label("已关注", on: player)
    app.buttons["player-author"].tap()
    label("已关注", on: profile)
    profile.tap()
    label("关注", on: profile)
    app.navigationBars.firstMatch.buttons.element(boundBy: 0).tap()
    label("关注", on: player)
    app.buttons["player-author"].tap()
    label("关注", on: profile)
    profile.tap()
    label("已关注", on: profile)
    app.navigationBars.firstMatch.buttons.element(boundBy: 0).tap()
    label("已关注", on: player)
    attach("feedback-follow-confirmed-by-profile", app: app)
  }

  func testFeedbackFollowErrorsRequireServerReadBeforeRetrying() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation", "--qa-follow-errors"]
    app.launch()
    let button = app.buttons["player-follow-author"]
    func wait(_ value: String) {
      let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", value), object: button)
      XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 10), .completed)
    }
    wait("重试关注状态")
    button.tap()
    wait("关注")
    button.tap()
    wait("重试关注状态")
    button.tap()
    wait("关注")
    button.tap()
    wait("已关注")
  }
}

extension MobileSmokeTests {
  func testFeedbackFollowGuestLoginAndOwnUpload() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation", "--qa-follow-guest"]
    app.launch()
    let guest = app.buttons["player-follow-author"]
    XCTAssertTrue(guest.waitForExistence(timeout: 10))
    XCTAssertEqual(guest.label, "登录后关注")
    guest.tap()
    XCTAssertTrue(app.buttons["保存二维码到相册"].waitForExistence(timeout: 8))
    app.terminate()
    app.launchArguments = ["--qa-ui", "--qa-navigation", "--qa-follow-self"]
    app.launch()
    XCTAssertTrue(app.buttons["player-author"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["player-follow-author"].exists)
    app.buttons["player-author"].tap()
    XCTAssertTrue(app.navigationBars["导航测试 UP 主"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["profile-follow-author"].exists)
  }
}

/// Samples the composited left column while the native 320 × 180 test film is paused.
/// Its four equal-width color stripes also reveal cropping that a bounding box alone misses.
private struct DuoPanePixels {
  let width: Int
  let height: Int
  let rgba: [UInt8]

  @MainActor init(_ element: XCUIElement) throws {
    try self.init(screenshot: element.screenshot())
  }

  @MainActor init(screenshot: XCUIScreenshot) throws {
    let image = screenshot.image
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let bounds = CGRect(origin: .zero, size: image.size)
    let upright = UIGraphicsImageRenderer(size: bounds.size, format: format).image { _ in image.draw(in: bounds) }
    let raster = try XCTUnwrap(upright.cgImage)
    let w = raster.width, h = raster.height
    width = w; height = h
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    try bytes.withUnsafeMutableBytes { buffer in
      let ctx = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
        bytesPerRow: 4 * w, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
      ctx.draw(raster, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    rgba = bytes
  }

  func pixel(_ x: Int, _ y: Int) -> [Int] {
    let offset = (y * width + x) * 4
    return [Int(rgba[offset]), Int(rgba[offset + 1]), Int(rgba[offset + 2])]
  }

  func medianRGB(x: Range<Double>, y: Range<Double>) -> [Int] {
    var channels = [[Int]](repeating: [], count: 3)
    for j in Int(Double(height) * y.lowerBound)..<Int(Double(height) * y.upperBound) {
      for i in Int(Double(width) * x.lowerBound)..<Int(Double(width) * x.upperBound) {
        let rgb = pixel(i, j)
        for c in 0..<3 { channels[c].append(rgb[c]) }
      }
    }
    return channels.map { values in values.isEmpty ? -1 : values.sorted()[values.count / 2] }
  }

  func lightInkFraction() -> Double {
    var count = 0
    for i in stride(from: 0, to: rgba.count, by: 4) {
      if min(rgba[i], rgba[i + 1], rgba[i + 2]) > 205 { count += 1 }
    }
    return Double(count) / Double(width * height)
  }

  private func filmColor(_ x: Int, _ y: Int) -> Int? {
    let rgb = pixel(x, y)
    guard rgb.max()! - rgb.min()! > 65 else { return nil }
    let palette = [[56,158,250], [216,63,61], [137,190,39], [180,75,208]]
    return palette.firstIndex { color in (0..<3).allSatisfy { abs(color[$0] - rgb[$0]) < 48 } }
  }

  func measuredFilm() throws -> (CGRect, [Int]) {
    let middle = width / 3 ..< 3 * width / 4
    let rows = (0..<height).filter { y in
      middle.filter { filmColor($0, y) != nil }.count > middle.count * 3 / 4
    }
    let top = try XCTUnwrap(rows.first), bottom = try XCTUnwrap(rows.last)
    let quarter = top + (bottom - top) / 4
    let colors = (0..<width).map { filmColor($0, quarter) }
    let left = try XCTUnwrap(colors.firstIndex(where: { $0 != nil }))
    let right = try XCTUnwrap(colors.lastIndex(where: { $0 != nil }))
    var runs: [Int] = []
    var start = left
    var last = colors[left]
    for x in left...right {
      if let color = colors[x], color != last { runs.append(x - start); start = x; last = color }
    }
    runs.append(right - start + 1)
    // The moving film may have partial stripes at its leading and trailing edges.
    return (CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1), Array(runs.dropFirst().dropLast()))
  }
}

extension MobileSmokeTests {
  private func openBookPlayer(theme: String) throws -> XCUIApplication {
    guard ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" else { throw XCTSkip("Duo book layout") }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", "r1-color-check.mp4", "--qa-duo-regions", "--qa-duo-wide-canvas", "-appearance", theme]
    app.launch()
    let probe = app.buttons["qa-duo-posture"]
    XCTAssertTrue(probe.waitForExistence(timeout: 15))
    probe.tap()
    app.buttons["qa-posture-book"].tap()
    let back = app.buttons["player-fullscreen-back"]
    if back.exists && back.isHittable { back.tap() }
    let play = app.buttons["player-play-pause"]
    XCTAssertTrue(play.waitForExistence(timeout: 8))
    if play.value as? String == "正在播放" { play.tap() }
    return app
  }

  private func verifyBookDetails(theme: String) throws {
    let app = try openBookPlayer(theme: theme)
    let left = app.descendants(matching: .any)["player-viewport"].firstMatch
    let right = app.scrollViews["player-information"].firstMatch
    XCTAssertTrue(right.waitForExistence(timeout: 6))
    XCTAssertLessThanOrEqual(left.frame.maxX, right.frame.minX + 2)
    left.coordinate(withNormalizedOffset: CGVector(dx: 0.64, dy: 0.5)).tap()
    XCTAssertTrue(app.buttons["player-fullscreen-toggle"].waitForNonExistence(timeout: 5))
    let picture = try DuoPanePixels(left), details = try DuoPanePixels(right)
    let (film, stripes) = try picture.measuredFilm()
    let ratio = 320.0 / 180.0
    let availableHeight = Double(picture.height) - 88
    let w = min(Double(picture.width), availableHeight * ratio)
    let h = w / ratio
    let expected = CGRect(x: (Double(picture.width) - w) / 2, y: (availableHeight - h) / 2, width: w, height: h)
    let top = picture.medianRGB(x: 0.40..<0.68, y: 0.04..<0.12)
    let bottom = picture.medianRGB(x: 0.40..<0.68, y: 0.87..<0.95)
    let info = details.medianRGB(x: 0.02..<0.06, y: 0.18..<0.82)
    let note = XCTAttachment(string: "theme=\(theme) left=\(left.frame) right=\(right.frame) measured=\(film) expected=\(expected) stripeWidths=\(stripes) topRGB=\(top) bottomRGB=\(bottom) informationRGB=\(info)")
    note.name = "duo-book-\(theme)-pane-measurements"; note.lifetime = .keepAlways; add(note)
    attach("duo-book-\(theme)-video-and-information", app: app)
    XCTAssertEqual(film.minX, expected.minX, accuracy: 2); XCTAssertEqual(film.minY, expected.minY, accuracy: 2)
    XCTAssertEqual(film.width, expected.width, accuracy: 3); XCTAssertEqual(film.height, expected.height, accuracy: 3)
    XCTAssertGreaterThanOrEqual(stripes.count, 2)
    for width in stripes { XCTAssertEqual(Double(width), w / 4, accuracy: 3) }
    for c in 0..<3 {
      XCTAssertEqual(Double(top[c]), Double(info[c]), accuracy: 10, "Top of video column differs from details")
      XCTAssertEqual(Double(bottom[c]), Double(info[c]), accuracy: 10, "Bottom of video column differs from details")
      if theme == "light" { XCTAssertGreaterThan(info[c], 230) } else { XCTAssertLessThan(info[c], 35) }
    }
    let title = app.staticTexts["player-title"]
    XCTAssertEqual(title.label, "本地手势测试")
    XCTAssertTrue(right.frame.contains(CGPoint(x: title.frame.midX, y: title.frame.midY)))
    XCTAssertFalse(app.staticTexts["正在播放"].exists)
  }

  func testDuoBookLightDetailsMatchVideoPadding() throws { try verifyBookDetails(theme: "light") }
  func testDuoBookDarkDetailsMatchVideoPadding() throws { try verifyBookDetails(theme: "dark") }
}

extension MobileSmokeTests {
  private func verifyBookFullscreenComments(theme: String) throws {
    let app = try openBookPlayer(theme: theme)
    let probe = app.buttons["qa-duo-posture"]
    func session() -> [String: String] {
      let fields = (probe.value as? String ?? "").split(separator: " ")
      return Dictionary(uniqueKeysWithValues: fields.compactMap { field in
        let parts = field.split(separator: "=", maxSplits: 1)
        return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
      })
    }
    let before = session()
    for key in ["player", "item", "surface"] {
      XCTAssertNotNil(Int(before[key] ?? "", radix: 16), "Missing native object identity for \(key)")
    }
    let enter = app.buttons["player-fullscreen-toggle"]
    enter.tap()
    let comments = app.buttons["player-open-comments"]
    for _ in 0..<3 where !comments.isHittable {
      let tools = app.buttons["player-tools"]
      if tools.isHittable { tools.swipeLeft() }
      else { app.buttons["player-quality"].swipeLeft() }
    }
    XCTAssertTrue(comments.isHittable)
    comments.tap()
    let close = app.buttons["player-close-information"]
    XCTAssertTrue(close.waitForExistence(timeout: 5))
    attach("duo-book-\(theme)-open-comments", app: app)
    let detail = app.scrollViews["player-information"].firstMatch
    let toolbar = app.descendants(matching: .any)["player-information-toolbar"].firstMatch
    let timeline = app.descendants(matching: .any)["player-information-timeline"].firstMatch
    let slider = app.sliders["player-progress"]
    let back = app.buttons["player-fullscreen-back"]
    let play = app.buttons["player-play-pause"]
    XCTAssertTrue(play.isHittable && slider.isHittable && close.isHittable)
    XCTAssertTrue(toolbar.frame.contains(CGPoint(x: play.frame.midX, y: play.frame.midY)))
    for key in ["player-skip-back", "player-play-pause", "player-skip-forward", "player-touch-lock"] {
      XCTAssertTrue(toolbar.buttons[key].exists, key)
    }
    let secondary = app.descendants(matching: .any)["player-information-tools"].firstMatch
    // In book posture the two leaves share their vertical safe bounds.
    let leafHeight = detail.frame.maxY - close.frame.minY
    let separateTools = leafHeight >= 240
    XCTAssertEqual(secondary.exists, separateTools, "Usable leaf height: \(leafHeight)")
    let toolsParent = separateTools ? secondary : toolbar
    for key in ["player-quality", "player-danmaku-toggle", "player-speed", "player-tools", "player-fullscreen-toggle"] {
      XCTAssertTrue(toolsParent.buttons[key].exists, key)
    }
    if separateTools {
      XCTAssertGreaterThanOrEqual(secondary.frame.minY, timeline.frame.maxY - 1)
      XCTAssertLessThanOrEqual(secondary.frame.maxX, detail.frame.minX + 1)
      XCTAssertFalse(toolbar.buttons["player-quality"].exists)
    }
    XCTAssertFalse(app.buttons["player-return-console"].exists)
    XCTAssertFalse(app.buttons["返回播放控制台"].exists)
    XCTAssertLessThanOrEqual(toolbar.frame.maxX, detail.frame.minX + 1)
    XCTAssertLessThanOrEqual(timeline.frame.maxX, detail.frame.minX + 1)
    XCTAssertLessThanOrEqual(toolbar.frame.maxY, timeline.frame.minY + 1)
    XCTAssertGreaterThan(timeline.frame.midY, detail.frame.midY)
    XCTAssertTrue(timeline.frame.contains(CGPoint(x: slider.frame.midX, y: slider.frame.midY)))
    XCTAssertGreaterThan(close.frame.midX, detail.frame.midX)
    // Scan the clear border of each of the three surfaces, away from text and buttons.
    let toolsRGB = try DuoPanePixels(toolbar).medianRGB(x: 0.26..<0.90, y: 0.04..<0.12)
    let seekRGB = try DuoPanePixels(timeline).medianRGB(x: 0.26..<0.90, y: 0.04..<0.12)
    let secondaryRGB = separateTools ? try DuoPanePixels(secondary).medianRGB(x: 0.26..<0.90, y: 0.04..<0.12) : nil
    let infoRGB = try DuoPanePixels(detail).medianRGB(x: 0.02..<0.06, y: 0.18..<0.82)
    let surface = app.descendants(matching: .any)["video-player"].firstMatch
    let surfacePixels = try DuoPanePixels(surface)
    let (film, stripes) = try surfacePixels.measuredFilm()
    let viewport = app.descendants(matching: .any)["player-viewport"].firstMatch
    let canvas = viewport.frame
    let native = surface.frame
    // The transport sits just below the media canvas. The ScrollView reports
    // its 44-point content, centered in the same height allocated to the timeline.
    let transportTop = toolbar.frame.midY - max(timeline.frame.height, toolbar.frame.height) / 2
    let available = CGRect(x: canvas.minX, y: canvas.minY, width: detail.frame.minX - canvas.minX,
                           height: transportTop - canvas.minY)
    XCTAssertLessThanOrEqual(native.maxY, toolbar.frame.minY + 1)
    let filmsize = CGSize(width: min(available.width, available.height * 16 / 9),
                          height: min(available.height, available.width * 9 / 16))
    XCTAssertEqual(native.width, filmsize.width, accuracy: 2)
    XCTAssertEqual(native.height, filmsize.height, accuracy: 2)
    XCTAssertEqual(native.midX, available.midX, accuracy: 2)
    XCTAssertEqual(native.midY, available.midY, accuracy: 2)
    XCTAssertEqual(film.width / film.height, 16 / 9, accuracy: 0.04)
    XCTAssertGreaterThanOrEqual(stripes.count, 2)
    for width in stripes { XCTAssertEqual(Double(width), film.width / 4, accuracy: 3) }
    let topGap = CGRect(x: native.minX, y: available.minY, width: native.width, height: max(0, native.minY - available.minY))
    let sideGap = CGRect(x: available.minX, y: native.minY, width: max(0, native.minX - available.minX), height: native.height)
    let gap = topGap.height > 4 ? topGap : sideGap
    let canvasPixels = try DuoPanePixels(viewport)
    let x = (gap.midX - canvas.minX) / canvas.width, y = (gap.midY - canvas.minY) / canvas.height
    let ex = min(0.025, gap.width / canvas.width * 0.25), ey = min(0.025, gap.height / canvas.height * 0.25)
    let paddingRGB = min(gap.width, gap.height) > 4 ? canvasPixels.medianRGB(x: (x - ex)..<(x + ex), y: (y - ey)..<(y + ey)) : nil
    let whiteInk = try DuoPanePixels(play).lightInkFraction()
    let during = session()
    if separateTools {
      let row = XCTAttachment(string: "tools=\(secondary.frame) timeline=\(timeline.frame) toolsRGB=\(String(describing: secondaryRGB))")
      row.name = "duo-book-\(theme)-secondary-tools"; row.lifetime = .keepAlways; add(row)
    }
    let evidence = XCTAttachment(string: "film=\(native) rendered=\(film) stripeWidths=\(stripes) leftPaddingRGB=\(String(describing: paddingRGB)) whiteInk=\(whiteInk) toolbar=\(toolbar.frame) timeline=\(timeline.frame) info=\(detail.frame) close=\(close.frame) toolbarRGB=\(toolsRGB) timelineRGB=\(seekRGB) infoRGB=\(infoRGB) session=\(during)")
    evidence.name = "duo-book-\(theme)-open-comments-metrics"; evidence.lifetime = .keepAlways; add(evidence)
    for c in 0..<3 {
      XCTAssertLessThan(toolsRGB[c], 35)
      XCTAssertLessThan(seekRGB[c], 35)
      if let secondaryRGB { XCTAssertLessThan(secondaryRGB[c], 35) }
      if let paddingRGB { XCTAssertLessThan(paddingRGB[c], 35) }
      if theme == "light" { XCTAssertGreaterThan(infoRGB[c], 230) } else { XCTAssertLessThan(infoRGB[c], 35) }
    }
    XCTAssertGreaterThan(whiteInk, 0.001)
    close.tap()
    XCTAssertTrue(close.waitForNonExistence(timeout: 4))
    XCTAssertTrue(back.isHittable)
    back.tap()
    XCTAssertTrue(enter.waitForExistence(timeout: 6))
    let after = session()
    for key in ["player", "item", "surface", "mounts", "cid"] {
      XCTAssertNotNil(before[key]); XCTAssertNotEqual(before[key], "nil")
      XCTAssertEqual(before[key], during[key]); XCTAssertEqual(before[key], after[key])
    }
  }

  func testDuoBookFullscreenLightCommentsKeepControlsAndSession() throws { try verifyBookFullscreenComments(theme: "light") }
  func testDuoBookFullscreenDarkCommentsKeepControlsAndSession() throws { try verifyBookFullscreenComments(theme: "dark") }
}

extension MobileSmokeTests {
  func testDuoToolbarPlacementPersistsAndReclaimsWidth() throws {
    guard ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" else {
      throw XCTSkip("The Duo outer screen has a system vertical bar.")
    }
    let app = XCUIApplication()
    let top = "顶部横栏", side = "侧边竖栏"
    XCUIDevice.shared.orientation = .portrait

    func openSettings() -> (playback: XCUIElement, other: XCUIElement) {
      app.terminate()
      app.launchArguments = ["--qa-ui"]
      app.launch()
      let account = app.buttons["我的"].firstMatch
      XCTAssertTrue(account.waitForExistence(timeout: 12))
      account.tap()
      let settings = app.buttons["设置"].firstMatch
      for _ in 0..<8 where !settings.isHittable { app.swipeUp() }
      XCTAssertTrue(settings.isHittable)
      settings.tap()
      let controls = app.descendants(matching: .any)
      let playback = controls.matching(identifier: "duo-playback-bar-placement").firstMatch
      let other = controls.matching(identifier: "duo-other-bar-placement").firstMatch
      XCTAssertTrue(playback.waitForExistence(timeout: 6) && other.exists)
      return (playback, other)
    }
    func selection(_ picker: XCUIElement) -> String? {
      let value = [picker.label, picker.value as? String ?? ""].joined(separator: " ")
      return [top, side].first { value.contains($0) }
    }
    func select(_ mode: String, in picker: XCUIElement) {
      if selection(picker) == mode { return }
      picker.tap()
      let option = app.buttons[mode].firstMatch
      XCTAssertTrue(option.waitForExistence(timeout: 5))
      option.tap()
      let selected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in selection(picker) == mode }, object: nil)
      XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 6), .completed)
    }

    var settings = openSettings()
    let originalPlayback = try XCTUnwrap(selection(settings.playback))
    let originalOther = try XCTUnwrap(selection(settings.other))
    defer {
      let current = openSettings()
      select(originalPlayback, in: current.playback)
      select(originalOther, in: current.other)
    }
    var filmWidths: [String: CGFloat] = [:]
    var settingsWidths: [String: CGFloat] = [:]
    for (mode, otherMode) in [(top, side), (side, top)] {
      let priorOther = selection(settings.other)
      select(mode, in: settings.playback)
      XCTAssertEqual(selection(settings.other), priorOther)
      select(otherMode, in: settings.other)
      XCTAssertEqual(selection(settings.playback), mode)
      let settingsFrame = settings.other.frame
      settingsWidths[otherMode] = settingsFrame.width
      attach(otherMode == top ? "duo-other-top-settings" : "duo-other-side-settings", app: app)
      app.terminate()
      app.launchArguments = ["--qa-fixture", "r1-color-check.mp4"]
      app.launch()
      let picture = app.descendants(matching: .any).matching(identifier: "player-viewport").firstMatch
      let details = playbackDetailsEntry(in: app)
      let back = app.buttons["return-from-player"]
      XCTAssertTrue(picture.waitForExistence(timeout: 20))
      XCTAssertTrue(details.isHittable && back.isHittable)
      XCTAssertFalse(app.navigationBars.staticTexts["正在播放"].exists)
      XCTAssertFalse(app.buttons["player-fullscreen-back"].exists)
      let frame = picture.frame, detailFrame = details.frame, backFrame = back.frame
      let window = app.windows.firstMatch.frame
      let film = app.descendants(matching: .any).matching(identifier: "video-player").firstMatch.frame
      filmWidths[mode] = film.width
      let measurements = XCTAttachment(string: "playback=\(mode), other=\(otherMode), settingsRow=\(settingsFrame), window=\(window), viewport=\(frame), film=\(film), details=\(detailFrame), back=\(backFrame)")
      measurements.name = mode == top ? "duo-top-bar-frames" : "duo-side-bar-frames"
      measurements.lifetime = .keepAlways; add(measurements)
      attach(mode == top ? "duo-top-bar-playback" : "duo-side-bar-playback", app: app)
      XCTAssertEqual(film.minY, window.minY, accuracy: 2, "The native film must reach the top of the display.")
      if mode == top {
        XCTAssertEqual(film.width, 466, accuracy: 2)
        XCTAssertEqual(backFrame.midY, detailFrame.midY, accuracy: 9)
        let buttonY = max(backFrame.midY, detailFrame.midY)
        XCTAssertLessThan(buttonY, window.minY + window.height * 0.15)
        XCTAssertLessThan(buttonY, film.midY)
        XCTAssertGreaterThan(abs(backFrame.midX - detailFrame.midX), max(detailFrame.width, backFrame.width) * 2)
      } else {
        XCTAssertEqual(film.width, 382, accuracy: 2)
        XCTAssertEqual(backFrame.midX, detailFrame.midX, accuracy: 12)
        let onTrailing = min(backFrame.midX, detailFrame.midX) >= film.maxX - 2
        let onLeading = max(backFrame.midX, detailFrame.midX) <= film.minX + 2
        XCTAssertTrue(onTrailing || onLeading, "System buttons should sit beside the video.")
      }
      if !details.isHittable { picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).tap() }
      verifyLocalQualityOptions(in: app)
      let enter = app.buttons["player-fullscreen-toggle"], exit = app.buttons["player-fullscreen-back"]
      if !enter.isHittable { picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).tap() }
      XCTAssertTrue(enter.waitForExistence(timeout: 5))
      enter.tap()
      XCTAssertTrue(exit.waitForExistence(timeout: 6))
      let native = app.descendants(matching: .any).matching(identifier: "video-player").firstMatch
      let fullWidth = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
        abs(native.frame.width - window.width) <= 2
      }, object: nil)
      XCTAssertEqual(XCTWaiter.wait(for: [fullWidth], timeout: 6), .completed)
      XCTAssertFalse(details.isHittable)
      exit.tap()
      XCTAssertTrue(details.waitForExistence(timeout: 6))
      openPlaybackDetails(in: app)
      XCTAssertTrue(waitForValue("rendered-frame-status", "是", app: app))
      app.buttons["完成"].tap()
      back.tap()
      XCTAssertTrue(app.buttons["mini-player-open"].waitForExistence(timeout: 6))
      settings = openSettings()
      XCTAssertEqual(selection(settings.playback), mode)
      XCTAssertEqual(selection(settings.other), otherMode)
    }
    XCTAssertEqual(try XCTUnwrap(filmWidths[top]) - XCTUnwrap(filmWidths[side]), 84, accuracy: 3)
    XCTAssertGreaterThan(try XCTUnwrap(settingsWidths[top]) - XCTUnwrap(settingsWidths[side]), 60)
  }
}

extension MobileSmokeTests {
  func testSeatLogoAndScrollingTitle() async throws {
    guard ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" else {
      throw XCTSkip("Duo seat control console")
    }
    let app = XCUIApplication()
    XCUIDevice.shared.orientation = .portrait
    let long = "周末旅行纪录：从黎明的湖边出发，穿过古城的石桥与山间步道，然后在夜色中的海边灯塔欣赏星空"
    for (title, scrolling) in [("短片", false), (long, true)] {
      app.launchArguments = ["--qa-fixture", "r1-color-check.mp4", "--qa-duo-observe", "--qa-fixture-title", title]
      app.launch()
      let chooser = app.buttons["qa-duo-posture"]
      XCTAssertTrue(chooser.waitForExistence(timeout: 16))
      try requireSystemSeat(in: app)
      let cell = app.descendants(matching: .any).matching(identifier: "player-seat-title").firstMatch
      if !app.buttons["player-fullscreen-back"].exists { app.buttons["player-fullscreen-toggle"].tap() }
      _ = try orientSeatCanvas(in: app, portrait: true)
      XCTAssertTrue(cell.waitForExistence(timeout: 6))
      XCTAssertEqual(cell.label, title)
      let play = app.buttons["player-play-pause"]
      if play.value as? String == "正在播放" { play.tap() }
      XCTAssertEqual(play.value as? String, "已暂停")
      let first = cell.screenshot()
      try await Task.sleep(for: .seconds(4))
      let second = cell.screenshot()
      let a = try DuoPanePixels(screenshot: first), b = try DuoPanePixels(screenshot: second)
      XCTAssertEqual(a.width, b.width); XCTAssertEqual(a.height, b.height)
      let logo = try a.seatLogoBounds()
      XCTAssertEqual(logo, try b.seatLogoBounds())
      XCTAssertGreaterThanOrEqual(logo.width, 15)
      XCTAssertGreaterThanOrEqual(logo.height, 15)
      let icon = a.seatInkChanges(to: b, inside: logo)
      let letters = CGRect(x: logo.maxX + 4, y: max(0, CGFloat(a.height) / 2 - 14),
                           width: CGFloat(a.width) - logo.maxX - 6, height: min(28, CGFloat(a.height)))
      let text = a.seatInkChanges(to: b, inside: letters)
      let prefix = scrolling ? "seat-title-long" : "seat-title-short"
      for (suffix, photo) in [("before", first), ("after", second)] {
        let attachment = XCTAttachment(screenshot: photo)
        attachment.name = prefix + "-" + suffix; attachment.lifetime = .keepAlways; add(attachment)
      }
      let values = XCTAttachment(string: "Title=\(title), tile=\(cell.frame), logo=\(logo), logoChanged=\(icon.changed), textInk=\(text.bright), textChanged=\(text.changed)")
      values.name = prefix + "-pixels"; values.lifetime = .keepAlways; add(values)
      XCTAssertLessThanOrEqual(icon.changed, 3, "The application logo moved while the title was visible")
      XCTAssertGreaterThan(text.bright, 10, "The title must contain rendered glyphs")
      if scrolling { XCTAssertGreaterThan(text.changed, 35, "The overflowing title must advance") }
      else { XCTAssertLessThanOrEqual(text.changed, 4, "A title that fits must stay still") }
      XCTAssertEqual(cell.label, title)
      attach(prefix + "-console", app: app)
      app.terminate()
    }
  }
}

private extension DuoPanePixels {
  func seatLogoBounds() throws -> CGRect {
    var points: CGRect = .null
    // The actual application icon has a pink field surrounding a white television.
    for y in 0..<height {
      for x in 0..<min(44, width) {
        let rgb = pixel(x, y)
        if rgb[0] > 160 && rgb[0] - rgb[1] > 70 && rgb[0] - rgb[2] > 35 {
          points = points.union(CGRect(x: x, y: y, width: 1, height: 1))
        }
      }
    }
    return try XCTUnwrap(points.isNull ? nil : points, "No application icon found ahead of the title")
  }

  func seatInkChanges(to other: Self, inside rect: CGRect) -> (changed: Int, bright: Int) {
    var changed = 0, bright = 0
    let x0 = max(0, Int(rect.minX)), x1 = min(width, other.width, Int(rect.maxX))
    let y0 = max(0, Int(rect.minY)), y1 = min(height, other.height, Int(rect.maxY))
    guard x0 < x1, y0 < y1 else { return (0, 0) }
    for y in y0..<y1 {
      for x in x0..<x1 {
        let i = (y * width + x) * 4, j = (y * other.width + x) * 4
        if min(rgba[i], rgba[i + 1], rgba[i + 2]) > 170 { bright += 1 }
        if (0..<3).contains(where: { abs(Int(rgba[i + $0]) - Int(other.rgba[j + $0])) > 32 }) { changed += 1 }
      }
    }
    return (changed, bright)
  }
}

extension MobileSmokeTests {
  func testDramaAndCinemaShowcasesUseRealNavigationAndShelves() throws {
    let tablet = UIDevice.current.userInterfaceIdiom == .pad
    if tablet { XCUIDevice.shared.orientation = .landscapeLeft }
    defer { if tablet { XCUIDevice.shared.orientation = .portrait } }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-showcase", "-startPage", "bangumi", "-hiddenNavigationItems", "", "-appearance", "dark"]
    app.launch()
    if tablet { maximizeIPadWindow() }
    let hero = app.buttons["showcase-hero-action"]
    XCTAssertTrue(hero.waitForExistence(timeout: 16))
    XCTAssertEqual(hero.label, "查看剧集")
    let anime = app.scrollViews["showcase-shelf-番剧"]
    XCTAssertTrue(anime.waitForExistence(timeout: 8))
    let domestic = app.buttons["showcase-filter-4"]
    XCTAssertTrue(domestic.isHittable, app.debugDescription)
    domestic.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    let changed = anime.waitForNonExistence(timeout: 7)
    if !changed { attach("bangumi-filter-diagnostic", app: app) }
    XCTAssertTrue(changed, "国创分类应收起番剧目录。frame=\(domestic.frame) \(app.debugDescription)")
    XCTAssertTrue(app.scrollViews["showcase-shelf-国创"].waitForExistence(timeout: 8))
    app.buttons["showcase-filter-all"].tap()
    XCTAssertTrue(anime.waitForExistence(timeout: 8))
    let first = anime.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "catalog-item-")).firstMatch
    XCTAssertTrue(first.exists)
    XCTAssertGreaterThan(first.frame.height, first.frame.width * 1.35)
    attach("bangumi-showcase", app: app)
    let startX = first.frame.minX
    if !anime.isHittable { app.scrollViews["showcase-catalog"].swipeUp() }
    anime.swipeLeft()
    XCTAssertTrue(!first.isHittable || abs(first.frame.minX - startX) > 20)
    let overall = app.scrollViews["showcase-catalog"]
    if !hero.isHittable { overall.swipeDown() }
    hero.tap()
    let episode = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "catalog-episode-")).firstMatch
    XCTAssertTrue(episode.waitForExistence(timeout: 8))
    app.buttons["关闭"].tap()
    XCTAssertTrue(episode.waitForNonExistence(timeout: 8))
    let cinema = app.buttons["home-cinema"]
    let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in cinema.isHittable }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 7), .completed, app.debugDescription)
    cinema.tap()
    XCTAssertTrue(app.buttons["showcase-filter-5"].waitForExistence(timeout: 8))
    XCTAssertTrue(hero.waitForExistence(timeout: 12))
    XCTAssertEqual(hero.label, "查看详情")
    XCTAssertTrue(app.scrollViews["showcase-shelf-电影"].exists)
    RunLoop.current.run(until: Date().addingTimeInterval(2))
    attach("cinema-showcase-wide-or-phone", app: app)
    app.buttons["showcase-filter-5"].tap()
    XCTAssertTrue(app.scrollViews["showcase-shelf-电视剧"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.scrollViews["showcase-shelf-电影"].exists)
    app.buttons["home-live"].tap()
    XCTAssertTrue(app.textFields["搜索主播、标题或输入直播间号"].waitForExistence(timeout: 8))
    XCTAssertFalse(hero.exists)
  }

  func testInlineWideVideoTouchesTopWithoutResizing() throws {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", "r1-color-check.mp4", "-appearance", "light"]
    app.launch()
    let picture = app.descendants(matching: .any)["video-player"].firstMatch
    XCTAssertTrue(picture.waitForExistence(timeout: 12))
    let frame = picture.frame
    XCTAssertEqual(frame.width / frame.height, 16.0 / 9.0, accuracy: 0.03)
    XCTAssertLessThanOrEqual(frame.minY, app.frame.minY + 2, "picture: \(frame), app: \(app.frame)")
    XCTAssertGreaterThan(try pixelCoverage(in: picture).color, 0.15)
    verifyLocalQualityOptions(in: app)
    attach("inline-player-touches-top", app: app)
  }
}

extension MobileSmokeTests {
  func testSeatConsoleAutohidesIntoMovingVideoReflection() throws {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", "r1-color-check.mp4", "--qa-duo-observe", "-autoPlay", "NO", "-loopVideo", "YES", "-interfaceAnimations", "NO"]
    app.launch()
    let posture = app.buttons["qa-duo-posture"]
    XCTAssertTrue(posture.waitForExistence(timeout: 12))
    try requireSystemSeat(in: app)
    let movie = app.descendants(matching: .any)["video-player"].firstMatch
    XCTAssertTrue(movie.waitForExistence(timeout: 12))
    let initialPlay = app.buttons["player-play-pause"]
    if initialPlay.isHittable && initialPlay.value as? String == "正在播放" { initialPlay.tap() }
    app.buttons["player-fullscreen-toggle"].tap()
    let canvas = try orientSeatCanvas(in: app, portrait: true)
    let console = app.descendants(matching: .any)["player-seat-console"].firstMatch
    XCTAssertTrue(console.waitForExistence(timeout: 8))
    let isDuo = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4"
    if isDuo {
      app.buttons["player-tools"].tap()
      let reflection = app.switches["seat-video-reflection-toggle"]
      XCTAssertTrue(reflection.waitForExistence(timeout: 5))
      if reflection.value as? String == "0" {
        reflection.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(waitForValue("seat-video-reflection-toggle", "1", app: app))
      }
      app.buttons["完成"].tap()
    }
    let play = app.buttons["player-play-pause"]
    let panel = console.frame
    let height = canvas.height
    let inset = Double((panel.minY - canvas.minY) / height)
    let sampleBand = (inset + 0.015)..<(inset + 0.035)
    let bottomBand = 0.88..<0.92
    let span = [0.20, 0.40, 0.60, 0.80]
    // XCUIScreen returns the inner display's native pixels. In upside-down
    // portrait those pixels are rotated relative to UIKit's interaction space.
    // Locate the known color-bar movie while the opaque control panel is up,
    // before starting playback or making any assertion about its reflection.
    let calibration = try DuoPanePixels(screenshot: seatDisplay(in: app))
    func chroma(at y: Double) -> Int {
      span.map { x in
        let c = calibration.medianRGB(x: (x - 0.01)..<(x + 0.01), y: (y - 0.01)..<(y + 0.01))
        return (c.max() ?? 0) - (c.min() ?? 0)
      }.reduce(0, +)
    }
    let top = chroma(at: 0.22), bottom = chroma(at: 0.78)
    XCTAssertGreaterThan(abs(top - bottom), 150, "Cannot locate the fixture above the control panel")
    let upsideDown = bottom > top
    func sample(_ raster: DuoPanePixels, band: Range<Double>) -> [[Int]] {
      let y = upsideDown ? (1 - band.upperBound)..<(1 - band.lowerBound) : band
      return span.map { fraction in
        let x = upsideDown ? 1 - fraction : fraction
        return raster.medianRGB(x: (x - 0.012)..<(x + 0.012), y: y)
      }
    }
    if play.value as? String != "正在播放" { play.tap() }
    XCTAssertTrue(console.waitForNonExistence(timeout: 14))
    let initialReflection = attachSeatScreen("seat-reflection-live", app: app)
    let first = sample(try DuoPanePixels(screenshot: initialReflection), band: sampleBand)
    XCTAssertTrue(first.contains { ($0.max() ?? 0) > 24 },
                  "The first capture after the panel disappears should already contain decoded pixels")
    RunLoop.current.run(until: Date().addingTimeInterval(0.85))
    let next = try DuoPanePixels(screenshot: seatDisplay(in: app))
    let second = sample(next, band: sampleBand)
    XCTAssertNotEqual(first, second, "The reflected pixels must advance with playback")
    XCTAssertTrue(sample(next, band: bottomBand).allSatisfy { ($0.max() ?? 0) < 18 })
    let record = XCTAttachment(string: "lower pane=\(panel) first=\(first) second=\(second)")
    record.name = "seat-reflection-pixels"; record.lifetime = .keepAlways; add(record)
    let film = app.descendants(matching: .any)["video-player"].firstMatch
    film.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
    XCTAssertFalse(console.exists, "Pausing an already hidden console must keep its empty pane")
    RunLoop.current.run(until: Date().addingTimeInterval(1.2))
    let paused = sample(try DuoPanePixels(screenshot: seatDisplay(in: app)), band: sampleBand)
    XCTAssertTrue(paused.contains { ($0.max() ?? 0) > 24 }, "Paused reflection is missing")
    RunLoop.current.run(until: Date().addingTimeInterval(0.8))
    let still = sample(try DuoPanePixels(screenshot: seatDisplay(in: app)), band: sampleBand)
    XCTAssertEqual(paused, still, "The paused reflection should stop advancing")
    let pausedRecord = XCTAttachment(string: "Paused pixels: \(paused). Later: \(still)")
    pausedRecord.name = "seat-reflection-paused-pixels"; pausedRecord.lifetime = .keepAlways; add(pausedRecord)
    attach("seat-reflection-paused", app: app)
    // Anchor the point to a view on the active inner display. An application
    // coordinate can target the sleeping cover on the two-display simulator.
    let picture = film.frame
    let point = CGPoint(x: canvas.midX, y: canvas.minY + canvas.height * 0.72)
    let beforeWake = duoReadout(in: app)
    film.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x - picture.minX,
                                                                      dy: point.y - picture.minY)).tap()
    let afterWake = duoReadout(in: app)
    let touch = XCTAttachment(string: "target=\(point) film=\(picture) before=\(beforeWake) after=\(afterWake)")
    touch.name = "seat-lower-pane-tap"; touch.lifetime = .keepAlways; add(touch)
    XCTAssertTrue(console.waitForExistence(timeout: 7))
    XCTAssertTrue(play.isHittable)
    XCTAssertEqual(play.value as? String, "已暂停")

    // Sample the exposed top inset between the panel edge and its first row.
    // The translucent glass header itself can change when its settings sheet closes.
    let firstRow = app.buttons["player-tools"].frame
    let upper = (panel.minY + 2 - canvas.minY) / height
    let lower = (firstRow.minY - 2 - canvas.minY) / height
    XCTAssertGreaterThan(lower, upper)
    let gutter = Double(upper)..<Double(lower)
    let pausedPanel = sample(try DuoPanePixels(screenshot: seatDisplay(in: app)), band: gutter)
    attach("seat-panel-visible-reflection-on", app: app)
    let lock = app.buttons["player-touch-lock"]
    lock.tap()
    XCTAssertTrue(console.waitForNonExistence(timeout: 7))
    XCTAssertEqual(lock.label, "解锁触控")
    let lockedPaused = sample(try DuoPanePixels(screenshot: seatDisplay(in: app)), band: sampleBand)
    XCTAssertEqual(Array(lockedPaused.prefix(3)), Array(still.prefix(3)), "Locking should preserve paused reflection pixels")
    XCTAssertTrue(lock.waitForNonExistence(timeout: 7), "The unlock icon should hide when playback is paused")
    let hiddenLockPixels = sample(try DuoPanePixels(screenshot: seatDisplay(in: app)), band: sampleBand)
    XCTAssertEqual(Array(hiddenLockPixels.prefix(3)), Array(still.prefix(3)))
    film.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    XCTAssertTrue(lock.waitForExistence(timeout: 2))
    XCTAssertEqual(lock.label, "解锁触控")
    XCTAssertFalse(console.exists)
    XCTAssertFalse(play.exists)
    XCTAssertFalse(app.buttons["player-tools"].exists)
    XCTAssertEqual(duoReadout(in: app)["playing"], "false")
    lock.tap()
    XCTAssertTrue(console.waitForExistence(timeout: 7))
    XCTAssertEqual(play.value as? String, "已暂停")
    app.buttons["player-tools"].tap()
    let toggle = app.switches["seat-video-reflection-toggle"]
    if ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" {
      XCTAssertTrue(toggle.waitForExistence(timeout: 5))
      let switchThumb = toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))
      func waitForSwitch(_ value: String) {
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [expected], timeout: 3), .completed)
      }
      attach("seat-reflection-player-settings", app: app)
      XCTAssertEqual(toggle.value as? String, "1")
      switchThumb.tap()
      waitForSwitch("0")
      app.buttons["完成"].tap()
      XCTAssertTrue(console.waitForExistence(timeout: 5))
      let disabledPanel = sample(try DuoPanePixels(screenshot: seatDisplay(in: app)), band: gutter)
      attach("seat-panel-visible-reflection-off", app: app)
      for (enabled, disabled) in zip(pausedPanel, disabledPanel) {
        XCTAssertTrue(zip(enabled, disabled).allSatisfy { abs($0.0 - $0.1) <= 3 },
                      "Enabling reflection must leave the visible panel unchanged: \(enabled) vs \(disabled)")
      }
      let comparison = XCTAttachment(string: "Paused visible panel, reflection on: \(pausedPanel); off: \(disabledPanel)")
      comparison.name = "seat-visible-panel-comparison"; comparison.lifetime = .keepAlways; add(comparison)
      film.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
      XCTAssertTrue(console.waitForNonExistence(timeout: 7))
      let disabled = sample(try DuoPanePixels(screenshot: seatDisplay(in: app)), band: sampleBand)
      let offRecord = XCTAttachment(string: "Reflection disabled, hidden panel: \(disabled)")
      offRecord.name = "seat-hidden-panel-disabled-pixels"; offRecord.lifetime = .keepAlways; add(offRecord)
      attach("seat-hidden-panel-reflection-off", app: app)
      XCTAssertTrue(disabled.allSatisfy { ($0.max() ?? 0) < 18 }, "The reflection should stop drawing when disabled")
      film.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
      XCTAssertTrue(console.waitForExistence(timeout: 7))
      app.buttons["player-tools"].tap()
      XCTAssertTrue(toggle.waitForExistence(timeout: 5))
      XCTAssertEqual(toggle.value as? String, "0")
      switchThumb.tap()
      waitForSwitch("1")
    } else {
      XCTAssertTrue(app.navigationBars["播放器设置"].waitForExistence(timeout: 5))
      XCTAssertFalse(toggle.exists, "Non-Duo players should not list the Duo reflection setting")
      attach("player-settings-non-duo", app: app)
    }
    app.buttons["完成"].tap()
    play.tap()
    lock.tap()
    XCTAssertTrue(console.waitForNonExistence(timeout: 7))
    XCTAssertEqual(lock.label, "解锁触控")
    RunLoop.current.run(until: Date().addingTimeInterval(1.2))
    let lockedFirst = sample(try DuoPanePixels(screenshot: seatDisplay(in: app)), band: sampleBand)
    RunLoop.current.run(until: Date().addingTimeInterval(0.85))
    let lockedSecond = sample(try DuoPanePixels(screenshot: seatDisplay(in: app)), band: sampleBand)
    XCTAssertTrue(lockedSecond.prefix(3).contains { ($0.max() ?? 0) > 24 })
    XCTAssertNotEqual(Array(lockedFirst.prefix(3)), Array(lockedSecond.prefix(3)))
    XCTAssertTrue(lock.waitForNonExistence(timeout: 7), "The unlock icon should also hide during playback")
    XCTAssertFalse(console.exists)
    XCTAssertEqual(duoReadout(in: app)["playing"], "true")
    attach("seat-reflection-locked", app: app)
  }
}

extension MobileSmokeTests {
  func testVideoShareOffersPrivateRecipientThenSendsVideoLink() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation", "--qa-private-video-share"]
    app.launch()
    let share = app.buttons["video-share"]
    XCTAssertTrue(share.waitForExistence(timeout: 14))
    if !share.isHittable { app.scrollViews["player-information"].swipeUp() }
    share.tap()
    let privateAction = app.buttons["video-share-private"]
    XCTAssertTrue(privateAction.waitForExistence(timeout: 6))
    XCTAssertTrue(app.buttons["在其他应用中分享"].exists)
    attach("video-share-options", app: app)
    privateAction.tap()
    let contact = app.buttons["video-share-contact-11"]
    let foundContact = contact.waitForExistence(timeout: 10)
    if !foundContact { attach("video-share-sheet-diagnostic", app: app) }
    XCTAssertTrue(foundContact, app.debugDescription)
    let send = app.buttons["video-share-send"]
    XCTAssertFalse(send.isEnabled)
    contact.tap()
    XCTAssertTrue(send.isEnabled)
    attach("video-share-private-recipient", app: app)
    send.tap()
    let success = app.descendants(matching: .any)["video-share-succeeded"].firstMatch
    let error = app.staticTexts["video-share-error"]
    let submitted = success.waitForExistence(timeout: 8)
    if !submitted { attach("video-share-send-diagnostic", app: app) }
    XCTAssertTrue(submitted, error.exists ? error.label : app.debugDescription)
    if submitted { app.buttons["完成"].tap() }
  }

  func testLandscapeSplitMovesPlaybackControlsBelowPicture() {
    XCUIDevice.shared.orientation = .portrait
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", "r1-color-check.mp4", "-appearance", "light"]
    app.launch()
    let picture = app.descendants(matching: .any)["video-player"].firstMatch
    XCTAssertTrue(picture.waitForExistence(timeout: 12))
    XCUIDevice.shared.orientation = .landscapeLeft
    let exit = app.buttons["player-fullscreen-back"]
    if exit.waitForExistence(timeout: 4) { exit.tap() }
    let controls = app.descendants(matching: .any)["player-inline-bottom-controls"].firstMatch
    XCTAssertTrue(controls.waitForExistence(timeout: 10))
    let timeline = app.sliders["player-progress"]
    let play = app.buttons["player-play-pause"]
    let details = app.scrollViews["player-information"]
    XCTAssertGreaterThanOrEqual(timeline.frame.minY, picture.frame.maxY - 2)
    XCTAssertGreaterThanOrEqual(play.frame.minY, timeline.frame.maxY - 1)
    XCTAssertLessThanOrEqual(controls.frame.maxX, details.frame.minX + 1)
    XCTAssertEqual(picture.frame.width / picture.frame.height, 16 / 9, accuracy: 0.04)
    let options = app.buttons[isDuoDevice ? "player-inline-options" : "player-quality"]
    XCTAssertTrue(timeline.isHittable && play.isHittable && options.isHittable)
    attach("landscape-playback-bottom-dock", app: app)
  }
}

extension MobileSmokeTests {
  func testCompactDynamicsPackMixedCardsAndKeepActions() throws {
    guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Wide multi-column dynamic feed") }
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-ui-pages", "--qa-rich-dynamics", "--qa-mixed-dynamics",
                           "-startPage", "dynamic", "-tabletSidebarCollapsed", "YES", "-feedCardWidth", "240"]
    app.launch()
    maximizeIPadWindow()
    func card(_ id: Int) -> XCUIElement { app.descendants(matching: .any)["dynamic-card-\(id)"].firstMatch }
    let first = card(101), short = card(102)
    XCTAssertTrue(first.waitForExistence(timeout: 12))
    XCTAssertTrue(short.isHittable)
    let initial = (101...111).map(card).filter { $0.exists }.map(\.frame)
    let lanes = Set(initial.map { Int($0.minX.rounded()) })
    XCTAssertGreaterThanOrEqual(lanes.count, 2)
    XCTAssertGreaterThan(first.frame.height - short.frame.height, 65)
    let below = try XCTUnwrap(initial.filter { abs($0.minX - short.frame.minX) < 2 && $0.minY > short.frame.minY + 5 }
      .min { $0.minY < $1.minY })
    XCTAssertLessThanOrEqual(below.minY - short.frame.maxY, 12)
    XCTAssertGreaterThanOrEqual(below.minY - short.frame.maxY, -1)
    XCTAssertLessThan(below.minY, first.frame.maxY - 30)
    let comment = app.buttons["dynamic-comments-102"]
    XCTAssertGreaterThanOrEqual(comment.frame.width, 44)
    XCTAssertGreaterThanOrEqual(comment.frame.height, 44)
    let video = app.buttons["dynamic-video-104"]
    XCTAssertTrue(video.isHittable)
    XCTAssertLessThanOrEqual(video.frame.height, 105)
    let measurement = XCTAttachment(string: "window=\(app.frame) columns=\(lanes.sorted()) rich=\(first.frame) short=\(short.frame) next=\(below) video=\(video.frame) comment=\(comment.frame)")
    measurement.name = "compact-dynamics-measurements"
    measurement.lifetime = .keepAlways
    add(measurement)
    attach("compact-dynamics-mixed-cards", app: app)
    let expand = app.buttons["展开全文"].firstMatch
    XCTAssertTrue(expand.isHittable)
    expand.tap()
    XCTAssertTrue(app.buttons["收起"].firstMatch.exists)
    XCTAssertEqual(short.frame.minY, initial[1].minY, accuracy: 2)
    app.buttons["收起"].firstMatch.tap()
    let photo = app.buttons["查看动态图片 1"].firstMatch
    XCTAssertGreaterThanOrEqual(photo.frame.width, 44)
    XCTAssertLessThanOrEqual(photo.frame.width, 95)
    photo.tap()
    let close = app.buttons["gallery-done"]
    XCTAssertTrue(close.waitForExistence(timeout: 5))
    close.tap()
    comment.tap()
    XCTAssertTrue(app.navigationBars["动态评论"].waitForExistence(timeout: 5))
    app.buttons["完成"].tap()
    video.tap()
    XCTAssertTrue(app.descendants(matching: .any)["player-viewport"].firstMatch.waitForExistence(timeout: 8))
  }
}

extension MobileSmokeTests {
  func testInlineLandscapeDockMatchesPageAppearance() throws {
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    for theme in ["light", "dark"] {
      let app = XCUIApplication()
      app.launchArguments = ["--qa-fixture", "r1-color-check.mp4", "-appearance", theme]
      app.launch()
      if UIDevice.current.userInterfaceIdiom == .pad { maximizeIPadWindow() }
      let dock = app.descendants(matching: .any)["player-inline-bottom-controls"].firstMatch
      if !dock.waitForExistence(timeout: 5) {
        let exit = app.buttons["player-fullscreen-back"]
        XCTAssertTrue(exit.isHittable)
        exit.tap()
      }
      XCTAssertTrue(dock.waitForExistence(timeout: 8))
      let play = app.buttons["player-play-pause"]
      let dockAction = app.buttons[isDuoDevice ? "player-fullscreen-toggle" : "player-quality"]
      let slider = app.sliders["player-progress"]
      XCTAssertTrue(play.isHittable && dockAction.isHittable && slider.isHittable)
      if play.value as? String == "正在播放" { play.tap() }
      slider.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.5)).tap()
      let background = try DuoPanePixels(dock).medianRGB(x: 0.06..<0.94, y: 0.02..<0.15)
      let expected = theme == "light" ? 255 : 0
      XCTAssertTrue(background.allSatisfy { abs($0 - expected) < 20 }, "\(theme) dock RGB=\(background)")
      func foregroundFraction(_ element: XCUIElement, x: Range<Double>, y: Range<Double>) throws -> Double {
        let pixels = try DuoPanePixels(element)
        var found = 0, total = 0
        for row in Int(Double(pixels.height) * y.lowerBound)..<Int(Double(pixels.height) * y.upperBound) {
          for col in Int(Double(pixels.width) * x.lowerBound)..<Int(Double(pixels.width) * x.upperBound) {
            total += 1
            if pixels.pixel(col, row).allSatisfy({ abs($0 - expected) > 150 }) { found += 1 }
          }
        }
        return Double(found) / Double(max(1, total))
      }
      let icon = try foregroundFraction(play, x: 0..<1, y: 0..<1)
      let actionInk = try foregroundFraction(dockAction, x: 0..<1, y: 0..<1)
      let track = try foregroundFraction(slider, x: 0.12..<0.35, y: 0.35..<0.65)
      let values = "theme=\(theme) dock=\(dock.frame) background=\(background) icon=\(icon) action=\(actionInk) filledTrack=\(track)"
      let evidence = XCTAttachment(string: values)
      evidence.name = "inline-dock-colors-" + theme
      evidence.lifetime = .keepAlways
      add(evidence)
      attach("inline-landscape-dock-" + theme, app: app)
      XCTAssertGreaterThan(icon, 0.015, values)
      XCTAssertGreaterThan(actionInk, 0.012, values)
      XCTAssertGreaterThan(track, 0.08, values)
      app.terminate()
    }
  }
}

extension MobileSmokeTests {
  func testDuoOuterSideRailTapExpandsFilmAndReturns() throws {
    try verifyDuoInlineTapExpansion(sideRail: true)
  }

  func testDuoTopBarTapReclaimsHeightForPortraitFilm() throws {
    try verifyDuoInlineTapExpansion(sideRail: false)
  }

  func testDuoCoverTopControlsLeaveWideMovieAtTopWithoutSeam() throws {
    try verifyDuoInlineTapExpansion(sideRail: false, wideMovie: true)
  }

  private func pauseLocalMovieWithControlsVisible(_ app: XCUIApplication) {
    openPlaybackDetails(in: app, timeout: 15)
    XCTAssertTrue(waitForValue("rendered-frame-status", "是", app: app))
    app.buttons["完成"].tap()
    let play = app.buttons["player-play-pause"]
    XCTAssertTrue(play.waitForExistence(timeout: 5))
    if play.value as? String == "正在播放" { play.tap() }
    XCTAssertTrue(waitForValue("player-play-pause", "已暂停", app: app))
  }

  private func verifyDuoInlineTapExpansion(sideRail: Bool, wideMovie: Bool = false) throws {
    guard ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" else {
      throw XCTSkip("Requires iPhone Duo outer-display simulation")
    }
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = [
      "--qa-fixture", (sideRail || wideMovie) ? "r1-color-check.mp4" : "r1-portrait-color-check.mp4",
      "-autoPlay", "NO", "-duoPlaybackBarPlacement", sideRail ? "side" : "top", "-appearance", "light"
    ]
    app.launch()
    var surface: XCUIElement { app.descendants(matching: .any)["video-player"].firstMatch }
    let topControls = playbackDetailsEntry(in: app)
    let showFullscreen = app.buttons["player-fullscreen-toggle"]
    let details = app.scrollViews["player-information"]
    pauseLocalMovieWithControlsVisible(app)
    XCTAssertTrue(showFullscreen.waitForExistence(timeout: 5))
    let expected: CGFloat = (sideRail || wideMovie) ? 16 / 9 : 9 / 16
    let aspectLoaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      let frame = surface.frame
      return frame.height > 0 && abs(frame.width / frame.height - expected) < 0.02
    }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [aspectLoaded], timeout: 10), .completed)
    let original = surface.frame
    let mode = sideRail ? "side" : wideMovie ? "top-wide" : "top"
    let window = app.windows.firstMatch.frame
    let sampleBand: Range<Double>?
    if wideMovie {
      let tools = app.buttons["player-tools"]
      XCTAssertTrue(tools.waitForExistence(timeout: 5))
      let sampleY = Double((tools.frame.minY + 9 - window.minY) / window.height)
      sampleBand = sampleY..<(sampleY + 0.007)
    } else { sampleBand = nil }
    let panelBand = try sampleBand.map { band in
      try DuoPanePixels(screenshot: XCUIScreen.main.screenshot()).medianRGB(x: 0.71..<0.76, y: band)
    }
    XCTAssertEqual(original.minY, window.minY, accuracy: 2)
    attach("duo-inline-\(mode)-controls-visible", app: app)
    if let panelBand {
      XCTAssertGreaterThan((panelBand.max() ?? 0) - (panelBand.min() ?? 0), 40,
                           "The sampled area must contain the decoded color bars: \(panelBand)")
    }

    surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    XCTAssertTrue(topControls.waitForNonExistence(timeout: 8))
    XCTAssertTrue(showFullscreen.waitForNonExistence(timeout: 5))
    XCTAssertTrue(details.isHittable)
    XCTAssertTrue(surface.waitForExistence(timeout: 12))
    attach("duo-inline-\(mode)-expanded", app: app)
    let target = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      let frame = surface.frame
      if wideMovie { return abs(frame.minY - original.minY) < 2 && abs(frame.width - original.width) < 3 }
      return sideRail ? frame.width > original.width + 50 : frame.height > original.height + 55
    }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [target], timeout: 12), .completed, "Before: \(original), after: \(surface.frame)")
    let expanded = surface.frame
    XCTAssertEqual(expanded.width / expanded.height, expected, accuracy: 0.02)
    XCTAssertEqual(expanded.minY, original.minY, accuracy: 2)
    if let panelBand, let band = sampleBand {
      XCTAssertEqual(expanded.minX, original.minX, accuracy: 2)
      let hiddenBand = try DuoPanePixels(screenshot: XCUIScreen.main.screenshot()).medianRGB(x: 0.71..<0.76, y: band)
      let colorRecord = XCTAttachment(string: "Window=\(window), movie=\(original), expanded=\(expanded), x=0.71..<0.76, y=\(band), controls visible=\(panelBand), hidden=\(hiddenBand)")
      colorRecord.name = "duo-inline-top-wide-controls-pixels"; colorRecord.lifetime = .keepAlways; add(colorRecord)
      XCTAssertTrue(zip(panelBand, hiddenBand).allSatisfy { abs($0.0 - $0.1) <= 5 },
                    "The strip across the upper tool row must show the same movie pixels: \(panelBand), \(hiddenBand)")
    }
    if !sideRail {
      XCTAssertEqual(expanded.midX, app.windows.firstMatch.frame.midX, accuracy: 2,
                     "The outer display's camera is clear of the centered portrait film.")
    }
    XCTAssertGreaterThanOrEqual(details.frame.minY, expanded.maxY - 2)

    surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    XCTAssertTrue(topControls.waitForExistence(timeout: 8))
    XCTAssertTrue(showFullscreen.waitForExistence(timeout: 5))
    XCTAssertTrue(topControls.isHittable)
    let restored = surface.frame
    XCTAssertEqual(restored.minY, original.minY, accuracy: 2)
    XCTAssertEqual(restored.size.width, original.size.width, accuracy: 3)
    XCTAssertEqual(restored.size.height, original.size.height, accuracy: 3)
    let metrics = XCTAttachment(string: "normal=\(original), expanded=\(expanded), restored=\(restored)")
    metrics.name = "duo-inline-\(mode)-geometry"
    metrics.lifetime = .keepAlways
    add(metrics)
  }
}

extension MobileSmokeTests {
  func testNonDuoOmitsToolbarSettingsWithRestoredPreferences() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone,
          let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"],
          model != "iPhone19,4" else { throw XCTSkip("Requires an ordinary iPhone simulator") }
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    let restored = ["-duoBarPlacement", "top", "-duoPlaybackBarPlacement", "top", "-duoOtherBarPlacement", "top", "-appearance", "light"]
    app.launchArguments = ["--qa-ui"] + restored
    app.launch()
    let account = app.buttons["我的"].firstMatch
    XCTAssertTrue(account.waitForExistence(timeout: 12))
    account.tap()
    let settings = app.buttons["设置"].firstMatch
    for _ in 0..<8 where !settings.isHittable { app.swipeUp() }
    settings.tap()
    XCTAssertTrue(app.switches["界面动画"].firstMatch.waitForExistence(timeout: 8))
    for key in ["duo-playback-bar-placement", "duo-other-bar-placement"] {
      XCTAssertFalse(app.descendants(matching: .any)[key].firstMatch.exists)
    }
    attach("ordinary-iphone-appearance-settings", app: app)

    app.terminate()
    app.launchArguments = ["--qa-fixture", "r1-color-check.mp4"] + restored
    app.launch()
    let tools = app.buttons["player-tools"]
    XCTAssertTrue(tools.waitForExistence(timeout: 12))
    tools.tap()
    let row = app.buttons["弹幕设置"]
    XCTAssertTrue(row.waitForExistence(timeout: 6))
    XCTAssertFalse(app.switches["seat-video-reflection-toggle"].firstMatch.exists)
    attach("ordinary-iphone-player-settings", app: app)
    let raster = try DuoPanePixels(row)
    var neutral = 0, tinted = 0
    for i in stride(from: 0, to: raster.rgba.count, by: 4) {
      let channels = raster.rgba[i..<i + 3]
      let low = Int(channels.min()!), high = Int(channels.max()!)
      if high < 140 && high - low < 20 { neutral += 1 }
      if low < 170 && high - low > 45 { tinted += 1 }
    }
    XCTAssertGreaterThan(neutral, 20)
    XCTAssertLessThan(tinted, max(4, neutral / 8), "Expected standard dark list text; neutral=\(neutral), tinted=\(tinted)")
  }
}

extension MobileSmokeTests {
  private func attachToolScreen(_ name: String) {
    let evidence = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    evidence.name = name
    evidence.lifetime = .keepAlways
    add(evidence)
  }

  func testPortraitPlaybackOptionsCombineQualityDanmakuSpeedAndDetails() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Phone portrait playback menu") }
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", "r1-color-check.mp4", "-autoPlay", "NO", "-appearance", "light",
                           "-duoPlaybackBarPlacement", "top"]
    if isDuoDevice { app.launchArguments.append("--qa-duo-observe") }
    app.launch()

    let options = app.buttons["player-inline-options"]
    XCTAssertTrue(options.waitForExistence(timeout: 15) && options.isHittable)
    if isDuoDevice {
      let reading = duoReadout(in: app)
      let page = try XCTUnwrap(reading["size"]).split(separator: "x").compactMap { Int($0) }
      XCTAssertEqual(page.count, 2)
      XCTAssertGreaterThan(page.last ?? 0, page.first ?? 0)
      let native = XCTAttachment(string: "nativeDisplay=\(reading["nativeDisplay"] ?? "") nativeHinge=\(reading["nativeHinge"] ?? "") pageSize=\(reading["size"] ?? "")")
      native.name = "portrait-native-posture"
      native.lifetime = .keepAlways
      add(native)
    }
    let more = app.buttons["player-tools"]
    XCTAssertTrue(more.isHittable)
    for id in ["player-quality", "player-danmaku-toggle", "player-speed", "player-playback-details"] {
      XCTAssertFalse(app.buttons[id].exists, id)
    }

    options.tap()
    let quality = app.buttons["player-inline-option-quality"]
    let danmaku = app.buttons["player-inline-option-danmaku"]
    let speed = app.buttons["player-inline-option-speed"]
    let details = app.buttons["player-playback-details"]
    XCTAssertTrue(quality.waitForExistence(timeout: 5))
    let items = [quality, danmaku, speed, details]
    for item in items { XCTAssertTrue(item.isHittable) }
    XCTAssertEqual(items.map(\.label), ["清晰度", "弹幕", "倍速", "播放详情"])
    attachSeatScreen("portrait-inline-four-playback-options", app: app)

    quality.tap()
    let unavailable = app.buttons["暂无可切换的清晰度"]
    XCTAssertTrue(unavailable.waitForExistence(timeout: 5))
    XCTAssertFalse(unavailable.isEnabled)
    app.buttons["清晰度"].tap()
    XCTAssertTrue(danmaku.waitForExistence(timeout: 5))
    danmaku.tap()
    let enabled = app.buttons["开启弹幕"], disabled = app.buttons["关闭弹幕"]
    XCTAssertTrue(enabled.waitForExistence(timeout: 5))
    XCTAssertNotEqual(enabled.isSelected, disabled.isSelected)
    let wasEnabled = enabled.isSelected
    let toggle = wasEnabled ? disabled : enabled
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    toggle.tap()
    options.tap()
    XCTAssertTrue(danmaku.waitForExistence(timeout: 5))
    XCTAssertEqual(danmaku.label, "弹幕")
    danmaku.tap()
    XCTAssertTrue(toggle.waitForExistence(timeout: 5) && toggle.isSelected)
    (wasEnabled ? enabled : disabled).tap()

    options.tap()
    speed.tap()
    app.buttons["1.5×"].tap()
    options.tap()
    XCTAssertTrue(speed.waitForExistence(timeout: 5))
    XCTAssertEqual(speed.label, "倍速")
    speed.tap()
    let chosen = app.buttons["1.5×"]
    XCTAssertTrue(chosen.waitForExistence(timeout: 5) && chosen.isSelected)
    app.buttons["倍速"].tap()
    details.tap()
    XCTAssertTrue(app.navigationBars["播放详情"].waitForExistence(timeout: 5))
    app.buttons["完成"].tap()
    XCTAssertTrue(options.waitForExistence(timeout: 5))
  }

  func testLivePortraitPlaybackMenuSwitchesQuality() throws {
    guard ProcessInfo.processInfo.environment["BILI_IOS_LIVE_TEST"] == "1" else {
      throw XCTSkip("Read-only online quality-switch test")
    }
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["--qa-video", "BV1JpyazXEUD", "--qa-from-start", "-autoPlay", "YES",
                           "-duoPlaybackBarPlacement", "top"]
    app.launch()
    openPlaybackDetails(in: app)
    XCTAssertTrue(waitForValue("rendered-frame-status", "是", app: app, timeout: 60))
    app.buttons["完成"].tap()

    let options = app.buttons["player-inline-options"]
    let quality = app.buttons["player-inline-option-quality"]
    options.tap()
    XCTAssertTrue(quality.waitForExistence(timeout: 5))
    XCTAssertEqual(quality.label, "清晰度")
    attachSeatScreen("online-inline-four-options", app: app)
    quality.tap()
    let regular = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "360P")).firstMatch
    XCTAssertTrue(regular.waitForExistence(timeout: 5))
    let resolution = regular.isSelected ? "480" : "360"
    let target = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", resolution + "P")).firstMatch
    XCTAssertTrue(target.waitForExistence(timeout: 5))
    XCTAssertTrue(target.label.contains(resolution))
    attachSeatScreen("portrait-available-video-qualities", app: app)
    target.tap()
    options.tap()
    XCTAssertTrue(quality.waitForExistence(timeout: 5))
    XCTAssertEqual(quality.label, "清晰度")
    quality.tap()
    let switched = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      target.exists && target.isSelected
    }, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [switched], timeout: 20), .completed)
  }

  private func orientInlinePlayerToLandscape(in app: XCUIApplication) {
    // XCTest can report the inner display's upright native frame even when the
    // app is visibly landscape. Use the playback page's measured size on Duo.
    func wide() -> Bool {
      if !isDuoDevice { return app.frame.width > app.frame.height }
      let size = duoReadout(in: app)["size"]?.split(separator: "x").compactMap { Int($0) } ?? []
      return size.count == 2 && size[0] > size[1] && size[1] > 100
    }
    if wide() { return }
    for orientation: UIDeviceOrientation in [.landscapeLeft, .portrait, .landscapeRight] {
      XCUIDevice.shared.orientation = orientation
      let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in wide() }, object: nil)
      if XCTWaiter.wait(for: [ready], timeout: 4) == .completed { return }
    }
    XCTFail("Could not rotate the active display to landscape: \(duoReadout(in: app))")
  }

  func testDuoLandscapePlaybackMenuWithTopAndSideBars() throws {
    guard isDuoDevice else { throw XCTSkip("Requires a Duo") }
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    for placement in ["top", "side"] {
      app.launchArguments = ["--qa-fixture", "r1-color-check.mp4", "--qa-duo-observe",
                             "-autoPlay", "NO", "-duoPlaybackBarPlacement", placement]
      app.launch()
      orientInlinePlayerToLandscape(in: app)
      let options = app.buttons["player-inline-options"]
      XCTAssertTrue(options.waitForExistence(timeout: 12) && options.isHittable, placement)
      let picture = app.descendants(matching: .any)["video-player"].firstMatch
      let information = app.scrollViews["player-information"]
      XCTAssertLessThanOrEqual(picture.frame.maxX, information.frame.minX + 1)
      XCTAssertEqual(app.buttons.matching(identifier: "player-inline-options").count, 1)
      for id in ["player-quality", "player-danmaku-toggle", "player-speed", "player-playback-details"] {
        XCTAssertFalse(app.buttons[id].exists, "\(placement): \(id) is duplicated outside the menu")
      }
      let reading = duoReadout(in: app)
      let evidence = XCTAttachment(string: "placement=\(placement) nativeDisplay=\(reading["nativeDisplay"] ?? "") nativeHinge=\(reading["nativeHinge"] ?? "") pageSize=\(reading["size"] ?? "") film=\(picture.frame) information=\(information.frame)")
      evidence.name = placement + "-native-posture"
      evidence.lifetime = .keepAlways
      add(evidence)
      options.tap()
      for (id, title) in [("player-inline-option-quality", "清晰度"), ("player-inline-option-danmaku", "弹幕"),
                          ("player-inline-option-speed", "倍速"), ("player-playback-details", "播放详情")] {
        let item = app.buttons[id]
        XCTAssertTrue(item.waitForExistence(timeout: 5) && item.isHittable, "\(placement): \(id)")
        XCTAssertEqual(item.label, title)
      }
      attachSeatScreen("landscape-\(placement)-four-playback-options", app: app)
      app.buttons["player-inline-option-speed"].tap()
      XCTAssertTrue(app.buttons["1.25×"].waitForExistence(timeout: 5))
      app.buttons["1.25×"].tap()
      options.tap()
      let speed = app.buttons["player-inline-option-speed"]
      XCTAssertTrue(speed.waitForExistence(timeout: 5))
      XCTAssertEqual(speed.label, "倍速")
      speed.tap()
      let chosen = app.buttons["1.25×"]
      XCTAssertTrue(chosen.waitForExistence(timeout: 5) && chosen.isSelected)
      app.buttons["倍速"].tap()
      app.buttons["player-playback-details"].tap()
      XCTAssertTrue(app.navigationBars["播放详情"].waitForExistence(timeout: 5))
      app.buttons["完成"].tap()
      XCTAssertTrue(options.isHittable)
      app.terminate()
    }
  }

  func testInlinePlaybackToolRowSeparatesPlaybackAndViewActions() {
    XCUIDevice.shared.orientation = .portrait
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-fixture", "gesture.mp4", "-appearance", "light", "-autoPlay", "NO"]
    if isDuoDevice { app.launchArguments.append("--qa-duo-observe") }
    app.launch()
    XCTAssertTrue(app.descendants(matching: .any)["video-player"].firstMatch.waitForExistence(timeout: 12))
    orientInlinePlayerToLandscape(in: app)
    let back = app.buttons["player-fullscreen-back"]
    if back.waitForExistence(timeout: 3) { back.tap() }
    let dock = app.descendants(matching: .any)["player-inline-bottom-controls"].firstMatch
    XCTAssertTrue(dock.waitForExistence(timeout: 10))
    let progress = app.sliders["player-progress"]
    let details = app.scrollViews["player-information"]
    let ids = isDuoDevice ? ["player-play-pause", "player-tools", "player-fullscreen-toggle"]
      : ["player-play-pause", "player-quality", "player-danmaku-toggle",
               "player-speed", "player-tools", "player-fullscreen-toggle"]
    let buttons = ids.map { app.buttons[$0] }
    let gaps = zip(buttons, buttons.dropFirst()).map { $1.frame.minX - $0.frame.maxX }
    for button in buttons {
      XCTAssertTrue(button.isHittable)
      XCTAssertEqual(button.frame.midY, buttons[0].frame.midY, accuracy: 1.5)
      XCTAssertGreaterThanOrEqual(button.frame.minY, progress.frame.maxY - 1)
    }
    for index in gaps.indices {
      if index == (isDuoDevice ? 0 : 2) { XCTAssertGreaterThan(gaps[index], 44) }
      else { XCTAssertEqual(gaps[index], 4, accuracy: 1.5) }
    }
    XCTAssertLessThanOrEqual(dock.frame.maxX, details.frame.minX + 1)
    let evidence = XCTAttachment(string: "buttons=\(ids) frames=\(buttons.map(\.frame)) progress=\(progress.frame) dock=\(dock.frame)")
    evidence.name = "inline-three-plus-three-frames"
    evidence.lifetime = .keepAlways
    add(evidence)
    attachToolScreen("inline-three-plus-three-landscape")
  }

  func testBookPlaybackToolsStayInsideTheirPanel() throws {
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui", "--qa-navigation", "--qa-duo-regions", "--qa-duo-wide-canvas",
                           "-autoPlay", "NO", "-appearance", "light"]
    app.launch()
    let posture = app.buttons["qa-duo-posture"]
    XCTAssertTrue(posture.waitForExistence(timeout: 12))
    posture.tap()
    let book = app.buttons["qa-posture-book"]
    XCTAssertTrue(book.waitForExistence(timeout: 5))
    book.tap()
    let back = app.buttons["player-fullscreen-back"]
    if back.isHittable { back.tap() }
    let dock = app.descendants(matching: .any)["player-inline-bottom-controls"].firstMatch
    XCTAssertTrue(dock.waitForExistence(timeout: 8))
    let panel = app.scrollViews["player-information"]
    let toggle = app.buttons["player-fullscreen-toggle"]
    XCTAssertLessThanOrEqual(toggle.frame.maxX, dock.frame.maxX + 1)
    XCTAssertLessThanOrEqual(dock.frame.maxX, panel.frame.minX + 1)
    let edge = panel.frame.minX - toggle.frame.maxX
    XCTAssertGreaterThanOrEqual(edge, -0.5)
    XCTAssertLessThan(edge, 22, "全屏按钮应靠近当前视频叶片的右边")
    let inlineIDs = isDuoDevice ? ["player-play-pause", "player-tools", "player-fullscreen-toggle"]
      : ["player-play-pause", "player-quality", "player-danmaku-toggle", "player-speed", "player-tools", "player-fullscreen-toggle"]
    let inlineFrames = inlineIDs.map { app.buttons[$0].frame }
    for id in inlineIDs { XCTAssertTrue(app.buttons[id].isHittable, id) }
    let geometry = XCTAttachment(string: "dock=\(dock.frame) full=\(toggle.frame) information=\(panel.frame) margin=\(edge) tools=\(inlineFrames)")
    geometry.name = "book-detail-toolbar-edge"
    geometry.lifetime = .keepAlways
    add(geometry)
    attachToolScreen("book-landscape-detail-three-plus-three")

    toggle.tap()
    XCTAssertTrue(back.waitForExistence(timeout: 8))
    let raw = try XCTUnwrap((posture.value as? String)?.split(separator: " ").first { $0.hasPrefix("canvas=") })
    let values = raw.dropFirst("canvas=".count).split(separator: ",").compactMap { Double($0) }
    XCTAssertEqual(values.count, 4)
    guard values.count == 4 else { return }
    let tools = ["player-quality", "player-danmaku-toggle", "player-speed", "player-tools", "player-open-comments", "player-fullscreen-toggle"]
    let viewport = app.descendants(matching: .any)["player-viewport"].firstMatch.frame
    let crease = viewport.minX + viewport.width * 0.48
    if app.sliders["player-progress"].frame.midX < crease {
      app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
        dx: viewport.minX + viewport.width * 0.75 - app.frame.minX, dy: viewport.minY + viewport.height * 0.32 - app.frame.minY)).tap()
    }
    let snapshot = "probe=\(raw) screen=\(app.frame) viewport=\(viewport) tools=\(tools.map { app.buttons[$0].frame }) timeline=\(app.sliders["player-progress"].frame)"
    print("book-fullscreen-geometry \(snapshot)")
    let evidence = XCTAttachment(string: snapshot)
    evidence.name = "book-fullscreen-tool-frames"
    evidence.lifetime = .keepAlways
    add(evidence)
    attachToolScreen("book-fullscreen-tools-on-control-panel")
    for id in tools {
      let button = app.buttons[id]
      XCTAssertTrue(button.isHittable, id)
      XCTAssertGreaterThanOrEqual(button.frame.minX, crease - 1, id)
      XCTAssertLessThanOrEqual(button.frame.maxX, viewport.maxX + 1, id)
    }
    XCTAssertGreaterThan(app.buttons["player-tools"].frame.minX - app.buttons["player-speed"].frame.maxX, 44)

    app.buttons["player-open-comments"].tap()
    XCTAssertTrue(app.buttons["player-close-information"].waitForExistence(timeout: 5))
    let rightPanel = app.scrollViews["player-information"]
    let leftToolbar = app.descendants(matching: .any)["player-information-tools"].firstMatch
    XCTAssertTrue(leftToolbar.exists)
    XCTAssertLessThanOrEqual(leftToolbar.frame.maxX, rightPanel.frame.minX + 1)
    let commentTools = tools.filter { $0 != "player-open-comments" }
    let commentsGeometry = XCTAttachment(string: "toolbar=\(leftToolbar.frame) information=\(rightPanel.frame) tools=\(commentTools.map { app.buttons[$0].frame })")
    commentsGeometry.name = "book-fullscreen-comments-tool-frames"
    commentsGeometry.lifetime = .keepAlways
    add(commentsGeometry)
    for id in commentTools {
      XCTAssertTrue(app.buttons[id].isHittable, id)
      let frame = app.buttons[id].frame
      XCTAssertGreaterThanOrEqual(frame.minX, leftToolbar.frame.minX - 1, id)
      XCTAssertLessThanOrEqual(frame.maxX, leftToolbar.frame.maxX + 1, id)
    }
    attachToolScreen("book-fullscreen-comments-tools-on-video-panel")
  }

  func testPlaybackToolRowAdaptsGroupingToSpace() throws {
    guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("Phone fullscreen toolbar") }
    XCUIDevice.shared.orientation = .portrait
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    let args = ["--qa-ui", "--qa-navigation", "-autoPlay", "NO"]
    func openFullscreen(_ extra: [String] = []) {
      app.launchArguments = args + extra
      app.launch()
      let expand = app.buttons["player-fullscreen-toggle"]
      XCTAssertTrue(expand.waitForExistence(timeout: 12))
      expand.tap()
      XCTAssertTrue(app.buttons["player-touch-lock"].waitForExistence(timeout: 6))
    }
    let quality = app.buttons["player-quality"]
    let danmaku = app.buttons["player-danmaku-toggle"]
    let speed = app.buttons["player-speed"]
    let more = app.buttons["player-tools"]
    let comments = app.buttons["player-open-comments"]
    let fullscreen = app.buttons["player-fullscreen-toggle"]
    openFullscreen()
    XCUIDevice.shared.orientation = .landscapeLeft
    let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      app.frame.width > app.frame.height && fullscreen.frame.maxX > app.frame.midX
    }, object: app)
    XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 8), .completed)
    let buttons = [quality, danmaku, speed, more, comments, fullscreen]
    for (index, button) in buttons.enumerated() {
      XCTAssertTrue(button.isHittable)
      XCTAssertGreaterThanOrEqual(button.frame.width, 43.5)
      XCTAssertEqual(button.frame.midY, quality.frame.midY, accuracy: 1.5)
      if index > 0 {
        let gap = button.frame.minX - buttons[index - 1].frame.maxX
        if index == 3 { XCTAssertGreaterThan(gap, 44) }
        else { XCTAssertEqual(gap, 4, accuracy: 1.5) }
      }
    }
    XCTAssertFalse((quality.value as? String ?? "").isEmpty)
    let wide = XCTAttachment(string: "screen=\(app.frame) viewport=\(app.descendants(matching: .any)["player-viewport"].firstMatch.frame) tools=\(buttons.map(\.frame))")
    wide.name = "ordinary-fullscreen-tool-frames"
    wide.lifetime = .keepAlways
    add(wide)
    attachToolScreen("playback-tools-wide-groups")
    XCUIDevice.shared.orientation = .portrait
    openFullscreen(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    XCTAssertTrue(quality.isHittable)
    XCTAssertEqual(more.frame.minX - speed.frame.maxX, 4, accuracy: 1.5)
    if !fullscreen.isHittable { speed.swipeLeft() }
    XCTAssertTrue(fullscreen.isHittable)
    XCTAssertGreaterThanOrEqual(fullscreen.frame.width, 43.5)
    attachToolScreen("playback-tools-compact-large-text")
  }
}

extension MobileSmokeTests {
  func testDuoCommentGalleryUsesPlaybackToolbarPlacement() throws {
    try exerciseDuoGallery(fromPlayback: true)
  }

  func testDuoMessageGalleryUsesOtherToolbarPlacement() throws {
    try exerciseDuoGallery(fromPlayback: false)
  }

  func testDuoFoldedPortraitCommentGalleryFollowsPlaybackPlacement() throws {
    try exerciseDuoGallery(fromPlayback: true, foldedPortrait: true)
  }

  private func exerciseDuoGallery(fromPlayback: Bool, foldedPortrait: Bool = false) throws {
    guard isDuoDevice else { throw XCTSkip("Duo toolbar placement") }
    XCUIDevice.shared.orientation = foldedPortrait ? .portrait : .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = XCUIApplication()
    for placement in ["side", "top"] {
      let opposite = placement == "top" ? "side" : "top"
      app.launchArguments = [
        "--qa-ui", "-duoPlaybackBarPlacement", fromPlayback ? placement : opposite,
        "-duoOtherBarPlacement", fromPlayback ? opposite : placement,
      ] + (fromPlayback ? ["--qa-navigation", "--qa-reply-links", "--qa-duo-observe"] : [])
      app.launch()
      let window = app.windows.firstMatch
      let oriented = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
        guard window.exists else { return false }
        let bounds = window.frame
        return min(bounds.width, bounds.height) > 100 &&
          (foldedPortrait ? bounds.height > bounds.width : bounds.width > bounds.height)
      }, object: nil)
      XCTAssertEqual(XCTWaiter.wait(for: [oriented], timeout: 10), .completed,
                     "The Duo's active display must reach the requested orientation")
      let photo: XCUIElement
      if fromPlayback {
        let info = app.scrollViews["player-information"]
        XCTAssertTrue(info.waitForExistence(timeout: 12))
        if foldedPortrait {
          XCTAssertTrue(app.buttons["qa-duo-posture"].waitForExistence(timeout: 5))
          let reading = duoReadout(in: app)
          guard reading["nativeHinge"] == "closed" else { throw XCTSkip("Close the Duo to test its outer display") }
          XCTAssertEqual(reading["nativeDisplay"], "1398x2034")
        }
        let comments = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "评论 ")).firstMatch
        revealIPadElement(comments, scroll: info)
        comments.tap()
        photo = app.buttons["查看评论图片 1"].firstMatch
        for _ in 0..<8 where !photo.isHittable {
          // Avoid the editable comment field in the middle of the player pane.
          let start = info.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.82))
          let end = info.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.27))
          start.press(forDuration: 0.05, thenDragTo: end)
        }
      } else {
        let inbox = app.buttons["消息"].firstMatch
        XCTAssertTrue(inbox.waitForExistence(timeout: 12))
        inbox.tap()
        let chat = app.buttons["conversation-1:12"]
        XCTAssertTrue(chat.waitForExistence(timeout: 8))
        chat.tap()
        photo = app.buttons["查看消息图片"].firstMatch
      }
      XCTAssertTrue(photo.waitForExistence(timeout: 8) && photo.isHittable)
      photo.tap()
      let done = app.buttons["gallery-done"]
      XCTAssertTrue(done.waitForExistence(timeout: 8) && done.isHittable)
      let share = app.buttons["gallery-share"]
      let hasShare = share.waitForExistence(timeout: 5)
      let bounds = window.frame
      XCTAssertEqual(bounds.height > bounds.width, foldedPortrait)
      let closeFrame = done.frame
      let shareFrame = hasShare ? share.frame : CGRect.null
      let source = foldedPortrait ? "folded-portrait-comment" : (fromPlayback ? "comment" : "message")
      let evidence = XCTAttachment(string: "window=\(bounds) close=\(closeFrame) share=\(shareFrame)")
      evidence.name = "gallery-\(source)-\(placement)-controls"
      evidence.lifetime = .keepAlways
      add(evidence)
      attachSeatScreen("gallery-\(source)-\(placement)", app: app)
      if placement == "side" {
        let distanceToRailEdge = foldedPortrait ? bounds.maxX - closeFrame.midX
          : min(bounds.maxX - closeFrame.midX, closeFrame.midX - bounds.minX)
        XCTAssertLessThan(distanceToRailEdge, 84, "Close must be on the active display's side rail")
      }
      XCTAssertTrue(hasShare && share.isHittable, "The loaded image must have a share action")
      XCTAssertFalse(closeFrame.intersection(shareFrame).width > 1 && closeFrame.intersection(shareFrame).height > 1)
      if placement == "side" {
        XCTAssertEqual(closeFrame.midX, shareFrame.midX, accuracy: 14)
        XCTAssertGreaterThan(abs(closeFrame.midY - shareFrame.midY), 20)
      } else {
        XCTAssertEqual(closeFrame.midY, shareFrame.midY, accuracy: 10)
        XCTAssertLessThan(closeFrame.midY, bounds.minY + bounds.height * 0.30)
        XCTAssertGreaterThan(abs(closeFrame.midX - shareFrame.midX), 20)
      }
      if foldedPortrait && placement == "top" {
        share.tap()
        let systemAction = app.descendants(matching: .any).matching(NSPredicate(
          format: "identifier IN %@ OR label IN %@",
          ["com.apple.UIKit.activity.CopyToPasteboard", "com.apple.UIKit.activity.SaveToCameraRoll"],
          ["复制", "拷贝", "存储图像", "保存图像", "隔空投送", "Copy", "Save Image", "AirDrop"]
        )).firstMatch
        XCTAssertTrue(systemAction.waitForExistence(timeout: 8), app.debugDescription)
        attachSeatScreen("gallery-system-share", app: app)
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["关闭", "取消", "Close", "Cancel"])).firstMatch
        if cancel.exists && cancel.isHittable {
          cancel.tap()
        } else {
          // The compact activity palette closes when its backdrop is tapped.
          window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.30)).tap()
        }
        XCTAssertTrue(systemAction.waitForNonExistence(timeout: 5))
        XCTAssertTrue(done.waitForExistence(timeout: 5) && done.isHittable && share.isHittable)
      }
      done.tap()
      XCTAssertTrue(done.waitForNonExistence(timeout: 5))
      XCTAssertTrue(photo.isHittable, "Dismissing the gallery must return to the original picture")
      app.terminate()
    }
  }

  func testNativeSearchCanDismissKeyboardAndKeepQuery() {
    let app = XCUIApplication()
    app.launchArguments = ["--qa-ui"]
    app.launch()
    app.buttons["首页"].tap()
    app.buttons["home-search"].tap()
    let field = app.searchFields.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 6))
    field.tap()
    field.typeText("SwiftUI")
    let button = app.buttons["search-dismiss-keyboard"]
    XCTAssertTrue(button.waitForExistence(timeout: 5), app.debugDescription)
    XCTAssertTrue(button.isHittable)
    attach("search-with-keyboard-dismiss", app: app)
    button.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
    XCTAssertEqual(field.value as? String, "SwiftUI")
    field.tap()
    field.typeText("\n")
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
  }
}
