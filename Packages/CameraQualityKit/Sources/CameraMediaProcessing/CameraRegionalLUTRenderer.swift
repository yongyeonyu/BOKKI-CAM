import CameraContracts
import CameraLUTCore
import CameraLUTRender
import CoreImage

public enum CameraRegionalLUTRenderer {
    public static func render(
        source: CIImage,
        snapshot: RegionLUTSnapshot,
        personMask: CIImage,
        colorContract: CameraImageColorContract,
        preparedPersonCubeData: CameraPreparedLUTCube? = nil,
        preparedBackgroundCubeData: CameraPreparedLUTCube? = nil
    ) -> CIImage? {
        guard !source.extent.isEmpty else { return nil }
        guard snapshot.hasEffect else { return source }

        let personImage: CIImage
        if let person = snapshot.person {
            guard let filtered = filteredImage(
                source,
                lut: person,
                intensity: snapshot.personIntensity,
                colorContract: colorContract,
                preparedCubeData: preparedPersonCubeData
            ) else { return nil }
            personImage = filtered
        } else {
            personImage = source
        }

        let backgroundImage: CIImage
        if let background = snapshot.background {
            guard let filtered = filteredImage(
                source,
                lut: background,
                intensity: snapshot.backgroundIntensity,
                colorContract: colorContract,
                preparedCubeData: preparedBackgroundCubeData
            ) else { return nil }
            backgroundImage = filtered
        } else {
            backgroundImage = source
        }

        return CameraMaskCompositor.blendedImage(
            source: backgroundImage,
            filtered: personImage,
            backgroundMask: personMask
        )
    }

    private static func filteredImage(
        _ source: CIImage,
        lut: CubeLUT,
        intensity: Double,
        colorContract: CameraImageColorContract,
        preparedCubeData: CameraPreparedLUTCube?
    ) -> CIImage? {
        try? CameraLUTRenderer.shared.filteredImage(
            source,
            lut: lut,
            intensity: intensity,
            colorContract: colorContract,
            preparedCube: preparedCubeData
        )
    }
}
