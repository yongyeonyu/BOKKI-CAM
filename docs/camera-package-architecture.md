# ShotGuide camera package architecture

`CameraContracts` owns the public capture types. `CameraEngineKit` owns lifecycle and runtime device policy. `CameraPreviewKit`, `CameraOverlayKit`, `CameraQualityKit`, and `CameraLUTKit` are shared leaf libraries.

Each visible capture mode is an independent local package under `Packages/` and depends only on the shared libraries it needs. Mode packages do not depend on another mode package. The `ShotGuideCameraKit` bridge products preserve existing imports while the app migrates to direct package imports.

The bundled device catalog is a conservative bootstrap hint. Camera formats, simultaneous device sets, encoder availability, memory, thermal state, storage, and microphone ports must always be probed at runtime before enabling a control. Unknown devices use runtime probing only.

Capture graph mutations are serialized by generation. A stale generation cannot mark a replacement graph ready or capturing. Multi-photo takes reject overlapping shutters and return to idle only after every staged asset has completed its save checkpoint.

Simulator tests prove state and policy behavior only. Sensor availability, orientation, focus, depth, microphone routing, sustained frame rate, power, thermal behavior, and saved media require physical-device validation.
