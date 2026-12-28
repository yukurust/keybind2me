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
    guard start != target else {
      response.cancel()
      return
    }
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
  let material = glass(NSView(), radius: 18)
  weak var ribbon: EditorGlass?
  var bias: CGFloat { direction * strength }
  var restingFrame = CGRect.zero
  private var direction: CGFloat = 0

  override func mouseMoved(with event: NSEvent) {
    guard !Motion.reduced, !restingFrame.isEmpty, window?.ignoresMouseEvents == false
    else { return }
    let offset = convert(event.locationInWindow, from: nil).x - bounds.midX
    direction = min(1, max(-1, offset / max(1, bounds.midX - 8)))
    applyPressure(strength)
  }

  override func applyPressure(_ value: CGFloat) {
    super.applyPressure(value)
    guard !restingFrame.isEmpty else { return }
    let pull = Motion.reduced ? 0 : value
    material.frame = restingFrame.insetBy(dx: -2.5 * pull, dy: -2 * pull)
      .offsetBy(dx: direction * 2.5 * pull, dy: 0)
    ribbon?.invalidateRibbon()
  }

  init(_ items: [NSView], flexible: Bool = false) {
    super.init(frame: .zero)
    let stack = NSStackView(views: items)
    stack.spacing = 0
    stack.alignment = .centerY
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    let inset: CGFloat = items.count == 1 && items.first is NSButton ? 2 : 4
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
  private let joint = GlassJoint()
  private var capsules: [EditorCapsule] = []
  private let cutout = CAShapeLayer()
  private let rim = RibbonRim()
  private let silhouette = CAShapeLayer()
  private var lenses: [NSView] = []
  private var body = CGRect.zero
  private var radius: CGFloat = 0
  private weak var memo: MemoCard?
  private var ribbonDirty = false

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func configure(_ stacks: [NSStackView], close: MemoCloseView) {
    wantsLayer = true
    if #available(macOS 26, *) {
      let group = NSGlassEffectContainerView(frame: bounds)
      group.wantsLayer = true
      group.autoresizingMask = [.width, .height]
      group.contentView = surfaces
      addSubview(group)
      self.group = group
    } else {
      surfaces.autoresizingMask = [.width, .height]
      addSubview(surfaces)
    }
    surfaces.addSubview(moving)
    addSubview(joint)
    close.joint = joint
    capsules = stacks.flatMap { $0.arrangedSubviews.compactMap { $0 as? EditorCapsule } }
    for capsule in capsules {
      surfaces.addSubview(capsule.material)
      capsule.ribbon = self
      guard group != nil else { continue }
      let lens = glass(NSView(), radius: 12)
      lenses.append(lens)
      surfaces.addSubview(lens)
    }
    addSubview(rim)
  }

  func drawGlass(
    behind card: MemoCard, toolbar: NSView, left: Bool, motion: LiquidMotion, edge: CGRect
  ) {
    guard let content = card.superview else { return }
    if superview !== content { content.addSubview(self, positioned: .below, relativeTo: card) }
    frame = content.bounds
    toolbar.layoutSubtreeIfNeeded()
    if #available(macOS 26, *) {
      (group as? NSGlassEffectContainerView)?.spacing = motion.spacing
    }
    memo = card
    card.ribbon = card.grouped ? nil : self
    body = card.frame
    radius = card.radius
    moving.isHidden = !card.grouped
    joint.place(motion.contact(edge: edge, body: body))
    if card.grouped {
      place(moving, in: card.convert(card.material.frame, to: self), radius: card.radius)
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
      capsule.restingFrame = card.grouped ? .zero : target
      place(pane, in: rect, radius: rect.height / 2)
    }
    rim.isHidden = group == nil || motion.tools < 0.70
    if rim.isHidden {
      group?.layer?.mask = nil
      lenses.forEach { $0.isHidden = true }
    } else {
      rim.frame = bounds
      rim.alphaValue = Motion.ease((motion.tools - 0.70) / 0.25)
      updateRibbon()
    }
  }

  // Coalesce pointer events and the two responses when crossing a gap.
  func invalidateRibbon() {
    guard !rim.isHidden, superview != nil, !ribbonDirty else { return }
    ribbonDirty = true
    needsLayout = true
  }

  override func layout() {
    super.layout()
    if ribbonDirty && !rim.isHidden { updateRibbon() }
  }

  private func updateRibbon() {
    ribbonDirty = false
    let touch = memo?.touch
    let panes = capsules.filter { !$0.material.isHidden }.map { capsule in
      let rect = capsule.material.frame
      var pull = capsule.strength
      var bias = capsule.bias
      if let touch, rect.minY - body.maxY < 26 {
        let offset = (touch.x + body.minX - rect.midX) / (rect.width / 2)
        let strength = touch.strength * Motion.ease((1.25 - abs(offset)) * 3)
        pull += strength
        bias += strength * offset
      }
      return LiquidRibbon.Pane(rect: rect, pull: min(1, pull), bias: min(1, max(-1, bias)))
    }
    let ribbon = LiquidRibbon(panes: panes, body: body, radius: radius)
    rim.ribbon = ribbon
    let path = CGMutablePath()
    path.addPath(ribbon.outline)
    path.addRect(CGRect(x: 0, y: 0, width: bounds.width, height: body.maxY))
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    silhouette.path = path
    group?.layer?.mask = silhouette
    for (index, lens) in lenses.enumerated() {
      lens.isHidden = !ribbon.necks.indices.contains(index)
      guard !lens.isHidden else { continue }
      let rect = ribbon.necks[index].rect
      var glass = rect.insetBy(dx: min(8, rect.width / 4), dy: -6)
      // At rest the real memo is a separate surface. Never stack a second
      // blur behind its top edge.
      if moving.isHidden && glass.minY < body.maxY {
        glass.size.height = glass.maxY - body.maxY
        glass.origin.y = body.maxY
      }
      place(lens, in: glass, radius: rect.height / 2)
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
    removeFromSuperview()
    memo?.ribbon = nil
    memo = nil
    for capsule in capsules {
      capsule.restingFrame = .zero
      capsule.releaseGlass()
    }
  }
}
