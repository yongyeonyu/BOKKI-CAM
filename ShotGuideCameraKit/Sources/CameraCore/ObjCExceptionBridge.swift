import Foundation

@_silgen_name("CameraRunCatchingObjCException")
private func _cameraRunCatchingObjCException(
    _ block: @convention(block) () -> Void,
    _ error: AutoreleasingUnsafeMutablePointer<NSError?>?
) -> ObjCBool

/// STABOPT1214: Swift wrapper around `CameraRunCatchingObjCException` so package
/// runtimes (MultiCam, Dual Aspect, Multi Photo, Single Camera) can guard
/// uncatchable AVFoundation Objective-C exceptions (e.g. `commitConfiguration`,
/// immutable HDR toggles) without depending on the app target's ObjC bridge.
public enum CameraObjCExceptionError: Error, LocalizedError, Sendable {
    case raised(name: String, reason: String)

    public var errorDescription: String? {
        reason.isEmpty ? name : "\(name): \(reason)"
    }

    public var name: String {
        switch self {
        case .raised(let name, _): return name
        }
    }

    public var reason: String {
        switch self {
        case .raised(_, let reason): return reason
        }
    }
}

/// Executes `body` and converts any Objective-C `NSException` into a Swift `CameraObjCExceptionError`.
public func runCatchingObjCException(_ body: () -> Void) throws {
    var caught: NSError?
    let ok: Bool = withoutActuallyEscaping(body) { escapingBody in
        _cameraRunCatchingObjCException(escapingBody, &caught).boolValue
    }
    guard ok else {
        let name = (caught?.userInfo["ExceptionName"] as? String) ?? "NSException"
        let reason = caught?.localizedDescription ?? "Uncaught Objective-C exception"
        throw CameraObjCExceptionError.raised(name: name, reason: reason)
    }
}
