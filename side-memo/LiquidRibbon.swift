import AppKit

// AppKit merges nearby glass, but it also fills long parallel gaps. Keep
// those gaps open except where two surfaces meet. Work in panel points,
// independent of the TextKit scale and the clickable control frames.
struct LiquidRibbon {
  struct Pane {
    let rect: CGRect
    let pull: CGFloat
    let bias: CGFloat
    var radius: CGFloat { min(rect.width, rect.height) / 2 }
  }

  struct Neck {
    let rect: CGRect
    let waist: CGFloat
  }

  let bodyTop: CGFloat
  let outline: CGPath
  let necks: [Neck]
  let saddles: [CGRect]

  init(joint: CGRect) {
    let path = CGMutablePath()
    let flare = min(joint.width * 0.36, joint.height * 2.3)
    Self.connect(joint, waist: joint.width / 2 - flare, path: path)
    outline = path
    bodyTop = 0
    necks = [Neck(rect: joint, waist: joint.width / 2 - flare)]
    saddles = []
  }

  init(panes: [Pane], body: CGRect, radius: CGFloat) {
    bodyTop = body.maxY
    let path = CGMutablePath()
    var necks: [Neck] = []
    var saddles: [CGRect] = []
    for pane in panes {
      let r = pane.rect
      path.addRoundedRect(in: r, cornerWidth: pane.radius, cornerHeight: pane.radius)
      // Find the facing end cap, even when the stack has wrapped.
      if let next = panes.first(where: {
        abs($0.rect.midY - r.midY) < 4 && (-8...10).contains($0.rect.minX - r.maxX)
      }) {
        saddles.append(Self.join(pane, next, path: path))
      }
      // A second row attaches to the first one, not through it to the memo.
      let lower = panes.filter {
        $0.rect.maxY < r.minY && r.minY - $0.rect.maxY < 17
      }.max { Self.overlap($0.rect, r) < Self.overlap($1.rect, r) }
      let support = lower?.rect ?? body
      let inset = lower?.radius ?? radius
      let low = max(r.minX + pane.radius, support.minX + inset)
      let high = min(r.maxX - pane.radius, support.maxX - inset)
      let gap = r.minY - support.maxY
      guard high - low > 48, gap > 0, gap <= 26 else { continue }
      let half = min(20, r.width * 0.066) + pane.pull * 6
      let spread = min((high - low) / 2, half + gap * 1.26)
      let center = (low + high) / 2 + ((high - low) / 2 - spread) * pane.bias * 0.84
      let neck = CGRect(x: center - spread, y: support.maxY, width: spread * 2, height: gap)
      Self.connect(neck, waist: min(half, spread), path: path)
      necks.append(Neck(rect: neck, waist: min(half, spread)))
    }
    self.necks = necks
    self.saddles = saddles
    // All subpaths wind counterclockwise. A single union removes the
    // internal seams, including the old hairlines between adjacent buttons.
    outline = path.normalized(using: .winding)
  }

  private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
    min(a.maxX, b.maxX) - max(a.minX, b.minX)
  }

  private static func join(_ left: Pane, _ right: Pane, path: CGMutablePath) -> CGRect {
    // Tangents at 45 degrees on each round end meet in a narrow saddle.
    let a = left.radius / sqrt(2)
    let b = right.radius / sqrt(2)
    let lx = left.rect.maxX - left.radius + a
    let rx = right.rect.minX + right.radius - b
    let ly = left.rect.midY
    let ry = right.rect.midY
    let d = (rx - lx) * 0.45
    path.move(to: CGPoint(x: lx, y: ly - a))
    path.addCurve(
      to: CGPoint(x: rx, y: ry - b),
      control1: CGPoint(x: lx + d, y: ly - a + d), control2: CGPoint(x: rx - d, y: ry - b + d))
    path.addLine(to: CGPoint(x: rx, y: ry + b))
    path.addCurve(
      to: CGPoint(x: lx, y: ly + a),
      control1: CGPoint(x: rx - d, y: ry + b - d), control2: CGPoint(x: lx + d, y: ly + a - d))
    path.closeSubpath()
    return CGRect(x: lx, y: ly - a, width: rx - lx, height: 2 * a)
  }

  private static func connect(_ r: CGRect, waist: CGFloat, path: CGMutablePath) {
    // A wider foot and a slightly higher waist let the glass fan out
    // onto the memo. Each foot ends beneath its support, out of sight.
    let flare = r.width / 2 - waist
    let inset = flare * 0.29
    let bend = flare * 7 / 6
    path.move(to: CGPoint(x: r.minX, y: r.minY - 4))
    path.addLine(to: CGPoint(x: r.maxX, y: r.minY - 4))
    path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
    path.addCurve(
      to: CGPoint(x: r.maxX - inset, y: r.maxY),
      control1: CGPoint(x: r.maxX - bend, y: r.minY),
      control2: CGPoint(x: r.maxX - bend - inset * 0.5, y: r.maxY))
    path.addLine(to: CGPoint(x: r.maxX - inset, y: r.maxY + 1))
    path.addLine(to: CGPoint(x: r.minX + inset, y: r.maxY + 1))
    path.addLine(to: CGPoint(x: r.minX + inset, y: r.maxY))
    path.addCurve(
      to: CGPoint(x: r.minX, y: r.minY),
      control1: CGPoint(x: r.minX + bend + inset * 0.5, y: r.maxY),
      control2: CGPoint(x: r.minX + bend, y: r.minY))
    path.closeSubpath()
  }
}

