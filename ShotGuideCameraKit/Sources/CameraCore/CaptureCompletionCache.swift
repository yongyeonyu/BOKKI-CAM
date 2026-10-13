/// RFTOP1013A: bounded FIFO readbacks. Replacing a result keeps its original
/// position; reads do not extend its lifetime. Validation remains with the
/// owner, which can invalidate a result through the same subscript.
public struct CaptureCompletionCache<Key: Hashable & Sendable, Value: Sendable>: Sendable {
    private let capacity: Int
    private var values: [Key: Value] = [:]
    private var order: [Key] = []

    public init(capacity: Int) {
        precondition(capacity >= 0)
        self.capacity = capacity
    }

    public var count: Int { values.count }

    public subscript(key: Key) -> Value? {
        get { values[key] }
        set {
            guard let newValue else {
                values[key] = nil
                order.removeAll { $0 == key }
                return
            }
            guard capacity > 0 else { return }
            if values[key] == nil { order.append(key) }
            values[key] = newValue
            while order.count > capacity {
                values.removeValue(forKey: order.removeFirst())
            }
        }
    }
}
