import Foundation
import IOKit

public enum InputMonitoringAuthorization: String, Equatable, Sendable {
    case granted
    case denied
    case unknown

    public var isGranted: Bool { self == .granted }
}

@MainActor
public protocol InputMonitoringPermissionProviding: AnyObject {
    func currentStatus() -> InputMonitoringAuthorization
    /// Asks the system for Input Monitoring access. May show the system TCC prompt.
    @discardableResult
    func requestAccess() -> Bool
}

/// Real IOKit TCC check for Input Monitoring (`kIOHIDRequestTypeListenEvent`).
@MainActor
public final class SystemInputMonitoringPermission: InputMonitoringPermissionProviding {
    public init() {}

    public func currentStatus() -> InputMonitoringAuthorization {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted:
            return .granted
        case kIOHIDAccessTypeDenied:
            return .denied
        default:
            return .unknown
        }
    }

    @discardableResult
    public func requestAccess() -> Bool {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }
}

/// Fixed permission provider for unit tests and previews.
@MainActor
public final class StaticInputMonitoringPermission: InputMonitoringPermissionProviding {
    public var status: InputMonitoringAuthorization
    public var requestResult: Bool
    public private(set) var requestCount = 0

    public init(status: InputMonitoringAuthorization, requestResult: Bool = false) {
        self.status = status
        self.requestResult = requestResult
    }

    public func currentStatus() -> InputMonitoringAuthorization {
        status
    }

    @discardableResult
    public func requestAccess() -> Bool {
        requestCount += 1
        if requestResult {
            status = .granted
        }
        return requestResult
    }
}
