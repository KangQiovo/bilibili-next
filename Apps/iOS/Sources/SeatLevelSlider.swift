import AVFAudio
import MediaPlayer
import SwiftUI

/// The console's meters track the window's display and the active system audio route.
struct SeatLevelSlider: UIViewRepresentable {
  enum Level {
    case brightness, volume
  }

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage("interfaceAnimations") private var interfaceAnimations = true
  let level: Level
  var onEditingChanged: (Bool) -> Void

  init(_ level: Level, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
    self.level = level
    self.onEditingChanged = onEditingChanged
  }

  func makeUIView(context: Context) -> Meter {
    Meter(level: level)
  }

  func updateUIView(_ view: Meter, context: Context) {
    view.onEditingChanged = onEditingChanged
    view.animatesPress = interfaceAnimations && !reduceMotion
  }

  final class Meter: UIControl, UIGestureRecognizerDelegate {
    private let level: Level
    private let systemVolume: MPVolumeView?
    private var volumeObservation: NSKeyValueObservation?
    private var reading: CGFloat = 0
    var onEditingChanged: (Bool) -> Void = { _ in }
    var animatesPress = true {
      didSet { if animatesPress != oldValue && editing && held { showHold(true) } }
    }
    private let face = UIView()
    private var holdTask: Task<Void, Never>?
    private var editing = false
    private var held = false
    private var dragged = false
    private var relativeDrag = false
    private var startPoint = CGPoint.zero
    private var startLevel: CGFloat = 0
    private let icon = UIImageView()
    private let percentage = UILabel()
    private let track = UIView()
    private let fill = UIView()

    init(level: Level) {
      self.level = level
      self.systemVolume = level == .volume ? MPVolumeView(frame: CGRect(x: -120, y: 0, width: 100, height: 40)) : nil
      super.init(frame: .zero)
      face.isUserInteractionEnabled = false
      face.backgroundColor = UIColor(white: 0.12, alpha: 1)
      face.layer.cornerRadius = 14
      face.layer.cornerCurve = .continuous
      face.layer.borderWidth = 1
      face.layer.borderColor = UIColor.white.withAlphaComponent(0.12).cgColor
      face.clipsToBounds = true
      addSubview(face)
      icon.contentMode = .scaleAspectFit
      icon.tintColor = .white
      icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
      percentage.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
      percentage.textAlignment = .center
      percentage.textColor = UIColor.white.withAlphaComponent(0.86)
      track.backgroundColor = UIColor.white.withAlphaComponent(0.24)
      track.clipsToBounds = true
      fill.backgroundColor = .white
      for view in [icon, percentage, track] {
        view.isUserInteractionEnabled = false
        face.addSubview(view)
      }
      track.addSubview(fill)
      if let systemVolume {
        systemVolume.accessibilityElementsHidden = true
        face.addSubview(systemVolume)
      }
      let press = UILongPressGestureRecognizer(target: self, action: #selector(scrub(_:)))
      press.minimumPressDuration = 0
      press.delegate = self
      addGestureRecognizer(press)
      isAccessibilityElement = true
      accessibilityTraits = .adjustable
      accessibilityLabel = level == .brightness ? "屏幕亮度" : "系统音量"
      accessibilityIdentifier = level == .brightness ? "player-seat-brightness" : "player-seat-volume"
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      NotificationCenter.default.removeObserver(self)
      volumeObservation = nil
      guard let scene = window?.windowScene else {
        finishEditing()
        return
      }
      if level == .brightness {
        NotificationCenter.default.addObserver(self, selector: #selector(readLevel),
          name: UIScreen.brightnessDidChangeNotification, object: scene.screen)
      } else {
        volumeObservation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, _ in
          Task { @MainActor in self?.readLevel() }
        }
      }
      NotificationCenter.default.addObserver(self, selector: #selector(readLevel),
        name: UIScene.didActivateNotification, object: scene)
      NotificationCenter.default.addObserver(self, selector: #selector(finishEditing),
        name: UIScene.willDeactivateNotification, object: scene)
      readLevel()
    }

