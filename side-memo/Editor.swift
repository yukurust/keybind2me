import AppKit
import CoreImage.CIFilterBuiltins

private func memoGlass() -> NSView {
  let effect = glass(NSView())
  effect.appearance = NSAppearance(named: .darkAqua)
  if #available(macOS 26, *), let glass = effect as? NSGlassEffectView {
    glass.style = .clear
  }
  return effect
}

// Bend the live material only. TextKit, buttons and the rim are sibling views
// and keep their original geometry. No pixels are read back into the app.
enum MemoLens {
  static func filters(size: CGSize, cornerRadius: CGFloat) -> [CIFilter] {
    let radius = min(size.height / 2, size.width / 4, cornerRadius * 1.6)
    guard radius > 1 else { return [] }
    let middle = size.height / 2
    let strip = CIFilter.bumpDistortionLinear()
    strip.center = CGPoint(x: size.width / 2, y: middle)
    strip.angle = 0
    strip.radius = Float(radius * 0.89)
    strip.scale = 0.46
    func cap(x: CGFloat) -> CIFilter {
      let lens = CIFilter.bumpDistortion()
      lens.center = CGPoint(x: x, y: middle)
      lens.radius = Float(radius)
      lens.scale = 0.97
      return lens
    }
    return [strip, cap(x: radius), cap(x: size.width - radius)]
  }
}

// The close button occupies the vacated card, including the same glass and rim.
class MemoSurface: NSView {
  private let material = memoGlass()
  private let rim = MemoRim()
  private var lensSize = CGSize.zero
  private var lensRadius: CGFloat = 0
  override init(frame: CGRect) {
    super.init(frame: frame)
    appearance = NSAppearance(named: .darkAqua)
    addSubview(material)
    addSubview(rim)
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(updateMaterial(_:)),
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
  }
  required init?(coder: NSCoder) { fatalError() }

  @objc private func updateMaterial(_ notification: Notification? = nil) {
    guard #available(macOS 26, *), let glass = material as? NSGlassEffectView else { return }
    let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    glass.tintColor = NSColor(white: 0.15, alpha: reduced ? 0.92 : 0.22)
    glass.contentFilters = reduced ? [] : MemoLens.filters(size: lensSize, cornerRadius: lensRadius)
  }

  static func radius(for size: CGSize) -> CGFloat { min(size.width / 2, size.height * 0.31) }

  func fitGlass(to base: CGSize) {
    guard base.width > 0, !bounds.isEmpty else { return }
    let radius = Self.radius(for: base) * bounds.width / base.width
    let pixel = 1 / (window?.backingScaleFactor ?? 1)
    // Leave one pixel inside the window for Liquid Glass's outer hairline.
    material.frame = bounds.insetBy(dx: pixel, dy: 0)
    if #available(macOS 26, *), let glass = material as? NSGlassEffectView {
      glass.cornerRadius = radius
      if lensSize != material.bounds.size || lensRadius != radius {
        lensSize = material.bounds.size
        lensRadius = radius
        updateMaterial()
      }
    } else {
      material.layer?.cornerRadius = radius
    }
    rim.frame = bounds
    rim.radius = radius
    rim.needsDisplay = true
  }
}

final class MemoCloseView: MemoSurface {
  private final class Button: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
  }
  let button: NSButton = Button(title: "閉じる", target: nil, action: nil)

  override init(frame: CGRect) {
    super.init(frame: frame)
    button.isBordered = false
    button.sendAction(on: .leftMouseDown)
    button.font = .systemFont(ofSize: 16, weight: .semibold)
    button.contentTintColor = .white
    addSubview(button)
    resize()
  }
  required init?(coder: NSCoder) { fatalError() }
  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    resize()
  }
  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    resize()
  }
  private func resize() {
    fitGlass(to: bounds.size)
    button.frame = bounds
  }
}

