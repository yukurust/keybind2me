import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

final class Panel: NSPanel {
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    frameRect
  }
  var editing = false
  override var canBecomeKey: Bool { editing }
}

final class DockMemo: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSSearchFieldDelegate,
  NSLayoutManagerDelegate
{
  let prefs = UserDefaults.standard
  let memo = Memo(
    directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("DockMemo"))
  let panels = [true, false].map { _ in
    Panel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
  }
  let cards = [MemoCard(), MemoCard()]
  let closePanel = Panel(
    contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
  let closeView = MemoCloseView()
  var panel: Panel { panels[left ? 0 : 1] }
  var card: MemoCard { cards[left ? 0 : 1] }
  var layout = DockLayout.current()
  var hidden = false
  let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  let pages = NSPopUpButton()
  let search = NSSearchField()
  let footer = NSTextField(labelWithString: "")

  let reference = NSTextView()
  let scroll = NSScrollView()
  let pin = NSButton()
  let side = NSButton()
  var guides: [Guide] = []
  var pendingSave: Timer?
  var dirty = false
  var current: NSTextView { pages.indexOfSelectedItem == 0 ? editor : reference }
  var left: Bool { shelf.library.leftID == note.id }
  var pinned: Bool { prefs.bool(forKey: "pinned") }
  var files: [String] { prefs.stringArray(forKey: "references") ?? [] }

  let shelf = Shelf()
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 960, height: 570),
    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
    backing: .buffered, defer: false)

  let controls = NSStackView()
  let row = NSStackView()
  let bar = NSView()
  lazy var toolbar = glass(bar, radius: 22)
  let sizes = NSPopUpButton()
  let inks = NSPopUpButton()
  let placement = NSSegmentedControl()
  let add = NSButton()
  let tools = NSStackView()
  var focusSearch = false
  var editors: [NSTextView] { card.editors }
  var editor: NSTextView { editors[focused] }
  var focused = 0
  var expanded = false
  var transition: Timer?
  var note: Note {
    get { shelf.library.note }
    set { shelf.library.note = newValue }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    do { shelf.library = try memo.load() } catch {
      alert(error)
      NSApp.terminate(nil)
      return
    }
    if shelf.library.leftID == nil {
      shelf.library.prepareSides(preferLeft: prefs.bool(forKey: "left"))
      do { try memo.store(shelf.library) } catch {
        alert(error)
        NSApp.terminate(nil)
        return
      }
    }
    shelf.left = left
    shelf.selected = shelf.library.active
    window.title = "DockMemo"
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.isOpaque = false
    window.backgroundColor = .clear
    window.isReleasedWhenClosed = false
    window.minSize = NSSize(width: 780, height: 420)
    let browser = NSHostingView(
      rootView: Browser(
        shelf: shelf, create: { [weak self] in self?.create() },
        choose: { [weak self] index, edit in self?.choose(index, edit) }
      ).padding(.top, 25))
    browser.sizingOptions = []
    browser.frame = window.contentView!.bounds
    window.contentView = glass(browser)
    window.center()
    for panel in panels + [closePanel] {
      panel.isOpaque = false
      panel.backgroundColor = .clear
      panel.hasShadow = false
      panel.hidesOnDeactivate = false
      panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      panel.isReleasedWhenClosed = false
      panel.animationBehavior = .none
    }
    closePanel.level = .floating
    closePanel.contentView?.addSubview(closeView)
    closeView.autoresizingMask = [.width, .height]
    closeView.button.target = self
    closeView.button.action = #selector(collapse)
    for (index, panel) in panels.enumerated() {
      panel.contentView?.autoresizesSubviews = false
      panel.contentView?.addSubview(cards[index])
      cards[index].open = { [weak self] column, offset in
        self?.openSide(index == 0, column: column, offset: offset)
      }
      cards[index].toolTip = "クリックして編集"
    }
    status.button?.image = NSImage(
      systemSymbolName: "note.text", accessibilityDescription: "DockMemo")
    status.button?.target = self
    status.button?.action = #selector(toggle)
    func button(_ name: String, _ help: String, _ action: Selector, _ button: NSButton = NSButton())
      -> NSButton
    {
      symbol(button, name, help)
      button.target = self
      button.action = action
      if #available(macOS 26, *) {
        button.bezelStyle = .glass
      } else {
        button.bezelStyle = .rounded
      }
      button.imagePosition = .imageOnly
      button.widthAnchor.constraint(equalToConstant: 34).isActive = true
      return button
    }
    let header = NSStackView(views: [
      button("list.bullet", "メモ一覧", #selector(show)),
      button("square.and.pencil", "新しいメモ", #selector(create)),
      pages, search, footer,
    ])
    let actions = NSStackView(views: [
      button("sidebar.left", "左右を切り替え", #selector(switchSide), side),
      button("pin", "固定", #selector(togglePin), pin),
      button("ellipsis.circle", "設定と資料", #selector(options)),
      button("xmark", "閉じる（⌘W）", #selector(collapse)),
    ])
    guides = Guide.builtins(home: FileManager.default.homeDirectoryForCurrentUser)
    reloadPages()
    pages.target = self
    pages.action = #selector(changePage)
    pages.widthAnchor.constraint(equalToConstant: 112).isActive = true
    search.placeholderString = "ページ内を検索"
    search.delegate = self
    search.target = self
    search.action = #selector(nextMatch)
    search.sendsWholeSearchString = true
    search.widthAnchor.constraint(equalToConstant: 144).isActive = true
    sizes.addItems(withTitles: (12...36).map { "\($0) pt" })
    inks.addItems(withTitles: Ink.allCases.map(\.rawValue))
    placement.segmentCount = 4
    for (index, value) in Placement.allCases.enumerated() {
      placement.setLabel(value.rawValue, forSegment: index)
      placement.setWidth(41, forSegment: index)
    }
    placement.toolTip = "カラム全体の位置。均等にすると横幅いっぱいに広がります"
    for control in [sizes as NSControl, inks, placement] {
      control.target = self
      control.action = #selector(formatNote)
    }
    let formatting: [NSView] = [
      sizes, inks, placement,
      button("plus.rectangle.on.rectangle", "カラムを追加", #selector(addColumn), add),
      button("arrow.left", "選択中のカラムを左へ", #selector(moveLeft)),
      button("arrow.right", "選択中のカラムを右へ", #selector(moveRight)),
    ]
    formatting.forEach { tools.addArrangedSubview($0) }
    sizes.toolTip = "文字サイズ"
    inks.toolTip = "文字の色"
    footer.font = .systemFont(ofSize: 11, weight: .medium)
    footer.lineBreakMode = .byTruncatingTail
    footer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    footer.setContentHuggingPriority(.init(1), for: .horizontal)
    row.addArrangedSubview(header)
    row.addArrangedSubview(tools)
    row.addArrangedSubview(actions)
    controls.orientation = .vertical
    controls.alignment = .leading
    controls.addArrangedSubview(row)
    controls.translatesAutoresizingMaskIntoConstraints = false
    bar.addSubview(controls)
    bar.appearance = NSAppearance(named: .darkAqua)
    NSLayoutConstraint.activate([
      controls.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 12),
      controls.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -12),
      row.widthAnchor.constraint(equalTo: controls.widthAnchor),
      controls.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
    ])
    footer.textColor = .secondaryLabelColor
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    configure(reference)
    reference.isEditable = false
    reference.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
    scroll.documentView = reference
    reloadNote()
    position()
    Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
      guard let self, self.transition == nil else { return }
      let measured = DockLayout.current(previous: self.layout)
      if measured != self.layout { self.position(measured) }
    }
  }

  func configure(_ view: NSTextView) {
    view.isRichText = false
    view.layoutManager?.delegate = self
    view.drawsBackground = false
    view.isVerticallyResizable = true
    view.autoresizingMask = [.width]
    view.textContainer?.widthTracksTextView = true
    view.textContainerInset = NSSize(width: 10, height: 16)
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.isAutomaticTextReplacementEnabled = false
    view.isAutomaticSpellingCorrectionEnabled = false
  }

  func reloadNote() {
    focused = 0
    sizes.selectItem(at: note.size - 12)
    inks.selectItem(withTitle: note.ink.rawValue)
    placement.selectedSegment = Placement.allCases.firstIndex(of: note.placement)!
    applyStyle()
    pages.selectItem(at: 0)
    changePage()
  }

  func applyStyle() {
    card.display(note, trailing: !left, size: layout.frames(left: left).base, delegate: self)
    add.isEnabled = editors.count < 6
  }
  @objc func formatNote() {
    note.size = sizes.indexOfSelectedItem + 12
    note.ink = Ink.allCases[inks.indexOfSelectedItem]
    note.placement = Placement.allCases[placement.selectedSegment]
    applyStyle()
    changed()
  }
  func textDidBeginEditing(_ notification: Notification) {
    if let view = notification.object as? NSTextView, let i = editors.firstIndex(of: view) {
      focused = i
    }
  }
  @objc func addColumn() {
    guard editors.count < 6 else { return }
    note.columns.append("")
    changed()
    reloadNote()
    focused = editors.count - 1
    panel.makeFirstResponder(editor)
  }
  @objc func moveLeft() { move(-1) }
  @objc func moveRight() { move(1) }
  func move(_ delta: Int) {
    if let view = panel.firstResponder as? NSTextView, let i = editors.firstIndex(of: view) {
      focused = i
    }
    let target = focused + delta
    guard editors.indices.contains(target) else {
      NSSound.beep()
      return
    }
    note.columns.swapAt(focused, target)
    card.moveColumn(from: focused, to: target)
    focused = target
    applyStyle()
    panel.makeFirstResponder(editor)
    changed()
  }
  @objc func create() {
    if expanded { shelf.left = left }
    choose(nil, true)
  }
  func openSide(_ target: Bool, column: Int, offset: Int) {
    guard let i = shelf.library.index(left: target) else { return }
    shelf.left = target
    choose(i, true)
    guard expanded, left == target, editors.indices.contains(column) else { return }
    focused = column
    editor.setSelectedRange(NSRange(location: min(offset, editor.string.utf16.count), length: 0))
    if transition == nil { panel.makeFirstResponder(editor) }
  }
  func choose(_ index: Int?, _ edit: Bool) {
    save()
    guard !dirty else {
      NSSound.beep()
      return
    }
    var next = shelf.library
    if index == nil { next.create() }
    next.assign(index ?? next.active, left: shelf.left)
    let changing = shelf.left != left
    if next != shelf.library {
      do { try memo.store(next) } catch {
        alert(error)
        return
      }
    }
    if changing || transition != nil {
      panel.makeFirstResponder(nil)
      transition?.invalidate()
      transition = nil
      expanded = false
    }
    shelf.library = next
    shelf.selected = next.active
    reloadNote()
    hidden = false
    if !expanded { position() }
    if edit { expand() } else { collapse() }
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
    for (i, p) in panels.enumerated() {
      let editing = expanded && (i == 0) == left
      p.editing = editing
      p.level = editing || pinned ? .floating : .normal
    }
    // Keep the original hit area separate from the moving, click-through editor.
    // The button tracks a new mouse down, never the release of the opening click.
    let edge = layout.frames(left: left).edge
    if expanded && !hidden && DockLayout.fitsMemo(edge) {
      closeView.alphaValue = 1
      closePanel.setFrame(edge, display: true)
      // Match the compact panel's rectangular target, even at transparent corners.
      closePanel.ignoresMouseEvents = false
      closePanel.orderFrontRegardless()
    } else {
      closePanel.orderOut(nil)
    }
  }
  func position(_ measured: DockLayout = .current()) {
    transition?.invalidate()
    transition = nil
    layout = measured
    updateButtons()
    guard !layout.area.isEmpty else { return }
    for (i, p) in panels.enumerated() {
      let leading = i == 0
      let frames = layout.frames(left: leading)
      let view = cards[i]
      p.ignoresMouseEvents = false
      guard let index = shelf.library.index(left: leading) else { continue }
      view.display(
        shelf.library.notes[index], trailing: !leading, size: frames.base, delegate: self)
      view.editing = p.editing
      if p.editing {
        presentEditor()
      } else {
        view.columns.isHidden = false
        if toolbar.window === p { toolbar.removeFromSuperview() }
        if scroll.window === p { scroll.removeFromSuperview() }
        guard !hidden, DockLayout.fitsMemo(frames.edge) else {
          p.orderOut(nil)
          continue
        }
        p.setFrame(frames.edge, display: true)
        view.frame = CGRect(origin: .zero, size: frames.edge.size)
        p.orderFrontRegardless()
      }
    }
  }

  func presentEditor() {
    let guide = pages.indexOfSelectedItem != 0
    var body = layout.frames(left: left).expanded
    if guide { body.size.height = min(420, layout.area.height - 100) }
    let width = min(max(body.width, 680), layout.area.width - 10)
    let stacked = width < 1130 && !guide
    if stacked && !controls.arrangedSubviews.contains(tools) {
      tools.removeFromSuperview()
      controls.addArrangedSubview(tools)
    } else if !stacked && !row.arrangedSubviews.contains(tools) {
      tools.removeFromSuperview()
      row.insertArrangedSubview(tools, at: 1)
    }
    let frame = CGRect(
      x: left ? body.minX : body.maxX - width, y: body.minY,
      width: width, height: body.height + (stacked ? 94 : 56))
    panel.setFrame(frame, display: true)
    let local = body.offsetBy(dx: -frame.minX, dy: -frame.minY)
    card.frame = local
    card.editing = true
    toolbar.frame = CGRect(
      x: 0, y: local.maxY + 6, width: frame.width, height: frame.height - local.height - 6)
    if toolbar.window !== panel { panel.contentView?.addSubview(toolbar) }
    scroll.frame = local.insetBy(dx: 24, dy: 14)
    if scroll.window !== panel { panel.contentView?.addSubview(scroll) }
    if panel.firstResponder === panel || panel.firstResponder == nil {
      panel.makeFirstResponder(current)
    }
  }

  func animate(_ opening: Bool) {
    let frames = layout.frames(left: left)
    transition?.invalidate()
    expanded = opening
    updateButtons()
    let moving = card
    let origin = panel.convertToScreen(moving.frame)
    let end = opening ? frames.expanded : frames.edge
    panel.ignoresMouseEvents = true
    toolbar.removeFromSuperview()
    scroll.removeFromSuperview()
    if !opening {
      panel.makeFirstResponder(nil)
      card.editing = false
    }

    func finish() {
      transition?.invalidate()
      transition = nil
      panel.ignoresMouseEvents = false
      if opening {
        presentEditor()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(current)
        if focusSearch { search.selectText(nil) }
      } else {
        position()
      }
      focusSearch = false
    }
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || origin == end
      || !DockLayout.fitsMemo(frames.edge)
    {
      finish()
      return
    }
    // Move the original card inside a stationary, click-through window. Its outside
    // edge stays fixed and its bottom clears the Dock early in the expansion.
    let region = origin.union(end)
    panel.setFrame(region, display: false)
    moving.frame = origin.offsetBy(dx: -region.minX, dy: -region.minY)
    panel.orderFront(nil)
    if opening && closePanel.isVisible {
      // A quick second click must reach the button even before the card clears it.
      closeView.alphaValue = 0
      closePanel.orderFrontRegardless()
    }
    let start = ProcessInfo.processInfo.systemUptime
    let timer = Timer(timeInterval: 1 / 60, repeats: true) { _ in
      let t = min(1, (ProcessInfo.processInfo.systemUptime - start) / 0.32)
      let progress = t * t * (3 - 2 * t)
      let lift = opening ? 1 - pow(1 - progress, 3) : pow(progress, 3)
      if opening { self.closeView.alphaValue = lift * lift }
      func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
      moving.frame = CGRect(
        x: mix(origin.minX, end.minX) - region.minX,
        y: origin.minY + (end.minY - origin.minY) * lift - region.minY,
        width: mix(origin.width, end.width), height: mix(origin.height, end.height))
      if t >= 1 { finish() }
    }
    transition = timer
    RunLoop.main.add(timer, forMode: .common)
  }
  func expand() {
    NSApp.activate(ignoringOtherApps: true)
    if expanded {
      panel.makeKeyAndOrderFront(nil)
      return
    }
    animate(true)
  }
  @objc func collapse() {
    save()
    guard !dirty else {
      NSSound.beep()
      return
    }
    if current === reference {
      pages.selectItem(at: 0)
      changePage()
    }
    if expanded { animate(false) } else { position() }
  }
  func applicationDidChangeScreenParameters(_ notification: Notification) { position() }
  @objc func switchSide() {
    shelf.left = !left
    choose(shelf.library.active, expanded)
  }
  @objc func togglePin() {
    prefs.set(!pinned, forKey: "pinned")
    updateButtons()
  }
  @objc func toggle() {
    if expanded {
      collapse()
      return
    }
    hidden.toggle()
    position()
  }
  @objc func hide() {
    if window.isKeyWindow {
      window.performClose(nil)
    } else if expanded {
      collapse()
    } else {
      toggle()
    }
  }
  @objc func show() {
    if expanded { collapse() }
    shelf.left = left
    NSApp.activate(ignoringOtherApps: true)
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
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
    scroll.isHidden = index == 0
    card.columns.isHidden = index != 0
    tools.isHidden = index != 0
    if expanded && transition == nil { presentEditor() }
    if index > 0 {
      reference.setFrameSize(scroll.contentSize)
      reference.sizeToFit()
      reference.scrollRangeToVisible(reference.selectedRange())
    }
    if expanded { panel.makeFirstResponder(current) }
    updateFooter()
  }
  @objc func editMemo() {
    expand()
    pages.selectItem(at: 0)
    changePage()
  }
  @objc func chooseGuide(_ item: NSMenuItem) {
    expand()
    pages.selectItem(at: item.tag)
    changePage()
  }
  @objc func cyclePage() {
    expand()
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
    if dirty {
      footer.stringValue = "未保存です。⌘S で再試行"
    } else if current === reference {
      footer.stringValue = "参照のみ　 ·　⌘1 でメモに戻る"
    } else {
      footer.stringValue =
        note.columns.allSatisfy(\.isEmpty) ? "メモやコマンドを入力すると自動で保存します" : "この Mac に保存済み"
    }
  }

  func textDidChange(_ notification: Notification) {
    guard let view = notification.object as? NSTextView, let i = editors.firstIndex(of: view) else {
      return
    }
    focused = i
    note.columns[i] = view.string
    MemoStyle(note: note, column: i, trailing: !left).apply(to: view)
    changed()
  }
  func changed() {
    note.modified = Date()
    dirty = true
    footer.stringValue = "保存中…"
    pendingSave?.invalidate()
    pendingSave = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
      self?.save()
    }
  }
  @objc func save() {
    pendingSave?.invalidate()
    guard dirty else { return }
    do {
      try memo.store(shelf.library)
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

  @objc func find() {
    focusSearch = true
    expand()
    if transition == nil {
      search.selectText(nil)
      focusSearch = false
    }
  }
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
    let views = current === reference ? [reference] : editors
    let first = current === reference ? 0 : focused
    for offset in 0...views.count {
      let i = (first + offset) % views.count
      let view = views[i]
      let text = view.string as NSString
      let lower = offset == 0 ? min(start, text.length) : 0
      let range = text.range(
        of: query, options: .caseInsensitive,
        range: NSRange(location: lower, length: text.length - lower))
      if range.location == NSNotFound { continue }
      if view !== reference { focused = i }
      view.setSelectedRange(range)
      view.scrollRangeToVisible(range)
      footer.stringValue = "Return で次の一致箇所へ"
      return
    }
    footer.stringValue = "一致する箇所はありません"
  }
}

let app = NSApplication.shared
let delegate = DockMemo()
app.delegate = delegate
let main = NSMenu()
func submenu(_ name: String) -> NSMenu {
  let result = NSMenu(title: name)
  main.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = result
  return result
}
var menu = submenu("DockMemo")
func command(_ title: String, _ key: String, _ action: Selector, _ target: AnyObject? = delegate) {
  menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = target
}
command("DockMemo を隠す", "h", #selector(NSApplication.hide(_:)), app)
command("DockMemo を終了", "q", #selector(DockMemo.quit))
menu = submenu("ファイル")
command("メモ一覧", "0", #selector(DockMemo.show))
command("新しいメモ", "n", #selector(DockMemo.create))
command("保存", "s", #selector(DockMemo.save))
command("閉じる", "w", #selector(DockMemo.hide))
menu = submenu("編集")
command("検索", "f", #selector(DockMemo.find))
command("次を検索", "g", #selector(DockMemo.nextMatch))
command("取り消す", "z", Selector(("undo:")), nil)
command("やり直す", "Z", Selector(("redo:")), nil)
command("切り取り", "x", #selector(NSText.cut(_:)), nil)
command("コピー", "c", #selector(NSText.copy(_:)), nil)
command("ペースト", "v", #selector(NSText.paste(_:)), nil)
command("すべて選択", "a", #selector(NSText.selectAll(_:)), nil)
menu = submenu("表示")
command("メモ", "1", #selector(DockMemo.editMemo))
for index in 1...5 {
  command("資料 \(index)", String(index + 1), #selector(DockMemo.chooseGuide(_:)))
  menu.items.last?.tag = index
}
command("次のページ", "]", #selector(DockMemo.cyclePage))
command("左右を切り替え", "L", #selector(DockMemo.switchSide))
command("固定", "p", #selector(DockMemo.togglePin))
app.mainMenu = main
app.run()
