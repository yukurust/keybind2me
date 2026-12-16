import Foundation
import IOKit

/// An aggregate snapshot of the Cornix LP BLE keyboard input-report counter.
/// Only the registry entry id and a monotonic report count are exposed; no key
/// values, usages, or characters are read or stored.
public struct CornixReportCounterSample: Equatable, Sendable {
    public let serviceID: UInt64
    public let reportCount: UInt64

    public init(serviceID: UInt64, reportCount: UInt64) {
        self.serviceID = serviceID
        self.reportCount = reportCount
    }
}

@MainActor
public protocol CornixKeyboardReportCounting: AnyObject {
    /// Returns nil when the Cornix keyboard IOHIDUserDevice/counter is unavailable.
    func sample() -> CornixReportCounterSample?
    func invalidate()
}

/// Reads `HandleReportCount` from the `IOHIDResourceDeviceUserClient` owned by
/// BTLEServer for Cornix LP's BLE keyboard interface.
///
/// Cornix LP is a BLE HID device exposed by BTLEServer as an `IOHIDUserDevice`.
/// Karabiner-Elements seizes its keyboard IOHIDDevice and Headmouse seizes its
/// Raw HID interface, so neither can be opened by another process. The BLE user
/// client still updates this aggregate counter for every HID input report it
/// delivers to the kernel, including while Karabiner has seized the device.
/// Reading the count lets KeyOverlay tell whether the virtual keyboard event
/// came from Cornix LP or another physical keyboard, without competing for any
/// HID handle and without inspecting key contents.
@MainActor
public final class IORegistryCornixKeyboardReportCounter: CornixKeyboardReportCounting {
    public static let cornixVendorID = 0xE118
    public static let cornixProductID = 0x0001

    private let rediscoveryInterval: TimeInterval
    private var parentService: io_registry_entry_t = 0
    private var cachedServiceID: UInt64 = 0
    private var lastDiscoveryTime: TimeInterval = 0

    public init(rediscoveryInterval: TimeInterval = 0.5) {
        self.rediscoveryInterval = max(0.05, rediscoveryInterval)
    }

    public func sample() -> CornixReportCounterSample? {
        let now = ProcessInfo.processInfo.systemUptime
        if parentService != 0, now - lastDiscoveryTime < rediscoveryInterval {
            if let sample = readCachedCount() {
                return sample
            }
            // The cached service disappeared or stopped exposing the counter.
            releaseCachedService()
        }

        releaseCachedService()
        lastDiscoveryTime = now
        guard let found = Self.findKeyboardCounterParent() else {
            return nil
        }
        parentService = found.service
        cachedServiceID = found.serviceID
        return readCachedCount()
    }

    public func invalidate() {
        releaseCachedService()
        lastDiscoveryTime = 0
    }

    deinit {
        if parentService != 0 {
            IOObjectRelease(parentService)
        }
    }

    private func readCachedCount() -> CornixReportCounterSample? {
        guard parentService != 0,
              let dictionary = Self.dictionaryProperty(parentService, "IOHIDUserDeviceDebugState"),
              let number = dictionary["HandleReportCount"] as? NSNumber else {
            return nil
        }
        return CornixReportCounterSample(
            serviceID: cachedServiceID,
            reportCount: number.uint64Value
        )
    }

    private func releaseCachedService() {
        if parentService != 0 {
            IOObjectRelease(parentService)
            parentService = 0
        }
        cachedServiceID = 0
    }

    private static func findKeyboardCounterParent() -> (service: io_registry_entry_t, serviceID: UInt64)? {
        guard let matching = IOServiceMatching("IOHIDUserDevice") else { return nil }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        while true {
            let device = IOIteratorNext(iterator)
            if device == 0 { break }
            defer { IOObjectRelease(device) }

            guard intProperty(device, "VendorID") == cornixVendorID,
                  intProperty(device, "ProductID") == cornixProductID,
                  intProperty(device, "PrimaryUsagePage") == 0x01,
                  intProperty(device, "PrimaryUsage") == 0x06 else {
                continue
            }
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(device, kIOServicePlane, &parent) == KERN_SUCCESS else {
                continue
            }
            guard dictionaryProperty(parent, "IOHIDUserDeviceDebugState")?["HandleReportCount"] is NSNumber else {
                IOObjectRelease(parent)
                continue
            }
            var serviceID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(parent, &serviceID)
            return (parent, serviceID)
        }
        return nil
    }

    private static func intProperty(_ entry: io_registry_entry_t, _ key: String) -> Int? {
        guard let value = IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }
        return (value as? NSNumber)?.intValue
    }

    private static func dictionaryProperty(_ entry: io_registry_entry_t, _ key: String) -> [String: Any]? {
        guard let value = IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }
        return value as? [String: Any]
    }
}

/// Human-readable Raw HID diagnostics from the IORegistry. Used when opening the
/// Vial Raw HID interface fails with kIOReturnExclusiveAccess so the menu/status
/// can name the process currently holding the interface (for example Headmouse).
public enum CornixHIDAccessDiagnostics {
    /// Returns descriptions like `pid 15763, Headmouse` for currently opened,
    /// seized HID clients on interfaces matching the given usage page/usage.
    public static func seizedClientDescriptions(usagePage: Int, usage: Int) -> [String] {
        var result: [String] = []
        guard let matching = IOServiceMatching("IOHIDUserDevice") else { return result }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return result
        }
        defer { IOObjectRelease(iterator) }

        while true {
            let device = IOIteratorNext(iterator)
            if device == 0 { break }
            defer { IOObjectRelease(device) }

            guard intProperty(device, "PrimaryUsagePage") == usagePage,
                  intProperty(device, "PrimaryUsage") == usage else {
                continue
            }
            var childIterator: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(device, kIOServicePlane, &childIterator) == KERN_SUCCESS else {
                continue
            }
            defer { IOObjectRelease(childIterator) }

            while true {
                let child = IOIteratorNext(childIterator)
                if child == 0 { break }
                defer { IOObjectRelease(child) }

                guard let creator = stringProperty(child, "IOUserClientCreator"),
                      let debug = dictionaryProperty(child, "DebugState"),
                      let options = (debug["ClientOptions"] as? NSNumber)?.intValue,
                      options & 1 != 0,
                      let opened = (debug["ClientOpened"] as? NSNumber)?.boolValue,
                      opened else {
                    continue
                }
                if !result.contains(creator) {
                    result.append(creator)
                }
            }
        }
        return result
    }

    public static func seizedRawHIDClientDescriptions() -> [String] {
        seizedClientDescriptions(usagePage: 0xFF60, usage: 0x61)
    }

    private static func intProperty(_ entry: io_registry_entry_t, _ key: String) -> Int? {
        guard let value = IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }
        return (value as? NSNumber)?.intValue
    }

    private static func stringProperty(_ entry: io_registry_entry_t, _ key: String) -> String? {
        guard let value = IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }
        return value as? String
    }

    private static func dictionaryProperty(_ entry: io_registry_entry_t, _ key: String) -> [String: Any]? {
        guard let value = IORegistryEntryCreateCFProperty(
            entry,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }
        return value as? [String: Any]
    }
}
