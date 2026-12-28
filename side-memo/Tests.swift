import AppKit
import Foundation
import Metal
import ScreenCaptureKit

private final class EditorDelegate: NSObject, NSTextViewDelegate {}

@main struct Tests {
  static func main() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "DockMemo-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let memo = Memo(directory: directory)
    let empty = try memo.read()
    precondition(empty.isEmpty)
    for sample in ["確認用メモ 📝\n git status\n", "次のコマンド\nls -la", ""] {
      try memo.write(sample)
      let restored = try Memo(directory: directory).read()
      precondition(restored == sample)
    }
    try Data([0xff]).write(to: memo.file)
    do {
      _ = try memo.read()
      fatalError("Invalid data")
    } catch {}
    do {
      _ = try memo.load()
      fatalError("Invalid legacy file must prevent migration")
    } catch {}
    precondition(!FileManager.default.fileExists(atPath: memo.archive.path))
    try memo.write("旧メモ 📝")
    var book = try memo.load()
    precondition(book.note.columns == ["旧メモ 📝"])
    precondition(book.note.resizedColumns(by: -1) == nil)
    var resized = book.note
    for count in 2...6 {
      resized.columns = resized.resizedColumns(by: 1)!
      precondition(resized.columns.count == count && resized.columns.last == "")
      resized.columns[count - 1] = "列\(count)"
    }
    precondition(resized.resizedColumns(by: 1) == nil)
    while let fewer = resized.resizedColumns(by: -1) { resized.columns = fewer }
    precondition(resized.columns == ["旧メモ 📝\n列2\n列3\n列4\n列5\n列6"])
    for columns in [["", ""], ["", "本文"], ["本文", ""]] {
      let result = Note(columns: columns).resizedColumns(by: -1)
      precondition(result == [columns.joined()])
    }
    book.note.columns.append("第二列")
    book.note.columns.swapAt(0, 1)
    book.note.size = 23
    book.note.ink = .forest
    let area = CGRect(x: -1600, y: 90, width: 1440, height: 880)
    for placement in Placement.allCases {
      book.note.placement = placement
      try memo.store(book)
      let restored = try memo.load()
      precondition(restored == book)
      let frames = placement.frames(in: area, count: 2)
      precondition(frames[0].maxX < frames[1].minX)
      precondition(frames[0].width == frames[1].width)
      let left = frames[0].minX - area.minX
      let right = area.maxX - frames[1].maxX
      switch placement {
      case .left: precondition(left == 0 && right > 0)
      case .center: precondition(abs(left - right) < 0.001)
      case .right: precondition(left > 0 && abs(right) < 0.001)
      case .fill: precondition(left == 0 && abs(right) < 0.001)
      }
    }
    let old = book.note
    book.create()
    book.note.columns = ["新しい内容"]
    try memo.store(book)
    book = try memo.load()
    precondition(book.note.columns == ["新しい内容"])
    book.active = 1
    try memo.store(book)
    let restored = try memo.load()
    let original = try memo.read()
    precondition(restored.note == old && original == "旧メモ 📝")
    book.prepareSides(preferLeft: true)
    let first = book.leftID
    let second = book.rightID
    book.create()
    book.assign(0, left: false)
    precondition(book.leftID == first && book.rightID != second)
    book.assign(0, left: true)
    try memo.store(book)
    let dual = try memo.load()
    precondition(dual.rightID == first && dual.leftID == dual.note.id && dual == book)
    let screen = CGRect(x: -2294, y: 0, width: 2294, height: 1490)
    let visible = CGRect(x: -2294, y: 77, width: 2294, height: 1364)
    var layout = DockLayout(screen: screen, area: visible, scale: 1)
    precondition(layout.frames(left: true).edge.isEmpty)
    precondition(layout.hitRect { _ in false } == nil)
    for offset in [619, 647] {
      var probes = 0
      let dock = screen.insetBy(dx: CGFloat(offset), dy: 0)
      layout.dock = layout.hitRect(previous: layout.dock) {
        probes += 1
        return dock.contains($0)
      }
      precondition(probes <= 27)
      probes = 0
      let stable = layout.hitRect(previous: layout.dock) {
        probes += 1
        return dock.contains($0)
      }
      precondition(stable == layout.dock && probes == 4)
      for left in [true, false] {
        let width = CGFloat(offset - 11)
        let f = layout.frames(left: left)
        precondition(f.edge == CGRect(x: left ? -2289 : -5 - width, y: 5, width: width, height: 71))
        precondition(f.expanded.minY == visible.minY + 18 && visible.contains(f.expanded))
        precondition(left ? f.expanded.minX == f.edge.minX : f.expanded.maxX == f.edge.maxX)
        precondition(f.expanded.width == width * 2 && f.expanded.height == 142)
        precondition(!f.expanded.intersects(layout.frames(left: !left).edge))
        layout.dock = CGRect(x: dock.minX, y: 10, width: dock.width, height: 71)
        precondition(f.edge == layout.frames(left: left).edge)
      }
    }
    layout.dock = layout.hitRect(previous: layout.dock) { $0.x >= -2000 && $0.x < -300 }
    precondition(layout.frames(left: true).edge.width == 283)
    precondition(layout.frames(left: false).edge.width == 289)
    precondition(layout.frames(left: true).expanded.minX == -2289)
    precondition(layout.frames(left: false).expanded.maxX == -5)
    let tight = DockLayout(
      screen: screen, area: visible, scale: 2,
      dock: CGRect(x: -1650, y: 0, width: 1000, height: 76.5))
    for left in [true, false] {
      let f = tight.frames(left: left)
      precondition(left ? f.expanded.minX == f.edge.minX : f.expanded.maxX == f.edge.maxX)
    }
    layout.dock = layout.hitRect(previous: layout.dock) { $0.x < -1600 }
    precondition(layout.frames(left: true).edge.isEmpty)
    precondition(layout.frames(left: false).edge.minX == -1594)
    let wide = layout.frames(left: false)
    precondition(visible.contains(wide.expanded))
    precondition(
      abs(wide.expanded.width / wide.expanded.height - wide.edge.width / wide.edge.height) < 0.001)
    let below = screen.offsetBy(dx: 2294, dy: -1490)
    var retina = DockLayout(screen: below, area: visible.offsetBy(dx: 2294, dy: -1490), scale: 2)
    retina.dock = retina.hitRect { $0.x >= 300.5 && $0.x < 1500 && $0.y < -1413 }
    precondition(retina.frames(left: true).edge == CGRect(x: 5, y: -1485, width: 290, height: 71.5))
    precondition(retina.frames(left: false).edge.minX == 1505.5)
    precondition(
      retina.frames(left: false).expanded == CGRect(x: 722, y: -1395, width: 1567, height: 143))
    let hidden = DockLayout(screen: below, area: below, scale: 2)
    precondition(hidden.hitRect { _ in true } == nil)
    precondition(hidden.frames(left: false).expanded.maxX == below.maxX - 5)
    book.version = 99
    for bad in [Data([0xff]), try JSONEncoder().encode(book)] {
      try bad.write(to: memo.archive)
      do {
        _ = try memo.load()
        fatalError("Unknown or corrupt archive")
      } catch {}
      let preserved = try Data(contentsOf: memo.archive)
      precondition(preserved == bad)
    }
    let parsed = Guide.vimium("# sheet: タブ\n# gt | 次へ\nmap unrelated command")
    precondition(parsed == "タブ\ngt    次へ")
    precondition(Guide.builtins(home: directory).count == 5)
    try "alt-k = 'focus left'".write(
      to: directory.appendingPathComponent(".aerospace.toml"), atomically: true, encoding: .utf8)
    precondition(Guide.builtins(home: directory)[0].body.contains("k t n s"))
    testIcon()
    testZoom()
    testMotion()
    testLiquidMotion()
    testRibbon()
    testVisibleGaps()
    testGlass()
    testCapture()
    testGlassPreference()
    testCloseButton()
    print(
      "DockMemo, native + measured glass, capture policy, motion, anchored editing, close button and guide tests passed"
    )
  }

  static func testIcon() {
    let app = Bundle(path: "build/DockMemo.app")!
    let name = app.object(forInfoDictionaryKey: "CFBundleIconFile") as! String
    let file = app.url(forResource: name, withExtension: "icns")!
    let images = NSImage(contentsOf: file)!.representations
    for points in [16, 32, 128, 256, 512] {
      for scale in [1, 2] {
        let pixels = points * scale
        precondition(images.contains {
          $0.size == NSSize(width: points, height: points) && $0.hasAlpha
            && $0.pixelsWide == pixels && $0.pixelsHigh == pixels
        }, "Missing \(points) pt @\(scale)x icon with transparency")
      }
    }
  }

  @MainActor static func testGlassPreference() {
    let domain = "DockMemo.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    var checks = 0
    let capture = GlassCapture(preflight: {
      checks += 1
      return false
    })
    let surfaces = [MemoCard(), MemoCard(), MemoCloseView()] as [MemoSurface]
    func launch() -> GlassSettings {
      GlassSettings(defaults: defaults, capture: capture, views: { surfaces }, changed: { _ in })
    }
    defaults.set(false, forKey: "useDockGlass")
    var settings = launch()
    let menu = settings.menu()
    settings.menuNeedsUpdate(menu)
    precondition(!settings.selected && settings.status == "純正 Clear")
    precondition(menu.items.contains { $0.title.hasPrefix("純正") && $0.state == .on })
    precondition(!menu.items.contains { $0.action == #selector(GlassSettings.explain) })
    settings.retry()
    settings.explain()
    settings.refresh()
    precondition(checks == 0 && !capture.isRunning)

    settings.useDock()
    precondition(settings.selected && checks > 0 && settings.status.contains("許可"))
    settings = launch()
    precondition(settings.selected)
    settings.setEnabled(false)
    let before = checks
    settings = launch()
    settings.refresh()
    precondition(!settings.selected && checks == before && !capture.isRunning)
    settings.setEnabled(true)
    settings.menuNeedsUpdate(menu)
    precondition(menu.items.contains { $0.title.hasPrefix("A") && $0.state == .on })
    settings.useClear()
    precondition(!settings.selected && !defaults.bool(forKey: "useDockGlass"))
  }

  @MainActor static func testCapture() {
    let display = CGRect(x: -1600, y: 300, width: 1600, height: 900)
    let rect = CGRect(x: -1595, y: 305, width: 636, height: 71)
    let region = GlassRegion(frame: rect, screen: display, display: 7, scale: 2)!
    let config = region.configuration()
    precondition(config.sourceRect == CGRect(x: 5, y: 824, width: 636, height: 71))
    precondition(config.width == 1272 && config.height == 142 && config.queueDepth == 3)
    precondition(!config.capturesAudio && !config.showsCursor)
    if #available(macOS 15, *) { precondition(!config.captureMicrophone) }
    precondition(
      GlassRegion(frame: rect.offsetBy(dx: -10, dy: 0), screen: display, display: 7, scale: 1)
        == nil)
    precondition(GlassRegion(frame: .zero, screen: display, display: 7, scale: 1) == nil)

    // No live screen access in the test suite, even when the test runner
    // happens to have permission. This also exercises the fallback menu.
    var checks = 0
    let capture = GlassCapture(preflight: {
      checks += 1
      return false
    })
    let card = MemoCard(frame: CGRect(origin: .zero, size: rect.size))
    let close = MemoCloseView(frame: card.bounds)
    for (paused, accessible) in [(false, true), (true, false)] {
      capture.refresh([card], enabled: true, paused: paused, accessible: accessible)
    }
    capture.refresh([], enabled: true, paused: false, accessible: false)
    capture.refresh([card], enabled: false, paused: false, accessible: false)
    precondition(checks == 0)
    capture.refresh([card, close], enabled: true, paused: false, accessible: false)
    precondition(checks == 1 && !capture.isRunning && capture.status.contains("許可"))
    precondition(!card.material.isHidden && !close.material.isHidden)

    let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
      .appendingPathComponent("build/DockMemo.app/Contents/Resources")
    precondition(GlassPipeline(resources: folder.appendingPathComponent("nonexistent")) == nil)
    guard MTLCreateSystemDefaultDevice() != nil else {
      print("Metal unavailable, skipped GPU assertions")
      return
    }
    let gpu = GlassPipeline(resources: folder)!
    for (density, zoom) in [(1, 1), (2, 1), (1, 2), (2, 2)] {
      let factor = density * zoom
      let width = 636 * factor
      let height = 71 * factor
      let renderer = GlassRenderer(
        gpu: gpu, width: width, height: height, backingScale: CGFloat(density))!
      var pixel: CVPixelBuffer?
      precondition(
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &pixel)
          == kCVReturnSuccess)
      let buffer = pixel!
      CVPixelBufferLockBaseAddress(buffer, [])
      let base = CVPixelBufferGetBaseAddress(buffer)!
      for y in 0..<height {
        let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer))
        memset(row, (y / (12 * factor)).isMultiple(of: 2) ? 32 : 224, width * 4)
      }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      let image = try! renderer.render(buffer)!
      precondition((try! renderer.render(buffer)) == nil)
      precondition(image.width == width && image.height == height)
      let data = image.dataProvider!.data!
      let bytes = CFDataGetBytePtr(data)!
      func red(_ row: Int) -> Int {
        Int(bytes[row * factor * image.bytesPerRow + 318 * factor * 4])
      }
      // The top ray sees the light band beneath it. The face retains the
      // measured neutral transfer, and the outermost corner stays clear.
      precondition(bytes[3] == 0 && red(0) > 160)
      precondition(abs(red(29) - 39) <= 2 && abs(red(41) - 161) <= 2)
      let body = (36..<48).reduce(0) { $0 + red($1) - red($1 - 12) }
      if zoom == 1 {
        precondition((100...117).contains(body / 12))
      } else {
        // The same measured blur in points covers less of the enlarged stripe.
        precondition(body / 12 > 110)
        // Adjacent pixels on the enlarged rim interpolate the calibration grid.
        let alpha = (0..<(35 * factor)).map { bytes[4 * $0 + 3] }
        precondition(
          stride(from: 0, to: alpha.count, by: 2).contains { alpha[$0] != alpha[$0 + 1] })
      }
      card.setBackdrop(image)
      close.reveal = 0.25
      precondition(close.alphaValue == 1 && close.button.alphaValue == 0.25)
      close.setBackdrop(image)
      for fraction in [0.25, 0.8, 0.3, 1, 0] as [CGFloat] {
        close.reveal = fraction
        precondition(close.alphaValue == 1 && close.button.alphaValue == fraction)
      }
      precondition(card.hasBackdrop && close.hasBackdrop && card.material.isHidden)
      precondition(close.hitTest(CGPoint(x: 1, y: 2)) === close.button)
      card.setFrameSize(CGSize(width: card.bounds.width + 1, height: 71))
      close.setBackdrop(nil)
      precondition(close.alphaValue == 1 && close.button.alphaValue == 0)
      precondition(close.hitTest(CGPoint(x: 0.5, y: 0.5)) === close.button)
      precondition(!card.hasBackdrop && !close.hasBackdrop && !card.material.isHidden)
    }
  }

  static func testCloseButton() {
    let surface = MemoCloseView()
    let button = surface.button
    precondition(button.title == "閉じる" && !button.isBordered)
    // Reuse the same button after resizing the Dock and moving between displays.
    for size in [
      CGSize(width: 636, height: 71), CGSize(width: 290, height: 71.5),
      CGSize(width: 100, height: 24), CGSize(width: 822, height: 88),
    ] {
      surface.setFrameSize(size)
      precondition(button.frame == surface.bounds)
      for x in [0.25, size.width / 2, size.width - 0.25] {
        for y in [0.25, size.height / 2, size.height - 0.25] {
          precondition(surface.hitTest(CGPoint(x: x, y: y)) === button)
        }
      }
    }
    precondition(DockLayout.fitsMemo(CGRect(x: 0, y: 0, width: 100, height: 24)))
    precondition(!DockLayout.fitsMemo(CGRect(x: 0, y: 0, width: 99, height: 24)))
    precondition(!DockLayout.fitsMemo(CGRect(x: 0, y: 0, width: 100, height: 23)))
  }

  static func testVisibleGaps() {
    let screen = CGRect(x: 0, y: 0, width: 2294, height: 1490)
    let area = CGRect(x: 0, y: 77, width: 2294, height: 1364)
    var layout = DockLayout(screen: screen, area: area, scale: 1)
    // Measured hit bounds before, during and after adding a Dock tile.
    for (start, end) in [(757, 1537), (729, 1565), (757, 1537), (647, 1647), (610, 1600)] {
      layout.dock = CGRect(x: start, y: 6, width: end - start, height: 71)
      let l = layout.frames(left: true).edge
      let r = layout.frames(left: false).edge
      precondition(l.minX == 5 && CGFloat(start - 1) - l.maxX == 5)
      precondition(r.minX - CGFloat(end + 1) == 5 && screen.maxX - r.maxX == 5)
    }
    // Fractional AX results must never round into the glass perimeter.
    let fractional = DockLayout(
      screen: screen, area: area, scale: 2,
      dock: CGRect(x: 619.2, y: 5.5, width: 1056.1, height: 71.5))
    precondition(fractional.frames(left: true).edge.maxX == 613.5)
    precondition(fractional.frames(left: false).edge.minX == 1681)
  }

  static func testGlass() {
    let size = CGSize(width: 746, height: 71)
    precondition(abs(MemoSurface.radius(for: size) - 21.3) < 0.01)
    precondition(MemoSurface.radius(for: CGSize(width: 28, height: 71)) == 14)
    if #available(macOS 26, *) {
      for content in [NSView(), GlassControlContent()] {
        let effect = glass(content) as! NSGlassEffectView
        precondition(effect.style == .clear && effect.contentView === content)
        precondition(effect.tintColor == nil && effect.appearance == nil)
      }
    }
    for surface in [MemoCard(), MemoCloseView()] as [MemoSurface] {
      surface.setFrameSize(size)
      surface.fitGlass(to: size)
      let view = surface.material
      precondition(surface.appearance == nil && view.appearance == nil)
      precondition(view.alphaValue == 1 && view.contentFilters.isEmpty)
      if #available(macOS 26, *) {
        let material = view as! NSGlassEffectView
        precondition(material.style == .clear && material.tintColor == nil)
        precondition(surface.shadow == nil && material.shadow == nil)
        precondition(material.frame == surface.bounds.insetBy(dx: 1, dy: 1))
        precondition(material.cornerRadius == MemoSurface.radius(for: size))
        let content = material.contentView as! GlassControlContent
        content.updateLayer()
        precondition(content.layer?.borderWidth == 1)
        precondition(content.layer?.cornerRadius == material.cornerRadius)
        precondition(content.layer?.backgroundColor == nil)
        #if compiler(>=6.4)
          if #available(macOS 27, *) { precondition(material.effectIsInteractive) }
        #endif
        surface.setFrameSize(CGSize(width: 2 * size.width, height: 2 * size.height))
        surface.fitGlass(to: size)
        precondition(content.radius == MemoSurface.radius(for: size) * 2)
      } else {
        precondition((view as? NSVisualEffectView)?.blendingMode == .behindWindow)
      }
    }
  }

  static func testMotion() {
    let start = CGRect(x: 1653, y: 5, width: 636, height: 71)
    let end = CGRect(x: 1017, y: 77, width: 1272, height: 142)
    precondition(Motion.ease(-1) == 0 && Motion.ease(2) == 1)
    precondition(Motion.rect(start, end, Motion.ease(0)) == start)
    precondition(Motion.rect(start, end, Motion.ease(1)) == end)
    let mid = Motion.rect(start, end, Motion.ease(0.5))
    precondition(mid.maxX == start.maxX && mid.width == 954)
    precondition(Motion.rect(mid, start, 0) == mid)
    let motion = Motion()
    var completions = [Int]()
    if !Motion.reduced {
      motion.run(1) { _ in
      } finish: {
        completions.append(1)
      }
    }
    let interrupted = motion.timer
    motion.run(0) {
      precondition($0 == 1)
    } finish: {
      completions.append(2)
    }
    precondition(interrupted?.isValid != true && motion.timer == nil && completions == [2])
  }

  static func testLiquidMotion() {
    for height in [24, 71, 71.5, 88] as [CGFloat] {
      for side in [-1, 1] as [CGFloat] {
        let edge = CGRect(x: side * 1000, y: -840, width: 604, height: height)
        let full = CGRect(
          x: side < 0 ? edge.minX : edge.minX - edge.width, y: edge.maxY + 19,
          width: edge.width * 2, height: height * 2)
        let pane = CGRect(x: full.minX + 12, y: full.maxY + 19, width: 156, height: 36)
        let closed = LiquidMotion(phase: 0)
        let opened = LiquidMotion(phase: 1)
        precondition(closed.body(edge: edge, expanded: full) == edge)
        precondition(opened.body(edge: edge, expanded: full) == full)
        precondition(opened.capsule(pane, above: full, left: side < 0) == pane)
        precondition(closed.label == 0 && closed.controls == 0)
        precondition(opened.label == 1 && opened.controls == 1)
        var narrowest = edge.width
        var peak = edge.minY
        var last = CGRect.zero
        for step in 0...100 {
          let motion = LiquidMotion(phase: CGFloat(step) / 100)
          let body = motion.body(edge: edge, expanded: full)
          peak = max(peak, body.minY)
          let x = side < 0 ? body.minX - edge.minX : body.maxX - edge.maxX
          precondition(abs(x) < 0.001)
          precondition(abs(body.width / body.height - edge.width / edge.height) < 0.001)
          let contact = motion.contact(edge: edge, body: body)
          precondition(contact.isEmpty == (body.minY <= edge.maxY))
          if !contact.isEmpty {
            precondition(abs(contact.midX - edge.midX) < 0.001 && contact.width < edge.width)
            precondition(contact.minY == edge.maxY && abs(contact.maxY - body.minY) < 0.001)
            narrowest = min(narrowest, contact.width)
          }
          last = contact
        }
        precondition(peak > full.minY && last.height == 19 && narrowest < last.width)
        let joint = LiquidRibbon(joint: CGRect(origin: .zero, size: last.size))
        precondition(joint.outline.contains(CGPoint(x: last.width / 2, y: last.height / 2)))
        precondition(!joint.outline.contains(CGPoint(x: 4, y: last.height / 2)))
      }
    }
    let button = NSButton()
    let capsule = EditorCapsule([button])
    capsule.restingFrame = CGRect(x: 12, y: 20, width: 90, height: 36)
    let original = button.frame
    capsule.applyPressure(1)
    precondition(button.frame == original)
    if !Motion.reduced { precondition(capsule.material.frame.width > capsule.restingFrame.width) }
    capsule.releaseGlass()
    precondition(capsule.material.frame == capsule.restingFrame)
    let card = MemoCard()
    card.grouped = true
    card.setBackdrop(nil)
    precondition(card.material.isHidden)
    card.grouped = false
    precondition(!card.material.isHidden)
  }

  static func testRibbon() {
    let body = CGRect(x: 0, y: 0, width: 580, height: 142)
    let first = CGRect(x: 12, y: body.maxY + 19, width: 190, height: 36)
    let next = first.offsetBy(dx: 192, dy: 0)
    let top = next.offsetBy(dx: -40, dy: 40)
    func ribbon(_ rects: [CGRect], pull: CGFloat = 0, bias: CGFloat = 0) -> LiquidRibbon {
      let panes = rects.map { LiquidRibbon.Pane(rect: $0, pull: pull, bias: bias) }
      return LiquidRibbon(panes: panes, body: body, radius: 40)
    }
    let host = NSView()
    let joint = GlassJoint()
    host.addSubview(joint)
    let gap = CGRect(x: 115, y: 0, width: 148, height: 19)
    joint.place(gap)
    joint.pull(1, toward: -0.4)
    precondition(joint.frame.width > gap.width && joint.frame.midX < gap.midX)
    precondition(joint.frame.minY == gap.minY && joint.frame.maxY == gap.maxY)
    precondition(joint.hitTest(CGPoint(x: joint.frame.midX, y: gap.midY)) == nil)
    joint.pull(0, toward: 0)
    precondition(joint.frame == gap)
    let still = ribbon([next, first])
    precondition(still.necks.count == 2 && still.saddles.count == 1)
    let midX = first.maxX + 1
    precondition(still.outline.contains(CGPoint(x: midX, y: first.midY)))
    precondition(!still.outline.contains(CGPoint(x: midX, y: first.maxY - 4)))
    for neck in still.necks {
      let r = neck.rect
      precondition(still.outline.contains(CGPoint(x: r.midX, y: r.midY)))
      precondition(!still.outline.contains(CGPoint(x: r.minX + 5, y: r.midY)))
      precondition(still.outline.contains(CGPoint(x: r.minX + 10, y: r.minY + 0.25)))
    }
    let stack = ribbon([top, next, first])
    precondition(stack.necks.count == 3 && stack.necks.first?.rect.minY == next.maxY)
    precondition(ribbon([top]).necks.isEmpty)
    precondition(ribbon([first, next.offsetBy(dx: 10, dy: 0)]).saddles.isEmpty)
    let rest = ribbon([next]).necks[0].rect
    for side in [-1, 1] as [CGFloat] {
      let pulled = ribbon([next], pull: 1, bias: side).necks[0].rect
      precondition(pulled.width > rest.width && (pulled.midX - rest.midX) * side > 0)
      precondition(next.minX < pulled.minX && pulled.maxX < next.maxX)
    }
    precondition(ribbon([next], pull: -0.5).necks[0].rect.width < rest.width)
    precondition(ribbon([next]).necks[0].rect == rest)
  }

  static func testZoom() {
    _ = NSApplication.shared
    let delegate = EditorDelegate()
    let base = CGSize(width: 636, height: 71)
    for placement in Placement.allCases {
      let sample = Note(columns: ["見出し\n⌘N  新規\n本文", "📝  メモ\n2列目"], size: 14, placement: placement)
      let card = MemoCard()
      card.display(sample, size: base, delegate: delegate)
      let sameEditors = card.editors
      let original = sameEditors.map { NSAttributedString(attributedString: $0.attributedString()) }
      let frames = card.columns.subviews.map { card.convert($0.bounds, from: $0) }
      let text = original[0]
      let title = text.attribute(.font, at: 0, effectiveRange: nil) as! NSFont
      let key = text.attribute(.font, at: 4, effectiveRange: nil) as! NSFont
      let detail = text.attribute(.font, at: 8, effectiveRange: nil) as! NSFont
      precondition(title.pointSize > detail.pointSize && key.isFixedPitch)
      precondition(detail.pointSize == 9.5 && !card.editors[0].isEditable)
      precondition(text.attribute(.shadow, at: 0, effectiveRange: nil) == nil)
      if #available(macOS 26, *) {
        precondition(card.columns.shadow?.shadowColor == .textBackgroundColor)
        precondition(
          text.attribute(.foregroundColor, at: 8, effectiveRange: nil) as? NSColor == .labelColor)
      }
      precondition(
        text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .labelColor)
      precondition(card.editors[0].enclosingScrollView?.hasVerticalScroller == false)
      card.setFrameSize(CGSize(width: 1272, height: 142))
      card.editing = true
      precondition(card.editors[0].enclosingScrollView?.hasVerticalScroller == true)
      for (i, box) in card.columns.subviews.enumerated() {
        let expanded = card.convert(box.bounds, from: box)
        precondition(abs(expanded.minX - frames[i].minX * 2) < 0.001)
        precondition(abs(expanded.width - frames[i].width * 2) < 0.001)
        precondition(card.editors[i] === sameEditors[i] && card.editors[i].isEditable)
        precondition(card.editors[i].attributedString().isEqual(to: original[i]))
      }
      let boxes = card.columnBoxes
      var merged = sample
      merged.columns = sample.resizedColumns(by: -1)!
      card.display(merged, size: base, delegate: delegate)
      precondition(card.editors.map(\.string) == merged.columns)
      card.restoreColumns(boxes)
      card.display(sample, size: base, delegate: delegate)
      precondition(card.editors == sameEditors)
      card.setFrameSize(CGSize(width: 1272, height: 320))
      precondition(card.columns.frame.size == CGSize(width: 1272, height: 142))
      card.editing = false
      card.setFrameSize(base)
      precondition(card.editors.map(\.string) == sample.columns)
      precondition(card.columns.subviews.map { card.convert($0.bounds, from: $0) } == frames)
    }
  }
}
