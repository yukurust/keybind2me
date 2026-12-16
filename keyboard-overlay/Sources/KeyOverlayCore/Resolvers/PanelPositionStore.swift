import CoreGraphics
import Foundation

/// Screen geometry in AppKit coordinates (origin bottom-left).
public struct PanelScreenBounds: Equatable, Sendable {
    public let id: String
    public let frame: CGRect
    public let visibleFrame: CGRect
    public let isMain: Bool

    public init(id: String, frame: CGRect, visibleFrame: CGRect, isMain: Bool = false) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.isMain = isMain
    }
}

/// Persists the overlay panel origin and handles the initial bottom-center position,
/// screen clamping, and reset. Pure Foundation/CoreGraphics for testability.
public struct PanelPositionStore {
    public static let bottomMargin: CGFloat = 44

    public let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Main screen bottom center, with a small margin above the Dock/visible bottom.
    public func defaultOrigin(contentSize: CGSize, screen: PanelScreenBounds) -> CGPoint {
        let origin = CGPoint(
            x: screen.visibleFrame.midX - contentSize.width / 2,
            y: screen.visibleFrame.minY + PanelPositionStore.bottomMargin
        )
        return clamp(origin: origin, contentSize: contentSize, to: screen.visibleFrame)
    }

    /// Restores a saved origin if present, clamping it into the stored screen (or the
    /// main screen if that display no longer exists). Falls back to bottom center.
    public func restoredOrigin(
        contentSize: CGSize,
        screens: [PanelScreenBounds],
        mainScreen: PanelScreenBounds
    ) -> (origin: CGPoint, screenID: String) {
        guard hasStoredPosition,
              let screenID = defaults.string(forKey: SettingsKey.positionScreenID) else {
            return (defaultOrigin(contentSize: contentSize, screen: mainScreen), mainScreen.id)
        }
        let savedOrigin = CGPoint(
            x: defaults.double(forKey: SettingsKey.positionX),
            y: defaults.double(forKey: SettingsKey.positionY)
        )
        let targetScreen = screens.first(where: { $0.id == screenID })
            ?? screens.first(where: \.isMain)
            ?? mainScreen
        let clamped = clamp(origin: savedOrigin, contentSize: contentSize, to: targetScreen.visibleFrame)
        return (clamped, targetScreen.id)
    }

    public var hasStoredPosition: Bool {
        defaults.bool(forKey: SettingsKey.hasStoredPosition)
    }

    public func persist(origin: CGPoint, screenID: String) {
        defaults.set(Double(origin.x), forKey: SettingsKey.positionX)
        defaults.set(Double(origin.y), forKey: SettingsKey.positionY)
        defaults.set(screenID, forKey: SettingsKey.positionScreenID)
        defaults.set(true, forKey: SettingsKey.hasStoredPosition)
    }

    public func reset() {
        defaults.removeObject(forKey: SettingsKey.positionX)
        defaults.removeObject(forKey: SettingsKey.positionY)
        defaults.removeObject(forKey: SettingsKey.positionScreenID)
        defaults.removeObject(forKey: SettingsKey.hasStoredPosition)
    }

    public func clamp(origin: CGPoint, contentSize: CGSize, to visibleFrame: CGRect) -> CGPoint {
        let maxX = visibleFrame.maxX - contentSize.width
        let maxY = visibleFrame.maxY - contentSize.height
        let x: CGFloat
        if maxX < visibleFrame.minX {
            x = visibleFrame.minX
        } else {
            x = min(max(origin.x, visibleFrame.minX), maxX)
        }
        let y: CGFloat
        if maxY < visibleFrame.minY {
            y = visibleFrame.minY
        } else {
            y = min(max(origin.y, visibleFrame.minY), maxY)
        }
        return CGPoint(x: x, y: y)
    }

    /// Finds the screen that contains the center of the current panel frame (used
    /// when persisting after a drag). Falls back to the main screen.
    public func screen(containing point: CGPoint, in screens: [PanelScreenBounds], mainScreen: PanelScreenBounds) -> PanelScreenBounds {
        if let containing = screens.first(where: { $0.frame.contains(point) }) {
            return containing
        }
        // Pick the nearest screen by Euclidean distance to its frame.
        return screens.min { lhs, rhs in
            distance(from: point, to: lhs.frame) < distance(from: point, to: rhs.frame)
        } ?? mainScreen
    }

    private func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(max(rect.minX - point.x, 0), point.x - rect.maxX)
        let dy = max(max(rect.minY - point.y, 0), point.y - rect.maxY)
        return dx * dx + dy * dy
    }
}
