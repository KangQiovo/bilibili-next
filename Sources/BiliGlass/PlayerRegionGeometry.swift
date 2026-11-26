import Foundation
import CoreGraphics

struct PlayerRegionGeometry: Equatable {
  let video: CGRect
  let information: CGRect
  let usesStackedPortraitControls: Bool

  init(size: CGSize, aspect: CGFloat, largeText: Bool, divisions: [CGRect] = [], occlusions: [CGRect] = [],
       compactLandscapeColumns: Bool = false) {
    let window = CGRect(origin: .zero, size: size)
    let aspect = aspect.isFinite && aspect > 0 ? aspect : 16 / 9
    var primary = window
    var secondary = window
    var stackedPortrait = false
    // A system division can be a zero-thickness line. A flat screen reports
    // no active division and reserves no artificial hinge gutter.
    if let seam = divisions.first(where: { frame in
      (frame.height > frame.width && frame.midX > 0 && frame.midX < size.width && frame.height >= size.height / 2)
        || (frame.width > frame.height && frame.midY > 0 && frame.midY < size.height && frame.width >= size.width / 2)
    }) {
      if seam.height > seam.width {
        primary.size.width = max(0, seam.minX)
        secondary.origin.x = min(size.width, seam.maxX)
        secondary.size.width = size.width - secondary.minX
      } else {
        primary.size.height = max(0, seam.minY)
        secondary.origin.y = min(size.height, seam.maxY)
        secondary.size.height = size.height - secondary.minY
      }
    } else if !largeText && size.width > size.height && ((size.width >= 700 && size.height >= 460)
      || (compactLandscapeColumns && size.width >= 560 && size.height >= 240)) {
      primary.size.width = min(size.width * 0.62, size.width - min(300, size.width * 0.39) - 12)
      secondary.origin.x = primary.maxX + 12
      secondary.size.width = size.width - secondary.minX
    } else {
      primary.size.height = min(size.width / aspect, size.height * (largeText ? 0.36 : 0.58))
      stackedPortrait = aspect < 1 && size.width > 0 && size.width < size.height
      if stackedPortrait {
        primary.size.height = Self.stackedPortraitHeight(fitting: primary.height, available: size.height, largeText: largeText)
      }
      secondary.origin.y = primary.maxY
      secondary.size.height = size.height - secondary.minY
    }
    self.video = Self.clear(primary, of: occlusions)
    self.information = Self.clear(secondary, of: occlusions)
    self.usesStackedPortraitControls = stackedPortrait
  }

  /// Keep the two inline control rows visible in short windows. In taller
  /// ones, leave the majority of the height to the title, actions and comments.
  static func stackedPortraitHeight(fitting: CGFloat, available: CGFloat, largeText: Bool) -> CGFloat {
    min(fitting, max(100, available * (largeText ? 0.30 : 0.44)))
  }

  /// Keep the largest contiguous rectangle that avoids each real obstruction.
  static func clear(_ frame: CGRect, of obstacles: [CGRect]) -> CGRect {
    obstacles.reduce(frame) { available, obstacle in
      let cut = available.intersection(obstacle)
      guard !cut.isNull && !cut.isEmpty else { return available }
      let choices = [
        CGRect(x: available.minX, y: available.minY, width: cut.minX - available.minX, height: available.height),
        CGRect(x: cut.maxX, y: available.minY, width: available.maxX - cut.maxX, height: available.height),
        CGRect(x: available.minX, y: available.minY, width: available.width, height: cut.minY - available.minY),
        CGRect(x: available.minX, y: cut.maxY, width: available.width, height: available.maxY - cut.maxY)
      ]
      return choices.max { $0.width * $0.height < $1.width * $1.height } ?? .zero
    }
  }
}

/// The Duo cover display draws inline video under its chrome. Removing the
/// chrome keeps the movie at the same top edge, including across the camera.
struct InlineVideoExpansion {
  let video: CGRect
  let information: CGRect

