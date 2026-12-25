import AppKit
import SwiftUI

// Palette and panel scrolling adapted from KeyLens (MIT, Copyright (c) 2026 yukurust).
private enum Theme {
  static func gray(_ light: CGFloat, _ dark: CGFloat, alpha: CGFloat = 1, darkAlpha: CGFloat? = nil)
    -> Color
  {
    Color(
      nsColor: NSColor(name: nil) { appearance in
        let night = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let value = night ? dark : light
        return NSColor(
          srgbRed: value, green: value, blue: value, alpha: night ? darkAlpha ?? alpha : alpha)
      })
  }
  static let frame = gray(0.96, 0.07, alpha: 0.24, darkAlpha: 0.60)
  static let pane = gray(0.978, 0.097)
  static let card = gray(1, 0.108)
  static let border = gray(0.89, 0.178)
  static let text = gray(0.045, 0.965)
  static let secondary = gray(0.42, 0.65)
  static let control = gray(0.955, 0.16)
  static let outline = gray(0.86, 0.25)
  static let selection = gray(0, 1, alpha: 0.09, darkAlpha: 0.075)
}

private struct Backdrop: NSViewRepresentable {
  func makeNSView(context: Context) -> NSVisualEffectView {
    let effect = NSVisualEffectView()
    effect.material = .sidebar
    effect.blendingMode = .behindWindow
    return effect
  }
  func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

// Match KeyLens even when the system preference is “Always show scroll bars”.
// Keep a stable document view so a status refresh preserves the scroll offset.
private struct PanelScroll<Content: View>: NSViewRepresentable {
  @ViewBuilder let content: () -> Content

  final class Clip: NSClipView {
    override var isFlipped: Bool { true }
  }

  final class Scroll: NSScrollView {
    override var scrollerStyle: NSScroller.Style {
      get { .overlay }
      set { super.scrollerStyle = .overlay }
    }
  }

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = Scroll()
    let clip = Clip()
    scroll.contentView = clip
    scroll.drawsBackground = false
    scroll.automaticallyAdjustsContentInsets = false
    scroll.hasVerticalScroller = true
    scroll.scrollerStyle = .overlay
    scroll.autohidesScrollers = true
    scroll.verticalScroller?.controlSize = .small
    let document = NSHostingView(rootView: content())
    document.sizingOptions = [.intrinsicContentSize]
    document.translatesAutoresizingMaskIntoConstraints = false
    scroll.documentView = document
    NSLayoutConstraint.activate([
      document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
      document.topAnchor.constraint(equalTo: clip.topAnchor),
      document.widthAnchor.constraint(equalTo: clip.widthAnchor),
    ])
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    (scroll.documentView as? NSHostingView<Content>)?.rootView = content()
  }
}

private struct ActionStyle: ButtonStyle {
  var primary = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 13, weight: primary ? .semibold : .medium))
      .foregroundStyle(primary ? Theme.gray(1, 0.07) : Theme.text)
      .padding(.horizontal, 13).padding(.vertical, 7)
      .background(primary ? Theme.gray(0.09, 0.92) : Theme.control, in: .rect(cornerRadius: 8))
      .overlay {
        RoundedRectangle(cornerRadius: 8).strokeBorder(
          primary ? .clear : Theme.outline, lineWidth: 0.75)
      }
      .contentShape(Rectangle()).opacity(configuration.isPressed ? 0.72 : 1)
  }
}

extension View {
  fileprivate func card() -> some View {
    padding(16).frame(maxWidth: .infinity, alignment: .leading)
      .background(Theme.card, in: .rect(cornerRadius: 14))
      .overlay {
        RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border, lineWidth: 0.75)
          .allowsHitTesting(false)
      }
  }
}

struct Browser: View {
  @ObservedObject var shelf: Shelf
  @ObservedObject var settings: GlassSettings
  let addFiles: () -> Void
  let remove: (Int) -> Void
  let create: () -> Void
  let choose: (Int, Bool) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var query = ""
  @FocusState private var searching: Bool
  @State private var referenceText = ""
  private var matches: [Int] {
    shelf.library.notes.indices.filter { index in
      let note = shelf.library.notes[index]
      return query.isEmpty || note.title.localizedStandardContains(query)
        || note.columns.contains { $0.localizedStandardContains(query) }
    }
  }

