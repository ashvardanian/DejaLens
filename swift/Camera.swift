//
// Copyright (c) Ash Vardanian
//

import AVFoundation
import SwiftUI
import VideoToolbox

/// The back camera, which hands over its newest frame from memory and never writes one to disk.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Failure: LocalizedError {
        case missing, denied

        var errorDescription: String? {
            switch self {
            case .missing: "This device has no back camera. You can still search with a phrase."
            case .denied:
                "Allow camera access in Settings to search by what you see. You can still search with a phrase."
            }
        }
    }

    /// One frame, turned into a picture only when it is needed.
    struct Frame: @unchecked Sendable {
        let pixels: CVPixelBuffer

        /// The middle square, which is the part the live view shows.
        var image: CGImage? {
            var image: CGImage?
            VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &image)
            guard let image else { return nil }
            let side = min(image.width, image.height)
            let origin = CGPoint(x: (image.width - side) / 2, y: (image.height - side) / 2)
            return image.cropping(to: CGRect(origin: origin, size: CGSize(width: side, height: side)))
        }
    }

    let session = AVCaptureSession()
    let device: AVCaptureDevice
    let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "Camera")
    private var newest: AsyncStream<Frame>.Continuation?

    /// Asks for access and prepares the back camera.
    @concurrent static func open() async throws -> Camera {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw Failure.missing
        }
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw Failure.denied }
        return try Camera(device)
    }

    private init(_ device: AVCaptureDevice) throws {
        self.device = device
        super.init()
        session.sessionPreset = .hd1280x720
        session.addInput(try AVCaptureDeviceInput(device: device))
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
    }

    /// Runs the camera for as long as the caller iterates; a frame it had no time for is dropped.
    func frames() -> AsyncStream<Frame> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            queue.async {
                self.newest = continuation
                self.session.startRunning()
            }
            continuation.onTermination = { _ in self.queue.async { self.session.stopRunning() } }
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput buffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        newest?.yield(Frame(pixels: pixels))
    }
}

/// The live picture, which also keeps the captured frames level as the phone turns.
struct CameraPreview: UIViewRepresentable {
    let camera: Camera

    final class PreviewView: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var rotations: [NSKeyValueObservation] = []
        var rotation: AVCaptureDevice.RotationCoordinator?
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        // The coordinator reports its changes on the main queue.
        nonisolated(unsafe) let layer = view.layer as! AVCaptureVideoPreviewLayer
        layer.session = camera.session
        layer.videoGravity = .resizeAspectFill
        let rotation = AVCaptureDevice.RotationCoordinator(device: camera.device, previewLayer: layer)
        view.rotation = rotation
        view.rotations = [
            rotation.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { rotation, _ in
                layer.connection?.videoRotationAngle = rotation.videoRotationAngleForHorizonLevelPreview
            },
            rotation.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]) {
                [camera] rotation, _ in
                let angle = rotation.videoRotationAngleForHorizonLevelCapture
                camera.output.connection(with: .video)?.videoRotationAngle = angle
            },
        ]
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}
}
