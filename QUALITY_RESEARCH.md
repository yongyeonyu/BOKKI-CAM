# ShotGuide Camera Quality Research

Request: `CAMIQ826A1`  
Updated: 2026-08-26

## Shipping boundary

- AVFoundation's processed photo remains the production baseline until a lens/device profile passes the local quality gate.
- ShotGuide's Core Image and burst pipelines use only public APIs and are identified as ShotGuide processing. They do not claim to reproduce Photonic Engine, Deep Fusion, Smart HDR, or another private Apple ISP stage.
- No third-party source code, model, dataset, or binary is included in build 4. The sources below informed architecture and tests only, so this build has no new third-party runtime notices.
- iPhone sensor part numbers and register-level tuning are not inferred. Calibration values may come only from public DNG metadata or an explicitly measured local profile.

## Platform baseline

| Source | Adopted rule |
| --- | --- |
| [Apple AVCam](https://developer.apple.com/documentation/avfoundation/avcam-building-a-camera-app) | Serialize capture-session mutations in an actor and separate still/movie capture graphs. |
| [AVCapturePhotoOutput](https://developer.apple.com/documentation/avfoundation/avcapturephotooutput) | Use supported RAW/DNG, HEIF/JPEG, Live Photo, depth and quality-prioritization paths; remove movie output from Live Photo graphs. |
| [AVCaptureDevice formats](https://developer.apple.com/documentation/avfoundation/avcapturedevice/format) | Gate HDR, high frame rate, Cinematic, spatial, depth, stabilization and MultiCam by the active format. |
| [Camera Control](https://developer.apple.com/documentation/avfoundation/enhancing-your-app-experience-with-the-camera-control) | Connect public capture events plus system zoom/exposure controls. |
| [LockedCameraCapture](https://developer.apple.com/documentation/lockedcameracapture) | Provide Lock Screen, Control Center and Action Button capture extension entry points. |
| [iOS 26 camera guide](https://support.apple.com/ko-kr/guide/iphone/iph263472f78/26/ios/26) | Use the iOS 26 top camera-controls button, lens row, shutter and bottom Photo/Video mode layout as the internal visual reference. |

## Computational photography references

| Source | Relevant method | ShotGuide decision |
| --- | --- | --- |
| [HDR+ burst photography, SIGGRAPH Asia 2016](https://research.google/pubs/burst-photography-for-high-dynamic-range-and-low-light-imaging-on-mobile-cameras/) | Constant short exposures, robust alignment, motion-aware merge and tone mapping. | `CameraBurstFramePlan.constantExposure`, alignment reliability metadata and ghosting fallback contracts. |
| [Handheld Multi-Frame Super-Resolution, TOG 2019](https://research.google/pubs/handheld-multi-frame-super-resolution/) | Use natural subpixel hand motion to align and merge RAW CFA frames. | Research target only; do not activate without per-device RAW burst timing and measured detail gain. |
| [Deep Burst Super-Resolution, CVPR 2021](https://openaccess.thecvf.com/content/CVPR2021/html/Bhat_Deep_Burst_Super-Resolution_CVPR_2021_paper.html) | Flow-aligned embeddings and attention fusion over noisy RAW bursts. | Model interface reference only; no model or weights ship. |
| [IPOL HDR+ analysis](https://www.ipol.im/pub/art/2021/336/) | Reproducible analysis of tile alignment and Wiener-domain burst denoising. | Candidate offline oracle for future A/B work, never copied into the app without a separate license review. |

## Sensor, RAW and ISP references

| Source | Relevant method | ShotGuide decision |
| --- | --- | --- |
| [Adobe DNG specification and SDK](https://helpx.adobe.com/camera-raw/digital-negative.html) | NoiseProfile, black/white levels, color/forward matrices, as-shot neutral and lens opcodes. | Store typed noise, color and lens calibration profiles derived from actual capture metadata. |
| [EMVA 1288 Release 4.0](https://www.emva.org/standards-technology/emva-1288/emva-standard-1288-downloads-2/) | Repeatable SNR, temporal noise, saturation and dynamic-range measurement. | Base lab metrics on controlled charts and repeatable illumination rather than aesthetic inspection alone. |
| [Android Camera ITS](https://source.android.com/docs/compatibility/cts/camera-its-tests) | Exposure/ISO consistency, DNG noise model, lens shading, edge, zoom, JPEG/YUV and sensor-fusion tests. | Reuse the measurement concepts and pass/fail structure with iOS capture data; Android code is not included. |
| [Sony image sensor handbook](https://www.sony-semicon.com/files/62/Handbook_e_202004.pdf) | General CMOS noise, pixel defects and operating cautions. | Treat manufacturer material as generic sensor guidance only, not proof of the sensor inside an iPhone. |
| [openISP](https://github.com/cruxopen/openISP) (MIT) and [Infinite-ISP](https://github.com/10x-Engineers/Infinite-ISP) (Apache-2.0) | Conventional BLC, LSC, AWB, demosaic, CCM, gamma, denoise and sharpening order. | Architecture reference only. iOS processed frames must not receive guessed Bayer-domain calibration. |
| [LibRaw](https://github.com/LibRaw/LibRaw) (LGPL-2.1/CDDL-1.0), [RawTherapee](https://github.com/RawTherapee/RawTherapee) (GPL-3.0) | RAW metadata and mature development pipeline references. | No code linked or copied into the iOS target. Any later adoption requires an explicit license and App Store binary review. |

## Activation gate

1. Capture native and candidate outputs on the same device, lens, format, exposure class and scene set.
2. Record SNR, MTF50, dynamic range, Delta E 2000, ghosting, temporal flicker, frame drops, memory, thermal state and blind preference.
3. Reject a candidate when any protected metric regresses by more than 5%, motion alignment is unreliable, thermal state is critical, or memory pressure occurs.
4. Require at least 60% blind preference before enabling a profile for that device/lens/format combination.
5. Keep the native result and metadata as the fallback; quality evidence remains local and opt-in with export and deletion controls.

## Current implementation mapping

- `CameraProcessing.swift`: provenance, DNG-style calibration data, thermal/power fallback, burst plan/alignment contracts, Core Image stages and objective adoption gate.
- `CameraQualityLab.swift`: opt-in local paired evidence, metadata/metric sidecars, export path and complete deletion.
- `CameraCaptureService.swift`: native maximum-quality capture, device/format capability selection, RAW/HEIF/JPEG, depth, HDR, stabilization, high-frame-rate, Cinematic and spatial-video gates.
- Production output remains native until unrestricted iPhone 14 Pro sensor tests establish a passing calibration profile.
