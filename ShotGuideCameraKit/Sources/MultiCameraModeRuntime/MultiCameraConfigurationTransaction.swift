enum MultiCameraConfigurationTransaction {
    static func perform<Value>(
        beginConfiguration: () -> Void,
        apply: () throws -> Value,
        rollback: () throws -> Void,
        commitConfiguration: () throws -> Void,
        rollbackFailed: (Error) -> Void
    ) throws -> Value {
        beginConfiguration()
        do {
            let value = try apply()
            try commitConfiguration()
            return value
        } catch {
            let applyError = error
            do {
                try rollback()
            } catch {
                rollbackFailed(error)
            }
            do {
                try commitConfiguration()
            } catch {
                rollbackFailed(error)
            }
            throw applyError
        }
    }
}
