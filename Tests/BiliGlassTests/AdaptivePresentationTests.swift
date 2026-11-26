import Foundation
import Testing
@testable import BiliGlass

struct AdaptivePresentationTests {
  @MainActor @Test func pinchSuppressesOnlyTheTrailingCardTap() {
    let guardTaps = FeedPinchTapGuard()
    let begin = ContinuousClock.now
    #expect(guardTaps.allowsTap(isPinching: false, at: begin))
    guardTaps.notePinch(at: begin)
    let release = begin.advanced(by: .seconds(2))
    #expect(!guardTaps.allowsTap(isPinching: true, at: release))
    guardTaps.notePinch(at: release)
    #expect(!guardTaps.allowsTap(isPinching: false, at: release.advanced(by: .milliseconds(299))))
    #expect(guardTaps.allowsTap(isPinching: false, at: release.advanced(by: .milliseconds(300))))
  }

  @Test func seatComposerKeepsFullPictureAboveEditorAndOutsideFloatingKeyboard() {
    let pane = CGRect(x: 8, y: 10, width: 320, height: 250)
    let wide = CGRect(x: 8, y: 45, width: 320, height: 180)
    #expect(SeatConsoleGeometry.picture(wide, in: pane, aboveEditorAt: 240) == wide)
    #expect(SeatConsoleGeometry.picture(wide, in: pane, aboveEditorAt: 200) ==
            CGRect(x: 8, y: 20, width: 320, height: 180))
    let portrait = CGRect(x: 100.5, y: 15, width: 135, height: 240)
    #expect(SeatConsoleGeometry.picture(portrait, in: pane, aboveEditorAt: 170) ==
            CGRect(x: 123, y: 10, width: 90, height: 160))
    let keyboard = CGRect(x: 30, y: 0, width: 150, height: 65)
    let band = SeatConsoleGeometry.editingPanes(in: pane, keyboard: keyboard)[0]
    #expect(band == CGRect(x: 8, y: 65, width: 320, height: 195))
    let fitted = SeatConsoleGeometry.picture(wide, in: band, aboveEditorAt: 205)
    #expect(fitted.minY == 65 && fitted.maxY == 205 && fitted.midX == wide.midX)
    #expect(abs(fitted.width / fitted.height - 16.0 / 9) < 0.0001)
    let docked = CGRect(x: 0, y: 216, width: 400, height: 350)
    #expect(SeatConsoleGeometry.editingPanes(in: pane, keyboard: docked)[0].maxY == 216)
    let widePane = CGRect(x: 0, y: 0, width: 669, height: 455)
    let floating = CGRect(x: 0, y: 0, width: 270, height: 455)
    let side = SeatConsoleGeometry.editingPanes(in: widePane, keyboard: floating)
    #expect(side == [CGRect(x: 270, y: 0, width: 399, height: 455)])
    let shifted = SeatConsoleGeometry.picture(wide, in: side[0], aboveEditorAt: 355)
    #expect(shifted.minX == 270 && shifted.width == 320 && shifted.height == 180)
  }

  @Test func duoToolbarPlacementMigrationPreservesIndependentChoices() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let playback = DuoBarPage.playback.rawValue, other = DuoBarPage.other.rawValue
    for legacy in ["side", "top"] {
      defaults.removePersistentDomain(forName: suite)
      defaults.set(legacy, forKey: "duoBarPlacement")
      DuoBarPage.migrateLegacyPlacement(in: defaults)
      #expect(defaults.string(forKey: playback) == legacy)
      #expect(defaults.string(forKey: other) == legacy)
      let alternative = legacy == "side" ? "top" : "side"
      defaults.set(alternative, forKey: playback)
      defaults.removeObject(forKey: other)
      DuoBarPage.migrateLegacyPlacement(in: defaults)
      #expect(defaults.string(forKey: playback) == alternative)
      #expect(defaults.string(forKey: other) == legacy)
      defaults.set(alternative, forKey: other)
      DuoBarPage.migrateLegacyPlacement(in: defaults)
      #expect(defaults.string(forKey: other) == alternative)
    }
    defaults.removePersistentDomain(forName: suite)
    DuoBarPage.migrateLegacyPlacement(in: defaults)
    #expect(defaults.object(forKey: playback) == nil && defaults.object(forKey: other) == nil)
  }

  @Test func mixedRowsPackEveryColumnInRecommendationOrder() {
    for columns in 1...12 {
      for count in [0, 1, 10, 11, 12, 23, 41, 1000] {
        let rows = AdaptiveFeedLayout.rows(itemCount: count, columns: columns, featured: true)
        let slots = rows.flatMap(\.slots)
        #expect(slots.map(\.index) == Array(0..<count))
        let oneColumn = AdaptiveFeedLayout.rows(itemCount: count, columns: 1, featured: true)
        #expect(slots.filter(\.featured).map(\.index) == oneColumn.flatMap(\.slots).filter(\.featured).map(\.index))
        #expect(rows.dropLast().allSatisfy { $0.slots.reduce(0) { $0 + $1.span } == columns })
        #expect(slots.allSatisfy { $0.featured ? (1...2).contains($0.span) : $0.span == 1 })
        #expect(rows.allSatisfy { $0.start == $0.slots.first?.index && $0.count == $0.slots.count })
      }
    }
    // Even baseline widths can always fit a full two-cell feature.
    for columns in [2, 4, 6, 8, 10, 12] {
      let rows = AdaptiveFeedLayout.rows(itemCount: 1000, columns: columns, featured: true)
      #expect(rows.flatMap(\.slots).filter(\.featured).allSatisfy { $0.span == 2 })
    }
    let plain = AdaptiveFeedLayout.rows(itemCount: 30, columns: 4, featured: false).flatMap(\.slots)
    #expect(plain.allSatisfy { !$0.featured && $0.span == 1 })
  }

  @Test func featureGroupsAreSparseVariedAndStablePerRecommendationBatch() {
    func indices(_ batch: String) -> [Int] {
      AdaptiveFeedLayout.rows(itemCount: 10_000, columns: 4, featured: true, batch: batch)
        .flatMap(\.slots).filter(\.featured).map(\.index)
    }
    let a = indices("BV1xx411c7mD")
    let b = indices("BV1yy411c7mD2")
    #expect(a != b && a == indices("BV1xx411c7mD"))
    #expect((200...450).contains(a.count))
    let gaps = zip(a, a.dropFirst()).map { $1 - $0 - 1 }
    #expect(gaps.contains(0) && gaps.contains(2))
    #expect(Set(gaps.filter { $0 >= 24 }).count >= 8)
    #expect(zip(gaps, gaps.dropFirst()).allSatisfy { $0 >= 24 || $1 >= 24 })
    // The fixture begins with regular cards, a pair, then a full stretch of regular cards.
    #expect(Array(a.prefix(3)) == [16, 17, 54])
  }

  @Test func pageAppendLeavesEveryPreviouslyPlacedTileInItsSlot() {
    for columns in 1...12 {
      let before = AdaptiveFeedLayout.rows(itemCount: 20, columns: columns, featured: true)
      let after = AdaptiveFeedLayout.rows(itemCount: 40, columns: columns, featured: true)
      for (old, new) in zip(before, after) {
        #expect(old.start == new.start && old.slots == Array(new.slots.prefix(old.count)))
      }
    }
  }

  @Test func pinchDirectionAndHysteresis() {
    let compact = AdaptiveFeedLayout.pinchWidth(start: 220, magnification: 0.6)
    let expanded = AdaptiveFeedLayout.pinchWidth(start: 220, magnification: 1.5)
    #expect(compact < 220 && expanded > 220)
    #expect(AdaptiveFeedLayout.columns(width: 600, target: compact, accessibility: false)
      > AdaptiveFeedLayout.columns(width: 600, target: expanded, accessibility: false))
    #expect(AdaptiveFeedLayout.columns(width: 600, target: compact, accessibility: true) == 1)
    #expect(AdaptiveFeedLayout.columns(width: 500, target: 160, accessibility: false, previous: 3) == 3)
    #expect(AdaptiveFeedLayout.migratedWidth(columns: 1) > AdaptiveFeedLayout.migratedWidth(columns: 2))
    #expect(AdaptiveFeedLayout.migratedWidth(columns: 0) == 0)
  }

  @Test func physicalSeamsOverrideWindowAspect() {
    let size = CGSize(width: 740, height: 640)
    let book = PlayerRegionGeometry(size: size, aspect: 1.78, largeText: false,
                                   divisions: [CGRect(x: 322, y: 0, width: 0, height: 640)])
    #expect(book.video.maxX == 322 && book.information.minX == 322)
    let seat = PlayerRegionGeometry(size: size, aspect: 1.78, largeText: false,
                                   divisions: [CGRect(x: 0, y: 290, width: 740, height: 9)])
    #expect(seat.video.maxY == 290 && seat.information.minY == 299)
    let obstacle = CGRect(x: 0, y: 0, width: 40, height: 100)
    let flat = PlayerRegionGeometry(size: size, aspect: 1.78, largeText: false, occlusions: [obstacle])
    #expect(!flat.video.intersects(obstacle.insetBy(dx: 0.01, dy: 0.01)))
    let portrait = PlayerRegionGeometry(size: CGSize(width: 400, height: 840), aspect: 2, largeText: false)
    #expect(portrait.video.height == 200 && portrait.information.minY == 200)
    let tent = PlayerRegionGeometry(size: CGSize(width: 840, height: 380), aspect: 2, largeText: false)
    #expect(tent.information.width == 840)
  }
  @Test func inlinePlayerUsesMoreRoomAndKeepsDetailsReadable() {
    let flat = PlayerRegionGeometry(size: CGSize(width: 1024, height: 620), aspect: 16 / 9, largeText: false)
    #expect(flat.video.width >= 620 && flat.information.width >= 300)
    let phone = PlayerRegionGeometry(size: CGSize(width: 380, height: 720), aspect: 9 / 16, largeText: false)
    #expect(phone.information.height > phone.video.height && phone.information.height >= 400)
    let tallText = PlayerRegionGeometry(size: CGSize(width: 380, height: 720), aspect: 9 / 16, largeText: true)
    #expect(tallText.information.height > tallText.video.height)
  }

  @Test func stackedPortraitClipReservesDetailsWithoutShrinkingFoldPanes() {
    let ratio: CGFloat = 9 / 16
    for size in [CGSize(width: 380, height: 720), CGSize(width: 466, height: 620)] {
      for large in [false, true] {
        let layout = PlayerRegionGeometry(size: size, aspect: ratio, largeText: large)
        #expect(layout.usesStackedPortraitControls)
        #expect(layout.video.width == size.width && layout.video.height >= 100)
        #expect(layout.video.height <= size.height * (large ? 0.30 : 0.44) + 0.001)
        #expect(layout.video.maxY == layout.information.minY && layout.information.maxY == size.height)
      }
      let horizontal = PlayerRegionGeometry(size: size, aspect: 16 / 9, largeText: false)
      #expect(!horizontal.usesStackedPortraitControls && horizontal.video.height == size.width * 9 / 16)
      let fold = CGRect(x: 0, y: size.height / 2, width: size.width, height: 6)
      let seat = PlayerRegionGeometry(size: size, aspect: ratio, largeText: false, divisions: [fold])
      #expect(!seat.usesStackedPortraitControls && seat.video.maxY == fold.minY && seat.information.minY == fold.maxY)
      let seam = CGRect(x: size.width / 2, y: 0, width: 0, height: size.height)
      let book = PlayerRegionGeometry(size: size, aspect: ratio, largeText: false, divisions: [seam])
      #expect(!book.usesStackedPortraitControls && book.video.maxX == seam.minX && book.video.height == size.height)
    }
    let pad = CGSize(width: 790, height: 1080)
    let portrait = TabletPlaybackGeometry(size: pad, aspect: ratio, largeText: false)
    #expect(portrait.usesStackedPortraitControls && !portrait.sideBySide)
    #expect(abs(portrait.videoWidth / ratio - (pad.height - 32) * 0.44) < 0.001)
    let wide = TabletPlaybackGeometry(size: CGSize(width: 1170, height: 615), aspect: ratio, largeText: false)
    #expect(wide.sideBySide && !wide.usesStackedPortraitControls)
  }
  @Test func sameWindowRespondsToPostureAndUserInformationChoice() {
    let landscape = CGSize(width: 900, height: 620)
    let seam = CGRect(x: 410, y: 0, width: 0, height: 620)
    let flat = FullscreenPlayerRegions(size: landscape, divisions: [], occlusions: [], showingInformation: false)
    let book = FullscreenPlayerRegions(size: landscape, divisions: [seam], occlusions: [], showingInformation: false)
    #expect(flat.mode == .overlay && book.mode == .side)
    #expect(flat.video == book.video && flat.controls.width > book.controls.width)
    #expect(book.headerLeading.maxX <= seam.minX && book.headerTrailing.minX >= seam.maxX)
    #expect(book.information == .zero)
    let portrait = CGSize(width: 620, height: 900)
    let fold = CGRect(x: 0, y: 435, width: 620, height: 12)
    let seat = FullscreenPlayerRegions(size: portrait, divisions: [fold], occlusions: [], showingInformation: false, usesDuoSeatLayout: true)
    let comments = FullscreenPlayerRegions(size: portrait, divisions: [fold], occlusions: [],
                                          showingInformation: true, usesDuoSeatLayout: true)
    #expect(comments.mode == .lower)
    #expect(seat.mode == .portraitSeat && seat.video.maxY <= fold.minY)
    #expect(seat.controls.minY == fold.maxY && comments.tools.maxY == fold.minY)
    #expect(comments.headerLeading.maxY == comments.video.minY)
    #expect(comments.video.maxY == comments.controls.minY && comments.controls.maxY == comments.tools.minY)
    #expect(comments.information.minY == fold.maxY)
    #expect(FullscreenPlayerRegions(size: portrait, divisions: [], occlusions: [], showingInformation: false).mode == .overlay)
  }

  @Test func bookTransportFollowsTouchesAndAvailableSpaceWithoutMovingTheMovie() {
    let size = CGSize(width: 900, height: 600)
    let seam = CGRect(x: 436, y: 0, width: 8, height: 600)
    func layout(_ side: BookControlSide?, safe: CGRect? = nil, comments: Bool = false) -> FullscreenPlayerRegions {
      FullscreenPlayerRegions(size: size, divisions: [seam], occlusions: [], showingInformation: comments,
                              safeBounds: safe, bookSide: side)
    }
    let start = layout(nil)
    #expect(start.controls.minX == seam.maxX)
    #expect(start.bookSide(at: CGPoint(x: seam.midX, y: 300)) == nil)
    for point in [CGPoint(x: 180, y: 230), CGPoint(x: 760, y: 230), CGPoint(x: 210, y: 310)] {
      let side = start.bookSide(at: point)
      let swapped = layout(side)
      #expect(swapped.controls.contains(point))
      #expect(swapped.video == start.video && swapped.mediaPane == start.mediaPane)
      #expect(swapped.headerLeading == start.headerLeading && swapped.headerTrailing == start.headerTrailing)
    }
    let reversed = FullscreenPlayerRegions(size: size, divisions: [seam], occlusions: [],
                                           showingInformation: false, orientationSide: .left)
    #expect(reversed.controls.maxX == seam.minX)
    let inset = CGRect(x: 0, y: 20, width: 590, height: 560)
    #expect(layout(.right, safe: inset).controls.maxX == seam.minX)
    #expect(layout(nil, safe: inset).controls.maxX == seam.minX)
    let info = layout(.right, comments: true)
    #expect(info.controls.maxX == seam.minX && info.information.minX == seam.maxX)
    #expect(info.bookSide(at: CGPoint(x: 760, y: 230)) == nil)
    for orientation in [BookControlSide.left, .right] {
      let centered = CGRect(x: 450, y: 0, width: 0, height: 600)
      let even = FullscreenPlayerRegions(size: size, divisions: [centered], occlusions: [],
                                         showingInformation: false, orientationSide: orientation)
      #expect(even.controls.midX == (orientation == .left ? 225 : 675))
    }
  }

  @Test func seatConsoleRequiresADuoAndAnActiveHorizontalDivisionInPortrait() {
    let portrait = CGSize(width: 669, height: 951)
    let landscape = CGSize(width: 951, height: 669)
    let horizontal = CGRect(x: 0, y: 463, width: portrait.width, height: 0)
    let book = CGRect(x: 425, y: 0, width: 8, height: landscape.height)
    let wideFold = CGRect(x: 0, y: 306, width: landscape.width, height: 6)
    let camera = CGRect(x: 292, y: 0, width: 85, height: 38)
    // The outer display and the flat inner display both report no division.
    // An ordinary phone must stay in its regular player at the same window sizes.
    for size in [CGSize(width: 466, height: 678), CGSize(width: 402, height: 874), portrait] {
      for isDuo in [false, true] {
        let result = FullscreenPlayerRegions(size: size, divisions: [], occlusions: [],
                                             showingInformation: false, usesDuoSeatLayout: isDuo)
        #expect(result.mode == .overlay && result.video == CGRect(origin: .zero, size: size))
      }
    }
    let regularPhone = FullscreenPlayerRegions(size: portrait, divisions: [horizontal], occlusions: [],
                                               showingInformation: false)
    #expect(regularPhone.mode == .lower)
    let cameraOnly = FullscreenPlayerRegions(size: portrait, divisions: [], occlusions: [camera],
                                             showingInformation: false, usesDuoSeatLayout: true)
    #expect(cameraOnly.mode == .overlay)
    for (division, expected) in [(book, FullscreenControlMode.side), (wideFold, .lower)] {
      let rotated = FullscreenPlayerRegions(size: landscape, divisions: [division], occlusions: [],
                                            showingInformation: false, usesDuoSeatLayout: true)
      #expect(rotated.mode == expected)
    }
    // Unrelated or edge-only reserved rectangles do not divide the active window.
    for division in [CGRect(x: 0, y: 463, width: 48, height: 2),
                     CGRect(x: 0, y: 0, width: portrait.width, height: 0),
                     CGRect(x: 0, y: portrait.height, width: portrait.width, height: 0)] {
      let invalid = FullscreenPlayerRegions(size: portrait, divisions: [division], occlusions: [],
                                            showingInformation: false, usesDuoSeatLayout: true)
      #expect(invalid.mode == .overlay)
    }
  }

  @Test func enteringAndLeavingSeatModeFollowsChangesToTheActiveRegion() {
    let size = CGSize(width: 582, height: 831)
    let window = CGRect(origin: .zero, size: size)
    func player(_ divisions: [CGRect], comments: Bool = false) -> FullscreenPlayerRegions {
      FullscreenPlayerRegions(size: size, divisions: divisions, occlusions: [],
                              showingInformation: comments, usesDuoSeatLayout: true)
    }
    let flat = player([])
    #expect(flat.mode == .overlay && flat.video == window)
    for thickness: CGFloat in [0, 8] {
      // On entering seat posture the system can update the active region's frame.
      // Use its live position even when the line has zero thickness or is off-center.
      for y: CGFloat in [452, 401] {
        let fold = CGRect(x: 0, y: y, width: size.width, height: thickness)
        let console = player([fold])
        #expect(console.mode == .portraitSeat)
        #expect(console.video.maxY == fold.minY && console.controls.minY == fold.maxY)
        #expect(console.controls.maxY == window.maxY)
        let comments = player([fold], comments: true)
        #expect(comments.mode == .lower && comments.information.minY == fold.maxY)
        #expect(comments.controls.maxY <= fold.minY && comments.information.maxY == window.maxY)
        #expect(player([fold]) == console)
      }
      #expect(player([]) == flat)
    }
  }

  @Test func readingCommentsKeepsOneTimelineOnTheMediaSide() {
    for size in [CGSize(width: 896, height: 414), CGSize(width: 680, height: 475)] {
      let full = CGRect(origin: .zero, size: size)
      let safe = full.insetBy(dx: 32, dy: 16)
      let seam = CGRect(x: 345, y: 0, width: 2, height: full.height)
      for divisions in [[], [seam]] {
        let info = FullscreenPlayerRegions(size: size, divisions: divisions, occlusions: [],
                                           showingInformation: true, safeBounds: safe)
        #expect(info.mode == .side && info.information.minX >= info.video.maxX)
        #expect(info.headerLeading.minY == info.video.maxY && info.headerLeading.maxY == info.controls.minY)
        #expect(info.controls.maxY == info.tools.minY && info.tools.maxY == safe.maxY)
        #expect(safe.contains(info.headerLeading) && safe.contains(info.controls) && safe.contains(info.information))
        let screen = FullscreenPlayerRegions(size: size, divisions: divisions, occlusions: [],
                                             showingInformation: false, safeBounds: safe)
        #expect(screen.video == full)
        #expect(safe.contains(screen.controls) && safe.contains(screen.headerTrailing))
      }
    }
  }

  @Test func outerDisplayExpansionKeepsInlineMovieAtTop() {
    let window = CGSize(width: 466, height: 678)
    let camera = CGRect(x: 382, y: 0, width: 84, height: 82)
    let result = InlineVideoExpansion(size: window, aspect: 16 / 9)
    #expect(result.video.width == window.width)
    #expect(result.video.minY == 0 && camera.intersects(result.video))
    #expect(result.video.height == window.width * 9 / 16)
    #expect(result.information.minY == result.video.maxY && result.information.maxY == window.height)

    let portrait = InlineVideoExpansion(size: window, aspect: 9 / 16)
    #expect(portrait.video.midX == window.width / 2)
    #expect(portrait.video.minY == 0 && !camera.intersects(portrait.video))
    #expect(portrait.video.height == window.height * 0.74)
  }

  @Test func portraitFilmFitsBetweenVisibleControlsAndExpandsWhenHidden() {
    let window = CGRect(x: 0, y: 0, width: 402, height: 874)
    let safe = CGRect(x: 0, y: 62, width: 402, height: 778)
    let portrait = CGRect(x: 0, y: 80, width: 402, height: 714)
    for height: CGFloat in [44, 48, 72] {
      let open = FullscreenPlayerRegions(size: window.size, divisions: [], occlusions: [],
                                         showingInformation: false, safeBounds: safe,
                                         fittedPicture: portrait, portraitControlRowHeight: height)
      #expect(open.mode == .portrait)
      #expect(open.headerLeading.maxY == open.video.minY)
      #expect(open.video.maxY == open.controls.minY)
      #expect(open.controls.height == 3 * height && open.video.height < portrait.height)
      #expect(safe.contains(open.controls) && safe.contains(open.headerLeading))
    }
    let hidden = FullscreenPlayerRegions(size: window.size, divisions: [], occlusions: [],
                                         showingInformation: false, safeBounds: safe, fittedPicture: portrait)
    #expect(hidden.mode == .overlay && hidden.video == window)
    let comments = FullscreenPlayerRegions(size: window.size, divisions: [], occlusions: [],
                                           showingInformation: true, safeBounds: safe, fittedPicture: portrait,
                                           videoAspect: 9 / 16, portraitControlRowHeight: 48)
    #expect(comments.video.height >= 140 && comments.information.height > 400)
    #expect(comments.tools.height >= 44 && comments.tools.maxY == comments.information.minY)
    let wideFilm = CGRect(x: 0, y: 324, width: 402, height: 226)
    let unchanged = FullscreenPlayerRegions(size: window.size, divisions: [], occlusions: [],
                                            showingInformation: false, safeBounds: safe, fittedPicture: wideFilm,
                                            portraitControlRowHeight: 48)
    #expect(unchanged.mode == .overlay && unchanged.video == window)
    let seat = FullscreenPlayerRegions(size: window.size,
                                       divisions: [CGRect(x: 0, y: 430, width: 402, height: 4)], occlusions: [],
                                       showingInformation: false, fittedPicture: portrait, portraitControlRowHeight: 48, usesDuoSeatLayout: true)
    #expect(seat.mode == .portraitSeat && seat.video.maxY <= 430)
  }

  @Test func cameraInLetterboxKeepsMovieAtWindowCenter() {
    let window = CGRect(x: 0, y: 0, width: 466, height: 678)
    let camera = CGRect(x: 382, y: 0, width: 84, height: 82)
    let wide = CGRect(x: 0, y: 207.9375, width: 466, height: 262.125)
    let portrait = FullscreenPlayerRegions(size: window.size, divisions: [], occlusions: [camera],
                                          showingInformation: false, fittedPicture: wide)
    #expect(portrait.video == window)
    #expect(!portrait.controls.intersects(camera))
    let overlapping = FullscreenPlayerRegions(size: window.size, divisions: [], occlusions: [camera],
                                             showingInformation: false, fittedPicture: window)
    #expect(!overlapping.video.intersects(camera))
  }

  @Test func seatTilesFillTheAvailablePaneAndReflowAtLargerTextSizes() {
    for (width, height, accessibility, columns) in [
      (382, 335, false, 6), (669, 473, false, 6), (320, 180, false, 3),
      (382, 335, true, 3), (320, 180, true, 2), (669, 473, true, 6)
    ] {
      let pane = CGSize(width: width, height: height)
      let tiles = SeatConsoleGeometry(size: pane, accessibilityText: accessibility)
      #expect(tiles.toolColumns == columns)
      #expect(tiles.headerButtonWidth >= 44 && tiles.progressHeight >= 44 && tiles.toolHeight >= 44)
      let minimum: CGFloat = accessibility ? 88 : 76
      #expect(tiles.transportHeight >= minimum)
      let rows = 6 / tiles.toolColumns
      let occupied = tiles.headerHeight + tiles.transportHeight + tiles.progressHeight
        + CGFloat(rows) * tiles.toolHeight + CGFloat(rows + 2) * SeatConsoleGeometry.gap + 2 * SeatConsoleGeometry.inset
      #expect(occupied >= pane.height - 0.001)
      if tiles.transportHeight > minimum { #expect(abs(occupied - pane.height) < 0.001) }
    }
  }

  @Test func shortSeatPaneKeepsItsToolsScrollableBelowThePhysicalFold() {
    let size = CGSize(width: 336, height: 578)
    let fold = CGRect(x: 0, y: 404, width: size.width, height: 8)
    let layout = FullscreenPlayerRegions(size: size, divisions: [fold], occlusions: [],
                                         showingInformation: false, usesDuoSeatLayout: true)
    let pane = layout.controls
    #expect(layout.mode == .portraitSeat && pane.minY == fold.maxY && pane.maxY == size.height)
    let tiles = SeatConsoleGeometry(size: pane.size, accessibilityText: true)
    let rows = 6 / tiles.toolColumns
    let contentHeight = tiles.headerHeight + tiles.transportHeight + tiles.progressHeight
      + CGFloat(rows) * tiles.toolHeight + CGFloat(rows + 2) * SeatConsoleGeometry.gap + 2 * SeatConsoleGeometry.inset
    #expect(rows >= 2 && contentHeight > pane.height)
    #expect(tiles.progressHeight >= 44 && tiles.toolHeight >= 44)
  }

  @Test func softwareKeyboardLeavesTheWideCommentColumnUsable() throws {
    // The UI failure had a 1,170-point player width with 262 points left
    // between the navigation bar and the keyboard. The former column policy
    // stacked the video and title, and returned a zero-height information pane.
    let before = TabletPlaybackGeometry(size: CGSize(width: 1170, height: 615), aspect: 16 / 9, largeText: false)
    let editing = TabletPlaybackGeometry(size: CGSize(width: 1170, height: 262), aspect: 16 / 9, largeText: false)
    #expect(before.sideBySide && editing.sideBySide)
    let full = try #require(before.informationFrame)
    let shortened = try #require(editing.informationFrame)
    #expect(shortened.minX == full.minX && shortened.width == full.width)
    #expect(shortened.height == 230 && shortened.maxY <= 262)
    #expect(!editing.metadataAboveVideo && editing.videoWidth > 0)
    let narrow = TabletPlaybackGeometry(size: CGSize(width: 790, height: 260), aspect: 16 / 9, largeText: true)
    #expect(!narrow.sideBySide)
    #expect(try #require(narrow.informationFrame).height >= 100)
  }

}
