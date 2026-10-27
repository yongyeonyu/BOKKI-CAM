// REVTOP1027: carries a non-Sendable AVFoundation/CoreMedia value into a `@Sendable` closure
// whose code then touches it on the same serial queue that owns it. The box only states
// that existing ownership rule to the compiler; it adds no synchronization of its own.
public struct UncheckedSendableBox<Value>: @unchecked Sendable {
    public let value: Value

    public init(_ value: Value) {
        self.value = value
    }
}
