import ARKit
import Combine
import GalaxiaCore
import RealityKit
import SwiftUI
import simd

struct ARFieldView: UIViewRepresentable {
    @ObservedObject var model: AppModel

    func makeCoordinator() -> ARController { ARController(model: model) }

    func makeUIView(context: Context) -> ARView {
        let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        context.coordinator.attach(to: arView)
        return arView
    }

    func updateUIView(_ uiView: ARView, context: Context) {
        context.coordinator.applySettings()
    }
}

/// Owns the AR session: runs tag detection on camera frames, renders the scene every frame
/// and turns screen gestures into field actions.
final class ARController: NSObject, ARSessionDelegate {
    let model: AppModel
    weak var arView: ARView?
    private let scene = FieldScene()
    private let pipeline = TagPipeline()
    private var updateSub: Cancellable?
    private var lastUpdate: TimeInterval = 0
    private var occlusionOn: Bool?
    private var supportsMesh = false

    init(model: AppModel) {
        self.model = model
    }

    func attach(to arView: ARView) {
        self.arView = arView
        arView.session.delegate = self
        arView.renderOptions.insert(.disableMotionBlur)
        arView.renderOptions.insert(.disableDepthOfField)
        arView.scene.addAnchor(scene.anchor)

        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        config.environmentTexturing = .automatic
        // Prefer the sharpest 4:3 video format (the tag solve is more precise with more pixels).
        if let best = ARWorldTrackingConfiguration.supportedVideoFormats
            .filter({ abs($0.imageResolution.width / $0.imageResolution.height - 4.0 / 3.0) < 0.01 && $0.framesPerSecond >= 30 })
            .filter({ $0.imageResolution.width <= 1920 })
            .max(by: { $0.imageResolution.width < $1.imageResolution.width }) {
            config.videoFormat = best
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            config.frameSemantics.insert(.smoothedSceneDepth)
            model.hasLiDAR = true
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
            model.hasLiDAR = true
        }
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
            supportsMesh = true
        }
        arView.session.run(config)

        let coaching = ARCoachingOverlayView()
        coaching.session = arView.session
        coaching.goal = .tracking
        coaching.activatesAutomatically = true
        coaching.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        coaching.frame = arView.bounds
        arView.addSubview(coaching)

        arView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        let rotate = UIRotationGestureRecognizer(target: self, action: #selector(handleRotate(_:)))
        pinch.delegate = self
        rotate.delegate = self
        arView.addGestureRecognizer(pinch)
        arView.addGestureRecognizer(rotate)

        updateSub = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.render(dt: event.deltaTime)
        }
        applySettings()
    }

    func applySettings() {
        guard let arView else { return }
        let want = model.settings.layers.occlusion && supportsMesh
        if want != occlusionOn {
            occlusionOn = want
            if want { arView.environment.sceneUnderstanding.options.insert(.occlusion) }
            else { arView.environment.sceneUnderstanding.options.remove(.occlusion) }
        }
    }

    private func render(dt: TimeInterval) {
        guard let arView else { return }
        scene.update(model: model, arView: arView, dt: dt)
    }

    // MARK: ARSessionDelegate

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard model.placementMode == .tags else { return }
        let s = model.settings
        pipeline.maxRate = model.alignmentLocked ? 4 : 15
        let config = TagPipeline.Config(tagSize: s.tagSizeMeters, maxDistance: s.maxTagDistance,
                                        useDepth: s.lidarRefinement && model.hasLiDAR,
                                        knownIDs: Set(model.layout.tags.keys), ignoredIDs: Set(s.ignoredTagIDs))
        pipeline.process(frame, config: config) { [weak self] out in
            self?.model.handleSightings(out.sightings, visible: out.visible, now: out.timestamp)
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        model.showToast("AR stopped: \(error.localizedDescription)")
    }

    // MARK: Gestures

    private func cameraForward() -> SIMD3<Double>? {
        guard let cam = arView?.session.currentFrame?.camera.transform.doubleMatrix else { return nil }
        return -SIMD3(cam.columns.2.x, cam.columns.2.y, cam.columns.2.z)
    }

    @objc private func handleTap(_ g: UITapGestureRecognizer) {
        guard let arView else { return }
        let point = g.location(in: arView)

        // Manual placement: tap the floor to drop the field there.
        if model.placementMode != .tags && (model.manualTransform == nil || model.tool == .none) {
            guard let hit = arView.raycast(from: point, allowing: .estimatedPlane, alignment: .horizontal).first,
                  let fwd = cameraForward() else {
                model.showToast("Move the phone around so it can find the floor, then tap again.")
                return
            }
            let p = hit.worldTransform.columns.3
            model.placeManually(at: SIMD3(Double(p.x), Double(p.y), Double(p.z)), cameraForward: fwd)
            return
        }

        guard model.tool != .none, let ft = model.fieldTransform, let ray = arView.ray(through: point) else { return }
        if let fieldPoint = ft.floorIntersection(rayOrigin: SIMD3<Double>(ray.origin), direction: SIMD3<Double>(ray.direction)) {
            model.handleFieldTap(fieldPoint)
        }
    }

    @objc private func handlePinch(_ g: UIPinchGestureRecognizer) {
        guard model.placementMode != .tags, g.state == .changed else { return }
        model.adjustManual(scaleBy: Double(g.scale), rotateBy: 0)
        g.scale = 1
    }

    @objc private func handleRotate(_ g: UIRotationGestureRecognizer) {
        guard model.placementMode != .tags, g.state == .changed else { return }
        model.adjustManual(scaleBy: 1, rotateBy: Double(g.rotation))
        g.rotation = 0
    }
}

extension ARController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}
