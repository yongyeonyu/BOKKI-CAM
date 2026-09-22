import CameraContracts

public struct CameraPreviewDisplayColorPlan: Equatable, Sendable {
    public let colorContract: CameraImageColorContract
    public let toneMapHDRInput: Bool
    public let usesExtendedDynamicRangeContent: Bool

    public init(
        colorContract: CameraImageColorContract,
        toneMapHDRInput: Bool,
        usesExtendedDynamicRangeContent: Bool
    ) {
        self.colorContract = colorContract
        self.toneMapHDRInput = toneMapHDRInput
        self.usesExtendedDynamicRangeContent = usesExtendedDynamicRangeContent
    }

    public static func resolve(
        sourceColorContract: CameraImageColorContract,
        usesVideoColorProfile: Bool,
        supportsExtendedDynamicRangeContent: Bool
    ) -> Self {
        let inputIsHDR = sourceColorContract.input.dynamicRange == .hdr
        guard usesVideoColorProfile, inputIsHDR, supportsExtendedDynamicRangeContent else {
            return Self(
                colorContract: sdrPreviewColorContract(for: sourceColorContract),
                toneMapHDRInput: inputIsHDR,
                usesExtendedDynamicRangeContent: false
            )
        }
        return Self(
            colorContract: sourceColorContract,
            toneMapHDRInput: false,
            usesExtendedDynamicRangeContent: true
        )
    }

    public static func sdrPreviewColorContract(
        for sourceColorContract: CameraImageColorContract
    ) -> CameraImageColorContract {
        CameraImageColorContract(
            input: sourceColorContract.input,
            working: .displayP3SDR8Full,
            output: .displayP3SDR8Full
        )
    }
}
