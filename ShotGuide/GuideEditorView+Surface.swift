import AVFoundation
import AVKit
import CameraCore
import enum CameraCore.HorizonLeveling
import enum CameraCore.CameraMode
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraSourceToDisplayTransform
import enum CameraCore.MultiCameraRole
import enum CameraCore.HorizonLockMode
import struct CameraCore.OverlayNormalizedPoint
import struct CameraCore.OverlayVectorColor
import struct CameraCore.OverlayVectorDocument
import struct CameraCore.OverlayVectorPath
import enum CameraCore.OverlayVectorPathKind
import CameraOverlayKit
import CameraModesKit
import VideoModes
import MultiCameraModes
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import CameraUI
import CoreImage
import CoreLocation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// REFSPLIT2-1112: members of GuideEditorView, moved out of ShotGuideCameraView.swift unchanged.

extension GuideEditorView {
    @ViewBuilder
    var cameraSurface: some View {
        GeometryReader { proxy in
            let portraitLayout = proxy.size.height >= proxy.size.width
            let controlsCanvasSize = proxy.size
            let safeTop = proxy.safeAreaInsets.top
            // AUDIT1113 (C2): without a notch/Island ear the format and settings capsules take a row of their own,
            // so everything laid out from the top chrome starts `addedChromeHeight` lower. That height is 0 on
            // notch and Dynamic Island phones (inset >= 44), where `chromeTop == safeTop` and nothing moves.
            let topChromePlacement = CameraTopChromePlacement.resolve(topInset: safeTop)
            let topChromeAdded = topChromePlacement.addedChromeHeight
            let chromeTop = safeTop + topChromeAdded
            // AUDIT1113 (C2, owner decision): without a home indicator the bottom group is drawn this much higher so the
            // shutter ends on screen. 0 for a bottom inset >= 22 pt (34 pt on notch and Dynamic Island phones).
            let bottomControlsLift = CameraBottomControlsLift.lift(bottomInset: proxy.safeAreaInsets.bottom)
            let safeLeading = proxy.safeAreaInsets.leading
            let safeWidth = max(1, proxy.size.width - proxy.safeAreaInsets.leading - proxy.safeAreaInsets.trailing)
            let activeBottomControlsHeight = if camera.settings.mode == .creator {
                ShotGuideCameraControlMetrics.multiCameraBottomControlsHeight
                    - CameraUIControlMetrics.modePickerHeight
            } else if camera.settings.usesMultiCamSession || camera.settings.mode == .multiPhoto {
                ShotGuideCameraControlMetrics.multiCameraBottomControlsHeight
            } else {
                CameraUIControlMetrics.bottomControlsHeight
            }
            let cameraLayout = CameraUILayoutSnapshot(
                size: controlsCanvasSize,
                safeTop: chromeTop,
                // AUDIT1113 (C2): the lifted bottom group moves `bottomControlsTop` (Multi Photo, Creator) with it.
                safeBottom: proxy.safeAreaInsets.bottom + bottomControlsLift,
                keyboardHeight: camera.settings.mode == .creator && creatorPromptEditing
                    ? keyboardHeight
                    : 0,
                bottomControlsHeight: activeBottomControlsHeight
            )
            let multiPhotoPreviewTop = max(0, cameraLayout.previewTop - safeTop)
            let multiPhotoPreviewBottom = min(proxy.size.height,
                cameraLayout.bottomControlsTop + CameraUIControlMetrics.bottomControlsVerticalOffset + 14)
            let isCreatorPromptEditing = camera.settings.mode == .creator
                && creatorPromptEditing
            let surfaceGlobalFrame = proxy.frame(in: .global)
            let keyboardSafeBottom = keyboardVisibleTop.map {
                min(proxy.size.height, $0 - surfaceGlobalFrame.minY)
            } ?? (proxy.size.height - proxy.safeAreaInsets.bottom)
            let creatorPromptAvailableBottom = isCreatorPromptEditing
                ? keyboardSafeBottom
                : min(cameraLayout.bottomControlsTop, keyboardSafeBottom)
            // PRMEDT1028: the script editor uses the whole screen from the top safe edge down to
            // the keyboard; reading keeps the area below the top controls.
            let creatorPromptAvailableTop = isCreatorPromptEditing ? safeTop : cameraLayout.previewTop
            let creatorPromptAvailable = CameraOverlayKit.NormalizedRect(
                x: Double(safeLeading / max(proxy.size.width, 1)),
                y: Double(creatorPromptAvailableTop / max(proxy.size.height, 1)),
                width: Double(safeWidth / max(proxy.size.width, 1)),
                height: Double(max(1, creatorPromptAvailableBottom - creatorPromptAvailableTop)
                    / max(proxy.size.height, 1))
            )
            let creatorBaseGeometry = CreatorPromptLayoutEngine().geometry(
                for: creatorPromptLayout,
                in: creatorPromptAvailable,
                physicalOrientation: camera.physicalDeviceOrientation,
                contentRotationDegrees: cameraContentRotationDegrees,
                // PRMBEN1002: reserve enough space for five readable rows and 44pt controls.
                promptFraction: creatorScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.35 : 0.55
            )
            // Overlay only: a user-placed frame replaces the default prompt rectangle.
            let creatorPromptGeometry: CreatorPromptLayoutGeometry = {
                guard creatorPromptPresentation == .overlay,
                      let stored = creatorStoredOverlayFrame else { return creatorBaseGeometry }
                return CreatorPromptLayoutGeometry(
                    prompt: CreatorPromptOverlayFrame.clamped(stored, in: creatorPromptAvailable),
                    camera: creatorBaseGeometry.camera
                )
            }()
            // CRTPOS1006: only an overlay shares the reader's camera backdrop.
            // Independent reader and camera regions remain complementary while editing.
            let expandsCreatorPrompt = creatorPromptPresentation.expandsEditor(
                isEditing: isCreatorPromptEditing,
                isSingleSensor: camera.settings.isSingleSensorCreator
            )
            let creatorCameraRect = creatorPromptPresentation.cameraRect(
                available: creatorPromptAvailable, separated: creatorPromptGeometry
            )
            let creatorCameraPane = CGRect(
                x: CGFloat(creatorCameraRect.x) * proxy.size.width,
                y: CGFloat(creatorCameraRect.y) * proxy.size.height,
                width: CGFloat(creatorCameraRect.width) * proxy.size.width,
                height: CGFloat(creatorCameraRect.height) * proxy.size.height
            )
            // CRTPVW1005: expand the upper single-sensor pane behind its
            // context bar without moving the reader's existing boundary.
            // An independent pane fits the whole frame: use the room below the context bar
            // (secondary menu row, 48pt) instead of the smaller area under the sensor menu.
            let creatorCameraTop = camera.settings.isSingleSensorCreator
                && !isCreatorPromptEditing
                && creatorPromptGeometry.camera.y <= creatorPromptAvailable.y
                ? min(creatorCameraPane.minY, creatorPromptPresentation == .overlay
                    ? CameraUIControlMetrics.topActionRowHeight + 4 + topChromeAdded
                    : CameraUIControlMetrics.secondaryMenuTopPadding + 54 + topChromeAdded)
                : creatorCameraPane.minY
            let creatorFramingFrame = CGRect(
                x: creatorCameraPane.minX, y: creatorCameraTop,
                width: creatorCameraPane.width,
                height: creatorCameraPane.maxY - creatorCameraTop
            )
            // CRTOVR1005: single Creator fills the screen behind its controls
            // and prompt. The reading/keyboard geometry and PIP pane stay independent.
            let creatorCameraFrame = camera.settings.isSingleSensorCreator
                && creatorPromptPresentation == .overlay
                ? CGRect(
                    x: -proxy.safeAreaInsets.leading,
                    y: -safeTop,
                    width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                    height: proxy.size.height + safeTop + proxy.safeAreaInsets.bottom
                )
                : creatorFramingFrame
            // CRTPIP1028: Creator's PiP may leave the camera box like Multi Camera's PiP. The
            // preview then spans the screen, keeps the main camera in its box, and lets the PiP
            // move anywhere in the prompt band; the recording places it at the nearest edge.
            let creatorFreePiP: MultiCamFreePiPLayout? = {
                guard camera.settings.mode == .creator, !camera.settings.isSingleSensorCreator,
                      previewSurface == .multiCam, camera.dualPreviewConfiguration.mode == .pictureInPicture,
                      !isCreatorPromptEditing else { return nil }
                let global = proxy.frame(in: .global).origin
                let band = CGRect(x: CGFloat(creatorPromptAvailable.x) * proxy.size.width,
                                  y: CGFloat(creatorPromptAvailable.y) * proxy.size.height,
                                  width: CGFloat(creatorPromptAvailable.width) * proxy.size.width,
                                  height: CGFloat(creatorPromptAvailable.height) * proxy.size.height)
                    .union(creatorCameraFrame)
                return MultiCamFreePiPLayout(main: creatorCameraFrame.offsetBy(dx: global.x, dy: global.y),
                                             canvas: band.offsetBy(dx: global.x, dy: global.y))
            }()
            // PRMHIT1121 (user: with Presentation = Separate, tapping the empty script, Settings and the
            // pencil did nothing): the free-PiP preview sits above the independent prompt (zIndex 6.5) and
            // its touch shape was the whole prompt band, so it swallowed every tap on the prompt. It now
            // takes touches only on the main camera box and the PiP itself.
            let creatorFreePiPHitShape: Path? = creatorFreePiP.map { creatorFreePiPHitPath($0) }
            // MCPIP1031: Multi Camera's PiP may also leave the main image (e.g. into the bars around a
            // landscape picture) anywhere on the screen, top bar and bottom controls included. It
            // stays stored relative to the main image, so the recording places it at the nearest edge.
            let multiFreePiP: MultiCamFreePiPLayout? = {
                guard camera.settings.mode == .dualCapture, previewSurface == .multiCam,
                      camera.dualPreviewConfiguration.mode == .pictureInPicture,
                      !previewCustomization.enabled.contains("multi") else { return nil }
                let mainPane = camera.dualPreviewConfiguration.mainPane
                let raster = camera.dualPaneOutputSize(for: mainPane)
                guard raster.width > 0, raster.height > 0 else { return nil }
                // MCPIPLAND1101 / MCPIPROT1107: the box follows the shape the preview actually draws,
                // including a take turned mid-recording (its recording angle stays frozen).
                let upright = MultiCamFreePiPLayout.mainImageAspect(
                    raster: raster,
                    paneOverrideAngle: camera.dualPaneRotation(for: mainPane).videoRotationAngle,
                    recordingAngle: Double(camera.videoRotationAngle),
                    fixedCanvasAngle: camera.orientationLock == .automatic
                        && !camera.settings.horizonLockMode.isEnabled
                        ? CameraCaptureService.portraitCanvasVideoPreviewAngle : nil,
                    contentRotationDegrees: cameraContentRotationDegrees
                )
                let global = proxy.frame(in: .global)
                let screen = CGRect(x: global.minX - proxy.safeAreaInsets.leading, y: global.minY - safeTop,
                                    width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                                    height: proxy.size.height + safeTop + proxy.safeAreaInsets.bottom)
                return MultiCamFreePiPLayout(main: AVMakeRect(aspectRatio: upright, insideRect: screen), canvas: screen)
            }()
            let freePiP = creatorFreePiP ?? multiFreePiP
            let previewHitFallback = CGRect(
                x: previewSurface == .multiPhoto ? safeLeading : 0,
                y: previewSurface == .multiPhoto ? multiPhotoPreviewTop : 0,
                width: previewSurface == .multiPhoto ? safeWidth : proxy.size.width,
                height: previewSurface == .multiPhoto
                    ? max(1, multiPhotoPreviewBottom - multiPhotoPreviewTop) : proxy.size.height
            )
            let previewHitShape: Path = creatorFreePiPHitShape ?? Path(previewHitFallback)
            // PRMHIT1121: while the free-PiP preview is drawn above an independent prompt (6.5), the pane
            // sensor menus and the layout bar inside the camera box go above it, or it takes their taps.
            let creatorPreviewOnTop = creatorFreePiP != nil && creatorPromptPresentation != .overlay
            let _ = recordSweepLayers(
                surface: proxy.frame(in: .global), freePiP: creatorFreePiP, creatorCameraFrame: creatorCameraFrame,
                previewFallback: previewHitFallback,
                promptRect: sweepPromptRect(expandsCreatorPrompt ? creatorPromptAvailable : creatorPromptGeometry.prompt,
                                            in: proxy.size),
                isMultiPhotoSurface: previewSurface == .multiPhoto,
                controlsZ: controlsExpanded ? 10 : (camera.settings.rideHUDEnabled ? 3 : 0),
                isPromptEditing: isCreatorPromptEditing)
            ZStack {
                Color.black.ignoresSafeArea()

                SceneOrientationReader { orientation in
                    // ALBLAND1101 (user): only the album turns the scene. Taking that turn in here
                    // zeroed the widgets' rotation, and they visibly turned back after the album closed.
                    guard !showingRecentCapture else { return }
                    camera.updateInterfaceOrientation(orientation)
                    updateSceneInterfaceOrientation(orientation)
                }
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                Group {
                    if camera.isCameraUIOnly {
                        CameraUIOnlyPreviewView(
                            accessState: camera.accessState,
                            readback: camera.cameraUIOnlyReadbackValue,
                            onRetry: camera.retryCameraStart
                        )
                        .frame(width: safeWidth, height: max(1, multiPhotoPreviewBottom - multiPhotoPreviewTop))
                        .position(x: safeLeading + safeWidth / 2,
                                  y: (multiPhotoPreviewTop + multiPhotoPreviewBottom) / 2)
                    } else if previewSurface == .multiPhoto {
                        MultiPhotoPreview(
                            service: camera.multiPhotoCaptureService,
                            levelMonitor: camera.levelMonitor,
                            horizonLockEnabled: camera.settings.horizonLockMode.isEnabled,
                            // MERGEPV1113: Merge shows wide + ultra-wide only; the stored layout and
                            // selection are untouched and return when Merge is turned off.
                            roles: camera.multiPhotoEffectiveRoles.previewRoles,
                            roleOrder: $multiPhotoRoleOrder,
                            layout: camera.multiPhotoPreviewLayout,
                            mergeZoomRatio: camera.multiPhotoMergePreviewZoomRatio,
                            // MERGEADJ1113: the user's lens alignment and its panel.
                            mergeAdjustment: camera.multiPhotoMergeAdjustment,
                            // DEVCAL1113: the same adjustment on top of this phone's own centre offset.
                            mergePlacementAdjustment: camera.multiPhotoMergePreviewPlacementAdjustment,
                            onMergeDeviceLensPoll: { camera.refreshMultiPhotoDeviceLens(forCapture: false) },
                            mergeUltraWideDistortion: camera.multiPhotoMergePreviewUltraWideDistortion,
                            isMergeAdjusting: camera.isMultiPhotoMergeAdjusting,
                            contentRotationDegrees: cameraContentRotationDegrees,
                            onMergeAdjust: camera.adjustMultiPhotoMerge,
                            onMergeAdjustReset: camera.resetMultiPhotoMergeAdjustment,
                            onMergeAdjustDone: { camera.setMultiPhotoMergeAdjusting(false) },
                            thumbnails: camera.multiPhotoThumbnails,
                            compositionPreviewImage: camera.multiPhotoCompositionPreviewImage,
                            compositionPreviewState: camera.multiPhotoCompositionPreviewState,
                            compositionFOV: camera.multiPhotoCompositionFOV,
                            zoomLabels: Dictionary(uniqueKeysWithValues: camera.multiPhotoRoles.map { role in
                                (role, camera.capability.lenses.first {
                                    !$0.isVirtualDevice && multiPhotoRole(for: $0) == role
                                }?.title ?? "—")
                            }),
                            photoResolutionLabels: Dictionary(uniqueKeysWithValues: camera.multiPhotoRoles.map { role in
                                (role, camera.multiPhotoResolution(for: role).displayLabel(
                                    portrait: Int(camera.previewRotationAngle(for: role).rounded()) % 180 != 0
                                ))
                            }),
                            photoResolutions: Dictionary(uniqueKeysWithValues: camera.multiPhotoRoles.map {
                                ($0, camera.multiPhotoResolution(for: $0))
                            }),
                            appliedCaptureResolutions: camera.multiPhotoPreviewCaptureResolutions,
                            allowsRenderedDownsize: camera.settings.photoCodec != .raw,
                            previewPlan: camera.multiPhotoPreviewPlan,
                            selectedRoles: Set(camera.multiPhotoCaptureRoles),
                            focusStates: camera.multiPhotoFocusStates,
                            gridLayers: orientedPreviewGridLayers,
                            overlayDocument: activeOverlayDocument,
                            overlayPhoto: editingOverlayGridSlot == nil ? activeOverlayPhoto : nil,
                            videoRotationAngle: camera.videoRotationAngle,
                            lutItem: camera.activePreviewLUT,
                            lutIntensity: camera.lutIntensity,
                            onToggleSelection: camera.toggleMultiPhotoRole,
                            onFocus: camera.focusMultiPhotoRole,
                            onToggleFocusExposureLock: camera.toggleMultiPhotoFocusExposureLock,
                            onPreviewError: camera.reportMultiPhotoPreviewError,
                            sensorMenus: Dictionary(uniqueKeysWithValues: camera.multiPhotoRoles.map {
                                ($0, AnyView(sensorMenu(for: $0)))
                            })
                        )
                        .horizonFixedCrop(camera.settings.horizonLockMode.isEnabled && camera.settings.photoCodec != .raw
                            ? camera.settings.horizonFixedCropAngle.radians : nil)
                        .frame(
                            width: safeWidth,
                            height: max(1, multiPhotoPreviewBottom - multiPhotoPreviewTop)
                        )
                        .clipped()
                        .position(
                            x: safeLeading + safeWidth / 2,
                            y: (multiPhotoPreviewTop + multiPhotoPreviewBottom) / 2
                        )
                    } else if previewSurface == .dualAspect {
                        DualAspectPreview(
                            sensorDriver: camera.dualAspectPreviewSensorDriver,
                            secondarySensorDriver: camera.dualAspectPreviewSecondarySensorDriver,
                            gridLayers: orientedPreviewGridLayers,
                            overlayDocument: activeOverlayDocument,
                            overlayPhoto: editingOverlayGridSlot == nil ? activeOverlayPhoto : nil,
                            lutItem: camera.activeDualPreviewLUT,
                            lutIntensity: camera.lutIntensity,
                            rotationAngle: camera.videoRotationAngle,
                            recordingRotationDegrees: camera.dualAspectRecordingRotationDegrees.map { CGFloat($0) },
                            configuration: camera.dualAspectPreviewConfiguration,
                            isInteractionEnabled: !camera.isRecording && !camera.isBusy,
                            onConfigurationChanged: camera.updateDualAspectPreviewConfiguration,
                            onLayoutChanged: { layout in
                                DispatchQueue.main.async {
                                    if dualAspectMenuLayout != layout { dualAspectMenuLayout = layout }
                                }
                            },
                            onFocusRequested: { pane, point in camera.focusAndExpose(at: point, pane: pane) },
                            landscapeCanvas: camera.orientationLock == .automatic
                                && camera.cameraOrientationState.interfaceOrientation.isLandscape
                        )
                        .accessibilityIdentifier("shotguide.dualAspect.previewRegion")
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .position(
                            x: proxy.size.width / 2,
                            y: proxy.size.height / 2
                        )
                    } else if previewSurface == .multiCam {
                        MultiCamPreview(
                            session: camera.dualPreviewSession,
                            captureSessionCoordinator: camera.captureSessionCoordinator,
                            captureGeneration: camera.dualPreviewCaptureGeneration,
                            allowsCustomization: camera.settings.mode != .creator,
                            fillsPreviewBounds: camera.settings.mode == .creator,
                            // FIX26-1028 (#17): Creator shows the real PiP layout again.
                            automaticallyTilesPanes: false,
                            graphGeneration: camera.dualPreviewGeneration,
                            attachesPreviewConnections: camera.multiCamPreviewAttachAllowed
                                && nativePreviewReady,
                            rotationAngle: camera.videoRotationAngle,
                            fixedCanvasPreviewRotation: camera.orientationLock == .automatic
                                && !camera.settings.horizonLockMode.isEnabled
                                ? CGFloat(CameraCaptureService.portraitCanvasVideoPreviewAngle) : nil,
                            usesHorizonLevelRotation: camera.orientationLock == .automatic,
                            horizonLockMode: camera.settings.horizonLockMode,
                            processingMode: camera.dualPreviewProcessingMode,
                            previewService: camera.dualPreviewService,
                            configuration: camera.dualPreviewConfiguration.applyingGridPreset(camera.settings.gridPreset),
                            gridLayers: orientedPreviewGridLayers,
                            overlayDocument: activeOverlayDocument,
                            overlayPhoto: editingOverlayGridSlot == nil ? activeOverlayPhoto : nil,
                            frontSensorDriver: camera.dualFrontSensorDriver,
                            backSensorDriver: camera.dualBackSensorDriver,
                            frontOutputSize: camera.settings.horizonLockMode.isEnabled
                                && camera.appliedDualVideoConfiguration == nil
                                ? nil : camera.dualPaneOutputSize(for: .front),
                            backOutputSize: camera.settings.horizonLockMode.isEnabled
                                && camera.appliedDualVideoConfiguration == nil
                                ? nil : camera.dualPaneOutputSize(for: .back),
                            frontOutputRotation: camera.dualPaneRotation(for: .front).videoRotationAngle.map {
                                CGFloat($0)
                            },
                            backOutputRotation: camera.dualPaneRotation(for: .back).videoRotationAngle.map {
                                CGFloat($0)
                            },
                            lutItem: camera.activeDualPreviewLUT,
                            lutIntensity: camera.lutIntensity,
                            onActivePaneChanged: camera.setDualActivePane,
                            onConfigurationChanged: camera.updateDualPreviewConfiguration,
                            onFocusRequested: { pane, point in
                                camera.focusAndExpose(at: point, pane: pane)
                            },
                            onPaneFramesChanged: { frames in
                                DispatchQueue.main.async {
                                    if dualMenuFrames != frames { dualMenuFrames = frames }
                                }
                            },
                            onVideoFramesChanged: { frames in
                                DispatchQueue.main.async {
                                    if dualHUDVideoFrames != frames { dualHUDVideoFrames = frames }
                                }
                            },
                            freePiPLayout: freePiP
                        )
                        // HZPREV1031: like Photo and Video, each pane shows the whole sensor frame, levelled,
                        // with the saved crop drawn on it.
                        .levelingPreview(monitor: camera.levelMonitor.previewRoll, fixedCropRadians: videoHorizonFixedCropRadians,
                                         cropped: horizonLevelViewCropped)
                        .overlay {
                            if camera.settings.horizonLockMode.isEnabled, !horizonLevelViewCropped {
                                ForEach([MultiCamPreviewPane.front, .back], id: \.self) { pane in
                                    if let bounds = dualMenuFrames[pane], !bounds.isEmpty,
                                       let output = multiVideoOutputPixelSize(for: pane) {
                                        let raster = camera.dualPaneOutputSize(for: pane)
                                        let quarterTurn = Int(camera.dualPaneRotationAngle(for: pane).rounded()) % 180 == 90
                                        let upright = quarterTurn
                                            ? CGSize(width: raster.height, height: raster.width) : raster
                                        let image = camera.settings.mode == .creator || upright.width <= 0
                                            ? bounds : AVMakeRect(aspectRatio: upright, insideRect: bounds)
                                        if raster.width > 0, raster.height > 0 {
                                            PhotoHorizonCropOverlay(
                                                monitor: camera.levelMonitor.previewRoll,
                                                source: raster,
                                                fixedCropRadians: videoHorizonFixedCropRadians,
                                                preview: image,
                                                quarterTurn: quarterTurn,
                                                captureRotationDegrees: Double(camera.dualPaneRotationAngle(for: pane)),
                                                accessibilityID: "shotguide.multicam.crop.\(pane.rawValue)"
                                            )
                                            .allowsHitTesting(false)
                                        } else {
                                            Color.clear.accessibilityValue("\(Int(output.width)) × \(Int(output.height))")
                                        }
                                    }
                                }
                            }
                        }
                        // FLTCRN1001: native pane frames are local to this view.
                        // Creator positions this canvas above its script area.
                        .onGeometryChange(for: CGPoint.self) { geometry in
                            geometry.frame(in: .named(SensorPreviewMenuLayout.coordinateSpace)).origin
                        } action: { origin in
                            multiPreviewOrigin = origin
                        }
                    } else if previewSurface == .single {
                        singleCameraPreview()
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("shotguide.camera.single.preview")
                    } else {
                        Color.black
                    }
                }
                    .ignoresSafeArea(
                        edges: previewSurface == .multiPhoto
                            || previewSurface == .dualAspect
                            ? Edge.Set() : .all
                    )
                    .onCameraCaptureEvent(
                        // REVIEW1117-UI: same gate as the on-screen shutter, so Camera Control and the volume
                        // buttons can also cancel a starting take or queue the next one.
                        isEnabled: camera.accessState == .ready && !(camera.isBusy && !camera.acceptsRecordingControl)
                            && !showingRecentCapture,
                        defaultSoundDisabled: false
                    ) { event in
                        await cameraCaptureEvent(event)
                    }
                    // CRTHIT1031: with a free PiP over an independent prompt the preview sits above the
                    // controls (zIndex 6.5); a full-canvas shape swallowed every tap on the top bar and
                    // mode picker, so it only takes touches inside the PiP band.
                    // The preview ignores the safe area here, so its local space is the screen's.
                    .contentShape(previewHitShape)
                    .frame(
                        width: camera.settings.mode == .creator && creatorFreePiP == nil
                            ? creatorCameraFrame.width : proxy.size.width,
                        height: camera.settings.mode == .creator && creatorFreePiP == nil
                            ? creatorCameraFrame.height : proxy.size.height
                    )
                    .clipped()
                    .modifier(CreatorSinglePreviewAccessibility(
                        isEnabled: camera.settings.mode == .creator && previewSurface == .single
                    ))
                    .position(
                        x: camera.settings.mode == .creator && creatorFreePiP == nil
                            ? creatorCameraFrame.midX : proxy.size.width / 2,
                        y: camera.settings.mode == .creator && creatorFreePiP == nil
                            ? creatorCameraFrame.midY : proxy.size.height / 2
                    )
                    // FLTCRN1001: the image-corner menus must stay above the
                    // controls' full-canvas touch surface, even with HUD enabled.
                    // Expanded settings retain their overlay priority.
                    // CRTPIP1028: an independent prompt sits beside the camera box, so the free
                    // PiP is drawn above it (touches outside the two panes pass through).
                    .zIndex(previewSurface == .multiPhoto ? (controlsExpanded ? 1 : 3)
                        : (creatorFreePiP != nil && creatorPromptPresentation != .overlay ? 6.5 : 0))
                    // Do not inherit the mode rail's animation for viewport geometry.
                    .transaction { transaction in
                        transaction.animation = nil
                    }

                // Keep the camera controls' full-canvas gesture surface below
                // multi-photo interactions, restricted to the visible preview.
                if camera.settings.frontScreenLightEnabled
                    && (camera.settings.position == .front || camera.settings.usesMultiCamSession) {
                    Rectangle()
                        .strokeBorder(.white.opacity(0.94), lineWidth: 24)
                        .ignoresSafeArea()
                        .blendMode(.screen)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                CameraLevelFramingOverlay(
                    gridLayers: camera.settings.usesMultiCamSession
                        || camera.settings.mode == .dualAspect
                        || camera.settings.mode == .multiPhoto
                        ? [] : orientedPreviewGridLayers,
                    overlayDocument: camera.settings.usesMultiCamSession
                        || camera.settings.mode == .dualAspect
                        || camera.settings.mode == .multiPhoto
                        ? nil : activeOverlayDocument,
                    overlayPhoto: camera.settings.usesMultiCamSession
                        || camera.settings.mode == .dualAspect
                        || camera.settings.mode == .multiPhoto
                        ? nil : (editingOverlayGridSlot == nil ? activeOverlayPhoto : nil),
                    // BUBCTR1003: the same bubble and center feedback in every mode.
                    levelEnabled: camera.settings.levelEnabled,
                    monitor: camera.levelMonitor,
                    hapticsEnabled: camera.levelHapticsAllowed,
                    visibleAspectRatio: activeSinglePreviewAspectRatio,
                    horizonLockMode: camera.settings.mode == .video
                        && !camera.settings.usesMultiCamSession
                        && camera.settings.mode != .dualAspect
                        && camera.settings.mode != .multiPhoto
                        ? camera.settings.horizonLockMode : .off,
                    contentRotationDegrees: cameraContentRotationDegrees,
                    photoPhysicalOrientation: camera.settings.mode.isPhotoMode
                        ? camera.physicalDeviceOrientation : nil,
                    previewPlacement: singlePreviewPlacement
                )
                .ignoresSafeArea()

                // PRMBEN1002: the larger reader must not show the level/grid through its background.
                .frame(width: camera.settings.mode == .creator ? creatorFramingFrame.width : proxy.size.width,
                       height: camera.settings.mode == .creator ? creatorFramingFrame.height : proxy.size.height)
                .clipped()
                .position(x: camera.settings.mode == .creator ? creatorFramingFrame.midX : proxy.size.width / 2,
                          y: camera.settings.mode == .creator ? creatorFramingFrame.midY : proxy.size.height / 2)
                // BUBHAP1003: MultiPhoto's preview is raised above the controls;
                // keep the noninteractive level above its images and below later menus.
                .zIndex(previewSurface == .multiPhoto ? (controlsExpanded ? 1 : 3) : 0)
                .allowsHitTesting(false)

                // OVLTAP1111 (user): touching a line of the shown custom grid opens its editor; the rest of the preview
                // keeps its focus tap. Same frame as the grid above, so the band lies on the drawn lines. Not while
                // recording or busy.
                if !camera.settings.usesMultiCamSession, camera.settings.mode != .dualAspect,
                   camera.settings.mode != .multiPhoto, !camera.isRecording, !camera.isBusy,
                   let document = activeOverlayDocument, !document.isEmpty,
                   let slot = camera.settings.overlayGridSlot {
                    CameraOverlayTapTarget(document: document, visibleAspectRatio: activeSinglePreviewAspectRatio,
                                           placement: singlePreviewPlacement) {
                        CameraDiagnostics.shared.record("overlay_grid_preview_tapped", fields: ["slot": String(slot.rawValue)])
                        selectOverlayGridSlot(slot, fromPreview: true)
                    }
                    .ignoresSafeArea()
                    .frame(width: camera.settings.mode == .creator ? creatorFramingFrame.width : proxy.size.width,
                           height: camera.settings.mode == .creator ? creatorFramingFrame.height : proxy.size.height)
                    .position(x: camera.settings.mode == .creator ? creatorFramingFrame.midX : proxy.size.width / 2,
                              y: camera.settings.mode == .creator ? creatorFramingFrame.midY : proxy.size.height / 2)
                }

                if camera.settings.mode == .cinematic {
                    CinematicSubjectOverlay(
                        store: camera.cinematicSubjectStore,
                        coordinateConverter: camera.previewCoordinateConverter,
                        onSelect: camera.focusCinematicSubject
                    )
                    .ignoresSafeArea()
                }

                if camera.settings.usesMultiCamSession || camera.settings.mode == .dualAspect || camera.settings.mode == .creator {
                    DualPreviewLayoutBar(
                        isCreator: camera.settings.mode == .creator,
                        isRecording: camera.isRecording || camera.countdown != nil,
                        selected: camera.settings.mode == .creator
                            ? (camera.settings.isSingleSensorCreator ? .singleSensor : (MultiCameraLayout(rawValue: camera.dualPreviewConfiguration.mode.rawValue) ?? .pictureInPicture))
                            : camera.multiCameraLayout,
                        includesAspectLayouts: camera.settings.mode != .creator,
                        lutStatus: camera.activePreviewLUT == nil ? nil
                            : (camera.activeDualPreviewLUT == nil ? "LUT paused" : "LUT preview on"),
                        mask: camera.dualPreviewConfiguration.pipMask ?? .roundedRectangle,
                        onSelect: { layout in
                            previewCustomization.select("multi", custom: false)
                            previewCustomization.select("aspect", custom: false)
                            camera.setMultiCameraLayout(layout)
                        },
                        customLayoutMenu: supportsCustomPreviewLayout
                            ? { close in AnyView(customPreviewLayoutMenu(close: close).disabled(camera.isRecording)) } : nil,
                        onToggleMask: camera.toggleDualPreviewMask,
                        rideHUDEnabled: camera.settings.rideHUDEnabled,
                        rideHUDStyle: camera.settings.rideHUDStyle,
                        rideHUDDerivedOutput: camera.settings.rideHUDDerivedOutput,
                        rideHUDMapBackgroundEnabled: rideHUDLayout.mapBackgroundEnabled,
                        isRideHUDEditing: isRideHUDEditing,
                        isCustomLayoutEditing: previewCustomization.editing,
                        onToggleRideHUD: { setRideHUDEnabled(!camera.settings.rideHUDEnabled) },
                        onSelectRideHUDStyle: setRideHUDStyle,
                        onToggleRideHUDDerivedOutput: toggleRideHUDDerivedOutput,
                        rideHUDOpacity: rideHUDOpacity,
                        onSetRideHUDOpacity: setRideHUDOpacity,
                        onSetRideHUDMapBackgroundEnabled: setRideHUDMapBackgroundEnabled,
                        creatorPromptPresentation: creatorPromptPresentation,
                        onSelectCreatorPromptPresentation: setCreatorPromptPresentation,
                        prompterAvailable: camera.availableModes.contains(.creator),
                        onTogglePrompter: { camera.setPrompter(on: camera.settings.mode != .creator) }
                    )
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { recordSubWidgetFrame($0) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, (multiCameraLandscapePresentation ? 8 : CameraUIControlMetrics.secondaryMenuTopPadding)
                        + manualSliderRowsHeight + topChromeAdded)
                    // CRLAYT1006: a narrow phone must leave room for the meter
                    // now sharing this row, rather than centering beneath it.
                    .padding(.leading, !multiCameraLandscapePresentation && portraitLayout && reservesDockedAudioWaveform
                        ? CameraUIControlMetrics.audioWidgetVisualMargin
                            + max(CameraUIControlMetrics.dockedPortraitAudioWidgetWidth, dockedAudioWidgetWidth)
                            + CameraUIControlMetrics.topBarOuterMargin
                        : CameraUIControlMetrics.topBarOuterMargin)
                    .padding(.trailing, CameraUIControlMetrics.topBarOuterMargin)
                    .simultaneousGesture(subWidgetDragGesture)
                    // ROTWID1031: the sub widget turns with the device in every orientation.
                    .modifier(CameraLandscapeOverlayModifier(bounds: { rideHUDVideoBounds(in: $0) },
                        rotationDegrees: cameraContentRotationDegrees))
                    .offset(subWidgetOffset)
                    .zIndex(creatorPreviewOnTop ? 6.7 : 5)
                    .allowsHitTesting(!isRideHUDEditing)
                }

                // CINTOP1031B: Video's mode-specific controls sit in a sub widget under the top bar
                // (shared controls stay in the top bar), like Multi Camera's layout widget.
                // REALTIME1116 (user): Video's GPS HUD switch sits beside Cinematic in the same widget.
                let videoSubWidgetHasCinematic = camera.availableModes.contains(.cinematic)
                let videoSubWidgetHasHUD = camera.settings.mode == .video && camera.settings.timeLapseIntervalSeconds <= 0
                // VIDPROMPT1122 (user): the prompter icon sits beside the HUD in Video, as in Multi Camera.
                let videoSubWidgetHasPrompter = camera.settings.mode == .video && camera.availableModes.contains(.creator)
                if [.video, .cinematic].contains(camera.settings.mode),
                   videoSubWidgetHasCinematic || videoSubWidgetHasHUD || videoSubWidgetHasPrompter, !isCreatorPromptEditing {
                    let cinematicOn = camera.settings.mode == .cinematic
                    let hudOn = camera.settings.videoRideHUDEnabled
                    HStack(spacing: 0) {
                        if videoSubWidgetHasCinematic {
                            Button {
                                // SUBDRG1101 (user): releasing a drag only moves the button; it takes a tap to toggle.
                                guard !subWidgetMoved else {
                                    subWidgetMoved = false
                                    return
                                }
                                camera.setMode(cinematicOn ? .video : .cinematic)
                            } label: {
                                Label("Cinematic", systemImage: cinematicOn ? "film.fill" : "film")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(cinematicOn ? Color.yellow : Color.white)
                                    .padding(.horizontal, 16)
                                    .frame(height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Cinematic")
                            .accessibilityValue(cinematicOn ? "on" : "off")
                            .accessibilityIdentifier("shotguide.camera.cinematicToggle")
                        }
                        if videoSubWidgetHasCinematic && videoSubWidgetHasHUD {
                            Divider().frame(height: 20).overlay(.white.opacity(0.35))
                        }
                        if videoSubWidgetHasHUD {
                            Button {
                                guard !subWidgetMoved else {
                                    subWidgetMoved = false
                                    return
                                }
                                var updated = camera.settings
                                updated.videoRideHUDEnabled.toggle()
                                camera.applySettings(updated)
                                if !updated.videoRideHUDEnabled { endRideHUDEditing() }
                            } label: {
                                Image(systemName: hudOn ? "map.fill" : "map")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(hudOn ? Color.yellow : Color.white)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("GPS HUD")
                            .accessibilityValue(hudOn ? "on" : "off")
                            .accessibilityIdentifier("shotguide.camera.video.rideHUD")
                        }
                        if videoSubWidgetHasPrompter {
                            Button {
                                guard !subWidgetMoved else {
                                    subWidgetMoved = false
                                    return
                                }
                                showingVideoPrompterMenu.toggle()
                            } label: {
                                Image(systemName: "text.bubble")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Color.white)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .cameraInViewMenu(isPresented: $showingVideoPrompterMenu, arrowEdge: .top) {
                                CameraBoundedScrollContent {
                                    Text("Prompter")
                                        .font(.headline)
                                        .padding(.horizontal, 16)
                                        .padding(.top, 8)
                                        .padding(.bottom, 4)
                                    ForEach([true, false], id: \.self) { on in
                                        Button {
                                            if on { camera.setPrompter(on: true) }
                                            showingVideoPrompterMenu = false
                                        } label: {
                                            CameraTopPopoverChoice(title: on ? "On" : "Off", selected: !on)
                                        }
                                        .accessibilityIdentifier("shotguide.creator.prompter.\(on ? "on" : "off")")
                                    }
                                }
                                .cameraTopPopoverSurface()
                            }
                            .accessibilityLabel("Prompter")
                            .accessibilityValue("Off")
                            .accessibilityIdentifier("shotguide.creator.prompter.menu")
                        }
                    }
                    .background(.black.opacity(0.52), in: Capsule())
                    .disabled(camera.isRecording || camera.countdown != nil)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { recordSubWidgetFrame($0) }
                    .simultaneousGesture(subWidgetDragGesture)
                    .rotationEffect(.degrees(cameraContentRotationDegrees))
                    .animation(.easeInOut(duration: 0.2), value: cameraContentRotationDegrees)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, CameraUIControlMetrics.secondaryMenuTopPadding + manualSliderRowsHeight + topChromeAdded)
                    .offset(subWidgetOffset)
                    .zIndex(5)
                    .allowsHitTesting(!isRideHUDEditing)
                }

                // QRLIVE1018B: the QR chip sits on the controls layer, above the preview's
                // tap-to-focus gesture, just above the lens strip.
                if camera.settings.mode.isPhotoMode, !camera.liveQRCodes.isEmpty {
                    GeometryReader { proxy in
                        let surface = proxy.frame(in: .named(SensorPreviewMenuLayout.coordinateSpace))
                        let stripTop = singleLensStripFrame.isEmpty ? nil : singleLensStripFrame.minY - surface.minY
                        LiveQRCodeChip(codes: camera.liveQRCodes)
                            .frame(maxWidth: .infinity)
                            .position(x: proxy.size.width / 2,
                                      y: (stripTop ?? proxy.size.height - 180 - bottomControlsLift) - 36)
                    }
                    .zIndex(6)
                }
                if camera.settings.mode == .portrait {
                    PortraitModeBar(
                        settings: settingsBinding,
                        hardwareAperture: camera.capability.hardwareApertureStatus,
                        onSettingsChanged: {
                            CameraDiagnostics.shared.record("portrait_controls_changed", fields: [
                                "blur": String(camera.settings.portraitEffects.backgroundBlurEnabled),
                                "aperture": String(camera.settings.portraitEffects.sanitizedApertureFNumber),
                                "lighting": camera.settings.portraitLightingEffect.rawValue,
                                "face_priority": String(camera.settings.portraitEffects.facePriorityEnabled),
                                "composition_guide": String(camera.settings.portraitEffects.compositionGuideEnabled)
                            ])
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, CameraUIControlMetrics.secondaryMenuTopPadding + manualSliderRowsHeight + topChromeAdded)
                    .padding(.horizontal, 12)
                    .zIndex(5)
                    .disabled(camera.isBusy || camera.isModeTransitioning)
                }

                if isRideHUDEditing {
                    // HUDLNG1003: a touch outside widgets commits their layout
                    // and exits without forwarding the touch to camera controls.
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture {
                            endRideHUDEditing()
                        }
                        .accessibilityIdentifier("shotguide.ride.hud.deselect")
                        .accessibilityLabel("Finish Editing HUD")
                        .zIndex(3)
                }

                if showsRideHUDOverlay {
                    GeometryReader { hudProxy in
                        if camera.settings.rideHUDStyle == .dashboard {
                            // HUDREC1009: all widgets share the same video canvas as the map/export.
                            let videoBounds = rideHUDVideoBounds(in: hudProxy.size)
                            CameraOrientedOverlay(bounds: videoBounds,
                                rotationDegrees: multiCameraLandscapePresentation ? cameraContentRotationDegrees : 0) { hudSize in
                            RideDashboardHUDContainer(
                                camera: camera,
                                opacity: rideHUDOpacity,
                                isEditing: isRideHUDEditing,
                                videoBounds: CGRect(origin: .zero, size: hudSize),
                                landscapePresentation: multiCameraLandscapePresentation,
                                layout: $rideHUDLayout,
                                selectedWidget: $rideHUDSelectedWidget,
                                onBeginEditing: { beginRideHUDEditing(selecting: $0) },
                                onSelectionChanged: setRideHUDSelection,
                                onLayoutChanged: saveRideHUDLayout
                            )
                            }
                        } else {
                            let width = rideHUDWidth(in: hudProxy.size)
                            RideSpeedometerHUDContainer(
                                camera: camera,
                                width: width,
                                opacity: rideHUDOpacity
                            )
                            .overlay {
                                if isRideHUDEditing {
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .stroke(.yellow, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                        .frame(width: width)
                                        .allowsHitTesting(false)
                                }
                            }
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { rideHUDSize = $0 }
                            .simultaneousGesture(rideHUDDragGesture(in: hudProxy.size))
                            .simultaneousGesture(rideHUDMagnificationGesture(in: hudProxy.size))
                            .contentShape(Rectangle())
                            .onLongPressGesture(minimumDuration: 0.45) { beginRideHUDEditing() }
                            .onTapGesture { }
                            .accessibilityHint(isRideHUDEditing
                                ? Text("Drag to move. Pinch to resize.")
                                : Text("Touch and hold to edit the HUD."))
                            .accessibilityAction(named: Text("Edit Widget")) { beginRideHUDEditing() }
                            .position(rideHUDCenter(in: hudProxy.size, width: width))
                        }
                    }
                    .ignoresSafeArea()
                    // HUDLNG1003: widgets keep their editing gestures below the camera controls.
                    .zIndex(isRideHUDEditing ? 4 : 2.5)
                    .allowsHitTesting(!previewCustomization.editing)
                    .accessibilityAction(.escape, endRideHUDEditing)
                }

                multiPhotoLayoutMenu(safeTop: safeTop, cameraLayout: cameraLayout, isCreatorPromptEditing: isCreatorPromptEditing)
                    .zIndex(5)

                if camera.settings.mode == .creator {
                    CreatorTeleprompterOverlay(
                        script: $creatorScript,
                        fontSize: creatorFontSize,
                        secondsPerCharacter: creatorSecondsPerCharacter,
                        followsVoice: creatorFollowsVoice,
                        opacity: creatorOpacity,
                        // PRMCLR1031: the recording is always white text on black, so the reader is too.
                        textColor: .white,
                        backgroundColor: .black,
                        recordingBackgroundColor: .black,
                        isRecording: camera.isRecording,
                        isRecordingPaused: camera.isRecordingPaused,
                        isPreparingRecording: camera.countdown != nil,
                        presentation: creatorPromptPresentation,
                        dimming: creatorPromptDimmingValue,
                        isEditing: $creatorPromptEditing,
                        editorFocused: $creatorEditorFocused,
                        onOpenSettings: {
                            guard !camera.isRecording else { return }
                            showingCreatorSettings = true
                        },
                        onOpenFile: {
                            guard !camera.isRecording else { return }
                            creatorPromptImporting = true
                        }
                    )
                    .modifier(CreatorPromptFileImporter(isPresented: $creatorPromptImporting, script: $creatorScript))
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.6).onEnded { _ in
                            guard creatorPromptPresentation == .overlay, !camera.isRecording,
                                  camera.countdown == nil, !isCreatorPromptEditing else { return }
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            creatorPromptFrameEditing = true
                        },
                        including: creatorPromptPresentation == .overlay && !isCreatorPromptEditing ? .all : .subviews
                    )
                    .modifier(
                        CreatorPromptLayoutModifier(
                            isEditing: expandsCreatorPrompt,
                            available: creatorPromptAvailable,
                            geometry: creatorPromptGeometry,
                            rotationDegrees: cameraContentRotationDegrees
                        )
                    )
                    // PRMCEN1002: the bounded prompt owns its reading controls
                    // above full-canvas preview/menu positioning layers. PRMEDT1028: the
                    // full-screen editor also sits above the top control rows.
                    .zIndex(isCreatorPromptEditing ? 7.5 : 6)
                }

                // RELQA1121: a countdown started from a hardware button no longer runs under the frame editor.
                if creatorPromptFrameEditing, camera.settings.mode == .creator,
                   creatorPromptPresentation == .overlay, !camera.isRecording, camera.countdown == nil {
                    CreatorPromptFrameEditorOverlay(
                        canvas: proxy.size,
                        available: CGRect(
                            x: CGFloat(creatorPromptAvailable.x) * proxy.size.width,
                            y: CGFloat(creatorPromptAvailable.y) * proxy.size.height,
                            width: CGFloat(creatorPromptAvailable.width) * proxy.size.width,
                            height: CGFloat(creatorPromptAvailable.height) * proxy.size.height
                        ),
                        frame: Binding(
                            get: {
                                let r = creatorPromptGeometry.prompt
                                return CGRect(x: CGFloat(r.x) * proxy.size.width, y: CGFloat(r.y) * proxy.size.height,
                                              width: CGFloat(r.width) * proxy.size.width,
                                              height: CGFloat(r.height) * proxy.size.height)
                            },
                            set: { rect in
                                creatorOverlayFrameOverride = CameraOverlayKit.NormalizedRect(
                                    x: Double(rect.minX / max(proxy.size.width, 1)),
                                    y: Double(rect.minY / max(proxy.size.height, 1)),
                                    width: Double(rect.width / max(proxy.size.width, 1)),
                                    height: Double(rect.height / max(proxy.size.height, 1))
                                )
                            }
                        ),
                        onDone: {
                            if let rect = creatorOverlayFrameOverride { commitCreatorOverlayFrame(rect) }
                            creatorPromptFrameEditing = false
                        }
                    )
                    .zIndex(8)
                }

                // DPTMON1018A: live depth-sensor monitor (LiDAR back / TrueDepth front) in every
                // single-camera mode, toggled from the top strip.
                // LIDAR1025: the monitor runs on whichever device can deliver depth. The stored
                // preference survives a camera-side switch, so the overlay is gated on the same
                // per-device predicate as the toggle instead of the preference alone — otherwise a
                // monitor enabled on the back kept drawing over a front image that had no depth.
                if DepthMonitorAvailability.isActive(
                    enabled: camera.settings.depthMonitorEnabled,
                    hasDepthDevice: camera.capability.hasDepthMonitorDevice(
                        at: camera.settings.position, lensID: camera.settings.lensID,
                        zoomFactor: camera.settings.zoomFactor)
                ), !camera.settings.usesMultiCamSession, !isCreatorPromptEditing,
                   camera.settings.mode != .cinematic {  // CINDPT1028: no depth in Cinematic.
                    // DPTMOV1018A: drag to move, pinch to resize (like the HUD widget); placement is kept.
                    GeometryReader { monitorProxy in
                        PortraitDepthMonitorView(store: camera.sensorDriver.depthMonitor, sourceTitle: depthSourceTitle,
                                                 imageScale: depthMonitorScale)
                            // ROTWID1031: turns with the device like the other floating widgets.
                            .rotationEffect(.degrees(cameraContentRotationDegrees))
                            .animation(.easeInOut(duration: 0.2), value: cameraContentRotationDegrees)
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { depthMonitorSize = $0 }
                            .position(x: depthMonitorNormalizedX * monitorProxy.size.width,
                                      y: depthMonitorNormalizedY * monitorProxy.size.height)
                            .simultaneousGesture(depthMonitorDragGesture(in: monitorProxy.size))
                            .simultaneousGesture(depthMonitorMagnificationGesture())
                            .accessibilityHint(Text("Drag to move. Pinch to resize."))
                    }
                    .zIndex(6)
                }
                depthMonitorUnavailableLayer(isCreatorPromptEditing: isCreatorPromptEditing)
                analysisScopesLayer(isCreatorPromptEditing: isCreatorPromptEditing)
                levelingResolutionNoticeLayer
                rawLevelingNoticeLayer
                audioWaveformOverlay(
                    // AUDIT1113 (C2): the microphone set docks under the top chrome; equals safeTop on notch/Island phones.
                    safeTop: chromeTop,
                    safeLeading: safeLeading,
                    isCreatorPromptEditing: isCreatorPromptEditing
                )
                .onPreferenceChange(DockedAudioWidgetWidthPreferenceKey.self) { width in
                    if dockedAudioWidgetWidth != width { dockedAudioWidgetWidth = width }
                }
                .zIndex(isWaveformEditing ? 7 : 0)

                if !isCreatorPromptEditing {
                    // OVLZ1029: the overlay editor (zIndex 9) covers the expanded panel while a
                    // grid is edited; the panel comes back when the editor closes. GRIDINVIEW1112: above every
                    // status layer while the grid menu is open.
                    CameraGridMenuLift(
                        state: gridMenu,
                        zIndex: controlsExpanded && editingOverlayGridSlot == nil
                            ? 10
                            : isRideHUDEditing || previewCustomization.editing
                            ? 6
                            : (camera.settings.rideHUDEnabled ? 3 : 0)
                    ) {
                        cameraControlsSurface(
                            isPortrait: portraitLayout,
                            canvasSize: controlsCanvasSize,
                            topChromePlacement: topChromePlacement,
                            bottomControlsLift: bottomControlsLift
                        )
                        // Keep toolbar rendering above the HUD, but let outside
                        // touches reach the save-and-finish surface during editing.
                        .allowsHitTesting(!isRideHUDEditing)
                    }
                }

                if previewSurface == .single,
                   !isCreatorPromptEditing,
                   editingOverlayGridSlot == nil,
                   !singleMenuFrame.isEmpty {
                    SensorPreviewFrameMenuOverlay(
                        frame: singleMenuFrame,
                        menu: AnyView(sensorMenu(for: singleSensorRole)),
                        // CRLAYT1006: full-screen Creator preview continues behind
                        // the reader; its settings button belongs to the clear pane.
                        // NIGHT1123: and never under the reader, which takes the taps above it.
                        availableFrame: camera.settings.isSingleSensorCreator
                            ? CameraPreviewMenuPlacement.area(
                                CGRect(
                                    x: CGFloat(creatorPromptGeometry.camera.x) * proxy.size.width,
                                    y: CGFloat(creatorPromptGeometry.camera.y) * proxy.size.height,
                                    width: CGFloat(creatorPromptGeometry.camera.width) * proxy.size.width,
                                    height: CGFloat(creatorPromptGeometry.camera.height) * proxy.size.height
                                ),
                                clearOf: CGRect(
                                    x: CGFloat(creatorPromptGeometry.prompt.x) * proxy.size.width,
                                    y: CGFloat(creatorPromptGeometry.prompt.y) * proxy.size.height,
                                    width: CGFloat(creatorPromptGeometry.prompt.width) * proxy.size.width,
                                    height: CGFloat(creatorPromptGeometry.prompt.height) * proxy.size.height
                                )
                            ) : singleMenuFrameAboveLensStrip
                    )
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    .zIndex(3)
                    .allowsHitTesting(!isRideHUDEditing && !previewCustomization.editing)
                    .accessibilityHidden(isRideHUDEditing || previewCustomization.editing)
                }

                if camera.settings.usesMultiCamSession, !isCreatorPromptEditing,
                   editingOverlayGridSlot == nil {
                    ZStack {
                        ForEach([MultiCamPreviewPane.front, .back], id: \.self) { pane in
                            if let frame = dualMenuFrames[pane] {
                                SensorPreviewFrameMenuOverlay(frame: dualMenuFrame(frame, pane: pane),
                                    menu: AnyView(sensorMenu(for: camera.dualSensorRole(for: pane), multiPane: pane)),
                                    // FIX26-1028: Creator's reader overlay covers the lower pane; keep its button above it.
                                    availableFrame: creatorOverlayMenuLimit(proxy.size, promptY: Double(creatorPromptGeometry.prompt.y)),
                                    // PIPMENU1018A: in PiP the inset (small) pane's menu moves to its top-right corner
                                    // so it no longer overlaps the main pane's bottom-right menu.
                                    atTop: camera.dualPreviewConfiguration.mode == .pictureInPicture
                                        ? camera.dualPreviewConfiguration.mainPane != pane
                                        : dualMenuFrames.values.contains { $0.maxY <= frame.minY + 1 })
                            }
                        }
                    }
                    // FLTCRN1001: Creator's measured origin uses this surface's
                    // safe-area coordinates; expanding this canvas would shift
                    // its menus upward by the top safe-area inset.
                    .ignoresSafeArea(edges: camera.settings.mode == .creator ? Edge.Set() : .all)
                    .zIndex(creatorPreviewOnTop ? 6.6 : 3)
                    .allowsHitTesting(!isRideHUDEditing && !previewCustomization.editing)
                    .accessibilityHidden(isRideHUDEditing || previewCustomization.editing)
                }

                if previewSurface == .dualAspect,
                   !isCreatorPromptEditing,
                   let layout = dualAspectMenuLayout {
                    let horizontalCenter = SensorPreviewMenuLayout.center(in: layout.horizontalFrame)
                    let verticalCenter = SensorPreviewMenuLayout.center(in: layout.verticalFrame)
                    let menusOverlap = abs(horizontalCenter.x - verticalCenter.x) < 48
                        && abs(horizontalCenter.y - verticalCenter.y) < 48
                        && layout.verticalFrame.intersects(layout.horizontalFrame)
                    ZStack {
                        SensorPreviewFrameMenuOverlay(frame: layout.verticalFrame,
                            menu: AnyView(sensorMenu(for: camera.dualAspectSensorRole(for: .vertical), pane: .vertical)),
                            atTop: menusOverlap || layout.verticalFrame.minY >= layout.horizontalFrame.maxY - 1)
                        SensorPreviewFrameMenuOverlay(frame: layout.horizontalFrame,
                            menu: AnyView(sensorMenu(for: camera.dualAspectSensorRole(for: .horizontal), pane: .horizontal)),
                            atTop: layout.horizontalFrame.minY >= layout.verticalFrame.maxY - 1)
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    .zIndex(3)
                    .allowsHitTesting(!isRideHUDEditing && !previewCustomization.editing)
                    .accessibilityHidden(isRideHUDEditing || previewCustomization.editing)
                }

                if supportsCustomPreviewLayout {
                    if previewCustomization.editing && camera.settings.mode != .multiPhoto {
                        let frames = customPreviewFrames
                        ZStack {
                            ForEach(frames.keys.sorted(), id: \.self) { pane in
                                if let frame = frames[pane] {
                                    CameraPreviewPaneEditor(customization: previewCustomization, key: customPreviewKey,
                                        pane: pane, frame: frame, bounds: CGRect(origin: .zero, size: proxy.size))
                                        .zIndex(previewCustomization.zIndex(pane, key: customPreviewKey))
                                }
                            }
                        }
                        .ignoresSafeArea(edges: camera.activeCaptureGraph == .multiCam ? .all : [])
                        .zIndex(4)
                    }
                }

                if let editingOverlayGridSlot {
                    OverlayGridEditorView(
                        slot: editingOverlayGridSlot,
                        initialDocument: overlayGridLibrary.document(for: editingOverlayGridSlot),
                        overlayPhoto: editingOverlayPhoto,
                        controlsBand: singleLensStripFrame,
                        // OVLFIT1029: same aspect-fit rectangle as CameraLevelFramingOverlay below.
                        visibleAspectRatio: previewSurface == .single ? activeSinglePreviewAspectRatio : nil,
                        previewPlacement: singlePreviewPlacement,
                        showsOverlay: Binding(
                            get: { editingOverlayShown },
                            set: { shown in
                                editingOverlayShown = shown
                                // Applies at once, so Cancel also leaves the overlay off/on as chosen.
                                var updated = camera.settings
                                if shown {
                                    updated.overlayGridSlot = editingOverlayGridSlot
                                    updated.overlayShowsGrid = true
                                } else if updated.overlayGridSlot == editingOverlayGridSlot {
                                    updated.overlayShowsGrid = false
                                }
                                camera.applySettings(updated)
                                refreshActiveOverlayPhoto()
                            }
                        ),
                        closesOnEmptyTap: overlayEditorOpenedFromPreview,
                        onCancel: {
                            self.editingOverlayGridSlot = nil
                            self.editingOverlayPhoto = nil
                        },
                        onSave: { document in
                            try saveOverlayGrid(document, in: editingOverlayGridSlot)
                        }
                    )
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .ignoresSafeArea()
                    .zIndex(9)
                }

                ForEach(CameraOverlayGridSlot.allCases) { slot in
                    Text("overlay photo state")
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("shotguide.camera.overlayGrid.photo.state.\(slot.rawValue)")
                        .accessibilityValue(
                            overlayGridPhotoLibrary.configuredSlots.contains(slot)
                                ? "Imported · 50% Opacity" : "None"
                        )
                }

                if LaunchArguments.has(.uiTestModeTransitionDelay) {
                    Text(verbatim: "preview presentation")
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("shotguide.camera.presentation.readback")
                        .accessibilityValue("mode=\(camera.settings.mode.rawValue);surface=\(previewSurface.rawValue);hardware=\(camera.activeCaptureGraph.rawValue);transitioning=\(camera.isModeTransitioning)" as String)
                }

                if LaunchArguments.has(.uiTestSoak) {
                    VStack(spacing: 0) {
                        Text("soak profile")
                            .accessibilityIdentifier("shotguide.soak.appliedProfile")
                            .accessibilityValue(camera.reliabilitySoakAppliedProfileValue)
                        Text("soak result")
                            .accessibilityIdentifier("shotguide.soak.finalResult")
                            .accessibilityValue(camera.reliabilitySoakFinalResultValue)
                        Text("soak waveform")
                            .accessibilityIdentifier("shotguide.soak.waveform")
                            .accessibilityValue(camera.reliabilitySoakWaveformValue)
                    }
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                }

                if CameraPerformanceProbe.enabled {
                    if LaunchArguments.has(.uiTestPerformanceManualStart) {
                        Button("Start capture probe") { camera.startPerformanceProbeIfRequested() }
                            .accessibilityIdentifier("shotguide.performance.start")
                            .padding(12)
                            .background(.black)
                    }
                    Text(verbatim: "performance readback")
                        .accessibilityIdentifier("shotguide.performance.readback")
                        .accessibilityValue(camera.performanceReadbackValue)
                        .font(.system(size: 1)).foregroundStyle(.clear)
                        .frame(width: 1, height: 1).allowsHitTesting(false)
                }

                if LaunchArguments.has(.uiTestSessionChurn) {
                    VStack(spacing: 0) {
                        Text("session churn readback")
                            .accessibilityIdentifier("shotguide.sessionChurn.readback")
                            .accessibilityValue(camera.sessionChurnReadbackValue)
                    }
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                }

                if LaunchArguments.has(.uiTestMultiPhotoReliability) {
                    VStack(spacing: 0) {
                        Text("multi-photo capability readback")
                            .accessibilityIdentifier("shotguide.multi-photo.capabilityReadback")
                            .accessibilityValue(camera.multiPhotoCapabilityReadbackValue)
                        Text("multi-photo transition readback")
                            .accessibilityIdentifier("shotguide.multi-photo.transitionReadback")
                            .accessibilityValue(camera.multiPhotoTransitionReadbackValue)
                        Text("multi-photo capture readback")
                            .accessibilityIdentifier("shotguide.multi-photo.captureReadback")
                            .accessibilityValue(camera.multiPhotoCaptureReadbackValue)
                        Text("multi-photo Horizon angle readback")
                            .accessibilityIdentifier("shotguide.multi-photo.horizonAngleReadback")
                            .accessibilityValue(camera.multiPhotoHorizonAngleReadbackValue)
                    }
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                }

                #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
                // ALLPD1015A: UI runner permissions do not represent the app's TCC state.
                if LaunchArguments.has(.uiTestAppPermissionReadback) {
                    Text("app permission readback")
                        .accessibilityIdentifier("shotguide.camera.permissionReadback")
                        .accessibilityValue("cameraAuthorized=\(AVCaptureDevice.authorizationStatus(for: .video) == .authorized);microphoneGranted=\(AVAudioApplication.shared.recordPermission == .granted)" as String)
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }
                #endif

                if LaunchArguments.has(.uiTestCaptureReliability) {
                    Text("capture reliability readback")
                        .accessibilityIdentifier("shotguide.capture.reliabilityReadback")
                        .accessibilityValue(camera.captureReliabilityAccessibilityValue)
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }

                if LaunchArguments.has(.uiTestCameraCapabilityProbe) {
                    Text("camera capability readback")
                        .accessibilityIdentifier("shotguide.camera.capabilityReadback")
                        .accessibilityValue(camera.cameraCapabilityReadbackValue)
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }

                if LaunchArguments.has(.uiTestResourceCapability) {
                    Text("resource capability readback")
                        .accessibilityIdentifier("shotguide.resource.capabilityReadback")
                        // FLTCRN1001: include the capability order; offscreen rail
                        // buttons can be hidden from accessibility behind the album.
                        .accessibilityValue(camera.resourceAllocationPlanReadbackValue
                            + ";modes=" + camera.availableModes.map(\.rawValue).joined(separator: ","))
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }

                if LaunchArguments.has(.uiTestSensorBootstrap) {
                    VStack(spacing: 0) {
                        Text("sensor registry readback")
                            .accessibilityIdentifier("shotguide.sensor.registryReadback")
                            .accessibilityValue(camera.sensorRegistryReadbackValue)
                        Text("sensor buffer pool readback")
                            .accessibilityIdentifier("shotguide.sensor.bufferPoolReadback")
                            .accessibilityValue(camera.sensorBufferPoolReadbackValue)
                    }
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                }

                if LaunchArguments.has(.uiTestOrientation) {
                    Text("camera orientation readback")
                        .accessibilityIdentifier("shotguide.camera.orientationReadback")
                        .accessibilityValue(orientationReadbackValue)
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }

                captureStatusOverlay
                    // AUDIT1113 (C2): the recording pill sits under the top chrome; 0 on notch/Island phones.
                    .padding(.top, topChromeAdded)
                    .zIndex(camera.countdown != nil ? 7 : 0)
                if camera.settings.mode == .dualAspect,
                   !camera.isCameraUIOnly,
                   !camera.dualAspectLensCaptureEnabled,
                   let reason = camera.dualAspectLensSupport.reason {
                    Text(reason)
                        .font(.footnote.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(BokkiColors.backdropStrong.color, in: Capsule())
                        .padding(.horizontal, 24)
                        .padding(.bottom, 150 + bottomControlsLift)
                }
                // UXSTA1024K: a start that is still failing must stay above the expanded settings
                // panel (zIndex 10). While the camera cannot start the panel is unusable, and its
                // full-screen surface would otherwise swallow the retry tap.
                cameraAccessOverlay
                    .zIndex(cameraAccessOverlayZIndex)
                diagnosticsStatusOverlay
                    .padding(.top, topChromeAdded)
                launchRecoveryOverlay
                    .padding(.top, topChromeAdded)
                if showingResourceStatus {
                    CameraResourceStatusPanel(
                        health: camera.resourceHealth,
                        history: camera.resourceHistory,
                        onDismiss: { showingResourceStatus = false }
                    )
                    .frame(maxWidth: 620, maxHeight: 680)
                    .background(.black, in: RoundedRectangle(cornerRadius: 24))
                    .clipShape(RoundedRectangle(cornerRadius: 24))
                    .shadow(color: .black.opacity(0.45), radius: 24)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .zIndex(10)
                }
            }
            .environmentObject(previewCustomization)
            .coordinateSpace(name: SensorPreviewMenuLayout.coordinateSpace)
            .onAppear {
                recordCameraViewport(proxy, reason: "appear")
            }
            .onChange(of: proxy.size) { _, _ in
                recordCameraViewport(proxy, reason: "size_changed")
            }
            .onChange(of: camera.videoRotationAngle) { _, _ in
                recordCameraViewport(proxy, reason: "rotation_changed")
            }
        }
    }
}

extension GuideEditorView {
    /// PRMHIT1121: the free-PiP preview takes touches on the main camera box and the PiP only.
    func creatorFreePiPHitPath(_ free: MultiCamFreePiPLayout) -> Path {
        var path = Path()
        for rect in creatorFreePiPHitRects(free) { path.addRect(rect) }
        return path
    }

    func creatorFreePiPHitRects(_ free: MultiCamFreePiPLayout) -> [CGRect] {
        let pane = camera.dualPreviewConfiguration.mainPane.opposite
        let size = camera.dualPaneOutputSize(for: pane)
        let aspect: CGFloat? = size.width > 0 && size.height > 0 ? size.width / size.height : nil
        let mask: MultiCamPreviewMask = camera.dualPreviewConfiguration.pipMask ?? .roundedRectangle
        let pip = free.pipFrame(camera.dualPreviewConfiguration.pipRect, mask: mask, outputAspectRatio: aspect)
            .insetBy(dx: -16, dy: -16)
        return [free.main, pip]
    }

    func sweepPromptRect(_ rect: CameraOverlayKit.NormalizedRect, in size: CGSize) -> CGRect {
        CGRect(x: CGFloat(rect.x) * size.width, y: CGFloat(rect.y) * size.height,
               width: CGFloat(rect.width) * size.width, height: CGFloat(rect.height) * size.height)
    }
}

/// REVIEW1117 / W1 S3: isolate high-frequency GPS telemetry and thermal reads from
/// `GuideEditorView.cameraSurface` so HUD ticks only re-render the HUD subtree.
private struct RideDashboardHUDContainer: View {
    let camera: CameraCaptureController
    let opacity: Double
    let isEditing: Bool
    let videoBounds: CGRect
    let landscapePresentation: Bool
    @Binding var layout: RideHUDLayoutSnapshot
    @Binding var selectedWidget: RideHUDWidgetID?
    let onBeginEditing: (RideHUDWidgetID) -> Void
    let onSelectionChanged: (RideHUDWidgetID?) -> Void
    let onLayoutChanged: () -> Void

    var body: some View {
        RideDashboardHUD(
            telemetry: camera.rideTelemetry,
            location: camera.rideLocation,
            track: camera.rideTrack,
            authorization: camera.rideLocationAuthorization,
            measurementSystem: .resolved(),
            levelMonitor: camera.levelMonitor,
            forceMapRadar: camera.resourceHealth.thermalState == "serious"
                || camera.resourceHealth.thermalState == "critical"
                || camera.resourceHealth.memoryPressure == "critical",
            opacity: opacity,
            isEditing: isEditing,
            videoBounds: videoBounds,
            landscapePresentation: landscapePresentation,
            layout: $layout,
            selectedWidget: $selectedWidget,
            onBeginEditing: onBeginEditing,
            onSelectionChanged: onSelectionChanged,
            onLayoutChanged: onLayoutChanged
        )
    }
}

private struct RideSpeedometerHUDContainer: View {
    let camera: CameraCaptureController
    let width: CGFloat
    let opacity: Double

    var body: some View {
        RideSpeedometerHUD(
            telemetry: camera.rideTelemetry,
            location: camera.rideLocation,
            authorization: camera.rideLocationAuthorization,
            measurementSystem: .resolved(),
            width: width,
            opacity: opacity
        )
    }
}
