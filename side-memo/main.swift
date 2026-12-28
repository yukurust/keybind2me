import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

final class Panel: NSPanel {
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    frameRect
  }
  let visibility = Motion()
  var editing = false
  override var canBecomeKey: Bool { editing }

  override func sendEvent(_ event: NSEvent) {
    // Keep standard button tracking, popup menus and text selection intact.
    if editing && event.type == .leftMouseDown {
      var target = contentView?.hitTest(event.locationInWindow)
      while let view = target {
        if let surface = view as? GlassTarget {
          surface.press()
          break
        }
        target = view.superview
      }
    }
    super.sendEvent(event)
  }
}

@MainActor final class DockMemo: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSSearchFieldDelegate,
  NSLayoutManagerDelegate, NSWindowDelegate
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
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  let closeView = MemoCloseView()
  var panel: Panel { panels[left ? 0 : 1] }
  var card: MemoCard { cards[left ? 0 : 1] }
  var layout = DockLayout.current()
  var hidden = false
  let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  lazy var glassSettings = GlassSettings(
    defaults: prefs, capture: GlassCapture(),
    views: { [weak self] in
      guard let self, !self.hidden, !self.layout.area.isEmpty else { return [] }
      var views: [MemoSurface] = []
      for (index, item) in self.cards.enumerated() {
        let reference = self.expanded && self.pages.indexOfSelectedItem != 0
        if item === self.card && (self.transition != nil || reference) { continue }
        if self.panels[index].editing || DockLayout.fitsMemo(self.layout.frames(left: index == 0).edge) {
          views.append(item)
        }
      }
      if self.closePanel.isVisible { views.append(self.closeView) }
      return views
    },
    changed: { [weak self] status in
      self?.status.button?.toolTip = "DockMemo　" + status
      self?.status.button?.setAccessibilityHelp(status)
      self?.panels.forEach { $0.setAccessibilityHelp(status) }
    })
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
    contentRect: NSRect(x: 0, y: 0, width: 840, height: 620),
    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
    backing: .buffered, defer: false)

  let controls = NSStackView()
  let row = NSStackView()
  let toolbar = NSView()
  let editorGlass = EditorGlass()
  let sizes = NSPopUpButton()
  let inks = NSPopUpButton()
  let placement = NSSegmentedControl()
  let add = NSButton()
  let subtract = NSButton()
  let countLabel = NSTextField(labelWithString: "1")
  let tools = NSStackView()
  var focusSearch = false
  var editors: [NSTextView] { card.editors }
  var editor: NSTextView { editors[focused] }
  var focused = 0
  var expanded = false
  let browserMotion = Motion()
  let zoom = Motion()
  private(set) var phase: CGFloat = 0
  private var openFrames: (body: CGRect, bar: CGRect)?
  var transition: Timer? { zoom.timer }
  var note: Note {
    get { shelf.library.note }
    set { shelf.library.note = newValue }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    // A user can still opt out for the compact cards with the pin or ⌘P.
    prefs.register(defaults: ["pinned": true])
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
    // Match our borderless utility panels. AeroSpace 0.21.3 otherwise tiles
    // the library as a document, resizing both it and the user's other apps.
    window.setAccessibilitySubrole(.unknown)
    window.animationBehavior = .none
    window.delegate = self
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.isOpaque = false
    window.backgroundColor = .clear
    window.isReleasedWhenClosed = false
    window.minSize = NSSize(width: 780, height: 420)
    guides = Guide.builtins(home: FileManager.default.homeDirectoryForCurrentUser)
    reloadPages()
    let browser = NSHostingView(
      rootView: Browser(
        shelf: shelf, settings: glassSettings,
        addFiles: { [weak self] in self?.addFiles() },
        remove: { [weak self] index in self?.removeReference(index) },
        create: { [weak self] in self?.create() },
        choose: { [weak self] index, edit in self?.choose(index, edit) }
      ))
    browser.sizingOptions = []
    browser.frame = window.contentView!.bounds
    window.contentView = browser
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
    // A nonactivating panel otherwise advertises itself as a system dialog.
    closePanel.setAccessibilitySubrole(.unknown)
    closePanel.contentView?.addSubview(closeView)
    closeView.autoresizingMask = [.width, .height]
    closeView.button.target = self
    closeView.button.action = #selector(closeButton(_:))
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
    func button(_ name: String, _ help: String, _ action: Selector, _ existing: NSButton? = nil)
      -> NSButton
    {
      let button = existing ?? NSButton()
      symbol(button, name, help)
      button.target = self
      button.action = action
      button.isBordered = false
      button.imagePosition = .imageOnly
      button.widthAnchor.constraint(equalToConstant: 32).isActive = true
      button.heightAnchor.constraint(equalToConstant: 32).isActive = true
      return button
    }
    let header = NSStackView(views: [
      EditorCapsule([
        button("list.bullet", "メモ一覧", #selector(show)),
        button("square.and.pencil", "新しいメモ", #selector(create)),
        EditorCapsule.divider(), pages,
      ]),
      EditorCapsule([search, footer], flexible: true),
    ])
    let actions = NSStackView(views: [
      EditorCapsule([
        button("sidebar.left", "左右を切り替え", #selector(switchSide), side),
        button("pin", "固定", #selector(togglePin), pin),
        EditorCapsule.divider(),
        button("ellipsis", "設定と資料", #selector(options)),
      ]),
      EditorCapsule([button("xmark", "閉じる（⌘W）", #selector(closeButton(_:)))]),
    ])
    for popup in [pages, sizes, inks] { popup.isBordered = false }
    pages.target = self
    pages.action = #selector(changePage)
    pages.widthAnchor.constraint(equalToConstant: 112).isActive = true
    search.isBezeled = false
    search.drawsBackground = false
    search.placeholderString = "ページ内を検索"
    search.delegate = self
    search.target = self
    search.action = #selector(nextMatch)
    search.sendsWholeSearchString = true
    search.widthAnchor.constraint(equalToConstant: 144).isActive = true
    sizes.addItems(withTitles: (12...36).map { "\($0) pt" })
    inks.addItems(withTitles: Ink.allCases.map(\.rawValue))
    if #available(macOS 26, *) { placement.borderShape = .capsule }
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
    sizes.widthAnchor.constraint(equalToConstant: 72).isActive = true
    inks.widthAnchor.constraint(equalToConstant: 62).isActive = true
    countLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
    countLabel.alignment = .center
    countLabel.widthAnchor.constraint(equalToConstant: 22).isActive = true
    countLabel.setAccessibilityLabel("カラム数")
    tools.addArrangedSubview(EditorCapsule([sizes, EditorCapsule.divider(), inks]))
    tools.addArrangedSubview(EditorCapsule([placement]))
    tools.addArrangedSubview(
      EditorCapsule([
        button("minus", "末尾のカラムを左隣に統合", #selector(removeColumn), subtract),
        countLabel,
        button("plus", "カラムを追加", #selector(addColumn), add),
        EditorCapsule.divider(),
        button("arrow.left", "選択中のカラムを左へ", #selector(moveLeft)),
        button("arrow.right", "選択中のカラムを右へ", #selector(moveRight)),
      ]))
    for stack in [header, actions, tools, row, controls] {
      stack.spacing = stack === controls ? 4 : 2
      stack.detachesHiddenViews = true
    }
    editorGlass.configure([header, tools, actions], close: closeView)
    sizes.toolTip = "文字サイズ"
    inks.toolTip = "文字の色"
    footer.font = .systemFont(ofSize: 11, weight: .medium)
    footer.lineBreakMode = .byTruncatingTail
    footer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    footer.setContentHuggingPriority(.init(1), for: .horizontal)
    row.distribution = .gravityAreas
    row.setViews([header], in: .leading)
    row.setViews([tools, actions], in: .trailing)
    controls.orientation = .vertical
    controls.alignment = .leading
    controls.addArrangedSubview(row)
    controls.translatesAutoresizingMaskIntoConstraints = false
    toolbar.addSubview(controls)
    NSLayoutConstraint.activate([
      controls.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: 12),
      controls.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor, constant: -12),
      row.widthAnchor.constraint(equalTo: controls.widthAnchor),
      controls.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),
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
      MainActor.assumeIsolated {
        guard let self, self.transition == nil else { return }
        let measured = DockLayout.current(previous: self.layout)
        if measured != self.layout { self.position(measured) }
      }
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
    card.display(note, size: layout.frames(left: left).base, delegate: self)
    countLabel.integerValue = editors.count
    subtract.isEnabled = editors.count > Note.columnCounts.lowerBound
    add.isEnabled = editors.count < Note.columnCounts.upperBound
  }
  @objc func formatNote() {
    Motion.dissolve(card.columns)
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
  @objc func addColumn() { resizeColumns(by: 1) }
  @objc func removeColumn() { resizeColumns(by: -1) }

  func resizeColumns(by delta: Int) {
    guard !editors.contains(where: { $0.hasMarkedText() }),
      let values = note.resizedColumns(by: delta)
    else { return }
    changeColumns(values, focus: delta > 0 ? values.count - 1 : min(focused, values.count - 1))
  }

  private func changeColumns(_ values: [String], focus: Int, restoring boxes: [NSScrollView]? = nil)
  {
    let previous = note.columns
    let oldFocus = focused
    let previousBoxes = card.columnBoxes
    let id = note.id
    editors.forEach { $0.breakUndoCoalescing() }
    panel.undoManager?.registerUndo(withTarget: self) { owner in
      guard owner.note.id == id else { return }
      owner.changeColumns(previous, focus: oldFocus, restoring: previousBoxes)
    }
    panel.undoManager?.setActionName("カラムの変更")
    Motion.dissolve(card.columns)
    panel.makeFirstResponder(nil)
    if let boxes { card.restoreColumns(boxes) }
    note.columns = values
    focused = focus
    applyStyle()
    panel.makeFirstResponder(current)
    changed()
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
    guard !editors.contains(where: { $0.hasMarkedText() }) else { return }
    var values = note.columns
    values.swapAt(focused, target)
    var boxes = card.columnBoxes
    boxes.swapAt(focused, target)
    changeColumns(values, focus: target, restoring: boxes)
  }
  @objc func create() {
    if expanded { shelf.left = left }
    choose(nil, true)
  }
  func openSide(_ target: Bool, column: Int, offset: Int) {
    guard let i = shelf.library.index(left: target) else { return }
    // Request focus only on the click, never from a delayed side switch.
    NSApp.activate()
    shelf.left = target
    choose(i, true) { [self] in
      guard expanded, left == target, editors.indices.contains(column) else { return }
      focused = column
      editor.setSelectedRange(NSRange(location: min(offset, editor.string.utf16.count), length: 0))
      if transition == nil { panel.makeFirstResponder(editor) }
    }
  }
  func choose(_ index: Int?, _ edit: Bool, selected: @escaping () -> Void = {}) {
    save()
    guard !dirty else {
      NSSound.beep()
      return
    }
    if shelf.left != left && (expanded || transition != nil) {
      // Return the previous card to its own slot before lifting the next one.
      let destination = shelf.left
      animate(false) { [self] in
        shelf.left = destination
        choose(index, edit, selected: selected)
      }
      return
    }
    var next = shelf.library
    if index == nil { next.create() }
    next.assign(index ?? next.active, left: shelf.left)
    if next != shelf.library {
      do { try memo.store(next) } catch {
        alert(error)
        return
      }
    }
    if next.leftID != shelf.library.leftID { Motion.dissolve(cards[0].columns) }
    if next.rightID != shelf.library.rightID { Motion.dissolve(cards[1].columns) }
    shelf.library = next
    shelf.selected = next.active
    reloadNote()
    hidden = false
    if !expanded { position() }
    if edit { expand() } else { collapse() }
    selected()
  }
  nonisolated func layoutManager(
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
  }

  func updateClose(alpha: CGFloat = 1) {
    // Keep the original hit area separate from the moving, click-through editor.
    // The button tracks a new mouse down, never the release of the opening click.
    let edge = layout.frames(left: left).edge
    if expanded && !hidden && !layout.area.isEmpty && DockLayout.fitsMemo(edge) {
      closeView.reveal = alpha
      closePanel.setFrame(edge, display: true)
      // Match the compact panel's rectangular target, even at transparent corners.
      closePanel.ignoresMouseEvents = false
      closePanel.orderFrontRegardless()
    } else {
      closePanel.orderOut(nil)
    }
  }
  func position(_ measured: DockLayout = .current()) {
    defer { glassSettings.refresh() }
    zoom.cancel()
    phase = expanded ? 1 : 0
    openFrames = nil
    editorGlass.reset()
    for item in cards { item.grouped = false }
    layout = measured
    updateButtons()
    updateClose()
    settlePage()
    guard !layout.area.isEmpty else {
      for p in panels { p.visibility.fade(p, visible: false, immediate: true) }
      return
    }
    for (i, p) in panels.enumerated() {
      let leading = i == 0
      let frames = layout.frames(left: leading)
      let view = cards[i]
      p.ignoresMouseEvents = false
      guard let index = shelf.library.index(left: leading) else { continue }
      view.display(
        shelf.library.notes[index], size: frames.base, delegate: self)
      view.editing = p.editing
      if p.editing {
        p.visibility.fade(p, visible: true)
        presentEditor()
      } else {
        view.columns.isHidden = false
        if toolbar.window === p { toolbar.removeFromSuperview() }
        if scroll.window === p { scroll.removeFromSuperview() }
        guard !hidden, DockLayout.fitsMemo(frames.edge) else {
          p.visibility.fade(p, visible: false, immediate: !DockLayout.fitsMemo(frames.edge))
          continue
        }
        p.setFrame(frames.edge, display: true)
        view.frame = CGRect(origin: .zero, size: frames.edge.size)
        p.visibility.fade(p, visible: true)
      }
    }
  }

  private func editorFrames() -> (body: CGRect, bar: CGRect) {
    let guide = pages.indexOfSelectedItem != 0
    var body = layout.frames(left: left).expanded
    if guide { body.size.height = min(420, layout.area.maxY - body.minY - 100) }
    let width = min(max(body.width, 680), layout.area.width - 10)
    let stacked = width < 1180 && !guide
    if stacked && !controls.arrangedSubviews.contains(tools) {
      tools.removeFromSuperview()
      controls.addArrangedSubview(tools)
    } else if !stacked && !row.arrangedSubviews.contains(tools) {
      tools.removeFromSuperview()
      row.insertView(tools, at: 0, in: .trailing)
    }
    let bar = CGRect(
      x: left ? body.minX : body.maxX - width, y: body.maxY + 12,
      width: width, height: stacked ? 88 : 50)
    if toolbar.window !== panel { panel.contentView?.addSubview(toolbar) }
    if scroll.window !== panel { panel.contentView?.addSubview(scroll) }
    return (body, bar)
  }

  func presentEditor() {
    let (body, bar) = editorFrames()
    openFrames = (body, bar)
    // Include just the glass between the two windows. The close panel
    // keeps the complete hit area of the original memo.
    let edge = layout.frames(left: left).edge
    var frame = body.union(bar)
    if DockLayout.fitsMemo(edge) {
      frame.size.height += frame.minY - edge.maxY
      frame.origin.y = edge.maxY
    }
    panel.setFrame(frame, display: false)
    card.frame = body.offsetBy(dx: -frame.minX, dy: -frame.minY)
    card.editing = true
    card.grouped = false
    toolbar.frame = bar.offsetBy(dx: -frame.minX, dy: -frame.minY)
    editorGlass.drawGlass(
      behind: card, toolbar: toolbar, left: left, motion: LiquidMotion(phase: 1),
      edge: DockLayout.fitsMemo(edge) ? edge.offsetBy(dx: -frame.minX, dy: -frame.minY) : .zero)
    scroll.frame = card.frame.insetBy(dx: 24, dy: 14)
    if panel.firstResponder === panel || panel.firstResponder == nil {
      panel.makeFirstResponder(current)
    }
  }

  private func settlePage() {
    let guide = current === reference
    scroll.isHidden = !guide
    card.columns.isHidden = guide
    tools.isHidden = guide
    scroll.alphaValue = 1
    card.columns.alphaValue = 1
    toolbar.alphaValue = 1
  }

  func animate(_ opening: Bool, then: @escaping () -> Void = {}) {
    let reversing = transition != nil
    zoom.cancel()
    let moving = card
    moving.releaseGlass()
    closeView.releaseGlass()
    moving.grouped = true
    moving.setBackdrop(nil)
    let start = phase
    let buttonAlpha = closePanel.isVisible ? closeView.reveal : 0
    let guideAlpha = scroll.isHidden ? 0 : scroll.alphaValue
    let memoAlpha = moving.columns.isHidden ? 0 : moving.columns.alphaValue
    let switching = opening && start == 1
    expanded = opening
    updateButtons()
    if opening {
      updateClose(alpha: buttonAlpha)
      panel.visibility.fade(panel, visible: true)
    } else {
      panel.makeFirstResponder(nil)
      moving.editing = false
      pages.selectItem(at: 0)
      search.stringValue = ""
      updateFooter()
    }

    let edge = layout.frames(left: left).edge
    let target = opening ? editorFrames() : (openFrames ?? editorFrames())
    let previous = openFrames ?? target
    let guide = opening && current === reference
    var region = previous.body.union(target.body).union(previous.bar).union(target.bar)
    if DockLayout.fitsMemo(edge) { region = region.union(edge) }
    region.size.height += LiquidMotion.maximumLift
    region = region.integral
    // Put the text above the stationary surface. All clicks still go to
    // the original rectangular target, including with the pin turned off.
    panel.level = .floating
    panel.setFrame(region, display: false)
    panel.ignoresMouseEvents = true
    panel.orderFront(nil)
    moving.columns.isHidden = false
    scroll.isHidden = !guide && guideAlpha == 0
    tools.isHidden = guide
    let duration = switching ? 0.21 : (opening ? 0.49 * (1 - start) : 0.43 * start)
    zoom.run(DockLayout.fitsMemo(edge) ? duration : 0) { [self] t in
      let progress = Motion.ease(t)
      phase = Motion.mix(start, opening ? 1 : 0, t)
      let motion = LiquidMotion(phase: phase)
      let full = Motion.rect(previous.body, target.body, progress)
      let bar = Motion.rect(previous.bar, target.bar, progress)
      openFrames = (full, bar)
      let body = motion.body(edge: edge, expanded: full)
      moving.frame = body.offsetBy(dx: -region.minX, dy: -region.minY)
      toolbar.frame = bar.offsetBy(dx: -region.minX, dy: body.maxY - full.maxY - region.minY)
      toolbar.alphaValue = motion.controls
      editorGlass.drawGlass(
        behind: moving, toolbar: toolbar, left: left, motion: motion,
        edge: edge.offsetBy(dx: -region.minX, dy: -region.minY))
      closeView.reveal = motion.label
      scroll.frame = moving.frame.insetBy(dx: 24, dy: 14)
      let outgoing = Motion.ease(t / 0.54)
      let incoming = Motion.ease((t - 0.46) / 0.54)
      scroll.alphaValue = Motion.mix(guideAlpha, guide ? 1 : 0, guide ? incoming : outgoing)
      moving.columns.alphaValue = Motion.mix(memoAlpha, guide ? 0 : 1, guide ? outgoing : incoming)
    } finish: { [self] in
      panel.ignoresMouseEvents = false
      if opening {
        settlePage()
        presentEditor()
        glassSettings.refresh()
        // Don't take focus back if the user switched apps during the zoom.
        if NSApp.isActive {
          panel.makeKeyAndOrderFront(nil)
          panel.makeFirstResponder(current)
          if focusSearch { search.selectText(nil) }
        }
      } else {
        position()
      }
      focusSearch = false
      then()
    }
    // Reversing an active zoom keeps the same capture owners. With
    // Reduce Motion, finish has already transferred the stream as well.
    if transition != nil && !reversing { glassSettings.refresh() }
  }
  @objc func closeButton(_ sender: NSButton) {
    if sender === closeView.button && !expanded && transition != nil {
      NSApp.activate()
      expand()
    } else {
      collapse()
    }
  }
  func expand() {
    if expanded {
      if NSApp.isActive { panel.makeKeyAndOrderFront(nil) }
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
    if expanded { animate(false) } else { position() }
  }
  func applicationDidChangeScreenParameters(_ notification: Notification) {
    glassSettings.capture.reset()
    position()
  }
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
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    browserMotion.fade(sender, visible: false)
    return false
  }
  @objc func show() {
    shelf.page = .notes
    presentBrowser()
  }
  @objc func settings() {
    shelf.page = .settings
    presentBrowser()
  }
  func presentBrowser() {
    if expanded { collapse() }
    shelf.left = left
    NSApp.activate(ignoringOtherApps: true)
    if window.isMiniaturized { window.deminiaturize(nil) }
    browserMotion.fade(window, visible: true)
    window.makeKeyAndOrderFront(nil)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    show()
    return true
  }
  func reloadPages() {
    shelf.guides = guides
    shelf.paths = files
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
      Motion.dissolve(reference)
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
    if expanded && (scroll.isHidden != (index == 0) || transition != nil) {
      Motion.dissolve(toolbar)
      animate(true)
    } else {
      settlePage()
    }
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
    add("設定…", #selector(settings))
    menu.addItem(withTitle: "ガラスの設定", action: nil, keyEquivalent: "").submenu = glassSettings.menu()
    menu.addItem(.separator())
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
    picker.setAccessibilitySubrole(.unknown)
    picker.allowsMultipleSelection = true
    picker.allowedContentTypes = [.plainText, .text]
    let inBrowser = window.isKeyWindow
    picker.beginSheetModal(for: inBrowser ? window : panel) { result in
      guard result == .OK, let first = picker.urls.first else { return }
      var paths = self.files
      for file in picker.urls where !paths.contains(file.path) { paths.append(file.path) }
      self.prefs.set(paths, forKey: "references")
      self.reloadPages()
      let index = self.guides.count + paths.firstIndex(of: first.path)!
      if inBrowser {
        self.shelf.guideIndex = index
        return
      }
      self.pages.selectItem(at: 1 + index)
      self.changePage()
    }
  }
  @objc func removeFile() {
    removeReference(pages.indexOfSelectedItem - guides.count - 1)
    editMemo()
  }
  func removeReference(_ index: Int) {
    var paths = files
    guard paths.indices.contains(index) else { return }
    paths.remove(at: index)
    shelf.guideIndex = 0
    prefs.set(paths, forKey: "references")
    reloadPages()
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
  func alert(_ error: Error) {
    let alert = NSAlert(error: error)
    alert.window.setAccessibilitySubrole(.unknown)
    alert.runModal()
  }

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
    MemoStyle(note: note).apply(to: view)
    changed()
  }
  func changed() {
    note.modified = Date()
    dirty = true
    footer.stringValue = "保存中…"
    pendingSave?.invalidate()
    pendingSave = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.save() }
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
    warning.window.setAccessibilitySubrole(.unknown)
    warning.messageText = "メモを保存できませんでした"
    warning.informativeText = "終了すると未保存の変更が失われます。"
    warning.addButton(withTitle: "戻る")
    warning.addButton(withTitle: "保存せずに終了")
    return warning.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
  }
  @objc func quit() { NSApp.terminate(nil) }

  @objc func find() {
    if window.isKeyWindow || (window.isVisible && !window.isMiniaturized && !expanded) {
      shelf.page = .notes
      shelf.searchRequest += 1
      return
    }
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
let delegate = MainActor.assumeIsolated { DockMemo() }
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
command("設定…", ",", #selector(DockMemo.settings))
MainActor.assumeIsolated {
  menu.addItem(withTitle: "ガラスの設定", action: nil, keyEquivalent: "").submenu = delegate.glassSettings.menu()
}
menu.addItem(.separator())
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