  init(size: CGSize, aspect: CGFloat) {
    let ratio = aspect > 0 && aspect.isFinite ? aspect : 16 / 9
    let width = min(size.width, size.height * 0.74 * ratio)
    video = CGRect(x: (size.width - width) / 2, y: 0, width: width, height: width / ratio)
    information = CGRect(x: 0, y: video.maxY, width: size.width, height: max(0, size.height - video.maxY))
  }
}

enum FullscreenControlMode: Equatable { case overlay, portrait, side, lower, portraitSeat }

enum BookControlSide { case left, right }

struct FullscreenPlayerRegions: Equatable {
  let mode: FullscreenControlMode
  let mediaPane: CGRect
  let video: CGRect
  let controls: CGRect
  let tools: CGRect
  let headerLeading: CGRect
  let headerTrailing: CGRect
  let information: CGRect

  init(size: CGSize, divisions: [CGRect], occlusions: [CGRect], showingInformation: Bool,
       safeBounds: CGRect? = nil, fittedPicture: CGRect? = nil, videoAspect: CGFloat = 16 / 9,
       portraitControlRowHeight: CGFloat? = nil, usesDuoSeatLayout: Bool = false,
       bookSide: BookControlSide? = nil, orientationSide: BookControlSide = .right) {
    let window = CGRect(origin: .zero, size: size)
    let safe = safeBounds ?? window
    let flat = PlayerRegionGeometry.clear(window, of: occlusions)
    // A camera that only intersects a black matte must not displace the film.
    let unobstructedPicture = fittedPicture.map { picture in
      !picture.isEmpty && !occlusions.contains(where: { $0.intersects(picture) })
    } ?? false
    let watching = unobstructedPicture ? window : flat
    func interactive(_ frame: CGRect) -> CGRect {
      let visible = frame.intersection(safe)
      return visible.isNull ? .zero : visible
    }
    let divided = PlayerRegionGeometry(size: size, aspect: videoAspect, largeText: false,
                                       divisions: divisions, occlusions: occlusions, compactLandscapeColumns: showingInformation)
    let hasVerticalSeam = divisions.contains {
      $0.height > $0.width && $0.height >= size.height / 2 && $0.midX > 0 && $0.midX < size.width
    }
    let hasHorizontalSeam = divisions.contains {
      $0.width > $0.height && $0.width >= size.width / 2 && $0.midY > 0 && $0.midY < size.height
    }
    if hasVerticalSeam || hasHorizontalSeam || showingInformation {
      let side = hasVerticalSeam || (!hasHorizontalSeam && divided.information.minX > divided.video.minX)
      if side { mode = .side }
      else if usesDuoSeatLayout && hasHorizontalSeam && size.height > size.width && !showingInformation {
        mode = .portraitSeat
      } else { mode = .lower }
      if showingInformation {
        // The film, tools and scrubber share the media pane without covering one another.
        // Keep the information pane available for comments, even on a narrow book leaf.
        let primary = divided.video
        mediaPane = primary
        let usable = interactive(primary)
        let barHeight = min(48, usable.height * 0.25)
        // Keep the secondary tools below the scrubber when a third row fits.
        // A shallow pane combines the tools with transport in one scrollable row.
        let toolsHeight: CGFloat = usable.height >= 240 ? 44 : 0
        let headerY = side ? usable.maxY - toolsHeight - 2 * barHeight : usable.minY
        headerLeading = CGRect(x: usable.minX, y: headerY, width: usable.width, height: barHeight)
        headerTrailing = headerLeading
        tools = CGRect(x: usable.minX, y: usable.maxY - toolsHeight, width: usable.width, height: toolsHeight)
        controls = CGRect(x: usable.minX, y: tools.minY - barHeight, width: usable.width, height: barHeight)
        let pictureTop = side ? primary.minY : headerLeading.maxY
        let pictureBottom = side ? headerLeading.minY : controls.minY
        video = CGRect(x: primary.minX, y: pictureTop, width: primary.width,
                       height: max(0, pictureBottom - pictureTop))
        information = interactive(divided.information)
      } else {
        let left = interactive(divided.video)
        let right = interactive(divided.information)
        let panel = side ? Self.bookControls(left: left, right: right, requested: bookSide, orientation: orientationSide) : right
        video = side ? watching : divided.video
        mediaPane = video
        controls = panel
        tools = .zero
        // Keep the ordinary fullscreen header above the crease on a wide screen.
        // The portrait console owns its header in the lower pane.
        headerLeading = mode == .portraitSeat ? controls : interactive(divided.video)
        headerTrailing = side ? interactive(divided.information) : headerLeading
        information = .zero
      }
    } else if let row = portraitControlRowHeight, let picture = fittedPicture,
      picture.height > picture.width, size.height > size.width,
      interactive(flat).height >= 4 * row + 120 {
      // When the controls are open, allocate their four rows before fitting a
      // portrait film. The hidden-controls pass fits the original full canvas.
      let usable = interactive(flat)
      mode = .portrait
      mediaPane = watching
      headerLeading = CGRect(x: usable.minX, y: usable.minY, width: usable.width, height: row)
      headerTrailing = headerLeading
      controls = CGRect(x: usable.minX, y: usable.maxY - 3 * row, width: usable.width, height: 3 * row)
      video = CGRect(x: watching.minX, y: headerLeading.maxY, width: watching.width,
                     height: controls.minY - headerLeading.maxY)
      tools = .zero
      information = .zero
    } else {
      mode = .overlay
      video = watching
      mediaPane = watching
      controls = interactive(flat)
      tools = .zero
      headerLeading = controls
      headerTrailing = controls
      information = .zero
    }
  }

