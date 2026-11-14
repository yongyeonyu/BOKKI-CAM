import CoreGraphics

/// AUDIT1113 (C2): where the save-format capsule and the status + settings capsule are drawn.
///
/// On phones with a sensor housing (notch or Dynamic Island) the top safe-area inset leaves an "ear" on
/// each side of the housing, and since FMTLEFT1101 the two capsules are lifted into it, above the action
/// row. A home-button phone with the status bar hidden (iPhone SE 2/3: inset 0) or an iPad running the app
/// in iPhone compatibility mode has no such ear; lifted there, the capsules ended above the screen edge and
/// the settings gear, the only way to open the settings panel, could not be reached. Those screens draw the
/// capsules in a row of their own at the top of the chrome and move the action row down by that row.
///
/// The decision depends on the measured top inset only, never on a device name.
public enum CameraTopChromePlacement: Equatable, Sendable {
    /// Capsules sit in the top inset; their top is `lift` points above the top of the action row.
    case liftedAboveActionRow(lift: CGFloat)
    /// Capsules sit in their own row of `height` points (controls plus the gap to the action row) at the top
    /// of the chrome; everything laid out from the chrome's top moves down by `height`.
    case ownRow(height: CGFloat)

    /// Tallest capsule: the save-format menu, whose label frame is `trailingStatusItemSize` (38 pt) tall.
    /// The status + settings capsule (28 pt) shares its top edge.
    public static let capsuleHeight: CGFloat = CameraUIControlMetrics.trailingStatusItemSize
    /// Gap between a lifted capsule's bottom and the action row. 38 + 8 = the 46 pt lift used since FMTTAP1101.
    public static let gapAboveActionRow: CGFloat = 8
    /// How far a lifted capsule may reach past the top screen edge. On iPhone 11 Pro (inset 44) the 38 pt format
    /// frame has been drawn from y = -2 since FMTLEFT1101; its text is centred in the frame, about 10 pt below the
    /// edge, so the look the user approved needs this 2 pt allowance.
    public static let allowedTopOverhang: CGFloat = 2
    /// Own row: each control gets at least the design system's minimum touch target...
    public static let ownRowControlHeight: CGFloat = BokkiHitTarget.minimum
    /// ...and the row keeps the design system's adjacent-control gap to the action row below it.
    public static let ownRowGap: CGFloat = BokkiHitTarget.spacing

    /// Today's look on notch and Dynamic Island phones (lift 46 pt). Used by previews and fixtures that have no
    /// real inset; the camera screen always resolves the placement from its measured inset.
    public static let standardLift = CameraTopChromePlacement.liftedAboveActionRow(
        lift: capsuleHeight + gapAboveActionRow
    )

    /// Smallest top inset that still holds a lifted capsule: capsule + gap - allowed overhang (44 pt).
    public static func minimumLiftInset(
        capsuleHeight: CGFloat = capsuleHeight,
        gapAboveActionRow: CGFloat = gapAboveActionRow,
        allowedTopOverhang: CGFloat = allowedTopOverhang
    ) -> CGFloat {
        capsuleHeight + gapAboveActionRow - allowedTopOverhang
    }

    /// - Parameters:
    ///   - topInset: the screen's top safe-area inset, in points, as the camera surface measures it.
    ///   - capsuleHeight: height of the tallest capsule when lifted.
    ///   - gapAboveActionRow: gap between a lifted capsule and the action row.
    ///   - allowedTopOverhang: how far a lifted capsule may reach past the top screen edge.
    ///   - rowControlHeight: control height in the own-row placement.
    ///   - rowGap: gap between the own row and the action row.
    public static func resolve(
        topInset: CGFloat,
        capsuleHeight: CGFloat = capsuleHeight,
        gapAboveActionRow: CGFloat = gapAboveActionRow,
        allowedTopOverhang: CGFloat = allowedTopOverhang,
        rowControlHeight: CGFloat = ownRowControlHeight,
        rowGap: CGFloat = ownRowGap
    ) -> CameraTopChromePlacement {
        let required = minimumLiftInset(
            capsuleHeight: capsuleHeight,
            gapAboveActionRow: gapAboveActionRow,
            allowedTopOverhang: allowedTopOverhang
        )
        // NaN and negative insets fail the comparison and take the row, which is always on screen.
        if topInset.isFinite, topInset >= required {
            return .liftedAboveActionRow(lift: capsuleHeight + gapAboveActionRow)
        }
        return .ownRow(height: rowControlHeight + rowGap)
    }

    /// Height the top chrome gains over the lifted layout. Zero on notch and Dynamic Island phones.
    public var addedChromeHeight: CGFloat {
        switch self {
        case .liftedAboveActionRow: 0
        case .ownRow(let height): height
        }
    }
}

/// AUDIT1113 (C2 follow-up, owner decision): how far the whole bottom control group (lens strip, capture info row,
/// mode picker, thumbnail / flip buttons, shutter) is lifted on screens without a home indicator.
///
/// The group is laid out in the bottom `bottomControlsHeight` of the safe-area canvas and then drawn 71 pt lower
/// (`bottomControlsVerticalOffset` 57 + 14) so it uses the home-indicator band. That puts the shutter's centre
/// 27 pt above the canvas bottom: the 160 pt rail frame overflows its slot by 4 pt and is drawn at canvas
/// bottom + 75; its 110 pt content is centred in it (bottom at + 50); shutter, side buttons and mode picker share
/// one centre 77 pt above that (`shutterVerticalOffset` 22 + 110 / 2), at canvas bottom - 27. The 82 pt shutter
/// therefore ends 14 pt below the canvas bottom. A 34 pt home-indicator inset leaves 20 pt under it; with inset 0
/// (iPhone SE, iPad compatibility mode) 14 pt of the shutter was off screen.
public enum CameraBottomControlsLift {
    /// Largest shutter frame (the photo shutter's outer ring).
    public static let shutterHeight: CGFloat = CameraUIControlMetrics.photoShutterOuterDiameter
    /// Shutter centre above the safe-area canvas bottom, derived above.
    public static let shutterCenterAboveCanvasBottom: CGFloat = 27
    /// Margin kept between the shutter's bottom edge and the screen edge when a lift is needed.
    public static let minimumClearance: CGFloat = BokkiSpacing.md

    /// Smallest bottom inset that keeps today's geometry: shutter overhang (14) + clearance (8) = 22 pt.
    public static func minimumUnliftedInset(
        shutterHeight: CGFloat = shutterHeight,
        shutterCenterAboveCanvasBottom: CGFloat = shutterCenterAboveCanvasBottom,
        minimumClearance: CGFloat = minimumClearance
    ) -> CGFloat {
        max(0, shutterHeight / 2 - shutterCenterAboveCanvasBottom) + minimumClearance
    }

    /// Points the bottom group moves up. 0 for every inset >= `minimumUnliftedInset()` (34 pt home-indicator phones
    /// included), so their geometry is unchanged; 22 pt for inset 0. NaN and negative insets count as 0.
    public static func lift(
        bottomInset: CGFloat,
        shutterHeight: CGFloat = shutterHeight,
        shutterCenterAboveCanvasBottom: CGFloat = shutterCenterAboveCanvasBottom,
        minimumClearance: CGFloat = minimumClearance
    ) -> CGFloat {
        let inset = bottomInset.isFinite ? max(0, bottomInset) : 0
        let required = minimumUnliftedInset(
            shutterHeight: shutterHeight,
            shutterCenterAboveCanvasBottom: shutterCenterAboveCanvasBottom,
            minimumClearance: minimumClearance
        )
        return max(0, required - inset)
    }
}
