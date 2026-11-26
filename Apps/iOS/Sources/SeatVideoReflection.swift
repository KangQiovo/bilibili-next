import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Samples the existing player and retains the rendered frame while paused.
struct SeatVideoReflection: UIViewRepresentable {
  let item: AVPlayerItem?
  let isPlaying: Bool
  let isVisible: Bool
  let videoHeight: CGFloat

  func makeUIView(context: Context) -> ReflectionSurface { ReflectionSurface() }
  func updateUIView(_ view: ReflectionSurface, context: Context) {
    view.use(item, playing: isPlaying, visible: isVisible, videoHeight: videoHeight)
  }
  static func dismantleUIView(_ view: ReflectionSurface, coordinator: ()) {
    view.use(nil, playing: false, visible: false, videoHeight: 0)
  }

  final class ReflectionSurface: UIView {
    private weak var item: AVPlayerItem?
    private var output: AVPlayerItemVideoOutput?
    private var displayLink: CADisplayLink?
    private var trackTask: Task<Void, Never>?
    private var seekObserver: NSObjectProtocol?
    private var playing = false
    private var visible = false
    private var videoHeight: CGFloat = 0
    private var pausedRefreshes = 0
    private var sourceTransform = CGAffineTransform.identity
    private lazy var imageContext = CIContext(options: [.cacheIntermediates: false])
    private let mirror = CALayer()
    private let fade = CAGradientLayer()

    init() {
      super.init(frame: .zero)
      isUserInteractionEnabled = false
      accessibilityElementsHidden = true
      mirror.contentsGravity = .resize
      mirror.setAffineTransform(CGAffineTransform(scaleX: 1, y: -1))
      layer.addSublayer(mirror)
      fade.colors = [UIColor.white.withAlphaComponent(0.48).cgColor,
                     UIColor.white.withAlphaComponent(0.18).cgColor, UIColor.clear.cgColor]
      fade.locations = [0, 0.31, 0.92]
      layer.mask = fade
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
      super.layoutSubviews()
      mirror.bounds = bounds
      mirror.position = CGPoint(x: bounds.midX, y: bounds.midY)
      fade.frame = bounds
    }

    func use(_ next: AVPlayerItem?, playing: Bool, visible: Bool, videoHeight: CGFloat) {
      let needsFrame = self.playing != playing || self.visible != visible || self.videoHeight != videoHeight
      self.playing = playing
      self.visible = visible
      isHidden = !visible
      self.videoHeight = videoHeight
      guard next !== item || (next == nil && output != nil) else {
        if needsFrame { requestFrame() }
        return
      }
      displayLink?.invalidate()
      displayLink = nil
      trackTask?.cancel()
      if let seekObserver { NotificationCenter.default.removeObserver(seekObserver) }
      seekObserver = nil
      if let output { item?.remove(output) }
      item = next
      output = nil
      mirror.contents = nil
      sourceTransform = .identity
      guard let next else { return }

      let frames = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
      ])
      next.add(frames)
      output = frames
      trackTask = Task { [weak self] in
        guard let tracks = try? await next.asset.loadTracks(withMediaType: .video),
              let track = tracks.first, let rotation = try? await track.load(.preferredTransform),
              !Task.isCancelled, self?.item === next else { return }
        self?.sourceTransform = rotation
        self?.requestFrame()
      }
      seekObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.timeJumpedNotification,
                                                             object: next, queue: .main) { [weak self] _ in
        Task { @MainActor in self?.requestFrame() }
      }
      let link = CADisplayLink(target: self, selector: #selector(drawFrame(_:)))
      link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 15, preferred: 15)
      link.add(to: .main, forMode: .common)
      displayLink = link
      requestFrame()
    }

    private func requestFrame() {
      pausedRefreshes = 12
      guard let link = displayLink else { return }
      link.isPaused = !visible
      if visible { drawFrame(link) }
    }

    @objc private func drawFrame(_ link: CADisplayLink) {
      guard let output, let item, bounds.width > 0, bounds.height > 0, videoHeight > 0 else { return }
      if !playing {
        guard pausedRefreshes > 0 else { link.isPaused = true; return }
        pausedRefreshes -= 1
      }
      let time = playing ? output.itemTime(forHostTime: max(CACurrentMediaTime(), link.targetTimestamp)) : item.currentTime()
      guard time.isNumeric, output.hasNewPixelBuffer(forItemTime: time),
        let pixels = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return }
      let frame = CIImage(cvPixelBuffer: pixels).transformed(by: sourceTransform)
      let extent = frame.extent
      guard extent.width > 0, extent.height > 0 else { return }
      // Core Image's lower edge maps to the top of the upside-down layer.
      // Render just the visible strip, sized to the display with a 1280-pixel width cap.
      let strip = CGRect(x: extent.minX, y: extent.minY, width: extent.width,
                         height: extent.height * min(1, bounds.height / videoHeight))
      let targetWidth = min(1280, bounds.width * traitCollection.displayScale)
      let scale = min(1, targetWidth / extent.width)
      let scaled: CIImage
      if scale < 1 {
        let resize = CIFilter.lanczosScaleTransform()
        resize.inputImage = frame
        resize.scale = Float(scale)
        scaled = resize.outputImage ?? frame.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
      } else {
        scaled = frame
      }
      let outputRect = strip.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
      // Diffuse only the mirror at its existing resolution. Clamping keeps the
      // picture edge from mixing with transparent pixels along the fold.
      let pixelsPerPoint = extent.width * scale / bounds.width
      let softened = scaled.clampedToExtent().applyingGaussianBlur(sigma: 0.8 * pixelsPerPoint)
      let matte = CIFilter.colorControls()
      matte.inputImage = softened.cropped(to: outputRect)
      matte.contrast = 0.95
      matte.brightness = 0.015
      guard let image = imageContext.createCGImage(matte.outputImage ?? softened, from: outputRect) else { return }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      mirror.contents = image
      CATransaction.commit()
      if !playing { link.isPaused = true }
    }
  }
}
