import Foundation

/// A two-finger resize can end as a button activation when the last finger lifts.
@MainActor final class FeedPinchTapGuard {
  private var lastPinch: ContinuousClock.Instant?

  func notePinch(at time: ContinuousClock.Instant = .now) {
    lastPinch = time
  }

  func allowsTap(isPinching: Bool, at time: ContinuousClock.Instant = .now) -> Bool {
    guard !isPinching else { return false }
    guard let lastPinch else { return true }
    return time >= lastPinch.advanced(by: .milliseconds(300))
  }
}

enum AdaptiveFeedLayout {
  static let automaticWidth = 168.0
  static let widthRange = 120.0...420.0
  static let gap = 10.0

  static func migratedWidth(columns: Int) -> Double {
    switch columns { case 1: 350; case 2: 155; default: 0 }
  }

  static func target(_ value: Double) -> Double {
    guard value.isFinite, value > 0 else { return automaticWidth }
    return min(max(value, widthRange.lowerBound), widthRange.upperBound)
  }

  static func columns(width: Double, target: Double, accessibility: Bool, previous: Int? = nil) -> Int {
    guard width.isFinite, width > 0, target.isFinite, target > 0, !accessibility else { return 1 }
    let ratio = min(12, (width + gap) / (target + gap))
    let count = max(1, Int(ratio))
    if let previous, previous > 0, count != previous {
      let threshold = Double(max(previous, count))
      if abs(ratio - threshold) < 0.09 { return previous }
    }
    return count
  }

  struct Slot: Equatable {
    let index: Int
    let span: Int
    let featured: Bool
  }

  struct Row: Equatable {
    let start: Int
    let slots: [Slot]
    var count: Int { slots.count }
  }

  // The first video identifies a recommendation batch. Scrolling, appending
  // pages and changing density all reproduce the same featured indices.
  private struct Features {
    private var state: UInt64
    private var nextIndex = 0
    private var companion = false

    init(batch: String) {
      state = batch.utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
      nextIndex = 2 * draw(11)
    }

    private mutating func draw(_ count: Int) -> Int {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Int((state >> 32) % UInt64(count))
    }

    mutating func includes(_ index: Int) -> Bool {
      guard index == nextIndex else { return false }
      // An occasional pair has zero or two regular cards between it. After
      // each group, leave 24–48 regular cards. Even gaps preserve two-column packing.
      if !companion && draw(4) == 0 {
        companion = true
        nextIndex += 1 + 2 * draw(2)
      } else {
        companion = false
        nextIndex += 1 + 2 * (12 + draw(13))
      }
      return true
    }
  }

  static func rows(itemCount: Int, columns: Int, featured: Bool, batch: String = "") -> [Row] {
    var features = Features(batch: batch)
    let columns = max(1, min(12, columns))
    var result: [Row] = []
    var index = 0
    while index < itemCount {
      let start = index
      var slots: [Slot] = []
      var remaining = columns
      while remaining > 0 && index < itemCount {
        let isFeature = featured && features.includes(index)
        let span = isFeature ? min(2, remaining) : 1
        slots.append(Slot(index: index, span: span, featured: isFeature))
        index += 1
        remaining -= span
      }
      result.append(Row(start: start, slots: slots))
    }
    return result
  }

  static func pinchWidth(start: Double, magnification: Double) -> Double {
    guard magnification.isFinite, magnification > 0 else { return target(start) }
    return target(target(start) * magnification)
  }
}
