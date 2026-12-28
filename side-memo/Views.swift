import AppKit
import SwiftUI

extension Ink {
  var color: NSColor {
    let pair: (Int, Int)
    switch self {
    case .auto: return .labelColor
    case .ocean: pair = (0x064a93, 0x98d7ff)
    case .forest: pair = (0x005b46, 0x88f1cf)
    case .berry: pair = (0x632483, 0xe9b2ff)
    case .rust: pair = (0x98263b, 0xffacb6)
    }
    return NSColor(name: nil) { appearance in
      let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? pair.1 : pair.0
      return NSColor(
        srgbRed: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 255) / 255,
        blue: CGFloat(value & 255) / 255, alpha: 1)
    }
  }
}

// Borderless utility panels don't get the window frame's inner separator.
// Keep it inside the material, with the system's appearance-dependent color.
final class GlassControlContent: NSView {
  var radius: CGFloat = 0 {
    didSet { if oldValue != radius { needsDisplay = true } }
  }

  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() {
    guard #available(macOS 26, *) else { return }
    layer?.cornerCurve = .continuous
    layer?.cornerRadius = radius
    layer?.borderWidth = 1 / (window?.backingScaleFactor ?? 1)
    // Match the Dock's brighter upper and lower edges without tinting the face.
    layer?.borderColor = NSColor.tertiaryLabelColor.cgColor
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    needsDisplay = true
  }
}

func glass(_ content: NSView, radius: CGFloat = 30) -> NSView {
  content.autoresizingMask = [.width, .height]
  if #available(macOS 26, *) {
    let effect = NSGlassEffectView(frame: content.frame)
    effect.style = .clear
    effect.cornerRadius = radius
    if let control = content as? GlassControlContent {
      control.radius = radius
      control.wantsLayer = true
      #if compiler(>=6.4)
        if #available(macOS 27, *) { effect.effectIsInteractive = true }
      #endif
    }
    effect.contentView = content
    return effect
  }
  let effect = NSVisualEffectView(frame: content.frame)
  effect.material = .hudWindow
  effect.blendingMode = .behindWindow
  effect.state = .active
  effect.wantsLayer = true
  effect.layer?.cornerRadius = radius
  effect.layer?.masksToBounds = true
  effect.addSubview(content)
  return effect
}

final class Shelf: ObservableObject {
  @Published var library = Library(notes: [Note()], active: 0)
  @Published var selected = 0
  @Published var left = false
  enum Page { case notes, references, settings }
  @Published var page = Page.notes
  @Published var searchRequest = 0
  @Published var guides: [Guide] = []
  @Published var paths: [String] = []
  @Published var guideIndex = 0
}

// Track the whole surface, including its controls. No event monitors or
// changes to the actual control frames are needed for the glass response.
class GlassTarget: NSView {
  private let response = Motion()
  private(set) var strength: CGFloat = 0
  private var hovering = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited, .mouseMoved],
        owner: self))
  }

  required init?(coder: NSCoder) { fatalError() }

  override func mouseEntered(with event: NSEvent) {
    guard !Motion.reduced, window?.ignoresMouseEvents == false else { return }
    mouseMoved(with: event)
    hovering = true
    react(to: 1)
  }

  override func mouseExited(with event: NSEvent) {
    hovering = false
    react(to: 0)
  }

  private func react(to target: CGFloat) {
    let start = strength
    response.run(target == 0 ? 0.24 : 0.14) { [weak self] t in
      self?.applyPressure(Motion.mix(start, target, Motion.ease(t)))
    }
  }

  func press() {
    guard !Motion.reduced else { return }
    let start = strength
    let end: CGFloat = hovering ? 1 : 0
    response.run(0.27) { [weak self] t in
      let dip = Motion.ease(t / 0.24)
      let rebound = Motion.ease((t - 0.24) / 0.76)
      self?.applyPressure(Motion.mix(start, -0.5, dip) + (end + 0.5) * rebound)
    }
  }

  func releaseGlass() {
    response.cancel()
    hovering = false
    applyPressure(0)
  }

  func applyPressure(_ value: CGFloat) { strength = value }
}

// Controls stay in the stack, independent of the glass that rises underneath.
final class EditorCapsule: GlassTarget {
  let material = glass(GlassControlContent(), radius: 18)
  var restingFrame = CGRect.zero
  private var direction: CGFloat = 0

  override func mouseMoved(with event: NSEvent) {
    guard !Motion.reduced, !restingFrame.isEmpty, window?.ignoresMouseEvents == false
    else { return }
    let offset = convert(event.locationInWindow, from: nil).x - bounds.midX
    direction = min(1, max(-1, offset / min(40, bounds.midX)))
    applyPressure(strength)
  }

