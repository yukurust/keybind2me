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
    effect.style = .regular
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
}

struct Browser: View {
  @ObservedObject var shelf: Shelf
  let create: () -> Void
  let choose: (Int, Bool) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private var fade: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.16) }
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
                      shelf.selected == i
                        ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor) : .clear,
                      in: RoundedRectangle(cornerRadius: 14)
                    )
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
              }
            }
          }.animation(fade, value: query).animation(fade, value: shelf.selected)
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
                .regularMaterial,
                in: RoundedRectangle(cornerRadius: 18)
              )
              .position(x: rect.midX, y: rect.midY)
          }
        }.id(note.id).transition(.opacity)
      }.padding(12).animation(fade, value: note.id)
    }.padding(18)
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
