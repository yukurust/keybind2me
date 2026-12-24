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
      let t = min(1, (ProcessInfo.processInfo.systemUptime - start) / duration)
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
