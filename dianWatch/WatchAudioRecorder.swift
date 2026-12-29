import Foundation
import WatchKit

enum WatchAudioRecorder {
    @MainActor
    static func present(outputURL: URL, completion: @escaping (Bool, String?) -> Void) {
        guard let controller = WKApplication.shared().visibleInterfaceController
                ?? WKApplication.shared().rootInterfaceController else {
            completion(false, "recorder unavailable")
            return
        }

        let options: [AnyHashable: Any] = [
            WKAudioRecorderControllerOptionsActionTitleKey: "keep",
            WKAudioRecorderControllerOptionsAlwaysShowActionTitleKey: true,
            WKAudioRecorderControllerOptionsAutorecordKey: true,
            WKAudioRecorderControllerOptionsMaximumDurationKey: 5 * 60
        ]
        controller.presentAudioRecorderController(
            withOutputURL: outputURL,
            preset: .wideBandSpeech,
            options: options
        ) { saved, error in
            if !saved { try? FileManager.default.removeItem(at: outputURL) }
            completion(saved, error?.localizedDescription)
        }
    }
}