  /// The header frames also describe the usable areas on either side of a book fold.
  func bookSide(at point: CGPoint) -> BookControlSide? {
    guard mode == .side, information.isEmpty else { return nil }
    if headerLeading.contains(point) { return .left }
    if headerTrailing.contains(point) { return .right }
    return nil
  }

  private static func bookControls(left: CGRect, right: CGRect, requested: BookControlSide?,
                                   orientation: BookControlSide) -> CGRect {
    // Allow the transport, timeline and scrollable tools to fit on the selected leaf.
    let leftFits = left.width >= 220 && left.height >= 176
    let rightFits = right.width >= 220 && right.height >= 176
    if leftFits != rightFits { return leftFits ? left : right }
    if leftFits {
      if let requested { return requested == .left ? left : right }
      // A camera margin alone should not pin both landscape orientations to the same leaf.
      if abs(left.width - right.width) <= 44 && abs(left.height - right.height) <= 44 {
        return orientation == .left ? left : right
      }
    }
    let leftArea = left.width * left.height
    let rightArea = right.width * right.height
    if leftArea != rightArea { return leftArea > rightArea ? left : right }
    return orientation == .left ? left : right
  }
}

/// Row heights follow the usable lower pane. Short panes retain tappable tiles
/// and scroll the four groups together; wider panes place all six tools in one row.
struct SeatConsoleGeometry {
  /// Full-width bands are preferred in ties. A floating keyboard can leave
  /// room below it or on either side for both the film and the input row.
  static func editingPanes(in pane: CGRect, keyboard: CGRect?) -> [CGRect] {
    guard let cover = keyboard?.intersection(pane), !cover.isNull, !cover.isEmpty else { return [pane] }
    let below = CGRect(x: pane.minX, y: cover.maxY, width: pane.width, height: pane.maxY - cover.maxY)
    let above = CGRect(x: pane.minX, y: pane.minY, width: pane.width, height: cover.minY - pane.minY)
    let left = CGRect(x: pane.minX, y: pane.minY, width: cover.minX - pane.minX, height: pane.height)
    let right = CGRect(x: cover.maxX, y: pane.minY, width: pane.maxX - cover.maxX, height: pane.height)
    // Reserve room for the field and both 44pt actions before using a side band.
    let sides = [left, right].filter { $0.width >= 212 }
    return ([below, above] + sides).filter { !$0.isEmpty }
  }

