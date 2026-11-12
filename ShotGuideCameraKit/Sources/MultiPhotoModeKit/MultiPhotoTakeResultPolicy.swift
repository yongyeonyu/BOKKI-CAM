/// POLICYPKG1112: which Photos identifiers are a photo take's results. Moved unchanged from
/// `DeferredPhotoProcessing.finalPhotoLibraryIdentifiers(for:)`.
public enum MultiPhotoTakeResultPolicy {
    public static func finalPhotoLibraryIdentifiers(
        publishesOriginalsToPhotos: Bool, isProcessedOnly: Bool,
        originalKeys: [String], originalIdentifiers: [String: String],
        expectedDerivativeKeys: [String], derivativeIdentifiers: [String: String],
        expectedCompositionKeys: [String], compositionIdentifiers: [String: String]
    ) -> [String] {
        let derivatives = expectedDerivativeKeys.compactMap { derivativeIdentifiers[$0] }
        if !publishesOriginalsToPhotos, !expectedCompositionKeys.isEmpty {
            // MPOUT1112 (user, 11/12: all four are the take's results): OUTDEF1102 saves the role photos alongside the
            // composite, so the take's results are the composite first, then every role photo. Naming only the
            // composite hid a role photo that failed to save. Before the composite exists, the role photos alone.
            return expectedCompositionKeys.compactMap { compositionIdentifiers[$0] } + derivatives
        }
        if !derivatives.isEmpty || isProcessedOnly || !publishesOriginalsToPhotos {
            return derivatives
        }
        return originalKeys.compactMap { originalIdentifiers[$0] }
    }
}
