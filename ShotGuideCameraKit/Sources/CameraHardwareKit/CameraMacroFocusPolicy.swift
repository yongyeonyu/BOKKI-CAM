// MACROF1007: automatic macro must not constrain every scene to near focus.
public enum CameraMacroFocusPolicy {
    public enum ScanRange: Equatable, Sendable { case unrestricted, far }

    public static func allowsFallback(enabled: Bool, prioritizesPhysicalLens: Bool) -> Bool {
        enabled && !prioritizesPhysicalLens
    }

    public static func scanRange(enabled: Bool, isPhysicalUltraWide: Bool) -> ScanRange {
        !enabled && isPhysicalUltraWide ? .far : .unrestricted
    }
}
