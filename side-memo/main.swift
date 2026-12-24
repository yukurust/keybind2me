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
  let previews = [Preview(), Preview()]
  var panel: Panel { panels[left ? 0 : 1] }
  var preview: Preview { previews[left ? 0 : 1] }
  var dock: CGRect?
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

  let workspace = Surface()
  let columns = Columns()
  let sizes = NSPopUpButton()
  let inks = NSPopUpButton()
  let placement = NSSegmentedControl()
  let add = NSButton()
  let tools = NSStackView()
  var focusSearch = false
  var editors: [NSTextView] = []
  var editor: NSTextView { editors[focused] }
  var focused = 0
  var expanded = false
  var transition: Timer?
  var display: NSScreen?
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
    display = NSScreen.main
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
    for (index, panel) in panels.enumerated() {
      let preview = previews[index]
      preview.appearance = NSAppearance(named: .darkAqua)
      preview.trailing = index == 1
      panel.isOpaque = false
      panel.backgroundColor = .clear
      panel.hasShadow = false
      panel.hidesOnDeactivate = false
      panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      panel.isReleasedWhenClosed = false
      panel.animationBehavior = .none
      preview.open = { [weak self] in self?.openSide(index == 0) }
      preview.toolTip = "クリックして編集"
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
    let newNote = NSButton(title: "新しいメモ", target: self, action: #selector(create))
    newNote.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: nil)
    newNote.imagePosition = .imageLeading
    if #available(macOS 26, *) { newNote.bezelStyle = .glass }
    let header = NSStackView(views: [
      button("list.bullet", "メモ一覧", #selector(show)),
      newNote,
      pages, search, NSView(),
      button("sidebar.left", "左右を切り替え", #selector(switchSide), side),
      button("pin", "固定", #selector(togglePin), pin),
      button("ellipsis.circle", "設定と資料", #selector(options)),
      button("xmark", "閉じる（⌘W）", #selector(collapse)),
    ])
    guides = Guide.builtins(home: FileManager.default.homeDirectoryForCurrentUser)
    reloadPages()
    pages.target = self
    pages.action = #selector(changePage)
    pages.widthAnchor.constraint(equalToConstant: 130).isActive = true
    search.placeholderString = "ページ内を検索"
    search.delegate = self
    search.target = self
    search.action = #selector(nextMatch)
    search.sendsWholeSearchString = true
    search.widthAnchor.constraint(equalToConstant: 170).isActive = true
    sizes.addItems(withTitles: (12...36).map { "\($0) pt" })
    inks.addItems(withTitles: Ink.allCases.map(\.rawValue))
    placement.segmentCount = 4
    for (index, value) in Placement.allCases.enumerated() {
      placement.setLabel(value.rawValue, forSegment: index)
      placement.setWidth(48, forSegment: index)
    }
    placement.toolTip = "カラム全体の位置。均等にすると横幅いっぱいに広がります"
    for control in [sizes as NSControl, inks, placement] {
      control.target = self
      control.action = #selector(formatNote)
    }
    let formatting: [NSView] = [
      NSTextField(labelWithString: "文字"), sizes, inks, NSView(),
      NSTextField(labelWithString: "カラム配置"), placement,
      button("plus.rectangle.on.rectangle", "カラムを追加", #selector(addColumn), add),
      button("arrow.left", "選択中のカラムを左へ", #selector(moveLeft)),
      button("arrow.right", "選択中のカラムを右へ", #selector(moveRight)),
    ]
    formatting.forEach { tools.addArrangedSubview($0) }
    footer.font = .systemFont(ofSize: 12, weight: .medium)
    footer.textColor = .secondaryLabelColor
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    configure(reference)
    reference.isEditable = false
    reference.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
    scroll.documentView = reference
    let stack = NSStackView(views: [header, tools, columns, scroll, footer])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 14
    stack.translatesAutoresizingMaskIntoConstraints = false
    workspace.addSubview(stack)
    for view in stack.views {
      view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: workspace.topAnchor, constant: 20),
      stack.bottomAnchor.constraint(equalTo: workspace.bottomAnchor, constant: -18),
      stack.leadingAnchor.constraint(equalTo: workspace.leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(equalTo: workspace.trailingAnchor, constant: -20),
    ])
    reloadNote()
    position()
    Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
      self?.refreshDock()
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
    panel.undoManager?.removeAllActions()
    focused = 0
    editors.removeAll()
    columns.subviews = []
    for value in note.columns {
      let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
      configure(view)
      view.string = value
      view.allowsUndo = true
      view.delegate = self
      editors.append(view)
      let box = NSScrollView(frame: view.frame)
      box.drawsBackground = false
      box.hasVerticalScroller = true
      box.autohidesScrollers = true
      box.documentView = view
      columns.addSubview(ColumnCard(box))
    }
    sizes.selectItem(at: note.size - 12)
    inks.selectItem(withTitle: note.ink.rawValue)
    placement.selectedSegment = Placement.allCases.firstIndex(of: note.placement)!
    applyStyle()
    pages.selectItem(at: 0)
    changePage()
  }

  func applyStyle() {
    columns.placement = note.placement
    for view in editors {
      view.font = .systemFont(ofSize: CGFloat(note.size))
      view.textColor = note.ink.color
      view.insertionPointColor = note.ink.color
    }
    preview.note = note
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
    editors.swapAt(focused, target)
    var views = columns.subviews
    views.swapAt(focused, target)
    columns.subviews = views
    columns.needsLayout = true
    focused = target
    panel.makeFirstResponder(editor)
    changed()
  }
  @objc func create() {
    if expanded { shelf.left = left }
    choose(nil, true)
  }
  func openSide(_ target: Bool) {
    guard let i = shelf.library.index(left: target) else { return }
    shelf.left = target
    choose(i, true)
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
    do { try memo.store(next) } catch {
      alert(error)
      return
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
      p.hasShadow = editing
    }
  }
  var frames: MemoFrames { geometry(left) }
  func geometry(_ leading: Bool) -> MemoFrames {
    let screen = display ?? NSScreen.main!
    return MemoFrames(screen: screen.frame, area: screen.visibleFrame, dock: dock, left: leading)
  }
  func dockRect() -> CGRect? {
    guard AXIsProcessTrusted(), let screen = display, let primary = NSScreen.screens.first,
      let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
        .first
    else { return nil }
    var children: CFTypeRef?
    AXUIElementCopyAttributeValue(
      AXUIElementCreateApplication(app.processIdentifier), kAXChildrenAttribute as CFString,
      &children)
    for child in children as? [AXUIElement] ?? [] {
      var pos: CFTypeRef?
      var size: CFTypeRef?
      AXUIElementCopyAttributeValue(child, kAXPositionAttribute as CFString, &pos)
      AXUIElementCopyAttributeValue(child, kAXSizeAttribute as CFString, &size)
      var point = CGPoint.zero
      var extent = CGSize.zero
      guard let pos, let size, CFGetTypeID(pos) == AXValueGetTypeID(),
        CFGetTypeID(size) == AXValueGetTypeID(),
        AXValueGetValue(pos as! AXValue, .cgPoint, &point),
        AXValueGetValue(size as! AXValue, .cgSize, &extent),
        extent.height > 20, extent.width > extent.height
      else { continue }
      let r = CGRect(
        x: point.x, y: primary.frame.maxY - point.y - extent.height, width: extent.width,
        height: extent.height)
      if screen.frame.intersects(r) && r.midY < screen.visibleFrame.minY { return r }
    }
    return nil
  }
  func refreshDock() {
    guard !expanded, transition == nil else { return }
    if dockRect() != dock { position() }
  }
  func position() {
    transition?.invalidate()
    transition = nil
    if !NSScreen.screens.contains(where: { $0 == display }) { display = NSScreen.main }
    dock = dockRect()
    updateButtons()
    for (i, p) in panels.enumerated() {
      let leading = i == 0
      p.ignoresMouseEvents = false
      if expanded && leading == left {
        p.setFrame(frames.center, display: true)
        presentEditor()
      } else {
        let edge = geometry(leading).edge
        guard !hidden, edge.width >= 100, edge.height >= 24 else {
          p.orderOut(nil)
          continue
        }
        p.setFrame(edge, display: true)
        presentPreview(leading)
        p.orderFrontRegardless()
      }
    }
  }
  func presentPreview(_ leading: Bool) {
    let i = leading ? 0 : 1
    let p = panels[i]
    let view = previews[i]
    guard let index = shelf.library.index(left: leading) else { return }
    view.baseWidth = p.frame.width
    view.note = shelf.library.notes[index]
    view.frame = CGRect(origin: .zero, size: p.frame.size)
    let effect = plate(view)
    p.contentView = effect
  }
  func presentEditor() {
    workspace.frame = CGRect(origin: .zero, size: panel.frame.size)
    panel.contentView = glass(workspace)
    panel.makeFirstResponder(current)
  }
  func animate(_ opening: Bool) {
    transition?.invalidate()
    expanded = opening
    updateButtons()
    let origin =
      transition == nil
      ? panel.frame : panel.convertToScreen(preview.convert(preview.bounds, to: nil))
    let end = opening ? frames.center : frames.edge
    panel.ignoresMouseEvents = true
    panel.orderFront(nil)
    func finish() {
      transition?.invalidate()
      transition = nil
      panel.ignoresMouseEvents = false
      panel.setFrame(end, display: true)
      if !opening { position() }
      if opening {
        presentEditor()
        panel.makeKeyAndOrderFront(nil)
        if focusSearch { search.selectText(nil) }
      }
      focusSearch = false
    }
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || origin == end {
      finish()
      return
    }
    // Keep a single transparent window stationary while the glass moves inside it.
    let region = origin.union(end)
    let canvas = NSView(frame: CGRect(origin: .zero, size: region.size))
    preview.note = note
    let card = plate(preview)
    card.frame = origin.offsetBy(dx: -region.minX, dy: -region.minY)
    canvas.addSubview(card)
    panel.contentView = nil
    panel.setFrame(region, display: false)
    panel.contentView = canvas
    panel.invalidateShadow()
    let start = ProcessInfo.processInfo.systemUptime
    let timer = Timer(timeInterval: 1 / 60, repeats: true) { [self] _ in
      let t = min(1, (ProcessInfo.processInfo.systemUptime - start) / 0.40)
      let progress = t * t * (3 - 2 * t)
      func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
      card.frame = CGRect(
        x: mix(origin.minX, end.minX) - region.minX, y: mix(origin.minY, end.minY) - region.minY,
        width: mix(origin.width, end.width), height: mix(origin.height, end.height))
      preview.needsDisplay = true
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
    columns.isHidden = index != 0
    tools.isHidden = index != 0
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
    guard dirty, editor.isEditable else { return }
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
