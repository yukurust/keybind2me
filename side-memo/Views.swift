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

func glass(_ content: NSView, radius: CGFloat = 30) -> NSView {
  content.autoresizingMask = [.width, .height]
  if #available(macOS 26, *) {
    let effect = NSGlassEffectView(frame: content.frame)
    effect.cornerRadius = radius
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

final class ColumnCard: NSView {
  init(_ scroll: NSScrollView) {
    super.init(frame: scroll.frame)
    scroll.frame = bounds.insetBy(dx: 6, dy: 7)
    scroll.autoresizingMask = [.width, .height]
    addSubview(scroll)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func draw(_ dirtyRect: NSRect) {
    let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 23, yRadius: 23)
    NSColor.textBackgroundColor.withAlphaComponent(0.76).setFill()
    path.fill()
    reflection(path, bounds)
  }
}

func reflection(_ path: NSBezierPath, _ bounds: CGRect) {
  NSGraphicsContext.saveGraphicsState()
  path.addClip()
  let light = NSColor.white
  NSGradient(colors: [light.withAlphaComponent(0.14), light.withAlphaComponent(0.01), .clear])?
    .draw(
      from: CGPoint(x: bounds.minX + bounds.width * 0.18, y: bounds.maxY + 20),
      to: CGPoint(x: bounds.minX + bounds.width * 0.32, y: bounds.maxY - 85),
      options: [.drawsBeforeStartingLocation])
  light.withAlphaComponent(0.42).setStroke()
  path.lineWidth = 2
  path.stroke()
  NSGraphicsContext.restoreGraphicsState()
}

class Surface: NSView {
  override func draw(_ dirtyRect: NSRect) {
    let rim = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 29, yRadius: 29)
    NSGradient(colors: [
      .white.withAlphaComponent(0.30), .systemCyan.withAlphaComponent(0.08),
      .systemIndigo.withAlphaComponent(0.13), .white.withAlphaComponent(0.18),
    ])?.draw(in: rim, angle: -54)
    reflection(rim, bounds)
  }
}

func plate(_ view: Preview, pixel: CGFloat) -> NSView {
  // Liquid Glass draws a hairline outside its sides. Keep it inside the window.
  let canvas = NSView(frame: view.frame)
  view.autoresizingMask = [.width, .height]
  let frame = canvas.bounds.insetBy(dx: pixel, dy: 0)
  let background = NSView(frame: CGRect(origin: .zero, size: frame.size))
  let effect = glass(background, radius: view.radius)
  effect.frame = frame
  effect.autoresizingMask = [.width, .height]
  effect.appearance = NSAppearance(named: .darkAqua)
  if #available(macOS 26, *), let glass = effect as? NSGlassEffectView {
    glass.style = .clear
    // Clear glass blurs more than the Dock. Let some of the backdrop through without
    // reducing the opacity of the text or highlights.
    let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    glass.tintColor = NSColor(white: 0.21, alpha: reduced ? 0.92 : 0.26)
    glass.alphaValue = reduced ? 1 : 0.8
  }
  canvas.addSubview(effect)
  canvas.addSubview(view)
  return canvas
}

final class Preview: NSView {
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
  var note = Note() { didSet { needsDisplay = true } }
  var trailing = false
  var baseWidth: CGFloat = 1
  var radius: CGFloat = 0
  var open: (() -> Void)?
  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) { open?() }
  override func resetCursorRects() {
    if open != nil { addCursorRect(bounds, cursor: .pointingHand) }
  }
  private func drawRim() {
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
  override func draw(_ dirtyRect: NSRect) {
    drawRim()
    let scale = max(0.6, bounds.width / max(1, baseWidth))
    let area = bounds.insetBy(dx: max(16, radius) * scale, dy: 4 * scale)
    let count = note.columns.count
    let gap = min(16 * scale, area.width / CGFloat(count * 2))
    let rects = note.placement.frames(in: area, count: count)
    let size = CGFloat(note.size) * scale * 9.5 / 14
    // Give a long key/description pair room when its neighbor has space.
    let preferred = note.columns.map { text in
      text.components(separatedBy: "\n").map { line -> CGFloat in
        let parts = line.components(separatedBy: "  ")
        guard parts.count == 2 else { return 0 }
        return (parts[0] as NSString).size(withAttributes: [
          .font: NSFont.monospacedSystemFont(ofSize: size, weight: .bold)
        ]).width + 6 * scale
          + (parts[1] as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size)])
          .width
      }.max() ?? 0
    }
    for (i, column) in note.columns.enumerated() {
      var rect = rects[i]
      if note.placement == .fill {
        rect.size.width = (area.width - gap * CGFloat(count - 1)) / CGFloat(count)
        rect.origin.x = area.minX + CGFloat(i) * (rect.width + gap)
        if count == 2 && preferred[0] + preferred[1] + gap <= area.width {
          let split = min(max(rect.width, preferred[0]), area.width - gap - preferred[1])
          if i == 0 {
            rect.size.width = split
          } else {
            rect.origin.x = area.minX + split + gap
            rect.size.width = area.maxX - rect.minX
          }
        }
      }
      guard rect.width > 0 else { continue }
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(rect: rect.insetBy(dx: -1, dy: -1)).addClip()
      NSGraphicsContext.current?.cgContext.setShadow(
        offset: CGSize(width: 0, height: -0.5), blur: 1.5,
        color: NSColor.black.withAlphaComponent(0.72).cgColor)
      let text = column.isEmpty ? "メモを書く…" : column
      let color = note.ink == .auto ? NSColor.white : note.ink.color
      var y = rect.minY
      for (lineNumber, line) in text.components(separatedBy: "\n").enumerated() {
        if y + size > rect.maxY { break }
        let parts = line.components(separatedBy: "  ")
        let pair = parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty
        let title = lineNumber == 0 && !pair
        let font =
          pair
          ? NSFont.monospacedSystemFont(ofSize: size, weight: .bold)
          : NSFont.systemFont(ofSize: title ? size + scale : size, weight: title ? .bold : .regular)
        let attrs: [NSAttributedString.Key: Any] = [
          .font: font, .foregroundColor: title && note.ink == .auto ? headings[i % 2] : color,
        ]
        if pair {
          let key = parts[0] as NSString
          let x = key.size(withAttributes: attrs).width + 6 * scale
          let detail = parts[1] as NSString
          let detailFont = NSFont.systemFont(ofSize: size)
          let width = x + detail.size(withAttributes: [.font: detailFont]).width
          NSGraphicsContext.saveGraphicsState()
          NSGraphicsContext.current?.cgContext.translateBy(x: rect.minX, y: y)
          NSGraphicsContext.current?.cgContext.scaleBy(x: min(1, rect.width / width), y: 1)
          key.draw(at: .zero, withAttributes: attrs)
          detail.draw(
            at: CGPoint(x: x, y: 0),
            withAttributes: [.font: detailFont, .foregroundColor: color.withAlphaComponent(0.88)])
          NSGraphicsContext.restoreGraphicsState()
        } else {
          let str = line as NSString
          let options: NSString.DrawingOptions = [
            .usesLineFragmentOrigin, .truncatesLastVisibleLine,
          ]
          let box = CGRect(x: rect.minX, y: y, width: rect.width, height: rect.maxY - y)
          str.draw(with: box, options: options, attributes: attrs)
          y += max(
            0,
            str.boundingRect(with: box.size, options: options, attributes: attrs).height - size
              * 1.25)
        }
        y += size * 1.35 - (title ? 1.5 * scale : 0)
      }
      NSGraphicsContext.restoreGraphicsState()
    }
  }
}