  /// Keep the original picture size and position when possible. Reserve
  /// the entire editor and shrink proportionally only when space runs out.
  static func picture(_ frame: CGRect, in pane: CGRect, aboveEditorAt limit: CGFloat) -> CGRect {
    guard !pane.isNull, !pane.isEmpty, frame.width > 0, frame.height > 0 else { return .zero }
    let bottom = max(pane.minY, min(limit, pane.maxY))
    let scale = min(1, pane.width / frame.width, (bottom - pane.minY) / frame.height)
    let width = frame.width * scale, height = frame.height * scale
    let x = min(max(frame.midX - width / 2, pane.minX), pane.maxX - width)
    let y = min(max(frame.minY, pane.minY), bottom - height)
    return CGRect(x: x, y: y, width: width, height: height)
  }

  static let gap: CGFloat = 6
  static let inset: CGFloat = 8
  let toolColumns: Int
  let headerButtonWidth: CGFloat
  let headerHeight: CGFloat
  let transportHeight: CGFloat
  let progressHeight: CGFloat
  let toolHeight: CGFloat

  init(size: CGSize, accessibilityText: Bool) {
    let width = max(0, size.width - 2 * Self.inset)
    let height = max(0, size.height - 2 * Self.inset)
    let minimumToolWidth: CGFloat = accessibilityText ? 100 : 52
    toolColumns = [6, 3, 2, 1].first { width >= CGFloat($0) * (minimumToolWidth + Self.gap) - Self.gap } ?? 1
    let rows = 6 / toolColumns
    headerHeight = max(accessibilityText ? 68 : 48, min(86, height * 0.20))
    progressHeight = max(accessibilityText ? 56 : 44, min(68, height * 0.14))
    toolHeight = max(accessibilityText ? 64 : 44, min(72, height * 0.16))
    transportHeight = max(accessibilityText ? 88 : 76, height - headerHeight - progressHeight
      - CGFloat(rows) * toolHeight - CGFloat(rows + 2) * Self.gap)
    headerButtonWidth = max(44, min(width * 0.16, headerHeight * 1.32))
  }
}

/// The iPad's information column is chosen by width. A keyboard can reduce its
/// height while the width of both columns remains unchanged.
struct TabletPlaybackGeometry {
  let sideBySide: Bool
  let usesStackedPortraitControls: Bool
  let metadataAboveVideo: Bool
  let gap: CGFloat
  let videoWidth: CGFloat
  /// The regular-height vertical layout measures its title before the scroll.
  /// The side layout and the short stacked layout have fully determined frames.
  let informationFrame: CGRect?

  init(size: CGSize, aspect: CGFloat, largeText: Bool) {
    let inset: CGFloat = 16
    let width = max(0, size.width - 2 * inset)
    let height = max(0, size.height - 2 * inset)
    sideBySide = size.width >= 700 && size.width > size.height && !largeText
    metadataAboveVideo = !largeText && size.height >= 480
    gap = sideBySide ? 20 : 12
    let panelWidth = sideBySide ? min(width, max(320, size.width * 0.36)) : width
    let available = sideBySide ? max(0, width - panelWidth - gap) : width
    let fraction: CGFloat = sideBySide ? 0.64 : metadataAboveVideo ? 0.50 : 0.32
    let ratio = aspect.isFinite && aspect > 0 ? aspect : 16 / 9
    let fittedWidth = min(available, height * fraction * ratio)
    usesStackedPortraitControls = !sideBySide && size.width > 0 && size.width < size.height && ratio < 1
    if usesStackedPortraitControls {
      videoWidth = PlayerRegionGeometry.stackedPortraitHeight(
        fitting: fittedWidth / ratio, available: height, largeText: largeText) * ratio
    } else {
      videoWidth = fittedWidth
    }
    if sideBySide {
      informationFrame = CGRect(x: inset + available + gap, y: inset, width: panelWidth, height: height)
    } else if !metadataAboveVideo {
      let top = min(height, videoWidth / ratio + gap)
      informationFrame = CGRect(x: inset, y: inset + top, width: width, height: height - top)
    } else {
      informationFrame = nil
    }
  }
}
