import CameraContracts

public enum CameraVideoColorProfilePolicy {
    public static func resolve(
        gamut: CameraColorGamut,
        transferFunction: CameraTransferFunction,
        range: CameraColorRange
    ) -> CameraImageColorContract {
        let isLinearHDR = transferFunction == .linear && gamut == .rec2020
        let isHDR = transferFunction == .hlg || transferFunction == .pq || isLinearHDR
        let descriptor = CameraColorDescriptor(
            gamut: gamut,
            transferFunction: transferFunction,
            range: range,
            bitDepth: isLinearHDR ? .sixteenFloat : (isHDR ? .ten : .eight),
            dynamicRange: isHDR ? .hdr : .sdr
        )
        return CameraImageColorContract(
            input: descriptor,
            working: descriptor,
            output: descriptor
        )
    }
}