// Keep the highlight continuous around concave joins. The interior is
// transparent: AppKit refracts the live background through the shaped glass.
final class RibbonRim: NSView {
  var ribbon: LiquidRibbon? {
    didSet {
      let previous = oldValue?.outline.boundingBoxOfPath ?? .null
      let next = ribbon?.outline.boundingBoxOfPath ?? .null
      setNeedsDisplay(previous.union(next).insetBy(dx: -7, dy: -7))
    }
  }

  private let reflection = CGGradient(
    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
    colors: [
      NSColor.white.withAlphaComponent(0.52).cgColor,
      NSColor.white.withAlphaComponent(0).cgColor,
    ] as CFArray, locations: nil)!

  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func draw(_ dirtyRect: NSRect) {
    guard let ribbon, let context = NSGraphicsContext.current?.cgContext else { return }
    let outline = ribbon.outline
    // The memo owns its entire rim, even in the middle of a reversal.
    context.clip(
      to: CGRect(
        x: 0, y: ribbon.bodyTop, width: bounds.width,
        height: max(0, bounds.maxY - ribbon.bodyTop)))
    context.setLineJoin(.round)
    func stroke(_ color: NSColor, width: CGFloat, y: CGFloat = 0) {
      context.saveGState()
      context.translateBy(x: 0, y: y)
      context.setStrokeColor(color.cgColor)
      context.setLineWidth(width)
      context.addPath(outline)
      context.strokePath()
      context.restoreGState()
    }
    context.saveGState()
    context.setShadow(
      offset: CGSize(width: 0, height: -2), blur: 4,
      color: NSColor.black.withAlphaComponent(0.45).cgColor)
    stroke(.black.withAlphaComponent(0.26), width: 1.8)
    context.restoreGState()
    context.addPath(outline)
    context.clip()
    stroke(.white.withAlphaComponent(0.14), width: 6)
    stroke(.white.withAlphaComponent(0.42), width: 2)
    stroke(.white.withAlphaComponent(0.39), width: 1, y: -0.9)
    stroke(.black.withAlphaComponent(0.19), width: 1, y: 1.8)
    // Taper the caustics into the faces instead of cutting them off
    // where the glass goes from curved to flat.
    func glint(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, alpha: CGFloat) {
      context.saveGState()
      context.setAlpha(alpha)
      context.translateBy(x: x, y: y)
      context.scaleBy(x: width, y: height)
      context.drawRadialGradient(
        reflection, startCenter: .zero, startRadius: 0,
        endCenter: .zero, endRadius: 1, options: [])
      context.restoreGState()
    }
    for contact in ribbon.necks {
      let neck = contact.rect
      let edge = contact.waist
      glint(x: neck.midX - edge, y: neck.midY, width: 10, height: neck.height, alpha: 1)
      glint(x: neck.midX + edge, y: neck.midY, width: 7, height: neck.height, alpha: 0.62)
    }
    for saddle in ribbon.saddles {
      glint(x: saddle.midX, y: saddle.midY + 5, width: 18, height: 5, alpha: 0.85)
      glint(x: saddle.midX, y: saddle.midY - 6, width: 12, height: 4, alpha: 0.4)
    }
  }
}

// The two faces are in different windows. Fill only the gap so the
// stationary memo keeps its live backdrop and its entire click target.
final class GlassJoint: NSView {
  private let lens = glass(NSView(), radius: 0)
  private let mask = CAShapeLayer()
  private let rim = RibbonRim()
  private var restingFrame = CGRect.zero
  private var strength: CGFloat = 0
  private var direction: CGFloat = 0

  override init(frame: CGRect) {
    super.init(frame: frame)
    wantsLayer = true
    lens.wantsLayer = true
    lens.layer?.mask = mask
    addSubview(lens)
    addSubview(rim)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func place(_ rect: CGRect) {
    restingFrame = rect
    isHidden = rect.isEmpty
    updateShape()
  }

  func pull(_ strength: CGFloat, toward direction: CGFloat) {
    self.strength = strength
    self.direction = direction
    updateShape()
  }

  private func updateShape() {
    guard !restingFrame.isEmpty, superview != nil else { return }
    let width = restingFrame.width
    let rect = restingFrame.insetBy(dx: -width * 0.09 * strength, dy: 0)
      .offsetBy(dx: direction * width * 0.42 * strength, dy: 0)
    guard frame != rect else { return }
    let resize = frame.size != rect.size
    frame = rect
    guard resize else { return }
    let ribbon = LiquidRibbon(joint: bounds)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    lens.frame = bounds
    mask.path = ribbon.outline
    rim.frame = bounds
    rim.ribbon = ribbon
    CATransaction.commit()
  }
}
