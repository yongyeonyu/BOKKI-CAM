// STRUCT1101: test-only launch arguments (`-ShotGuide…`) exist only in DEBUG and acceptance builds.
// In a plain Release build `has` is constant `false` and inlines away, so neither the checks nor the
// flag-name strings reach the shipping binary.
import Foundation

enum LaunchArguments {
    #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
    static let isEnabled = true
    #else
    static let isEnabled = false
    #endif

    /// The raw process arguments in DEBUG/acceptance builds, empty in Release.
    static var current: [String] {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        ProcessInfo.processInfo.arguments
        #else
        []
        #endif
    }

    @inline(__always)
    static func has(_ flag: StaticString) -> Bool {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        ProcessInfo.processInfo.arguments.contains(flag.description)
        #else
        false
        #endif
    }

    /// The argument that follows `flag`, as `-flag value` pairs are passed by `xcrun devicectl`.
    @inline(__always)
    static func value(after flag: StaticString) -> String? {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag.description),
              arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
        #else
        nil
        #endif
    }

    /// True when any argument starts with `prefix` (e.g. every `-ShotGuideUITest…` flag).
    @inline(__always)
    static func hasPrefix(_ prefix: StaticString) -> Bool {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        ProcessInfo.processInfo.arguments.contains { $0.hasPrefix(prefix.description) }
        #else
        false
        #endif
    }

    /// `contains` over an injected argument array (unit tests pass their own); constant `false` in Release.
    @inline(__always)
    static func contains(_ arguments: [String], _ flag: StaticString) -> Bool {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        arguments.contains(flag.description)
        #else
        false
        #endif
    }

    /// `firstIndex(of:)` over an injected argument array; constant `nil` in Release.
    @inline(__always)
    static func index(in arguments: [String], _ flag: StaticString) -> Int? {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        arguments.firstIndex(of: flag.description)
        #else
        nil
        #endif
    }
}
