//
//  OpenQuickCatchIntent.swift
//  dian
//
//  The Action Button / Shortcuts / Spotlight intent, in a file of its own
//  because the `dianWidgets` extension compiles it too: the Catch control
//  (Control Centre, Lock Screen button) runs this same intent. With
//  `openAppWhenRun`, iOS launches dian and performs it in the app's process,
//  where it leaves its request on `LaunchRoute`. The extension only needs the
//  type; it has no `LaunchRoute`, and it writes nothing.
//

import AppIntents
import Foundation

/// Open dian on the capture screen.
///
/// The point of a physical button is that it beats the app's own judgement
/// about where you wanted to be: pressing it always lands on Quick Catch, even
/// when tapping the icon wouldn't have.
struct OpenQuickCatchIntent: AppIntent {
    static var title: LocalizedStringResource = "catch something"
    static var description = IntentDescription(
        "opens dian on quick catch, ready to write, however you last left the app."
    )

    /// Launch dian and run this inside it, rather than in the background.
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !DIAN_WIDGET_EXTENSION
        LaunchRoute.shared.requestQuickCatch()
        #endif
        return .result()
    }
}
