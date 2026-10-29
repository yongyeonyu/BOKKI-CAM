import CameraOverlayCore

/// CRTPOS1006: display placement is independent of the capture/output plan.
public enum CreatorPromptPresentation: String, CaseIterable, Identifiable, Sendable {
    case overlay
    case independent

    public var id: String { rawValue }
    public var permitsDimming: Bool { self == .overlay }
    public var toggled: Self { self == .overlay ? .independent : .overlay }

    public static func resolve(storedValue: String, isSingleSensor: Bool) -> Self {
        // Unset/older preferences preserve the existing single and dual layouts.
        Self(rawValue: storedValue) ?? (isSingleSensor ? .overlay : .independent)
    }

    public func cameraRect(available: NormalizedRect, separated: CreatorPromptLayoutGeometry) -> NormalizedRect {
        self == .overlay ? available : separated.camera
    }

    /// PRMEDT1029: while the script is edited, the editor takes the whole available area in
    /// every presentation and sensor layout; the camera boxes return when editing ends.
    public func expandsEditor(isEditing: Bool, isSingleSensor: Bool) -> Bool {
        isEditing
    }

    public func dimmingOpacity(_ selected: Double) -> Double {
        guard permitsDimming else { return 0 }
        return selected.isFinite ? min(1, max(0, selected)) : 0.5
    }

    public func tintOpacity(_ selected: Double, editorFocused: Bool) -> Double {
        // An independent reader has an opaque panel, never a camera backdrop.
        guard self == .overlay else { return 1 }
        let opacity = selected.isFinite ? min(1, max(0, selected)) : 0.82
        return editorFocused ? 0.92 : opacity * 0.58
    }
}
