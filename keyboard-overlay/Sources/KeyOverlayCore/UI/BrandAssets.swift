import AppKit
import Foundation

public enum AppInfo {
    private static var isKeyOverlayBundle: Bool {
        Bundle.main.bundleIdentifier == "com.yukurust.KeyOverlay"
    }

    public static var version: String {
        guard isKeyOverlayBundle,
              let value = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              !value.isEmpty else {
            return "1.0.0"
        }
        return value
    }

    public static var build: String {
        guard isKeyOverlayBundle,
              let value = Bundle.main.infoDictionary?["CFBundleVersion"] as? String,
              !value.isEmpty else {
            return "1"
        }
        return value
    }

    public static var displayVersion: String {
        "\(version) (\(build))"
    }
}

/// Loads the branded icon and menu bar template assets that ship inside the
/// `KeyOverlay_KeyOverlayCore.bundle` resource bundle.
@MainActor
public enum BrandAssets {
    /// 1024px PNG application icon from the resource bundle.
    public static func appIconImage() -> NSImage {
        if let url = resourceURL(name: "AppIcon-1024", ext: "png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSApp?.applicationIconImage ?? NSImage(size: NSSize(width: 128, height: 128))
    }

    public static func appIconURL() -> URL? {
        resourceURL(name: "AppIcon-1024", ext: "png")
    }

    /// Template (monochrome) menu bar icon rendered at 18pt with 1x/2x/3x reps.
    public static func menuBarImage() -> NSImage {
        let pointSize = NSSize(width: 18, height: 18)
        let image = NSImage(size: pointSize)
        let variants: [(name: String, scale: CGFloat)] = [
            ("MenuBarIconTemplate", 1),
            ("MenuBarIconTemplate@2x", 2),
            ("MenuBarIconTemplate@3x", 3)
        ]
        var added = false
        for variant in variants {
            guard let url = resourceURL(name: variant.name, ext: "png"),
                  let data = try? Data(contentsOf: url),
                  let rep = NSBitmapImageRep(data: data) else { continue }
            rep.size = pointSize
            image.addRepresentation(rep)
            added = true
        }
        if added {
            image.isTemplate = true
            return image
        }
        return NSImage(systemSymbolName: "keyboard", accessibilityDescription: "KeyOverlay")
            ?? NSImage(size: pointSize)
    }

    public static func resourceURL(name: String, ext: String) -> URL? {
        let fileName = "\(name).\(ext)"
        var candidates: [URL] = []
        if let moduleURL = Bundle.module.resourceURL {
            candidates.append(moduleURL.appendingPathComponent("Branding/\(fileName)"))
            candidates.append(moduleURL.appendingPathComponent(fileName))
        }
        if let mainResources = Bundle.main.resourceURL {
            candidates.append(mainResources.appendingPathComponent("Branding/\(fileName)"))
            candidates.append(mainResources.appendingPathComponent(fileName))
            candidates.append(mainResources.appendingPathComponent("KeyOverlay_KeyOverlayCore.bundle/Branding/\(fileName)"))
            candidates.append(mainResources.appendingPathComponent("KeyOverlay_KeyOverlayCore.bundle/\(fileName)"))
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        candidates.append(cwd.appendingPathComponent("Sources/KeyOverlayCore/Resources/Branding/\(fileName)"))
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
