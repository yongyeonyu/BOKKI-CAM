enum MultiCameraConfigurationTransaction {
    static func perform<Value>(
        beginConfiguration: () -> Void,
        apply: () throws -> Value,
        rollback: () throws -> Void,
        commitConfiguration: () -> Void,
        rollbackFailed: (Error) -> Void
    ) throws -> Value {
        beginConfiguration()
        do {
            let value = try apply()
            commitConfiguration()
            return value
        } catch {
            let applyError = error
            do {
                try rollback()
            } catch {
                rollbackFailed(error)
            }
            commitConfiguration()
            throw applyError
        }
    }
}