// Both sizes use the same TextKit views. The document remains in the coordinate
// system of the compact memo, including its line breaks and column widths.
final class MemoCard: MemoSurface {
  let columns = NSView()
  private(set) var editors: [NSTextView] = []
  private var noteID: UUID?
  private var base = CGSize.zero
  var open: ((Int, Int) -> Void)?
  var editing = false {
    didSet {
      guard oldValue != editing else { return }
      toolTip = editing ? nil : "クリックして編集"
      window?.invalidateCursorRects(for: self)
      editors.forEach(updateEditing)
    }
  }
  private func updateEditing(_ editor: NSTextView) {
    editor.isEditable = editing
    editor.isSelectable = editing
    // Fractional sizes can flash a scroller during zoom. It must never take column width.
    editor.enclosingScrollView?.hasVerticalScroller = editing
    editor.enclosingScrollView?.scrollerStyle = .overlay
    if !editing {
      editor.setSelectedRange(NSRange(location: 0, length: 0))
      editor.scroll(.zero)
    }
  }
  override init(frame: CGRect) {
    super.init(frame: frame)
    columns.autoresizesSubviews = false
    addSubview(columns)
  }
  required init?(coder: NSCoder) { fatalError() }
  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard frame.contains(point) else { return nil }
    return editing ? super.hitTest(point) : self
  }
  override func mouseDown(with event: NSEvent) {
    guard !editing else { return }
    let point = event.locationInWindow
    for (index, editor) in editors.enumerated() {
      let p = editor.convert(point, from: nil)
      if editor.visibleRect.contains(p) {
        open?(index, editor.characterIndexForInsertion(at: p))
        return
      }
    }
    open?(0, 0)
  }
  override func resetCursorRects() {
    if !editing { addCursorRect(bounds, cursor: .pointingHand) }
  }

  func display(_ note: Note, trailing: Bool, size: CGSize, delegate: NSTextViewDelegate) {
    if frame.isEmpty { frame = CGRect(origin: .zero, size: size) }
    let replace = noteID != note.id || editors.count != note.columns.count
    if replace {
      noteID = note.id
      window?.undoManager?.removeAllActions()
      columns.subviews = []
      editors = note.columns.map { value in
        let editor = MemoText(frame: CGRect(x: 0, y: 0, width: 100, height: 60))
        editor.isRichText = false
        editor.drawsBackground = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 0
        editor.layoutManager?.usesFontLeading = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.allowsUndo = true
        editor.string = value
        editor.delegate = delegate
        let box = NSScrollView(frame: editor.frame)
        box.drawsBackground = false
        box.autohidesScrollers = true
        box.documentView = editor
        updateEditing(editor)
        columns.addSubview(box)
        return editor
      }
    }
    for (i, editor) in editors.enumerated() {
      if editor.string != note.columns[i] { editor.string = note.columns[i] }
      MemoStyle(note: note, column: i, trailing: trailing).apply(to: editor)
    }
    base = size
    scaleContents()
    let area = CGRect(origin: .zero, size: base).insetBy(dx: max(16, Self.radius(for: base)), dy: 4)
    let rects = note.columnFrames(in: area)
    for (i, box) in columns.subviews.enumerated() {
      box.frame = rects[i]
      let view = editors[i]
      view.minSize = NSSize(width: 0, height: rects[i].height)
      view.setFrameSize(
        NSSize(width: rects[i].width, height: max(view.frame.height, rects[i].height)))
      view.sizeToFit()
    }
    needsDisplay = true
  }

  func moveColumn(from: Int, to: Int) {
    editors.swapAt(from, to)
    var boxes = columns.subviews
    boxes.swapAt(from, to)
    columns.subviews = boxes
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    scaleContents()
  }

  private func scaleContents() {
    guard base.width > 0, !bounds.isEmpty else { return }
    fitGlass(to: base)
    // A reference page grows taller than the memo during a crossfade.
    // Keep text at a uniform scale until it has faded out.
    columns.frame = CGRect(
      x: 0, y: 0, width: bounds.width, height: base.height * bounds.width / base.width)
    columns.bounds = CGRect(origin: .zero, size: base)
  }
}

private final class MemoRim: NSView {
  var radius: CGFloat = 0
  override func draw(_ dirtyRect: NSRect) {
    // The Dock has a narrow highlight on its horizontal edges, fading over the next 6 pt.
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).addClip()
    let pixel = 1 / (window?.backingScaleFactor ?? 1)
    let gradient = NSGradient(starting: .white.withAlphaComponent(0.08), ending: .clear)
    for (edge, direction) in [(bounds.minY, CGFloat(1)), (bounds.maxY, CGFloat(-1))] {
      NSColor.white.withAlphaComponent(0.35).setFill()
      CGRect(x: 0, y: min(edge, edge + direction * pixel), width: bounds.width, height: pixel)
        .fill()
      gradient?.draw(
        from: CGPoint(x: 0, y: edge + direction * pixel),
        to: CGPoint(x: 0, y: edge + direction * 6), options: [])
    }
    // Soften the shadow into the corners without adding a rectangular window shadow.
    let shadow = NSGradient(colors: [.clear, .black.withAlphaComponent(0.30), .clear])
    for x in [bounds.minX, bounds.maxX - pixel] {
      let side = CGRect(x: x, y: bounds.height / 5, width: pixel, height: bounds.height * 0.6)
      shadow?.draw(in: side, angle: 90)
    }
    NSGraphicsContext.restoreGraphicsState()
  }
}

