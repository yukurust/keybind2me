import AppKit

@MainActor final class GlassSettings: NSObject, NSMenuDelegate, ObservableObject {
  let capture: GlassCapture
  private let defaults: UserDefaults
  private let currentViews: () -> [MemoSurface]
  private let changed: (String) -> Void
  @Published private(set) var status = ""
  @Published private(set) var selected: Bool
  private var locked = false
  private var sleeping = false
  private var inactive = false
  private var timer: Timer?
  private static let preference = "useDockGlass"

  init(
    defaults: UserDefaults, capture: GlassCapture, views: @escaping () -> [MemoSurface],
    changed: @escaping (String) -> Void
  ) {
    self.defaults = defaults
    self.capture = capture
    self.currentViews = views
    self.changed = changed
    defaults.register(defaults: [Self.preference: true])
    selected = defaults.bool(forKey: Self.preference)
    super.init()
    let workspace = NSWorkspace.shared.notificationCenter
    for name in [
      NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
      NSWorkspace.sessionDidResignActiveNotification,
      NSWorkspace.sessionDidBecomeActiveNotification,
      NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
    ] {
      workspace.addObserver(self, selector: #selector(systemChanged(_:)), name: name, object: nil)
    }
    for name in [
      NSApplication.willHideNotification, NSApplication.didUnhideNotification,
      NSApplication.willTerminateNotification,
    ] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(systemChanged(_:)), name: name, object: nil)
    }
    // Screen sleep and switching user sessions are separate from locking.
    for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
      DistributedNotificationCenter.default().addObserver(
        self, selector: #selector(systemChanged(_:)), name: Notification.Name(name), object: nil)
    }
    let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.refresh() }
    }
    self.timer = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  @objc private func systemChanged(_ notification: Notification) {
    switch notification.name {
    case NSWorkspace.screensDidSleepNotification: sleeping = true
    case NSWorkspace.screensDidWakeNotification: sleeping = false
    case NSWorkspace.sessionDidResignActiveNotification: inactive = true
    case NSWorkspace.sessionDidBecomeActiveNotification: inactive = false
    case NSApplication.willTerminateNotification:
      timer?.invalidate()
      capture.stop()
      return
    case Notification.Name("com.apple.screenIsLocked"): locked = true
    case Notification.Name("com.apple.screenIsUnlocked"): locked = false
    case NSApplication.willHideNotification:
      capture.stop()
      return
    default: break
    }
    capture.reset()
    refresh()
  }

  func refresh() {
    // A click can hand a stream to a window before AppKit reports it
    // unoccluded. Count this check as the current poll. An already due
    // timer must not immediately tear down the newly transferred stream.
    if let timer { timer.fireDate = Date(timeIntervalSinceNow: timer.timeInterval) }
    let workspace = NSWorkspace.shared
    let session = CGSessionCopyCurrentDictionary() as? [String: Any]
    let paused =
      locked || sleeping || inactive || NSApp.isHidden
      || session?[kCGSessionOnConsoleKey as String] as? Bool != true
      || session?["CGSSessionScreenIsLocked"] as? Bool == true
    let accessible =
      workspace.accessibilityDisplayShouldReduceTransparency
      || workspace.accessibilityDisplayShouldIncreaseContrast
    let views = selected ? currentViews() : []
    capture.refresh(views, enabled: selected, paused: paused, accessible: accessible)
    // Capture skips its permission check when the surfaces are unavailable.
    let message =
      selected && (paused || accessible || views.isEmpty) && !capture.hasPermission
      ? "純正 Clear（画面収録の許可が必要）" : capture.status
    if status != message {
      status = message
      changed((selected ? "A を選択中" : "純正 Clear を選択中") + "　" + message)
    }
  }

  func menu() -> NSMenu {
    let menu = NSMenu(title: "ガラスの設定")
    menu.addItem(withTitle: capture.status, action: nil, keyEquivalent: "")
    menu.delegate = self
    return menu
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    refresh()
    menu.removeAllItems()
    menu.addItem(withTitle: "表示中　" + status, action: nil, keyEquivalent: "")
    menu.addItem(.separator())
    func add(_ title: String, _ action: Selector, checked: Bool = false) {
      let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
      item.target = self
      item.state = checked ? .on : .off
    }
    add("A　Dock の質感（画面収録が必要）", #selector(useDock), checked: selected)
    add("純正 Clear（画面収録なし）", #selector(useClear), checked: !selected)
    if selected {
      menu.addItem(.separator())
      add("画面収録の用途と許可…", #selector(explain))
      add("背景の取得を再試行", #selector(retry))
    }
  }

  @objc func useClear() { setEnabled(false) }
  @objc func useDock() { setEnabled(true) }

  func setEnabled(_ enabled: Bool) {
    capture.reset()
    defaults.set(enabled, forKey: Self.preference)
    selected = enabled
    refresh()
  }

  @objc func retry() {
    guard selected else { return }
    capture.reset()
    refresh()
  }

  @objc func explain() {
    guard selected else { return }
    let granted = capture.hasPermission
    let alert = NSAlert()
    alert.window.setAccessibilitySubrole(.unknown)
    alert.messageText = "Dock の質感に画面収録を使います"
    alert.informativeText =
      "背景を屈折させるため、メモと「閉じる」の直下にある他のアプリや壁紙の画像を取得します。画像はメモリ内で描画にだけ使い、保存・送信しません。音声も取得しません。\n\n許可しない場合は純正 Clear で使えます。許可後、macOS の案内に従って再起動するか「背景の取得を再試行」を選んでください。"
    alert.addButton(withTitle: "閉じる")
    alert.addButton(withTitle: granted ? "システム設定を開く" : "許可を確認する…")
    guard alert.runModal() == .alertSecondButtonReturn, selected else { return }
    // Only a user click on the permission button may invoke the TCC prompt.
    if !granted && CGRequestScreenCaptureAccess() {
      capture.reset()
      refresh()
    } else if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    {
      NSWorkspace.shared.open(url)
    }
  }
}
