import AppKit
import SwiftUI

/// Borderless, non-activating, completely transparent panel. It never draws a
/// background, border, or shadow; all glass is rendered per-key in SwiftUI.
@MainActor
public final class OverlayPanel: NSPanel {
    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        isMovableByWindowBackground = false
        isMovable = false
        animationBehavior = .utilityWindow
    }
}

/// NSHostingView subclass that starts a window drag when position adjustment is ON.
final class DraggableHostingView<Content: View>: NSHostingView<Content> {
    var allowsWindowDrag = false

    override func mouseDown(with event: NSEvent) {
        if allowsWindowDrag {
            window?.performDrag(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }
}

/// Owns the overlay NSPanel, panel sizing/positioning, click-through state, and
/// persistence on position lock.
@MainActor
public final class PanelController: NSObject, NSWindowDelegate {
    public let panel: OverlayPanel
    private let model: AppModel
    private let positionStore: PanelPositionStore
    private let hostingView: DraggableHostingView<KeyboardOverlayView>
    private var currentPreset: KeyLayoutPreset
    private var currentContentSize: CGSize
    private var currentScreenID: String = ""
    private var hasPositioned = false
    private var pendingHideTask: Task<Void, Never>?

    public init(model: AppModel, positionStore: PanelPositionStore) {
        self.model = model
        self.positionStore = positionStore
        let preset = model.currentPreset
        let geometry = LayoutGeometry(keys: preset.keys)
        let initialSize = geometry.canvasSizePoints()
        self.currentPreset = preset
        self.currentContentSize = initialSize
        self.panel = OverlayPanel(contentRect: NSRect(origin: .zero, size: initialSize))
        self.hostingView = DraggableHostingView(rootView: KeyboardOverlayView(model: model))
        super.init()

        hostingView.frame = NSRect(origin: .zero, size: initialSize)
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView
        panel.delegate = self

        let screens = panelScreens()
        let restored = positionStore.restoredOrigin(
            contentSize: initialSize,
            screens: screens.list,
            mainScreen: screens.main
        )
        currentScreenID = restored.screenID
        hasPositioned = true
        panel.setFrame(NSRect(origin: restored.origin, size: initialSize), display: false)
        panel.orderOut(nil)
    }

    // MARK: - Layout

    public func updateLayout(for preset: KeyLayoutPreset) {
        let geometry = LayoutGeometry(keys: preset.keys)
        let newSize = geometry.canvasSizePoints()
        guard preset.presetId != currentPreset.presetId || newSize != currentContentSize else {
            return
        }
        let oldFrame = panel.frame
        let screens = panelScreens()
        let newOrigin: CGPoint
        if hasPositioned {
            // Preserve the top-left visual edge when the panel size changes (layout switch).
            let proposed = CGPoint(x: oldFrame.origin.x, y: oldFrame.maxY - newSize.height)
            let center = CGPoint(x: proposed.x + newSize.width / 2, y: proposed.y + newSize.height / 2)
            let screen = screens.list.first(where: { $0.id == currentScreenID && $0.frame.contains(center) })
                ?? positionStore.screen(containing: center, in: screens.list, mainScreen: screens.main)
            newOrigin = positionStore.clamp(origin: proposed, contentSize: newSize, to: screen.visibleFrame)
            currentScreenID = screen.id
        } else {
            let restored = positionStore.restoredOrigin(
                contentSize: newSize,
                screens: screens.list,
                mainScreen: screens.main
            )
            newOrigin = restored.origin
            currentScreenID = restored.screenID
            hasPositioned = true
        }
        currentPreset = preset
        currentContentSize = newSize
        hostingView.frame = NSRect(origin: .zero, size: newSize)
        panel.setFrame(NSRect(origin: newOrigin, size: newSize), display: true)
    }

    // MARK: - Visibility and position adjustment

    public func overlayVisibilityChanged(_ visible: Bool) {
        pendingHideTask?.cancel()
        pendingHideTask = nil
        if visible {
            panel.orderFrontRegardless()
        } else if !model.positionAdjustmentEnabled {
            // Keep the panel on screen during the SwiftUI fade-out, then order it out.
            pendingHideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 340_000_000)
                guard !Task.isCancelled, let self else { return }
                if !self.model.isOverlayShown && !self.model.positionAdjustmentEnabled {
                    self.panel.orderOut(nil)
                }
            }
        }
    }

    public func setPositionAdjustmentEnabled(_ enabled: Bool) {
        hostingView.allowsWindowDrag = enabled
        panel.ignoresMouseEvents = !enabled
        panel.isMovableByWindowBackground = enabled
        if enabled {
            panel.orderFrontRegardless()
        }
    }

    /// Saves the panel origin into UserDefaults. Called exactly when position
    /// adjustment is switched back OFF (and on termination if still unlocked).
    public func persistCurrentPosition(using store: PanelPositionStore) {
        let screens = panelScreens()
        let frame = panel.frame
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let screen = screens.list.first(where: { $0.id == currentScreenID && $0.frame.contains(center) })
            ?? store.screen(containing: center, in: screens.list, mainScreen: screens.main)
        currentScreenID = screen.id
        store.persist(origin: frame.origin, screenID: screen.id)
    }

    public func resetPositionToDefault(using store: PanelPositionStore) {
        let screens = panelScreens()
        let origin = store.defaultOrigin(contentSize: currentContentSize, screen: screens.main)
        currentScreenID = screens.main.id
        panel.setFrame(NSRect(origin: origin, size: currentContentSize), display: true)
    }

    // MARK: - Screen helpers

    private func panelScreens() -> (list: [PanelScreenBounds], main: PanelScreenBounds) {
        let nsScreens = NSScreen.screens
        let mainNS = NSScreen.main
            ?? nsScreens.first(where: { $0.frame.origin == .zero })
            ?? nsScreens.first
        var list: [PanelScreenBounds] = []
        for screen in nsScreens {
            list.append(PanelScreenBounds(
                id: Self.screenID(for: screen),
                frame: screen.frame,
                visibleFrame: screen.visibleFrame,
                isMain: screen == mainNS
            ))
        }
        if let main = list.first(where: \.isMain) ?? list.first {
            return (list, main)
        }
        let fallback = PanelScreenBounds(
            id: "main-fallback",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875),
            isMain: true
        )
        return ([fallback], fallback)
    }

    private static func screenID(for screen: NSScreen) -> String {
        if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return "display-\(number.stringValue)"
        }
        return "screen-\(Int(screen.frame.origin.x))-\(Int(screen.frame.origin.y))"
    }
}
