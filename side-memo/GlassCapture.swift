import AppKit
@preconcurrency import ScreenCaptureKit

struct GlassRegion: Hashable {
  let display: CGDirectDisplayID
  let rect: CGRect
  let scale: CGFloat
  let width: Int
  let height: Int

  // AppKit uses a bottom-left global origin; sourceRect is in top-left
  // display-local points. Capture each pane separately, never their union.
  init?(frame: CGRect, screen: CGRect, display: CGDirectDisplayID, scale: CGFloat) {
    guard !frame.isEmpty, screen.contains(frame), scale > 0 else { return nil }
    self.scale = scale
    self.display = display
    rect = CGRect(
      x: frame.minX - screen.minX, y: screen.maxY - frame.maxY,
      width: frame.width, height: frame.height)
    width = Int((frame.width * scale).rounded())
    height = Int((frame.height * scale).rounded())
    guard width > 0, height > 0 else { return nil }
  }

  @MainActor init?(_ surface: MemoSurface, requireUnoccluded: Bool = true) {
    guard let window = surface.window, window.isVisible,
      !requireUnoccluded || window.occlusionState.contains(.visible),
      !surface.isHiddenOrHasHiddenAncestor, let screen = window.screen,
      let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
        as? CGDirectDisplayID
    else { return nil }
    let frame = window.convertToScreen(surface.convert(surface.bounds, to: nil))
    self.init(frame: frame, screen: screen.frame, display: id, scale: window.backingScaleFactor)
  }

  func configuration() -> SCStreamConfiguration {
    let config = SCStreamConfiguration()
    config.sourceRect = rect
    config.width = width
    config.height = height
    config.pixelFormat = kCVPixelFormatType_32BGRA
    config.colorSpaceName = CGColorSpace.sRGB
    config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
    config.queueDepth = 3
    config.showsCursor = false
    config.capturesAudio = false
    if #available(macOS 15, *) { config.captureMicrophone = false }
    return config
  }
}

// Keep at most one pending frame while AppKit is busy. Complete frames
// replace older ones; an idle callback never causes a redraw.
private final class GlassStream: NSObject, SCStreamDelegate, SCStreamOutput, @unchecked Sendable {
  let region: GlassRegion
  weak var surface: MemoSurface?
  private let renderer: GlassRenderer
  private let queue = DispatchQueue(label: "DockMemo.glass", qos: .userInitiated)
  private var stream: SCStream?
  private let lock = NSLock()
  private var pending: CGImage?
  private var stopped = false
  private var isStopped: Bool { lock.withLock { stopped } }
  private var lastFrame: CGImage?
  var showing: Bool { lastFrame != nil }

  // The compact memo and close button occupy the same capture region.
  // Keep the stream alive even when a static desktop sends no new frames.
  @MainActor func retarget(to view: MemoSurface) {
    surface?.setBackdrop(nil)
    surface = view
    view.setBackdrop(lastFrame)
  }
  private let failed: () -> Void

  init?(surface: MemoSurface, region: GlassRegion, gpu: GlassPipeline, failed: @escaping () -> Void)
  {
    guard
      let renderer = GlassRenderer(
        gpu: gpu, width: region.width, height: region.height, backingScale: region.scale)
    else { return nil }
    self.surface = surface
    self.region = region
    self.renderer = renderer
    self.failed = failed
  }

  @MainActor func start(filter: SCContentFilter) throws {
    let source = SCStream(filter: filter, configuration: region.configuration(), delegate: self)
    try source.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
    stream = source
    source.startCapture { [weak self, weak source] error in
      if error != nil {
        self?.fail()
      } else if self?.isStopped != false {
        // A rapid hide can race the asynchronous start.
        source?.stopCapture { _ in }
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
      if let self, self.stream != nil, !self.showing { self.failed() }
    }
  }

  @MainActor func stop() {
    lock.withLock {
      stopped = true
      pending = nil
    }
    let previous = stream
    stream = nil
    try? previous?.removeStreamOutput(self, type: .screen)
    previous?.stopCapture { _ in }
    surface?.setBackdrop(nil)
  }

  private func fail() {
    DispatchQueue.main.async { [weak self] in
      if let self, self.stream != nil { self.failed() }
    }
  }
  func stream(_ stream: SCStream, didStopWithError error: Error) { fail() }

  func stream(
    _ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType
  ) {
    guard type == .screen, !isStopped else { return }
    guard sample.isValid,
      let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
        as? [[SCStreamFrameInfo: Any]],
      let raw = info.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw)
    else {
      fail()
      return
    }
    if status == .idle || status == .started { return }
    guard status == .complete, let buffer = sample.imageBuffer else {
      fail()
      return
    }
    let frame: CGImage
    do {
      guard let image = try renderer.render(buffer) else { return }
      frame = image
    } catch {
      fail()
      return
    }
    let deliver = lock.withLock {
      guard !stopped else { return false }
      let empty = pending == nil
      pending = frame
      return empty
    }
    guard deliver else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.stream != nil, let view = self.surface else { return }
      let next = self.lock.withLock {
        defer { self.pending = nil }
        return self.pending
      }
      guard let next, GlassRegion(view) == self.region else { return }
      self.lastFrame = next
      view.setBackdrop(next)
    }
  }
}