  var body: some View {
    let results = matches
    return HStack(spacing: 0) {
      sidebar(results).frame(width: 212)
      Group {
        switch shelf.page {
        case .notes: preview
        case .references: references
        case .settings: preferences
        }
      }
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: shelf.selected)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(Theme.pane)
      .clipShape(.rect(cornerRadius: 14))
      .overlay {
        RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border, lineWidth: 0.5)
          .allowsHitTesting(false)
      }
      .padding([.top, .bottom, .trailing], 8)
    }
    .foregroundStyle(Theme.text).font(.system(size: 13)).buttonStyle(ActionStyle())
    .background(Theme.frame).background(Backdrop()).ignoresSafeArea(.container, edges: .top)
    .onChange(of: shelf.searchRequest) { searching = true }
  }

  private func sidebar(_ results: [Int]) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 38, height: 38)
        VStack(alignment: .leading, spacing: 2) {
          Text("DockMemo").font(.system(size: 15, weight: .semibold))
          Text("Dock の左右にメモを表示").font(.system(size: 10, weight: .medium)).foregroundStyle(
            Theme.secondary)
        }
      }.padding(.horizontal, 18).padding(.top, 42).padding(.bottom, 16)
      HStack(spacing: 7) {
        Image(systemName: "magnifyingglass")
        TextField("メモを検索", text: $query).textFieldStyle(.plain).focused($searching)
          .onSubmit { if let first = matches.first { select(first) } }
        if !query.isEmpty {
          Button {
            query = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }
          .buttonStyle(.plain).accessibilityLabel("検索をクリア")
        }
      }.foregroundStyle(Theme.secondary).padding(.horizontal, 9).frame(height: 30)
        .background(Theme.control, in: .rect(cornerRadius: 7))
        .overlay {
          RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.outline, lineWidth: 0.5)
            .allowsHitTesting(false)
        }
        .padding(.horizontal, 12).padding(.bottom, 12)
      HStack {
        Text("メモ").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
        Spacer()
        Button(action: create) { Label("新規", systemImage: "square.and.pencil") }
          .buttonStyle(.plain).help("新しいメモ（⌘N）")
      }.padding(.horizontal, 18).padding(.bottom, 8)
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 4) {
            if results.isEmpty {
              Text("該当するメモはありません").foregroundStyle(Theme.secondary).font(.system(size: 12))
            }
            ForEach(results, id: \.self) { index in
              let note = shelf.library.notes[index]
              let side =
                note.id == shelf.library.leftID ? "左" : note.id == shelf.library.rightID ? "右" : ""
              row(
                note.title, "note.text", shelf.page == .notes && shelf.selected == index,
                detail: note.modified.formatted(date: .numeric, time: .shortened), side: side
              ) {
                select(index)
              }
            }
          }.padding(.horizontal, 10)
        }
        .onChange(of: shelf.selected, initial: true) { proxy.scrollTo(shelf.selected) }
      }
      Divider().padding(.horizontal, 16).padding(.vertical, 10)
      VStack(spacing: 4) {
        row("資料", "books.vertical", shelf.page == .references) { shelf.page = .references }
        row("設定", "gearshape", shelf.page == .settings) { shelf.page = .settings }
      }.padding(.horizontal, 10).padding(.bottom, 18)
    }
  }

  private func select(_ index: Int) {
    shelf.selected = index
    shelf.page = .notes
    searching = false
  }

  private func row(
    _ title: String, _ icon: String, _ active: Bool, detail: String? = nil,
    side: String = "", action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 9) {
        Image(systemName: icon).frame(width: 18)
        VStack(alignment: .leading, spacing: 3) {
          Text(title).fontWeight(active ? .semibold : .medium).lineLimit(1)
          if let detail {
            Text(detail).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(1)
          }
        }
        Spacer(minLength: 0)
        if !side.isEmpty { Text(side).font(.system(size: 11)).foregroundStyle(Theme.secondary) }
      }.padding(.horizontal, 12).padding(.vertical, 8)
        .background(active ? Theme.selection : .clear, in: .rect(cornerRadius: 8))
        .contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
  }

  private func heading(_ title: String, _ subtitle: String) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(title).font(.system(size: 22, weight: .semibold)).lineLimit(1)
      Text(subtitle).foregroundStyle(Theme.secondary)
    }
  }

  private var preview: some View {
    let note = shelf.library.notes[shelf.selected]
    return VStack(alignment: .leading, spacing: 18) {
      heading(note.title, "更新日時　" + note.modified.formatted(date: .numeric, time: .shortened))
      HStack {
        Picker("表示先", selection: $shelf.left) {
          Text("左").tag(true)
          Text("右").tag(false)
        }.pickerStyle(.segmented).frame(width: 150)
        Spacer()
        Button("画面端に表示") { choose(shelf.selected, false) }
        Button("表示して編集") { choose(shelf.selected, true) }.buttonStyle(ActionStyle(primary: true))
      }
      GeometryReader { geo in
        let frames = note.placement.frames(
          in: CGRect(origin: .zero, size: geo.size), count: note.columns.count)
        ForEach(note.columns.indices, id: \.self) { i in
          let rect = frames[i]
          PanelScroll {
            Text(note.columns[i].isEmpty ? "空のメモ" : note.columns[i])
              .font(.system(size: CGFloat(note.size))).foregroundStyle(
                Color(nsColor: note.ink.color)
              )
              .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
              .frame(width: max(0, rect.width), alignment: .leading)
          }.frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
        }
      }.id(note.id).card()
    }.padding(.horizontal, 32).padding(.top, 34).padding(.bottom, 30)
  }

  private var references: some View {
    let index = shelf.guideIndex
    let names =
      shelf.guides.map(\.name) + shelf.paths.map { URL(fileURLWithPath: $0).lastPathComponent }
    return VStack(alignment: .leading, spacing: 18) {
      heading("資料", "ショートカットや追加したテキストを参照できます。")
      HStack {
        Picker("資料", selection: $shelf.guideIndex) {
          ForEach(names.indices, id: \.self) { i in Text(names[i]).tag(i) }
        }.labelsHidden().frame(maxWidth: .infinity)
        Button("資料を追加…", action: addFiles)
        if index >= shelf.guides.count {
          Button("一覧から外す") { remove(index - shelf.guides.count) }
        }
      }
      GeometryReader { geometry in
        PanelScroll {
          Text(referenceText).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: geometry.size.width, alignment: .leading)
        }
      }.id(index).card()
        .task(id: index) {
          if shelf.guides.indices.contains(index) {
            referenceText = shelf.guides[index].body
          } else {
            let file = index - shelf.guides.count
            guard shelf.paths.indices.contains(file) else { return }
            let path = shelf.paths[file]
            referenceText = ""
            let text = await Task.detached {
              try? String(contentsOfFile: path, encoding: .utf8)
            }.value
            guard !Task.isCancelled else { return }
            referenceText = text ?? "資料を読み込めません。"
          }
        }
    }.padding(.horizontal, 32).padding(.top, 34).padding(.bottom, 30)
  }

  private var preferences: some View {
    GeometryReader { geometry in
      PanelScroll {
        VStack(alignment: .leading, spacing: 18) {
          heading("設定", "Dock の左右に表示するメモの外観を設定します。")
          VStack(alignment: .leading, spacing: 10) {
            HStack {
              Text("高度な外観効果").font(.system(size: 14, weight: .semibold))
              Spacer()
              Toggle("高度な外観効果", isOn: Binding(get: { settings.selected }, set: settings.setEnabled))
                .labelsHidden().toggleStyle(.switch).tint(Theme.gray(0.065, 0.46))
            }
            Text("画面収録でメモの背景を取得し、Dock のような質感にします。オフにすると取得を止め、純正 Clear に切り替えます。")
              .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            Text("現在の表示　" + settings.status).fontWeight(.medium)
          }.card()
          if settings.selected {
            VStack(alignment: .leading, spacing: 10) {
              Text("画面収録").font(.system(size: 14, weight: .semibold))
              Text("「A　Dock の質感」には画面収録の許可が必要です。メモと「閉じる」ボタンの背景画像は描画にだけ使い、保存や送信はしません。音声も取得しません。")
                .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
              HStack {
                Button("画面収録の用途と許可…", action: settings.explain)
                Button("背景の取得を再試行", action: settings.retry)
              }
            }.card()
          }
        }.padding(.horizontal, 32).padding(.top, 34).padding(.bottom, 30)
          .foregroundStyle(Theme.text).font(.system(size: 13)).buttonStyle(ActionStyle())
          .frame(width: geometry.size.width, alignment: .leading)
      }
    }
  }
}