    @objc private func readLevel() {
      guard let screen = window?.windowScene?.screen else { return }
      reading = level == .brightness ? screen.brightness : CGFloat(AVAudioSession.sharedInstance().outputVolume)
      reading = max(0, min(1, reading))
      percentage.text = "\(Int((reading * 100).rounded()))%"
      accessibilityValue = percentage.text
      let symbol = level == .brightness ? "sun.max.fill" : reading == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill"
      icon.image = UIImage(systemName: symbol)
      setNeedsLayout()
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      face.frame = bounds
      let compact = bounds.height < 100
      let iconSize: CGFloat = compact ? 14 : 18
      let inset: CGFloat = compact ? 6 : 10
      icon.frame = CGRect(x: (bounds.width - iconSize) / 2, y: inset, width: iconSize, height: iconSize)
      percentage.frame = CGRect(x: 0, y: bounds.height - inset - 14, width: bounds.width, height: 14)
      let barWidth = min(compact ? 9 : 13, bounds.width / 3)
      let top = icon.frame.maxY + 5
      let barHeight = max(1, percentage.frame.minY - 5 - top)
      // Bounds and center stay in layout coordinates while the track animates.
      track.bounds = CGRect(x: 0, y: 0, width: barWidth, height: barHeight)
      track.center = CGPoint(x: bounds.midX, y: top + barHeight / 2)
      track.layer.cornerRadius = barWidth / 2
      let fillHeight = track.bounds.height * reading
      fill.frame = CGRect(x: 0, y: track.bounds.height - fillHeight, width: barWidth, height: fillHeight)
    }

    private func setLevel(_ value: CGFloat) {
      let value = min(1, max(0, value))
      if level == .brightness {
        window?.windowScene?.screen.brightness = value
        readLevel()
      } else if let slider = systemVolume?.subviews.compactMap({ $0 as? UISlider }).first {
        slider.setValue(Float(value), animated: false)
        slider.sendActions(for: .valueChanged)
      }
    }

    // The scroll view still handles drags that start outside the two meters.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
      guard let scroll = other.view as? UIScrollView else { return false }
      return other === scroll.panGestureRecognizer && isDescendant(of: scroll)
    }

    @objc private func scrub(_ press: UILongPressGestureRecognizer) {
      let point = press.location(in: self)
      switch press.state {
      case .began:
        startPoint = point
        startLevel = reading
        dragged = false
        held = false
        editing = true
        onEditingChanged(true)
        holdTask = Task { @MainActor [weak self] in
          try? await Task.sleep(for: .milliseconds(250))
          guard !Task.isCancelled, let self, self.editing else { return }
          self.held = true
          self.showHold(true)
        }
      case .changed:
        if !dragged {
          guard abs(point.y - startPoint.y) >= 2 else { return }
          dragged = true
          relativeDrag = held
        }
        applyTouch(at: point)
      case .ended:
        if dragged { applyTouch(at: point) }
        else if !held { setLevel(1 - (point.y - track.frame.minY) / max(1, track.frame.height)) }
        finishEditing()
      case .cancelled, .failed:
        finishEditing()
      default: break
      }
    }

    private func applyTouch(at point: CGPoint) {
      let height = max(1, track.frame.height)
      setLevel(relativeDrag ? startLevel + (startPoint.y - point.y) / height
                            : 1 - (point.y - track.frame.minY) / height)
    }

    @objc private func finishEditing() {
      holdTask?.cancel()
      holdTask = nil
      guard editing else { return }
      editing = false
      showHold(false)
      onEditingChanged(false)
    }

    private func showHold(_ pressed: Bool) {
      let highlight = pressed && !animatesPress
      track.backgroundColor = UIColor.white.withAlphaComponent(highlight ? 0.52 : 0.24)
      let expanded = pressed && animatesPress
      let target = expanded ? CGAffineTransform(scaleX: 1.45, y: 1) : .identity
      if animatesPress && window != nil {
        guard track.transform != target else { return }
        UIView.animate(withDuration: expanded ? 0.28 : 0.23, delay: 0,
          usingSpringWithDamping: expanded ? 0.76 : 0.88, initialSpringVelocity: 0,
          options: [.allowUserInteraction, .beginFromCurrentState]) { self.track.transform = target }
      } else {
        track.layer.removeAllAnimations()
        track.transform = target
      }
    }
    override func accessibilityIncrement() { setLevel(reading + 0.05) }
    override func accessibilityDecrement() { setLevel(reading - 0.05) }
  }
}
