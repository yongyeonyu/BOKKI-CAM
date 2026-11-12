@preconcurrency import AVFoundation
import AudioToolbox
import CameraContracts
import CameraPreviewKit
import CameraSessionRuntime
import DualAspectModeRuntime
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraOrientationResolution
import enum CameraCore.MultiPhotoFocusPointMapper
import struct CameraCore.OverlayVectorDocument
import enum CameraCore.HorizonLockMode
import enum CameraCore.HorizonLeveling
import enum CameraCore.PhotoHorizonPreviewPolicy
import Combine
import enum CameraCore.HorizonLockGeometry
import enum CameraCore.VideoFramingGeometry
import CameraOverlayKit
import CameraMediaProcessing
import CameraUI
import MultiCameraModes
import MultiCameraModeRuntime
import CoreImage
import CoreVideo
import LUTKit
import MetalKit
import SwiftUI
import UIKit
import Vision
import CameraQualityRender

func overlayVectorBezierPaths(
    _ document: OverlayVectorDocument,
    in rect: CGRect
) -> [(path: UIBezierPath, style: CameraOverlayStrokeStyle)] {
    let projectionRect = OverlayProjectionRect(
        x: rect.minX,
        y: rect.minY,
        width: rect.width,
        height: rect.height
    )
    return document.paths.compactMap { sourcePath in
        guard sourcePath.isRenderable,
              let projected = OverlayVectorProjector().project(
                OverlayVectorDocument(paths: [sourcePath], version: document.version),
                in: projectionRect
              ).first else { return nil }
        let result = UIBezierPath()
        guard let first = projected.points.first else { return nil }
        result.move(to: CGPoint(x: first.x, y: first.y))
        if projected.kind == .cubicBezier, projected.points.count >= 4 {
            result.addCurve(
                to: CGPoint(x: projected.points[3].x, y: projected.points[3].y),
                controlPoint1: CGPoint(x: projected.points[1].x, y: projected.points[1].y),
                controlPoint2: CGPoint(x: projected.points[2].x, y: projected.points[2].y)
            )
        } else {
            for point in projected.points.dropFirst() {
                result.addLine(to: CGPoint(x: point.x, y: point.y))
            }
        }
        if projected.closed { result.close() }
        return (result, CameraOverlayStrokeStyle(vectorPath: sourcePath))
    }
}

func applyOverlayDocument(
    _ document: OverlayVectorDocument?,
    to container: CALayer,
    in rect: CGRect
) {
    let rendered = document.map { overlayVectorBezierPaths($0, in: rect) } ?? []
    var pathLayers = (container.sublayers ?? []).compactMap { $0 as? CAShapeLayer }
    while pathLayers.count < rendered.count {
        let pathLayer = CAShapeLayer()
        pathLayer.fillColor = UIColor.clear.cgColor
        container.addSublayer(pathLayer)
        pathLayers.append(pathLayer)
    }
    for (index, pathLayer) in pathLayers.enumerated() {
        guard rendered.indices.contains(index) else {
            pathLayer.path = nil
            pathLayer.isHidden = true
            continue
        }
        let item = rendered[index]
        pathLayer.path = item.path.cgPath
        applyGridStrokeStyle(pathLayer, style: item.style)
        pathLayer.isHidden = false
    }
    container.isHidden = rendered.isEmpty
}

func cameraGridBezierPath(
    _ gridLayers: [CameraGridLayer],
    in size: CGSize
) -> UIBezierPath {
    let result = UIBezierPath()
    for layer in gridLayers where layer.isRenderable {
        for (start, end) in layer.segments(in: size) {
            result.move(to: start)
            result.addLine(to: end)
        }
    }
    return result
}

func applyGridStrokeStyle(
    _ layer: CAShapeLayer,
    style: CameraOverlayStrokeStyle = .defaultGrid
) {
    layer.strokeColor = UIColor(
        red: CGFloat(style.color.red),
        green: CGFloat(style.color.green),
        blue: CGFloat(style.color.blue),
        alpha: CGFloat(style.color.alpha)
    ).cgColor
    layer.lineWidth = CGFloat(max(0.75, style.lineWidth ?? 1))
    layer.lineDashPattern = style.dash.map { NSNumber(value: $0) }
    layer.lineCap = .round
    layer.lineJoin = .round
}
