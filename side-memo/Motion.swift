import AppKit

// One owner per animation. A reversal starts at the last displayed values and
// cancels the old completion, so it can't hide a window that was reopened.
final class Motion {
  private(set) var timer: Timer?

  static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

  static func ease(_ fraction: CGFloat) -> CGFloat {
    let t = min(1, max(0, fraction))
    return t * t * (3 - 2 * t)
  }

  static func mix(_ from: CGFloat, _ to: CGFloat, _ t: CGFloat) -> CGFloat {
    from + (to - from) * t
  }

  static func rect(_ from: CGRect, _ to: CGRect, _ t: CGFloat) -> CGRect {
    CGRect(
      x: mix(from.minX, to.minX, t), y: mix(from.minY, to.minY, t),
      width: mix(from.width, to.width, t), height: mix(from.height, to.height, t))
  }

  func cancel() {
    timer?.invalidate()
    timer = nil
  }

  func run(
    _ duration: TimeInterval, update: @escaping (CGFloat) -> Void, finish: @escaping () -> Void = {}
  ) {
    cancel()
    guard !Self.reduced && duration > 0 else {
      update(1)
      finish()
      return
    }
    let start = ProcessInfo.processInfo.systemUptime
    update(0)
    let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
      guard let self else {
        timer.invalidate()
        return
      }
      let t = Self.reduced ? 1 : min(1, (ProcessInfo.processInfo.systemUptime - start) / duration)
      update(t)
      if t >= 1 && self.timer === timer {
        self.cancel()
        finish()
      }
    }
    self.timer = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  func fade(_ window: NSWindow, visible: Bool, immediate: Bool = false) {
    let start = window.isVisible ? window.alphaValue : 0
    let end: CGFloat = visible ? 1 : 0
    window.ignoresMouseEvents = !visible
    if visible {
      window.alphaValue = start
      window.orderFrontRegardless()
    }
    run(immediate ? 0 : 0.17 * abs(end - start)) { t in
      window.alphaValue = Self.mix(start, end, Self.ease(t))
    } finish: {
      if !visible { window.orderOut(nil) }
    }
  }

  static func dissolve(_ view: NSView) {
    guard !reduced, view.window?.isVisible == true, !view.isHidden else { return }
    view.wantsLayer = true
    let fade = CATransition()
    fade.type = .fade
    fade.duration = 0.16
    fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    view.layer?.add(fade, forKey: "memoChange")
  }
}

// Both directions travel the same path. At rest the expanded editor and
// close button sit one pixel apart, but should no longer be joined.
struct LiquidMotion {
  static let maximumLift: CGFloat = 32
  let phase: CGFloat

  var label: CGFloat { Motion.ease((phase - 0.2) / 0.23) }
  var tools: CGFloat { Motion.ease((phase - 0.38) / 0.53) }
  var spacing: CGFloat { Motion.mix(36, 11, Motion.ease((phase - 0.65) / 0.26)) }
  var controls: CGFloat { Motion.ease((tools - 0.63) / 0.37) }

  private func liftHeight(_ edge: CGRect) -> CGFloat {
    min(edge.height * 0.46, Self.maximumLift)
  }

  func body(edge: CGRect, expanded: CGRect) -> CGRect {
    let travel = Motion.ease((phase - 0.31) / 0.50)
    var body = Motion.rect(edge, expanded, travel)
    // Slow down as the lower edge clears the shelf, then stretch the neck
    // before releasing it. Match the velocity at the two joins.
    let lift = min(1, phase / 0.34)
    let stretch = min(1, max(0, (phase - 0.34) / 0.30))
    let settle = Motion.ease((phase - 0.64) / 0.36)
    let approach = lift * lift * (lift - 1) * (0.34 / 0.30)
    let release = stretch * (1 + stretch - stretch * stretch)
    body.origin.y =
      Motion.mix(edge.minY, expanded.minY, Motion.ease(lift))
      + liftHeight(edge) * (approach + release - settle)
    return body
  }

  // A progressively smaller contact patch peels the two broad faces apart.
  // The glass container rounds both sides of the waist as the gap opens.
  func contact(edge: CGRect, body: CGRect) -> CGRect {
    guard phase < 0.64, !edge.isEmpty else { return .zero }
    let separation = body.minY - edge.maxY
    let gap = separation * Self.maximumLift / liftHeight(edge)
    guard gap < 31 else { return .zero }
    let stretch = Motion.ease((gap + 6) / 32)
    let width = Motion.mix(edge.width, 20, 1 - pow(1 - stretch, 3))
    let height = min(edge.height, 36)
    let tip = max(0, separation) * 0.48 - 17 * Motion.ease((gap - 21) / 10)
    return CGRect(
      x: edge.midX - width / 2, y: edge.maxY - height + tip,
      width: width, height: height)
  }

  func capsule(_ target: CGRect, above body: CGRect, left: Bool) -> CGRect {
    guard tools < 1 else { return target }
    let distance = (target.midX - body.minX) / max(1, body.width)
    let delay = min(1, max(0, left ? distance : 1 - distance)) * 0.12
    let t = Motion.ease((tools - delay) / (1 - delay))
    let x = min(body.maxX - 30, max(body.minX + 30, target.midX))
    let start = CGRect(x: x - 15, y: body.maxY - 36, width: 30, height: 30)
    var pane = Motion.rect(start, target, Motion.ease((tools - delay) / 0.61))
    pane.origin.y = Motion.mix(start.minY, target.minY, t)
    return pane
  }
}
