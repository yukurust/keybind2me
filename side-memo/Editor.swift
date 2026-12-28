import AppKit

// Keep the text legible over bright and dark windows without dimming Clear
// or adding a shadow attribute to text that can be copied out of the memo.
extension NSView {
  fileprivate func setGlassTextShadow() {
    guard #available(macOS 26, *) else { return }
    let outline = NSShadow()
    outline.shadowBlurRadius = 1.25
    outline.shadowColor = .textBackgroundColor
    wantsLayer = true
    shadow = outline
  }
}

// Keep the close control's hit target independent of the one-pixel glass inset.
class MemoSurface: GlassTarget {
  // A specular highlight follows the pointer without moving the backdrop.
  private let light = CAGradientLayer()
  private let rim = CAShapeLayer()
  private(set) var radius: CGFloat = 0

  override func mouseMoved(with event: NSEvent) {
    guard !Motion.reduced, !bounds.isEmpty, window?.ignoresMouseEvents == false else { return }
    if light.superlayer == nil {
      wantsLayer = true
      light.type = .radial
      light.colors = [NSColor.white.withAlphaComponent(0.57).cgColor, NSColor.clear.cgColor]
      light.mask = rim
      rim.fillColor = nil
      rim.strokeColor = NSColor.white.cgColor
      rim.lineWidth = 2.5
      light.opacity = 0
      layer?.addSublayer(light)
    }
    let point = convert(event.locationInWindow, from: nil)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    light.frame = bounds
    rim.path = CGPath(
      roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5),
      cornerWidth: radius - 1.5, cornerHeight: radius - 1.5, transform: nil)
    light.startPoint = CGPoint(x: point.x / bounds.width, y: point.y / bounds.height)
    light.endPoint = CGPoint(x: (point.x + 96) / bounds.width, y: (point.y + 96) / bounds.height)
    CATransaction.commit()
  }

  override func applyPressure(_ value: CGFloat) {
    super.applyPressure(value)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    light.opacity = Float(max(0, value))
    CATransaction.commit()
  }

  let material = glass(GlassControlContent())
  private var backdrop: NSImageView?
  var hasBackdrop: Bool { backdrop != nil }
  var grouped = false {
    didSet { material.isHidden = grouped || hasBackdrop }
  }

  // Keep native glass alive under the same hit area. Only replace the
  // background; never snapshot the editor, button or its text.
  func setBackdrop(_ image: CGImage?) {
    guard let image else {
      material.isHidden = grouped
      backdrop?.removeFromSuperview()
      backdrop = nil
      return
    }
    if backdrop == nil {
      let picture = NSImageView(frame: bounds)
      picture.imageScaling = .scaleNone
      picture.setAccessibilityElement(false)
      addSubview(picture, positioned: .below, relativeTo: material)
      backdrop = picture
    }
    backdrop?.image = NSImage(cgImage: image, size: bounds.size)
    material.isHidden = true
  }

  override func setFrameSize(_ newSize: NSSize) {
    if newSize != frame.size, hasBackdrop { setBackdrop(nil) }
    super.setFrameSize(newSize)
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    setBackdrop(nil)
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    addSubview(material)
  }
  required init?(coder: NSCoder) { fatalError() }

  // The closest match to the Dock's visible corner on a 71 pt shelf was 21.3 pt.
  static func radius(for size: CGSize) -> CGFloat { min(size.width / 2, size.height * 0.30) }

  func fitGlass(to base: CGSize) {
    guard base.width > 0, !bounds.isEmpty else { return }
    radius = Self.radius(for: base) * bounds.width / base.width
    let pixel = 1 / (window?.backingScaleFactor ?? 1)
    if #available(macOS 26, *), let glass = material as? NSGlassEffectView {
      // The outside hairline extends one physical pixel beyond all four edges.
      glass.frame = bounds.insetBy(dx: pixel, dy: pixel)
      glass.cornerRadius = radius
      (glass.contentView as? GlassControlContent)?.radius = radius
    } else {
      material.frame = bounds.insetBy(dx: pixel, dy: 0)
      material.layer?.cornerRadius = radius
    }
  }
}

final class MemoCloseView: MemoSurface {
  weak var joint: GlassJoint?
  private var direction: CGFloat = 0

  override func mouseMoved(with event: NSEvent) {
    super.mouseMoved(with: event)
    guard !Motion.reduced, !bounds.isEmpty else { return }
    direction = convert(event.locationInWindow, from: nil).x / bounds.width - 0.5
    joint?.pull(strength, toward: direction)
  }

  override func applyPressure(_ value: CGFloat) {
    super.applyPressure(value)
    joint?.pull(value, toward: direction)
  }

  // Both materials stay put while the label fades. A transparent button
  // still has to accept the very next click, even on the first frame.
  var reveal: CGFloat = 1 {
    didSet { button.alphaValue = reveal }
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    frame.contains(point) ? button : nil
  }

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
    button.setGlassTextShadow()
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
  weak var ribbon: EditorGlass?
  private var pointer = CGPoint.zero
  var touch: (x: CGFloat, strength: CGFloat)? {
    let depth = pointer.y - bounds.minY  // MemoCard uses flipped coordinates.
    guard ribbon != nil, strength != 0, depth < 48 else { return nil }
    return (pointer.x, strength * Motion.ease(1 - depth / 48))
  }

  override func mouseMoved(with event: NSEvent) {
    super.mouseMoved(with: event)
    guard let ribbon, !Motion.reduced else { return }
    let wasTouching = touch != nil
    pointer = convert(event.locationInWindow, from: nil)
    if wasTouching || touch != nil { ribbon.invalidateRibbon() }
  }

  override func applyPressure(_ value: CGFloat) {
    let wasTouching = touch != nil
    super.applyPressure(value)
    if wasTouching || touch != nil { ribbon?.invalidateRibbon() }
  }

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
    columns.setGlassTextShadow()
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

  func display(_ note: Note, size: CGSize, delegate: NSTextViewDelegate) {
    if frame.isEmpty { frame = CGRect(origin: .zero, size: size) }
    let replace = noteID != note.id || editors.count != note.columns.count
    if replace {
      if noteID != note.id { window?.undoManager?.removeAllActions() }
      noteID = note.id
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
      MemoStyle(note: note).apply(to: editor)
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

  // TextKit undo records target specific views. Restore those same views
  // when undoing a structural edit so earlier typing remains undoable.
  var columnBoxes: [NSScrollView] { editors.map { $0.enclosingScrollView! } }

  func restoreColumns(_ boxes: [NSScrollView]) {
    columns.subviews = boxes
    editors = boxes.map { $0.documentView as! NSTextView }
    editors.forEach(updateEditing)
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    scaleContents()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    fitGlass(to: base)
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
  var size: CGFloat { note.previewSize }

  func apply(to editor: NSTextView) {
    guard let storage = editor.textStorage, !editor.hasMarkedText() else { return }
    let color = note.ink.color
    let paragraph = NSMutableParagraphStyle()
    paragraph.maximumLineHeight = size * 1.32
    paragraph.minimumLineHeight = size * 1.32
    let plain: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: size), .foregroundColor: color,
      .paragraphStyle: paragraph,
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
        if #unavailable(macOS 26), note.ink == .auto {
          storage.addAttribute(
            .foregroundColor, value: NSColor.secondaryLabelColor,
            range: NSRange(location: split, length: contentsEnd - split))
        }
      } else if start == 0 {
        storage.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: size + 1), range: range)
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
