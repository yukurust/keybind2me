import AppKit

// AppKit screen coordinates, including displays to the left of or below the primary display.
struct DockLayout: Equatable {
  let screen: CGRect
  let area: CGRect
  let scale: CGFloat
  // The Dock's interactive width and the height of its tiles. The glass extends past each side.
  var dock: CGRect?

  var pixel: CGFloat { 1 / scale }

  static func fitsMemo(_ edge: CGRect) -> Bool { edge.width >= 100 && edge.height >= 24 }

  func frames(left: Bool) -> (edge: CGRect, expanded: CGRect, base: CGSize) {
    var edge = CGRect.zero
    if let dock {
      let top = area.minY - pixel
      let height = min(dock.height, max(0, top - screen.minY))
      let bottom = min(top - height, max(screen.minY, dock.minY - pixel))
      // The Dock's rim extends one pixel beyond each hit boundary. Measure from
      // that stable contour, as the shadow varies with the backdrop and tint.
      let gap = max(1, ((bottom - screen.minY) * scale).rounded()) / scale
      let start = left ? screen.minX : (ceil(dock.maxX * scale) + 1) / scale
      let end = left ? (floor(dock.minX * scale) - 1) / scale : screen.maxX
      edge = CGRect(x: start + gap, y: bottom, width: max(0, end - start - 2 * gap), height: height)
    }
    // The outside edge stays fixed. Lift the lower edge just clear of the Dock before
    // extending inward. Reserve room for the controls above the glass.
    let base = Self.fitsMemo(edge) ? edge.size : CGSize(width: 480, height: 96)
    let margin = edge.isEmpty ? 5 : (left ? edge.minX - screen.minX : screen.maxX - edge.maxX)
    let leftEdge = max(area.minX, screen.minX + margin)
    let rightEdge = min(area.maxX, screen.maxX - margin)
    let width = max(0, rightEdge - leftEdge)
    // Leave room for the waist above the close button, without moving the
    // original click target or reducing the text zoom on short displays.
    let height = max(0, area.height - 100)
    let lift = Self.fitsMemo(edge) ? min(18, max(0, height - base.height * 2)) : 0
    let zoom = min(2, width / base.width, height / base.height)
    let w = base.width * zoom
    let x = left ? leftEdge : rightEdge - w
    let expanded = CGRect(x: x, y: area.minY + lift, width: w, height: base.height * zoom)
    return (edge, expanded, base)
  }

  // The Dock may own a full-screen window. Its mouse target, unlike that window's bounds,
  // follows the tiles. Probe pixel centers without moving the pointer or capturing the screen.
  func hitRect(previous: CGRect? = nil, contains: (CGPoint) -> Bool) -> CGRect? {
    let band = area.minY - screen.minY
    guard band >= 24 else { return nil }
    let count = Int(screen.width * scale)
    func hit(_ i: Int) -> Bool {
      contains(CGPoint(x: screen.minX + (CGFloat(i) + 0.5) * pixel, y: screen.minY + band / 2))
    }
    // In the common case, four hits suffice to confirm that neither boundary moved.
    if let previous {
      let start = Int((previous.minX - screen.minX) * scale)
      let end = Int((previous.maxX - screen.minX) * scale)
      if start > 0, end < count, hit(start), !hit(start - 1), hit(end - 1), !hit(end) {
        return previous
      }
    }
    // Also handle a Dock pinned to either end of the display.
    let inset = min(count / 2, Int(band * scale / 2))
    guard let inside = [count / 2, inset, count - 1 - inset].first(where: hit) else { return nil }
    func boundary(outside: Int) -> CGFloat {
      var a = outside
      var b = inside
      while abs(b - a) > 1 {
        let mid = (a + b) / 2
        if hit(mid) { b = mid } else { a = mid }
      }
      return screen.minX + CGFloat(max(a, b)) * pixel
    }
    let start = boundary(outside: -1)
    let width = boundary(outside: count) - start
    // The hit target goes all the way to the screen bottom. The reserved band includes
    // the Dock's bottom margin and a pixel of clearance above the tiles.
    let height = band - 5 - pixel
    guard width > height else { return nil }
    return CGRect(x: start, y: area.minY - height, width: width, height: height)
  }

  static func current(previous: DockLayout? = nil) -> DockLayout {
    let screens = NSScreen.screens
    guard let primary = screens.first else {
      return DockLayout(screen: .zero, area: .zero, scale: 1)
    }
    func layout(_ screen: NSScreen) -> DockLayout {
      DockLayout(screen: screen.frame, area: screen.visibleFrame, scale: screen.backingScaleFactor)
    }
    let fallback = layout(NSScreen.main ?? primary)
    let candidates = screens.map(layout).filter { $0.area.minY - $0.screen.minY >= 24 }
    guard !candidates.isEmpty,
      let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
        .first?.processIdentifier
    else { return fallback }
    if AXIsProcessTrusted(), let dock = accessibleDock(pid, primaryTop: primary.frame.maxY),
      var match = candidates.first(where: {
        $0.screen.contains(CGPoint(x: dock.midX, y: dock.midY)) && dock.midY < $0.area.minY
      })
    {
      match.dock = dock
      return match
    }

    guard
      let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
        as? [[String: Any]]
    else { return fallback }
    for (i, window) in windows.enumerated() {
      guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
        window[kCGWindowLayer as String] as? Int32 == CGWindowLevelForKey(.dockWindow),
        let id = window[kCGWindowNumber as String] as? Int
      else { continue }
      // Exclude overlays above the Dock, which could otherwise look like its ends.
      let above = i == 0 ? 0 : windows[i - 1][kCGWindowNumber as String] as? Int ?? 0
      for var candidate in candidates {
        let sameDisplay =
          candidate.screen == previous?.screen && candidate.area == previous?.area
          && candidate.scale == previous?.scale
        candidate.dock = candidate.hitRect(previous: sameDisplay ? previous?.dock : nil) {
          NSWindow.windowNumber(at: $0, belowWindowWithWindowNumber: above) == id
        }
        if candidate.dock != nil { return candidate }
      }
    }
    return fallback
  }

  private static func accessibleDock(_ pid: pid_t, primaryTop: CGFloat) -> CGRect? {
    func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
      var value: CFTypeRef?
      AXUIElementCopyAttributeValue(element, key as CFString, &value)
      return value
    }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.1)
    for child in attribute(app, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
      var point = CGPoint.zero
      var size = CGSize.zero
      guard attribute(child, kAXRoleAttribute) as? String == kAXListRole,
        let pos = attribute(child, kAXPositionAttribute),
        let extent = attribute(child, kAXSizeAttribute),
        CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(extent) == AXValueGetTypeID(),
        AXValueGetValue(pos as! AXValue, .cgPoint, &point),
        AXValueGetValue(extent as! AXValue, .cgSize, &size),
        size.height > 20, size.width > size.height
      else { continue }
      return CGRect(
        x: point.x, y: primaryTop - point.y - size.height, width: size.width, height: size.height)
    }
    return nil
  }
}
