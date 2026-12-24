import AppKit
import ServiceManagement
import UniformTypeIdentifiers

final class Panel: NSPanel {
  override var canBecomeKey: Bool { true }
}

final class DockMemo: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSSearchFieldDelegate,
  NSLayoutManagerDelegate
{
  let prefs = UserDefaults.standard
  let memo = Memo(
    directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("DockMemo"))
  let panel = Panel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
  let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  let pages = NSPopUpButton()
  let search = NSSearchField()
  let footer = NSTextField(labelWithString: "")
  let editor = NSTextView()
  let reference = NSTextView()
  let scroll = NSScrollView()
  let pin = NSButton()
  let side = NSButton()
  var guides: [Guide] = []
  var pendingSave: Timer?
  var dirty = false
  var current: NSTextView { pages.indexOfSelectedItem == 0 ? editor : reference }
  var left: Bool { prefs.bool(forKey: "left") }
  var pinned: Bool { prefs.bool(forKey: "pinned") }
  var files: [String] { prefs.stringArray(forKey: "references") ?? [] }

  func applicationDidFinishLaunching(_ notification: Notification) {
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.isReleasedWhenClosed = false
    let glass = NSVisualEffectView()
    glass.material = .sidebar
    glass.blendingMode = .behindWindow
    glass.state = .active
    glass.wantsLayer = true
    glass.layer?.cornerRadius = 23
    glass.layer?.cornerCurve = .continuous
    glass.layer?.masksToBounds = true
    glass.layer?.borderWidth = 1
    glass.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
    panel.contentView = glass

    status.button?.image = NSImage(
      systemSymbolName: "note.text", accessibilityDescription: "DockMemo")
    status.button?.toolTip = "DockMemo"
    status.button?.target = self
    status.button?.action = #selector(toggle)

    let logo = NSImageView(image: NSImage(named: NSImage.applicationIconName)!)
    logo.widthAnchor.constraint(equalToConstant: 30).isActive = true
    logo.heightAnchor.constraint(equalToConstant: 30).isActive = true
    let title = NSTextField(labelWithString: "DockMemo")
    title.font = .systemFont(ofSize: 17, weight: .semibold)
    let close = NSButton()
    let more = NSButton()
    for (button, action) in [
      (pin, #selector(togglePin)), (side, #selector(switchSide)), (more, #selector(options)),
      (close, #selector(hide)),
    ] {
      button.isBordered = false
      button.target = self
      button.action = action
      button.widthAnchor.constraint(equalToConstant: 26).isActive = true
      button.heightAnchor.constraint(equalToConstant: 26).isActive = true
    }
    symbol(close, "xmark", "閉じる（⌘W）")
    symbol(more, "ellipsis.circle", "設定と資料")
    updateButtons()
    let header = NSStackView(views: [logo, title, NSView(), side, pin, more, close])
    header.spacing = 5
    guides = Guide.builtins(home: FileManager.default.homeDirectoryForCurrentUser)
    reloadPages()
    pages.target = self
    pages.action = #selector(changePage)
    pages.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    search.placeholderString = "ページ内を検索"
    search.delegate = self
    search.target = self
    search.action = #selector(nextMatch)
    search.sendsWholeSearchString = true
    search.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let tools = NSStackView(views: [pages, search])
    pages.widthAnchor.constraint(equalToConstant: 130).isActive = true
    footer.font = .systemFont(ofSize: 12, weight: .medium)
    footer.textColor = .secondaryLabelColor
    footer.lineBreakMode = .byTruncatingMiddle
    footer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    let card = NSView()
    card.wantsLayer = true
    card.layer?.cornerRadius = 15
    card.layer?.cornerCurve = .continuous
    card.layer?.masksToBounds = true
    card.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
    card.addSubview(scroll)
    scroll.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: card.topAnchor),
      scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor),
    ])
    let stack = NSStackView(views: [header, tools, card, footer])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false
    glass.addSubview(stack)
    for view in stack.views {
      view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: glass.topAnchor, constant: 16),
      stack.bottomAnchor.constraint(equalTo: glass.bottomAnchor, constant: -16),
      stack.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -16),
    ])
    position()
    glass.layoutSubtreeIfNeeded()
    for view in [editor, reference] {
      view.isRichText = false
      view.layoutManager?.delegate = self
      view.drawsBackground = false
      view.isVerticallyResizable = true
      view.autoresizingMask = [.width]
      view.textContainer?.widthTracksTextView = true
      view.textContainerInset = NSSize(width: 10, height: 16)
      view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
      view.textColor = .labelColor
      view.isAutomaticQuoteSubstitutionEnabled = false
      view.isAutomaticDashSubstitutionEnabled = false
      view.isAutomaticTextReplacementEnabled = false
      view.isAutomaticSpellingCorrectionEnabled = false
    }
    reference.isEditable = false
    editor.allowsUndo = true
    editor.delegate = self
    do { editor.string = try memo.read() } catch {
      editor.isEditable = false
      alert(error)
    }
    changePage()
    show()
  }

  func layoutManager(
    _ layoutManager: NSLayoutManager, lineSpacingAfterGlyphAt glyphIndex: Int,
    withProposedLineFragmentRect rect: NSRect
  ) -> CGFloat { 5 }

  func symbol(_ button: NSButton, _ name: String, _ help: String) {
    button.image = NSImage(systemSymbolName: name, accessibilityDescription: help)
    button.toolTip = help
  }

  func updateButtons() {
    symbol(side, left ? "sidebar.right" : "sidebar.left", left ? "右端へ移動（⌘⇧L）" : "左端へ移動（⌘⇧L）")
    symbol(pin, pinned ? "pin.fill" : "pin", pinned ? "固定を解除（⌘P）" : "最前面に固定（⌘P）")
    pin.contentTintColor = pinned ? .controlAccentColor : .labelColor
    panel.level = pinned ? .floating : .normal
  }

  func position() {
    guard let screen = panel.screen ?? NSScreen.main else { return }
    let area = screen.visibleFrame.insetBy(dx: 12, dy: 12)
    let width = min(344, area.width)
    let height = min(690, area.height)
    panel.setFrame(
      NSRect(
        x: left ? area.minX : area.maxX - width, y: area.midY - height / 2, width: width,
        height: height), display: true)
  }

  func applicationDidChangeScreenParameters(_ notification: Notification) { position() }
  @objc func switchSide() {
    prefs.set(!left, forKey: "left")
    updateButtons()
    position()
  }
  @objc func togglePin() {
    prefs.set(!pinned, forKey: "pinned")
    updateButtons()
  }
  @objc func toggle() { panel.isVisible ? hide() : show() }
  @objc func hide() {
    save()
    panel.orderOut(nil)
  }
  func show() {
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(current)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    show()
    return true
  }

  func reloadPages() {
    pages.removeAllItems()
    pages.addItem(withTitle: "メモ")
    for name in guides.map(\.name) + files.map({ URL(fileURLWithPath: $0).lastPathComponent }) {
      pages.menu?.addItem(withTitle: name, action: nil, keyEquivalent: "")
    }
  }

  @objc func changePage() {
    save()
    search.stringValue = ""
    let index = pages.indexOfSelectedItem
    if index > 0 {
      if index <= guides.count {
        reference.string = guides[index - 1].body
      } else {
        do {
          reference.string = try String(
            contentsOfFile: files[index - 1 - guides.count], encoding: .utf8)
        } catch { reference.string = "資料を読み込めません。\n" + error.localizedDescription }
      }
      reference.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
      reference.textColor = .labelColor
      reference.setSelectedRange(NSRange(location: 0, length: 0))
    }
    scroll.documentView = current
    current.setFrameSize(scroll.contentSize)
    current.minSize = scroll.contentSize
    current.sizeToFit()
    current.scrollRangeToVisible(current.selectedRange())
    panel.makeFirstResponder(current)
    updateFooter()
  }
  @objc func editMemo() {
    pages.selectItem(at: 0)
    changePage()
  }
  @objc func chooseGuide(_ item: NSMenuItem) {
    pages.selectItem(at: item.tag)
    changePage()
  }
  @objc func cyclePage() {
    pages.selectItem(at: (pages.indexOfSelectedItem + 1) % pages.numberOfItems)
    changePage()
  }

  @objc func options(_ sender: NSButton) {
    let menu = NSMenu()
    let login = SMAppService.mainApp.status
    func add(_ title: String, _ action: Selector) {
      menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
    }
    add("資料を追加…", #selector(addFiles))
    if pages.indexOfSelectedItem > guides.count {
      add("この資料を一覧から外す", #selector(removeFile))
    }
    menu.addItem(.separator())
    add(login == .requiresApproval ? "ログイン項目の承認…" : "ログイン時に起動", #selector(toggleLogin))
    menu.items.last?.state = login == .enabled ? .on : .off
    add("DockMemo を終了　⌘Q", #selector(quit))
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
  }

  @objc func addFiles() {
    let picker = NSOpenPanel()
    picker.allowsMultipleSelection = true
    picker.allowedContentTypes = [.plainText, .text]
    picker.beginSheetModal(for: panel) { result in
      guard result == .OK, let first = picker.urls.first else { return }
      var paths = self.files
      for file in picker.urls where !paths.contains(file.path) { paths.append(file.path) }
      self.prefs.set(paths, forKey: "references")
      self.reloadPages()
      self.pages.selectItem(at: 1 + self.guides.count + paths.firstIndex(of: first.path)!)
      self.changePage()
    }
  }
  @objc func removeFile() {
    var paths = files
    paths.remove(at: pages.indexOfSelectedItem - guides.count - 1)
    prefs.set(paths, forKey: "references")
    reloadPages()
    editMemo()
  }
  @objc func toggleLogin() {
    do {
      let service = SMAppService.mainApp
      if service.status == .enabled {
        try service.unregister()
      } else if service.status == .requiresApproval {
        SMAppService.openSystemSettingsLoginItems()
      } else {
        try service.register()
      }
    } catch { alert(error) }
  }
  func alert(_ error: Error) { NSAlert(error: error).runModal() }

  func updateFooter() {
    if !editor.isEditable {
      footer.stringValue = "メモを読み込めません。保存を停止しました"
    } else if dirty {
      footer.stringValue = "未保存です。⌘S で再試行"
    } else if current === reference {
      footer.stringValue = "参照のみ　 ·　⌘1 でメモに戻る"
    } else {
      footer.stringValue = editor.string.isEmpty ? "メモやコマンドを入力すると自動で保存します" : "この Mac に保存済み"
    }
  }

  func textDidChange(_ notification: Notification) {
    dirty = true
    footer.stringValue = "保存中…"
    pendingSave?.invalidate()
    pendingSave = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
      self?.save()
    }
  }
  @objc func save() {
    pendingSave?.invalidate()
    guard dirty, editor.isEditable else { return }
    do {
      try memo.write(editor.string)
      dirty = false
    } catch { footer.toolTip = error.localizedDescription }
    updateFooter()
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    save()
    if !dirty { return .terminateNow }
    let warning = NSAlert()
    warning.messageText = "メモを保存できませんでした"
    warning.informativeText = "終了すると未保存の変更が失われます。"
    warning.addButton(withTitle: "戻る")
    warning.addButton(withTitle: "保存せずに終了")
    return warning.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
  }
  @objc func quit() { NSApp.terminate(nil) }

  @objc func find() { search.selectText(nil) }
  func controlTextDidChange(_ obj: Notification) { match(from: 0) }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
    search.stringValue = ""
    panel.makeFirstResponder(current)
    updateFooter()
    return true
  }
  @objc func nextMatch() { match(from: NSMaxRange(current.selectedRange())) }
  func match(from start: Int) {
    let query = search.stringValue
    guard !query.isEmpty else {
      updateFooter()
      return
    }
    let text = current.string as NSString
    var range = text.range(
      of: query, options: .caseInsensitive,
      range: NSRange(location: start, length: text.length - start))
    if range.location == NSNotFound { range = text.range(of: query, options: .caseInsensitive) }
    guard range.location != NSNotFound else {
      footer.stringValue = "一致する箇所はありません"
      return
    }
    current.setSelectedRange(range)
    current.scrollRangeToVisible(range)
    footer.stringValue = "Return で次の一致箇所へ"
  }
}

let app = NSApplication.shared
let delegate = DockMemo()
app.delegate = delegate
let main = NSMenu()
let menu = NSMenu()
main.addItem(withTitle: "DockMemo", action: nil, keyEquivalent: "").submenu = menu
func command(_ title: String, _ key: String, _ action: Selector, _ target: AnyObject? = delegate) {
  menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = target
}
command("検索", "f", #selector(DockMemo.find))
command("次を検索", "g", #selector(DockMemo.nextMatch))
command("メモ", "1", #selector(DockMemo.editMemo))
for index in 1...5 {
  command("資料 \(index)", String(index + 1), #selector(DockMemo.chooseGuide(_:)))
  menu.items.last?.tag = index
}
command("次のページ", "]", #selector(DockMemo.cyclePage))
command("左右を切り替え", "L", #selector(DockMemo.switchSide))
command("固定", "p", #selector(DockMemo.togglePin))
command("保存", "s", #selector(DockMemo.save))
command("閉じる", "w", #selector(DockMemo.hide))
command("終了", "q", #selector(DockMemo.quit))
command("取り消す", "z", Selector(("undo:")), nil)
command("やり直す", "Z", Selector(("redo:")), nil)
command("切り取り", "x", #selector(NSText.cut(_:)), nil)
command("コピー", "c", #selector(NSText.copy(_:)), nil)
command("ペースト", "v", #selector(NSText.paste(_:)), nil)
command("すべて選択", "a", #selector(NSText.selectAll(_:)), nil)
app.mainMenu = main
app.run()
