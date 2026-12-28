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

// Each group owns its glass and shadow. Leave the gaps between groups clear.
final class EditorCapsule: NSView {
  init(_ items: [NSView], flexible: Bool = false) {
    super.init(frame: .zero)
    let content = GlassControlContent()
    let material = glass(content, radius: 18)
    material.translatesAutoresizingMaskIntoConstraints = false
    addSubview(material)
    let stack = NSStackView(views: items)
    stack.spacing = 2
    stack.alignment = .centerY
    stack.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(stack)
    let inset: CGFloat = items.count == 1 && items.first is NSButton ? 2 : 7
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: 36),
      material.leadingAnchor.constraint(equalTo: leadingAnchor),
      material.trailingAnchor.constraint(equalTo: trailingAnchor),
      material.topAnchor.constraint(equalTo: topAnchor),
      material.bottomAnchor.constraint(equalTo: bottomAnchor),
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: inset),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -inset),
      stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
    ])
    if !flexible {
      widthAnchor.constraint(equalToConstant: stack.fittingSize.width + 2 * inset).isActive = true
    }
    wantsLayer = true
    let shade = NSShadow()
    shade.shadowOffset = NSSize(width: 0, height: -2)
    shade.shadowBlurRadius = 4
    shade.shadowColor = NSColor.black.withAlphaComponent(0.26)
    shadow = shade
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
