import Cocoa
import ServiceManagement
import SwiftUI

struct GuideRow: Identifiable {
    let id: Int
    let section: String
    let item: CheatSheetItem
    let group: Int

    func matches(_ query: String) -> Bool {
        let keys = item.key.replacingOccurrences(of: "/", with: "")
        let text = "\(section) \(item.detail) \(item.key) \(keys)"
        return query.split(whereSeparator: { $0.isWhitespace }).allSatisfy {
            text.localizedCaseInsensitiveContains(String($0))
        }
    }
}

final class GuideModel: ObservableObject {
    static func usesOnishi(_ config: String) -> Bool {
        !config.split(separator: "\n").contains {
            let line = $0.filter { !$0.isWhitespace && $0 != "'" && $0 != "\"" }
            return line.hasPrefix("alt-h=focusleft")
        }
    }

    let onishi: Bool
    let fixed: [CheatSheetSection]
    @Published var vimium = VimiumSheet.load() {
        didSet { selection = 0 }
    }
    @Published var query = "" {
        didSet { selection = 0 }
    }
    @Published var selection = 0

    init() {
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".aerospace.toml")
        onishi = Self.usesOnishi((try? String(contentsOf: file, encoding: .utf8)) ?? "")
        fixed = Shortcuts.sections(onishi: onishi)
    }

    var rows: [GuideRow] {
        var result = [GuideRow]()
        for (index, section) in (fixed + vimium).enumerated() {
            let title = index < fixed.count ? section.title : "Vimium · " + section.title
            for item in section.items {
                let row = GuideRow(id: result.count, section: title, item: item, group: min(index, 2))
                if row.matches(query) { result.append(row) }
            }
        }
        return result
    }

    func move(_ delta: Int) {
        selection = max(0, min(selection + delta, rows.count - 1))
    }
}

private struct GuideView: View {
    @ObservedObject var model: GuideModel
    @Environment(\.colorScheme) private var scheme
    @FocusState private var searching: Bool

    private var colors: [Color] {
        scheme == .dark ? [.cyan, .green, .orange] : [
            Color(red: 0.04, green: 0.32, blue: 0.64),
            Color(red: 0.04, green: 0.40, blue: 0.22),
            Color(red: 0.60, green: 0.26, blue: 0.02),
        ]
    }
    @State private var login = SMAppService.mainApp.status
    @State private var failure: String?
    let dismiss: () -> Void

    var body: some View {
        let rows = model.rows
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("アプリ名、キー、操作を検索", text: $model.query)
                    .textFieldStyle(.plain).focused($searching)
                    .onAppear { searching = true }
                    .onReceive(NotificationCenter.default.publisher(for: .guideSearch)) { _ in searching = true }
                Menu {
                    Button(login == .notRegistered ? "ログイン時に起動する" : "ログイン時の起動を解除") {
                        do {
                            if SMAppService.mainApp.status == .notRegistered {
                                try SMAppService.mainApp.register()
                            } else {
                                try SMAppService.mainApp.unregister()
                            }
                            login = SMAppService.mainApp.status
                            if login == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                        } catch { failure = error.localizedDescription }
                    }
                    Divider()
                    Button("Keybind2me を終了") { NSApp.terminate(nil) }.keyboardShortcut("q")
                } label: { Image(systemName: "gearshape") }
                .menuStyle(.borderlessButton).fixedSize().help("設定")
                Button(action: dismiss) { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("閉じる（Esc）")
            }
            .font(.system(size: 17)).padding(20)
            Divider()
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 3) {
                        Color.clear.frame(height: 0).id("top")
                        ForEach(rows) { row in
                            if row.id == 0 || rows[row.id - 1].section != row.section {
                                Text(row.section).font(.headline)
                                    .foregroundStyle(colors[row.group])
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.top, 10).padding(.horizontal, 12)
                            }
                            HStack {
                                Text(row.item.detail)
                                Spacer()
                                Text(row.item.key).font(.system(.body, design: .monospaced).weight(.medium))
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            }
                            .padding(.horizontal, 12).padding(.vertical, 4)
                            .background(Color.accentColor.opacity(row.id == model.selection ? 0.18 : 0),
                                        in: RoundedRectangle(cornerRadius: 9))
                            .contentShape(Rectangle()).onTapGesture { model.selection = row.id }
                            .id(row.id)
                        }
                        if rows.isEmpty { ContentUnavailableView.search(text: model.query) }
                    }.padding(10)
                }
                .onChange(of: model.selection) { _, value in scroll.scrollTo(value) }
                .onChange(of: model.query) { _, _ in scroll.scrollTo("top", anchor: .top) }
            }
            Divider()
            HStack {
                Label("Keybind2me", systemImage: "keyboard").fontWeight(.semibold)
                Text(model.onishi ? "大西配列  k t n s" : "h j k l")
                Spacer()
                Text("\(rows.count) 件     ↑ ↓ 移動     ⌘F 検索     Esc 閉じる")
            }.font(.callout).foregroundStyle(.secondary).padding(16)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login = SMAppService.mainApp.status
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.primary.opacity(0.13)))
        .alert("ログイン項目を変更できません", isPresented: Binding(get: { failure != nil },
            set: { _ in failure = nil })) { Button("OK") {} } message: { Text(failure ?? "") }
    }
}

private extension Notification.Name {
    static let guideSearch = Notification.Name("Keybind2me.Search")
}

final class GuidePanel: NSPanel {
    private let model: GuideModel
    override var canBecomeKey: Bool { true }

    init(model: GuideModel) {
        self.model = model
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        title = "Keybind2me"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        contentView = ClearHostingView(rootView: GuideView(model: model) { [weak self] in self?.dismissGuide() })
    }

    func showGuide() {
        model.query = ""
        let area = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 640, height: 620)
        let w = min(600, area.width - 24), h = min(600, area.height - 24)
        setFrame(NSRect(x: area.midX - w/2, y: area.midY - h/2, width: w, height: h), display: true)
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: .guideSearch, object: nil)
    }

    func dismissGuide() {
        orderOut(nil)
        NSApp.hide(nil)
        NSApp.unhideWithoutActivation()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, (firstResponder as? NSTextView)?.hasMarkedText() != true {
            switch event.keyCode {
            case 53: dismissGuide(); return
            case 125: model.move(1); return
            case 126: model.move(-1); return
            default: break
            }
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case "w": dismissGuide(); return true
            case "f": NotificationCenter.default.post(name: .guideSearch, object: nil); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    func installMenus() {
        let bar = NSMenu()
        let menu = NSMenu(title: "編集")
        bar.addItem(withTitle: "編集", action: nil, keyEquivalent: "").submenu = menu
        menu.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: "すべて選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        menu.addItem(withTitle: "終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        NSApp.mainMenu = bar
    }
}
