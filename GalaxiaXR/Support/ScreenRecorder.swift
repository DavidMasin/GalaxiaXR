import ReplayKit
import UIKit

/// Records the screen (camera view plus overlay) with ReplayKit and offers the clip to save or share.
final class ScreenRecorder: NSObject, RPPreviewViewControllerDelegate {
    static let shared = ScreenRecorder()

    var isAvailable: Bool { RPScreenRecorder.shared().isAvailable }

    func start(_ done: @escaping (Bool) -> Void) {
        let r = RPScreenRecorder.shared()
        r.isMicrophoneEnabled = false
        r.startRecording { error in
            DispatchQueue.main.async { done(error == nil) }
        }
    }

    func stop(_ done: @escaping () -> Void) {
        RPScreenRecorder.shared().stopRecording { preview, _ in
            DispatchQueue.main.async {
                done()
                guard let preview else { return }
                preview.previewControllerDelegate = self
                preview.modalPresentationStyle = .fullScreen
                Presenter.topViewController()?.present(preview, animated: true)
            }
        }
    }

    func previewControllerDidFinish(_ previewController: RPPreviewViewController) {
        previewController.dismiss(animated: true)
    }
}
