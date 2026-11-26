import AVFoundation
import MediaPlayer
import UIKit
import SwiftUI

/// One command owner per playback session, including while the player UI is dismissed.
@MainActor final class MobileNowPlaying {
  private weak var store: Store?
  private let player: AVPlayer
  private var observer: Any?
  private var rateObserver: NSKeyValueObservation?
  private var commands: [(MPRemoteCommand, Any)] = []
  private var artworkURL: URL?
  private var artwork: MPMediaItemArtwork?
  private var artworkTask: Task<Void, Never>?
  private var artworkRetry: (notBefore: ContinuousClock.Instant, onActivation: Bool)?

  init(store: Store) {
    self.store = store
    player = store.playback.player
    let center = MPRemoteCommandCenter.shared()
    bind(center.playCommand) { store in store.resumePlayback() }
    bind(center.pauseCommand) { store in store.playback.pausePlayback() }
    bind(center.togglePlayPauseCommand) { store in
      if store.playback.isPlaying { store.playback.pausePlayback() } else { store.resumePlayback() }
    }
    bind(center.nextTrackCommand) { $0.next() }
    commands.append((center.changePlaybackPositionCommand,
      center.changePlaybackPositionCommand.addTarget { [weak self] event in
        guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
        let seconds = event.positionTime
        Task { @MainActor in self?.store?.playback.seek(to: seconds); self?.update() }
        return .success
      }))
    observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 600), queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.update() }
    }
    rateObserver = player.observe(\.rate, options: [.new]) { [weak self] _, _ in
      Task { @MainActor in self?.update() }
    }
    observeItem()
  }

  private func observeItem() {
    guard let store else { return }
    withObservationTracking {
      _ = store.isPlaybackOpen
      _ = store.playback.detail
      _ = store.playback.selectedCID
    } onChange: { [weak self] in
      Task { @MainActor in self?.observeItem() }
    }
    update()
  }

  private func updateArtwork(_ url: URL?, becameActive: Bool = false) {
    if artworkURL != url {
      artworkTask?.cancel()
      artworkTask = nil
      artworkURL = url
      artwork = nil
      artworkRetry = nil
    }
    guard let url, artwork == nil, artworkTask == nil else { return }
    if let retry = artworkRetry, ContinuousClock.now < retry.notBefore,
       !(becameActive && retry.onActivation) { return }
    let initialLoad = artworkRetry == nil
    artworkTask = Task { [weak self] in
      for delay in initialLoad ? [0, 3, 15, 60] : [0] {
        do {
          if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
          let image = try await ThumbnailCache.shared.thumbnail(url)
          try Task.checkCancellation()
          guard let self, self.artworkURL == url else { return }
          self.artwork = Self.mediaArtwork(image)
          self.artworkTask = nil
          self.artworkRetry = nil
          self.update()
          return
        } catch {
          if Task.isCancelled { return }
        }
      }
      guard !Task.isCancelled, let self, self.artworkURL == url else { return }
      self.artworkTask = nil
      // After the initial series, existing playback or scene events drive single retries.
      // The first foreground visit can recover immediately. Later failures share the cooldown.
      self.artworkRetry = (.now.advanced(by: .seconds(60)), initialLoad)
    }
  }

  // MediaPlayer can call the synchronous image provider on a background queue.
  // Keep the decoded source independent of both the player and the main actor.
  nonisolated private static func mediaArtwork(_ source: CGImage) -> MPMediaItemArtwork {
    let original = UIImage(cgImage: source)
    let bounds = original.size
    return MPMediaItemArtwork(boundsSize: bounds) { size in
      guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
        size != bounds else { return original }
      let scale = max(size.width / bounds.width, size.height / bounds.height)
      let cropSize = CGSize(width: size.width / scale, height: size.height / scale)
      let crop = CGRect(x: (bounds.width - cropSize.width) / 2, y: (bounds.height - cropSize.height) / 2,
                        width: cropSize.width, height: cropSize.height)
      guard let cropped = source.cropping(to: crop),
        let context = CGContext(data: nil, width: max(1, Int(size.width.rounded())), height: max(1, Int(size.height.rounded())),
          bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return original }
      context.interpolationQuality = .high
      context.draw(cropped, in: CGRect(origin: .zero, size: size))
      return context.makeImage().map { UIImage(cgImage: $0) } ?? original
    }
  }

  private func bind(_ command: MPRemoteCommand, action: @escaping @MainActor (Store) -> Void) {
    commands.append((command, command.addTarget { [weak self] _ in
      Task { @MainActor in
        guard let self, let store = self.store, store.isPlaybackOpen else { return }
        action(store); self.update()
      }
      return .success
    }))
  }
  func update(becameActive: Bool = false) {
    let center = MPRemoteCommandCenter.shared()
    let available = store?.isPlaybackOpen == true && store?.playback.detail != nil
    center.playCommand.isEnabled = available
    center.pauseCommand.isEnabled = available
    center.togglePlayPauseCommand.isEnabled = available
    center.changePlaybackPositionCommand.isEnabled = available
    center.nextTrackCommand.isEnabled = available && store?.hasNext == true
    guard available, let store, let detail = store.playback.detail else {
      updateArtwork(nil)
      MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
      return
    }
    let part = detail.pages.first { $0.id == store.playback.selectedCID }
    let title = detail.pages.count > 1 ? detail.video.title + " | " + (part?.title ?? "") : detail.video.title
    updateArtwork(BiliImageURL.parse(detail.video.cover), becameActive: becameActive)
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: title,
      MPMediaItemPropertyArtist: detail.video.author,
      MPMediaItemPropertyPlaybackDuration: store.playback.durationSeconds,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: store.playback.positionSeconds,
      MPNowPlayingInfoPropertyPlaybackRate: player.rate,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: store.playback.speed,
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
    ]
    info[MPMediaItemPropertyArtwork] = artwork
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
  }
  deinit {
    artworkTask?.cancel()
    if let observer { player.removeTimeObserver(observer) }
    for (command, token) in commands { command.removeTarget(token) }
  }
}

extension Store {
  func updateBackgroundPlayback() {
    playback.player.audiovisualBackgroundPlaybackPolicy = backgroundPlaybackEnabled ? .continuesIfPossible : .pauses
    if !backgroundPlaybackEnabled && UIApplication.shared.applicationState == .background {
      playback.pausePlayback()
    }
  }
  var backgroundPlaybackEnabled: Bool {
    UserDefaults.standard.object(forKey: "backgroundPlayback") == nil || UserDefaults.standard.bool(forKey: "backgroundPlayback")
  }
  func sceneChanged(_ phase: ScenePhase) {
    updateBackgroundPlayback()
    if phase == .background && !backgroundPlaybackEnabled { playback.pausePlayback() }
    nowPlaying?.update(becameActive: phase == .active)
  }
}