private final class MemoText: NSTextView {
  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    if string.isEmpty && !isEditable {
      ("メモを書く…" as NSString).draw(at: .zero, withAttributes: typingAttributes)
    }
  }
}

struct MemoStyle {
  let note: Note
  let column: Int
  let trailing: Bool
  var size: CGFloat { note.previewSize }
  private var headings: [NSColor] {
    trailing
      ? [
        NSColor(red: 0.98, green: 0.78, blue: 0.35, alpha: 1),
        NSColor(red: 0.98, green: 0.55, blue: 0.42, alpha: 1),
      ]
      : [
        NSColor(red: 0.35, green: 0.78, blue: 0.98, alpha: 1),
        NSColor(red: 0.60, green: 0.90, blue: 0.45, alpha: 1),
      ]
  }

  func apply(to editor: NSTextView) {
    guard let storage = editor.textStorage, !editor.hasMarkedText() else { return }
    let color = note.ink == .auto ? NSColor.white : note.ink.color
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.72)
    shadow.shadowBlurRadius = 1.5
    shadow.shadowOffset = NSSize(width: 0, height: -0.5)
    let paragraph = NSMutableParagraphStyle()
    paragraph.maximumLineHeight = size * 1.32
    paragraph.minimumLineHeight = size * 1.32
    let plain: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: size), .foregroundColor: color,
      .paragraphStyle: paragraph, .shadow: shadow,
    ]
    editor.insertionPointColor = color
    editor.typingAttributes = plain
    let text = storage.string as NSString
    storage.beginEditing()
    storage.setAttributes(plain, range: NSRange(location: 0, length: text.length))
    var start = 0
    while start < text.length {
      var end = 0
      var contentsEnd = 0
      text.getLineStart(
        nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: start, length: 0))
      let range = NSRange(location: start, length: contentsEnd - start)
      let parts = text.substring(with: range).components(separatedBy: "  ")
      if parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty {
        let split = start + parts[0].utf16.count
        storage.addAttribute(
          .font, value: NSFont.monospacedSystemFont(ofSize: size, weight: .bold),
          range: NSRange(location: start, length: split - start))
        storage.addAttribute(
          .foregroundColor, value: color.withAlphaComponent(0.88),
          range: NSRange(location: split, length: contentsEnd - split))
      } else if start == 0 {
        storage.addAttributes(
          [
            .font: NSFont.boldSystemFont(ofSize: size + 1),
            .foregroundColor: note.ink == .auto ? headings[column % 2] : color,
          ], range: range)
      }
      start = end
    }
    storage.endEditing()
  }
}

extension Note {
  var previewSize: CGFloat { CGFloat(size) * 9.5 / 14 }

  func columnFrames(in area: CGRect) -> [CGRect] {
    let count = columns.count
    guard placement == .fill else { return placement.frames(in: area, count: count) }
    let gap = min(16, area.width / CGFloat(count * 2))
    let width = (area.width - gap * CGFloat(count - 1)) / CGFloat(count)
    var frames = columns.indices.map {
      CGRect(
        x: area.minX + CGFloat($0) * (width + gap), y: area.minY, width: width, height: area.height)
    }
    // Let long keyboard shortcuts borrow room from the other column.
    if count == 2 {
      let preferred = columns.map { text in
        text.components(separatedBy: "\n").map { line -> CGFloat in
          let parts = line.components(separatedBy: "  ")
          guard parts.count == 2 else { return 0 }
          return (parts[0] as NSString).size(withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: previewSize, weight: .bold)
          ]).width + 6
            + (parts[1] as NSString).size(withAttributes: [
              .font: NSFont.systemFont(ofSize: previewSize)
            ]).width
        }.max() ?? 0
      }
      if preferred[0] + preferred[1] + gap <= area.width {
        let split = min(max(width, preferred[0]), area.width - gap - preferred[1])
        frames[0].size.width = split
        frames[1].origin.x = area.minX + split + gap
        frames[1].size.width = area.maxX - frames[1].minX
      }
    }
    return frames
  }
}
