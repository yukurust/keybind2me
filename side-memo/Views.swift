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

final class Preview: Surface {
  var note = Note() { didSet { needsDisplay = true } }
  var targetWidth: CGFloat = 1280
  var open: (() -> Void)?
  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) { open?() }
  override func resetCursorRects() {
    if open != nil { addCursorRect(bounds, cursor: .pointingHand) }
  }
  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    let fraction = max(0, min(1, (bounds.width - 384) / max(1, targetWidth - 384)))
    let scale = 1 + fraction * 0.36
    let pad = 15 * scale
    ("DockMemo" as NSString).draw(
      at: CGPoint(x: pad * 1.3, y: pad),
      withAttributes: [
        .font: NSFont.systemFont(ofSize: 13 * scale, weight: .semibold),
        .foregroundColor: NSColor.labelColor,
      ])
    ("↗" as NSString).draw(
      at: CGPoint(x: bounds.maxX - 2.4 * pad, y: pad * 0.8),
      withAttributes: [
        .font: NSFont.systemFont(ofSize: 17 * scale), .foregroundColor: NSColor.labelColor,
      ])
    let top = 42 + fraction * 54
    let area = CGRect(
      x: pad, y: top, width: bounds.width - 2 * pad,
      height: bounds.height - top - pad - fraction * 28)
    for (column, rect) in zip(
      note.columns, note.placement.frames(in: area, count: note.columns.count))
    {
      let path = NSBezierPath(roundedRect: rect, xRadius: pad, yRadius: pad)
      NSColor.textBackgroundColor.withAlphaComponent(0.68).setFill()
      path.fill()
      reflection(path, rect)
      let text = column.isEmpty ? "メモを書く…" : column
      (text as NSString).draw(
        with: rect.insetBy(dx: pad * 0.65, dy: pad * 0.8),
        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
        attributes: [
          .font: NSFont.systemFont(ofSize: CGFloat(note.size) * (0.75 + fraction * 0.25)),
          .foregroundColor: column.isEmpty ? NSColor.secondaryLabelColor : note.ink.color,
        ])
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
                      if i == book.active {
                        Image(systemName: "pin.fill").accessibilityLabel("画面端に表示中")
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
          Text(shelf.selected == book.active ? "画面端に表示中" : "プレビュー").foregroundStyle(.secondary)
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
