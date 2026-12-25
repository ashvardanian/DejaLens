/**
 *  @file swift/Camera.swift
 *  @author Ash Vardanian
 *  @date December 24, 2026
 *  @brief The back camera and its live picture.
 *
 *  The session feeds two places: the preview layer, which draws by itself, and a stream of frames for
 *  the search. The stream keeps only the newest frame, so a slow reader skips frames instead of
 *  falling behind. The newest frame is also kept beside the stream, so that a view can be held while
 *  an older frame is still being searched. No frame is written to disk.
 *
 *  Starting and stopping the session can block, so both happen on the queue that delivers the frames,
 *  away from the main thread. The session runs only while something reads the stream.
 */

import AVFoundation
import SwiftUI
import Synchronization
import VideoToolbox

/// One view kept from the camera, only in memory.
struct Exposure: Equatable {
    let image: CGImage
    let date: Date
}

/// The back camera, which hands over its newest frame from memory and never writes one to disk.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, Sendable {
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

    // Configured once before anyone shares the camera, and then used as the capture API allows.
    nonisolated(unsafe) let session = AVCaptureSession()
    nonisolated(unsafe) let device: AVCaptureDevice
    nonisolated(unsafe) let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "Camera")
    private let feed = Mutex<(reader: AsyncStream<Frame>.Continuation?, newest: Frame?)>((nil, nil))

    /// What the camera sees at this moment, once it runs.
    var exposure: Exposure? {
        feed.withLock { $0.newest }?.image.map { Exposure(image: $0, date: .now) }
    }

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
        // Its middle square of 720 pixels is still more than the 384 the search shrinks it to.
        session.sessionPreset = .hd1280x720
        session.addInput(try AVCaptureDeviceInput(device: device))
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
    }

    /// Runs the camera for as long as the caller iterates; a frame it had no time for is dropped.
    func frames() -> AsyncStream<Frame> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            queue.async {
                self.feed.withLock { $0.reader = continuation }
                self.session.startRunning()
            }
            continuation.onTermination = { _ in
                self.queue.async {
                    // An older reader may finish its last search after a new one has started the camera.
                    guard self.feed.withLock({ $0.reader == continuation }) else { return }
                    self.session.stopRunning()
                    self.feed.withLock { $0 = (nil, nil) }
                }
            }
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput buffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        let frame = Frame(pixels: pixels)
        feed.withLock {
            $0.newest = frame
            $0.reader?.yield(frame)
        }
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
