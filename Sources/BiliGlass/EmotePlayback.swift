import Foundation
import ImageIO

final class EmoteSequence: Sendable {
  let frames: [CGImage]
  let ends: [TimeInterval]
  let cost: Int

  init(data: Data, motion: Bool) throws {
    guard data.count <= 12_000_000,
      let source = CGImageSourceCreateWithData(data as CFData, nil) else {
      throw BiliError(text: "表情数据不可用")
    }
    let count = CGImageSourceGetCount(source)
    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as NSDictionary?
    guard count > 0, let width = properties?[kCGImagePropertyPixelWidth] as? Double,
      let height = properties?[kCGImagePropertyPixelHeight] as? Double,
      width > 0, height > 0, width * height <= 16_000_000 else {
      throw BiliError(text: "表情尺寸不可用")
    }
    let limit = motion && count <= 128 ? count : 1
    // Adapt the decode size to a per-animation memory budget before retaining frames.
    let pixels = min(128, Int(sqrt(3_000_000 / Double(limit) / 4)))
    let options = [kCGImageSourceThumbnailMaxPixelSize: pixels,
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
    var frames: [CGImage] = [], ends: [TimeInterval] = [], cost = 0
    for index in 0..<limit {
      try Task.checkCancellation()
      guard let frame = CGImageSourceCreateThumbnailAtIndex(source, index, options) else {
        throw BiliError(text: "表情无法解码")
      }
      let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as NSDictionary?
      var duration = 0.1
      for group in [kCGImagePropertyGIFDictionary, kCGImagePropertyWebPDictionary, kCGImagePropertyPNGDictionary] {
        guard let metadata = info?[group] as? NSDictionary,
          let interval = (metadata["UnclampedDelayTime"] ?? metadata["DelayTime"]) as? Double,
          interval.isFinite && interval > 0 else { continue }
        duration = max(0.02, interval)
        break
      }
      frames.append(frame)
      cost += frame.bytesPerRow * frame.height
      ends.append((ends.last ?? 0) + duration)
    }
    self.frames = frames
    self.ends = ends
    self.cost = cost
  }

  func index(at elapsed: TimeInterval) -> Int {
    guard frames.count > 1, let period = ends.last else { return 0 }
    let time = max(0, elapsed).truncatingRemainder(dividingBy: period)
    return ends.firstIndex(where: { time < $0 }) ?? 0
  }
}

actor EmotePlayback {
  static let shared = EmotePlayback()
  private let decoded = NSCache<NSString, EmoteSequence>()
  private var active = 0
  private var queue: [(id: UUID, waiter: CheckedContinuation<Void, Error>)] = []
  private var revision = 0

  init() {
    decoded.totalCostLimit = 24 * 1024 * 1024
    decoded.countLimit = 128
  }

  func sequence(for url: URL, motion: Bool) async throws -> EmoteSequence {
    let key = (url.absoluteString + (motion ? "|frames" : "|poster")) as NSString
    try Task.checkCancellation()
    if let hit = decoded.object(forKey: key) { return hit }
    let requested = revision
    try await enter()
    defer { leave() }
    try Task.checkCancellation()
    if let hit = decoded.object(forKey: key) { return hit }
    let data = try await ThumbnailCache.shared.data(url)
    try Task.checkCancellation()
    guard requested == revision else { throw CancellationError() }
    let result = try EmoteSequence(data: data, motion: motion)
    decoded.setObject(result, forKey: key, cost: result.cost)
    return result
  }

  // At most two live downloads/decodes; all waiters keep their caller’s
  // structured task and can cancel while queued or during the URL request.
  private func enter() async throws {
    if active < 2 { active += 1; return }
    let id = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { queue.append((id, $0)) }
    } onCancel: {
      Task { await self.cancelWaiter(id) }
    }
  }

  private func cancelWaiter(_ id: UUID) {
    if let index = queue.firstIndex(where: { $0.id == id }) {
      queue.remove(at: index).waiter.resume(throwing: CancellationError())
    }
  }

  private func leave() {
    if queue.isEmpty { active -= 1 }
    else { queue.removeFirst().waiter.resume() }
  }

  func reset() {
    revision += 1
    decoded.removeAllObjects()
    for request in queue { request.waiter.resume(throwing: CancellationError()) }
    queue.removeAll()
  }
}