@MainActor final class GlassCapture {
  private var gpu: GlassPipeline?
  private var filters: [CGDirectDisplayID: SCContentFilter] = [:]
  private var feeds: [GlassRegion: GlassStream] = [:]
  private var generation = 0
  private var loading = false
  private var failed = false
  private var wanted: [MemoSurface] = []
  private let preflight: () -> Bool
  private let resources: URL?
  private(set) var status = "純正 Clear"
  var hasPermission: Bool { preflight() }
  var isRunning: Bool { !feeds.isEmpty }

  init(
    resources: URL? = Bundle.main.resourceURL,
    preflight: @escaping () -> Bool = CGPreflightScreenCaptureAccess
  ) {
    self.resources = resources
    self.preflight = preflight
  }

  func stop() {
    generation += 1
    loading = false
    feeds.values.forEach { $0.stop() }
    feeds.removeAll()
    filters.removeAll()
    wanted = []
  }

  func reset() {
    stop()
    failed = false
  }

  private func fail() {
    stop()
    failed = true
    status = "純正 Clear（背景の取得に失敗）"
  }

  func refresh(_ views: [MemoSurface], enabled: Bool, paused: Bool, accessible: Bool) {
    guard enabled, !paused, !accessible, !views.isEmpty else {
      stop()
      status = !enabled ? "純正 Clear" : accessible ? "純正 Clear（アクセシビリティ設定）" : "背景の取得を休止中"
      return
    }
    guard preflight() else {
      reset()
      status = "純正 Clear（画面収録の許可が必要）"
      return
    }
    guard !failed else {
      status = "純正 Clear（背景の取得に失敗）"
      return
    }
    wanted = views
    let visible = views.compactMap { view -> (MemoSurface, GlassRegion)? in
      if let region = GlassRegion(view) { return (view, region) }
      // AppKit reports occlusion asynchronously after orderFront. Allow only
      // a handoff from another surface, never a new capture of a hidden pane.
      guard let region = GlassRegion(view, requireUnoccluded: false),
        let feed = feeds[region], feed.surface !== view
      else { return nil }
      return (view, region)
    }
    // Detach obsolete streams before assigning the new owners.
    for (region, feed) in feeds where !visible.contains(where: { $0.1 == region }) {
      feed.stop()
      feeds.removeValue(forKey: region)
    }
    for (view, region) in visible {
      if let feed = feeds[region], feed.surface !== view || (feed.showing && !view.hasBackdrop) {
        feed.retarget(to: view)
      }
    }
    guard !visible.isEmpty else {
      stop()
      status = "背景の取得を休止中"
      return
    }
    if visible.allSatisfy({ $0.0.hasBackdrop }) {
      status = "A・Dock の質感（使用中）"
    } else {
      status = "純正 Clear（A の準備中）"
    }
    guard !loading else { return }
    if filters.isEmpty {
      prepare()
      return
    }
    for (view, region) in visible {
      guard feeds[region] == nil else { continue }
      guard let filter = filters[region.display], let gpu,
        let feed = GlassStream(
          surface: view, region: region, gpu: gpu, failed: { [weak self] in self?.fail() })
      else {
        fail()
        return
      }
      feeds[region] = feed
      do { try feed.start(filter: filter) } catch {
        fail()
        return
      }
    }
  }

  // Display filters must exclude the whole process, including new editor and
  // close windows. A missing process identity must never widen the capture.
  private func prepare() {
    loading = true
    let token = generation
    let cached = gpu
    let resources = self.resources
    DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
      if let self, self.generation == token, self.loading { self.fail() }
    }
    SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) {
      [weak self] content, _ in
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        let renderer = cached ?? resources.flatMap { GlassPipeline(resources: $0) }
        DispatchQueue.main.async { [weak self] in
          guard let self, self.generation == token else { return }
          self.loading = false
          guard let renderer, let content, !content.displays.isEmpty,
            let own = content.applications.first(where: { $0.processID == getpid() })
          else {
            self.fail()
            return
          }
          self.gpu = renderer
          for screen in content.displays {
            self.filters[screen.displayID] = SCContentFilter(
              display: screen, excludingApplications: [own], exceptingWindows: [])
          }
          self.refresh(self.wanted, enabled: true, paused: false, accessible: false)
        }
      }
    }
  }
}