final class Columns: NSView {
  var placement = Placement.fill { didSet { needsLayout = true } }
  override func layout() {
    super.layout()
    guard !subviews.isEmpty else { return }
    for (view, rect) in zip(subviews, placement.frames(in: bounds, count: subviews.count)) {
      view.frame = rect
    }
  }
}

final class Shelf: ObservableObject {
  @Published var library = Library(notes: [Note()], active: 0)
  @Published var selected = 0
  @Published var left = false
}

struct Browser: View {
  @ObservedObject var shelf: Shelf
  let create: () -> Void
  let choose: (Int, Bool) -> Void
  @State private var query = ""
  var body: some View {
    let book = shelf.library
    let note = book.notes[shelf.selected]
    HStack(spacing: 18) {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Text("メモ").font(.title.bold())
          Spacer()
          Button(action: create) { Label("新規", systemImage: "square.and.pencil") }
        }
        TextField("メモを検索", text: $query).textFieldStyle(.roundedBorder)
        ScrollView {
          LazyVStack(spacing: 6) {
            ForEach(book.notes.indices, id: \.self) { i in
              let item = book.notes[i]
              if query.isEmpty
                || item.columns.contains(where: { $0.localizedCaseInsensitiveContains(query) })
              {
                Button {
                  shelf.selected = i
                } label: {
                  VStack(alignment: .leading, spacing: 6) {
                    Text(item.title).font(.headline).lineLimit(1)
                    HStack {
                      Text(item.modified.formatted(date: .numeric, time: .shortened))
                      Spacer()
                      if item.id == book.leftID {
                        Text("左")
                      } else if item.id == book.rightID {
                        Text("右")
                      }
                    }.font(.caption).foregroundStyle(.secondary)
                  }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                      shelf.selected == i ? Color.accentColor.opacity(0.2) : .clear,
                      in: RoundedRectangle(cornerRadius: 14)
                    )
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
              }
            }
          }
        }
      }.padding(16).frame(width: 250).shelfGlass()
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          Picker("表示先", selection: $shelf.left) {
            Text("左").tag(true)
            Text("右").tag(false)
          }.pickerStyle(.segmented).frame(width: 150)
          Spacer()
          Button("画面端に表示") { choose(shelf.selected, false) }
          Button("表示して編集") { choose(shelf.selected, true) }.buttonStyle(.borderedProminent)
        }
        GeometryReader { geo in
          let frames = note.placement.frames(
            in: CGRect(origin: .zero, size: geo.size), count: note.columns.count)
          ForEach(note.columns.indices, id: \.self) { i in
            let rect = frames[i]
            ScrollView {
              Text(note.columns[i].isEmpty ? "空のメモ" : note.columns[i])
                .font(.system(size: CGFloat(note.size))).foregroundStyle(
                  Color(nsColor: note.ink.color)
                )
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }.frame(width: rect.width, height: rect.height)
              .background(
                Color(nsColor: .textBackgroundColor).opacity(0.72),
                in: RoundedRectangle(cornerRadius: 18)
              )
              .position(x: rect.midX, y: rect.midY)
          }
        }
      }.padding(12)
    }.padding(18).background(
      LinearGradient(
        colors: [.cyan.opacity(0.09), .indigo.opacity(0.14)], startPoint: .topLeading,
        endPoint: .bottomTrailing))
  }
}

extension View {
  @ViewBuilder func shelfGlass() -> some View {
    if #available(macOS 26, *) {
      self.glassEffect(.regular, in: .rect(cornerRadius: 24))
    } else {
      self.background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24))
    }
  }
}
