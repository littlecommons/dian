//
//  LittleCommons.swift
//  dian
//
//  The other little commons apps and dian's own links, at the end of settings.
//  Built into the app on purpose: nothing is loaded, and the links carry nothing extra.
//  They go to web pages that hold the App Store links, so an app launching
//  there needs no update here. To add an app, add a line and its icon, named
//  like its page, in Assets.xcassets/LittleCommons.
//

import Foundation

struct LittleCommonsApp: Identifiable, Equatable {
    let name: String
    let line: String
    let page: String
    /// The icon file already has its rounded shape, so it's drawn as it is.
    var iconIsRounded = false

    var id: String { page }
    var icon: String { "LittleCommons/\(page)" }
    var url: URL { LittleCommons.site.appending(path: page, directoryHint: .isDirectory) }
}

enum LittleCommons {
    static let site = URL(string: "https://littlecommons.org")!
    /// One address for every app, so the subject says which one it's about.
    static let contact = URL(string: "mailto:hello@littlecommons.org?subject=dian")!
    static let source = URL(string: "https://github.com/littlecommons/dian")!
    static let privacy = URL(string: "https://littlecommons.org/dian/privacy")!
    static let othersTitle = "also by little commons"

    static let others = [
        LittleCommonsApp(name: "demora", line: "makes changes to your screen-time rules wait", page: "demora",
                         iconIsRounded: true),
        LittleCommonsApp(name: "roce", line: "a racing game where the walls make you faster", page: "roce"),
        LittleCommonsApp(name: "ladera", line: "a coffee guide to follow while you pour", page: "ladera"),
        LittleCommonsApp(name: "abcdash", line: "how fast can you type the alphabet?", page: "abcdash"),
        LittleCommonsApp(name: "dot remote", line: "your coffee scale on one calm screen", page: "dot-remote"),
        LittleCommonsApp(name: "so la", line: "learn to read sheet music", page: "so-la"),
        LittleCommonsApp(name: "pinza", line: "keeps track of your clothes and what needs a wash", page: "pinza")
    ]
}