  override func applyPressure(_ value: CGFloat) {
    super.applyPressure(value)
    guard !restingFrame.isEmpty else { return }
    let pull = Motion.reduced ? 0 : value
    material.frame = restingFrame.insetBy(dx: -4 * pull, dy: -1.5 * pull)
      .offsetBy(dx: direction * 4 * pull, dy: 0)
    if #available(macOS 26, *), let effect = material as? NSGlassEffectView {
      effect.contentView?.alphaValue = min(1, 1 - pull)
    }
  }

  init(_ items: [NSView], flexible: Bool = false) {
    super.init(frame: .zero)
    let stack = NSStackView(views: items)
    stack.spacing = 2
    stack.alignment = .centerY
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    let inset: CGFloat = items.count == 1 && items.first is NSButton ? 2 : 7
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: 36),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
    if !flexible {
      widthAnchor.constraint(equalToConstant: stack.fittingSize.width + 2 * inset).isActive = true
    }
    material.wantsLayer = true
    let shade = NSShadow()
    shade.shadowOffset = NSSize(width: 0, height: -2)
    shade.shadowBlurRadius = 4
    shade.shadowColor = NSColor.black.withAlphaComponent(0.26)
    material.shadow = shade
  }

  required init?(coder: NSCoder) { fatalError() }

  static func divider() -> NSBox {
    let line = NSBox()
    line.boxType = .separator
    line.widthAnchor.constraint(equalToConstant: 1).isActive = true
    line.heightAnchor.constraint(equalToConstant: 16).isActive = true
    return line
  }
}

// AppKit merges only glass in the same container and window. Keep that pass
// below the live TextKit views and controls. The nonactivating close panel
// retains the original hit rectangle and its ScreenCaptureKit stream.
final class EditorGlass: NSView {
  private let surfaces = NSView()
  private var group: NSView?
  private let moving = glass(NSView())
  private let foot = glass(NSView())
  private let base = glass(NSView())
  private var capsules: [EditorCapsule] = []
  private let cutout = CAShapeLayer()

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func configure(_ stacks: [NSStackView]) {
    wantsLayer = true
    if #available(macOS 26, *) {
      let group = NSGlassEffectContainerView(frame: bounds)
      group.autoresizingMask = [.width, .height]
      group.contentView = surfaces
      addSubview(group)
      self.group = group
    } else {
      surfaces.autoresizingMask = [.width, .height]
      addSubview(surfaces)
    }
    surfaces.addSubview(moving)
    surfaces.addSubview(foot)
    surfaces.addSubview(base)
    capsules = stacks.flatMap { $0.arrangedSubviews.compactMap { $0 as? EditorCapsule } }
    for capsule in capsules { surfaces.addSubview(capsule.material) }
  }

  func drawGlass(
    behind card: MemoCard, toolbar: NSView, left: Bool, motion: LiquidMotion, edge: CGRect?
  ) {
    guard let content = card.superview else { return }
    if superview !== content { content.addSubview(self, positioned: .below, relativeTo: card) }
    frame = content.bounds
    toolbar.layoutSubtreeIfNeeded()
    if #available(macOS 26, *) {
      (group as? NSGlassEffectContainerView)?.spacing = motion.spacing
    }
    let body = card.frame
    moving.isHidden = edge == nil
    let contact = edge.map { motion.contact(edge: $0, body: body) } ?? .zero
    foot.isHidden = contact.isEmpty
    base.isHidden = contact.isEmpty
    if let edge {
      place(moving, in: card.convert(card.material.frame, to: self), radius: card.radius)
      if !contact.isEmpty {
        // The small pane stretches upwards. Its broader base rounds the
        // lower join, even though the real close surface is in another window.
        place(foot, in: contact, radius: min(contact.width, contact.height) / 2)
        let lip = CGRect(
          x: contact.minX - 32, y: edge.maxY - 32, width: contact.width + 64, height: 32)
        place(base, in: lip.intersection(edge), radius: 16)
      }
      // Never put a second blur over the stationary glass, even during overlap.
      let path = CGMutablePath()
      path.addRect(bounds)
      let radius = MemoSurface.radius(for: edge.size)
      path.addRoundedRect(in: edge, cornerWidth: radius, cornerHeight: radius)
      cutout.fillRule = .evenOdd
      cutout.path = path
      layer?.mask = cutout
    } else {
      layer?.mask = nil
    }
    for capsule in capsules {
      let pane = capsule.material
      pane.isHidden =
        motion.tools == 0 || capsule.window !== window
        || capsule.isHiddenOrHasHiddenAncestor
      guard !pane.isHidden else { continue }
      let target = capsule.convert(capsule.bounds, to: self)
      let rect = motion.capsule(target, above: body, left: left)
      capsule.restingFrame = edge == nil ? target : .zero
      place(pane, in: rect, radius: rect.height / 2)
      if #available(macOS 26, *), let effect = pane as? NSGlassEffectView {
        effect.contentView?.alphaValue = motion.controls
      }
    }
  }

  private func place(_ surface: NSView, in rect: CGRect, radius: CGFloat) {
    surface.frame = rect
    if #available(macOS 26, *), let effect = surface as? NSGlassEffectView {
      effect.cornerRadius = radius
    } else {
      surface.layer?.cornerRadius = radius
    }
  }

  func reset() {
    for capsule in capsules { capsule.releaseGlass() }
    removeFromSuperview()
  }
}
