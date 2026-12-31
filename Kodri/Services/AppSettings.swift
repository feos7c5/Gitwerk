import Foundation
import Observation
import SwiftUI

/// Globale App-Einstellungen, persistiert in UserDefaults.
@MainActor
@Observable
final class AppSettings {
    @ObservationIgnored private let defaults = UserDefaults.standard

    var authorName: String { didSet { defaults.set(authorName, forKey: "authorName") } }
    var authorEmail: String { didSet { defaults.set(authorEmail, forKey: "authorEmail") } }
    var defaultBranch: String { didSet { defaults.set(defaultBranch, forKey: "defaultBranch") } }
    var editorFontSize: Double { didSet { defaults.set(editorFontSize, forKey: "editorFontSize") } }
    var showHiddenFiles: Bool { didSet { defaults.set(showHiddenFiles, forKey: "showHiddenFiles") } }
    var wrapLines: Bool { didSet { defaults.set(wrapLines, forKey: "wrapLines") } }
    var fetchOnOpen: Bool { didSet { defaults.set(fetchOnOpen, forKey: "fetchOnOpen") } }
    var pushAfterCommit: Bool { didSet { defaults.set(pushAfterCommit, forKey: "pushAfterCommit") } }
    var pullWithRebase: Bool { didSet { defaults.set(pullWithRebase, forKey: "pullWithRebase") } }
    /// Syntaxfarben im Editor.
    var syntaxColors: Bool { didSet { defaults.set(syntaxColors, forKey: "syntaxColors") } }
    var cloneSubmodules: Bool { didSet { defaults.set(cloneSubmodules, forKey: "cloneSubmodules") } }
    var appearance: Appearance { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    /// Vor jedem Push nach Face ID fragen.
    var confirmPush: Bool { didSet { defaults.set(confirmPush, forKey: "confirmPush") } }
    /// Vor Commit und Push nach Passwörtern und Schlüsseln suchen.
    var scanSecrets: Bool { didSet { defaults.set(scanSecrets, forKey: "scanSecrets") } }
    /// Commits mit einem SSH-Schlüssel signieren.
    var signCommits: Bool { didSet { defaults.set(signCommits, forKey: "signCommits") } }
    var signingKeyID: String { didSet { defaults.set(signingKeyID, forKey: "signingKeyID") } }
    /// Im Hintergrund regelmäßig fetchen und bei Neuigkeiten benachrichtigen.
    var backgroundFetch: Bool { didSet { defaults.set(backgroundFetch, forKey: "backgroundFetch") } }
    /// Offene Änderungen vor riskanten Schritten und beim Verlassen der App sichern.
    var autoSnapshots: Bool { didSet { defaults.set(autoSnapshots, forKey: "autoSnapshots") } }
    /// Akzentfarbe der App.
    var accent: AccentTheme { didSet { defaults.set(accent.rawValue, forKey: "accent") } }
    /// Jedes Projekt bekommt eine eigene Farbe (Symbol und Knöpfe im Projekt).
    var projectColors: Bool { didSet { defaults.set(projectColors, forKey: "projectColors") } }

    enum Appearance: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        var label: String {
            switch self {
            case .system: "System"
            case .light: String(localized: "Hell")
            case .dark: String(localized: "Dunkel")
            }
        }
        var colorScheme: ColorScheme? {
            switch self {
            case .system: nil
            case .light: .light
            case .dark: .dark
            }
        }
    }

    init() {
        SettingsVault.restoreIfNeeded()
        authorName = defaults.string(forKey: "authorName") ?? ""
        authorEmail = defaults.string(forKey: "authorEmail") ?? ""
        defaultBranch = defaults.string(forKey: "defaultBranch") ?? "main"
        editorFontSize = (defaults.object(forKey: "editorFontSize") as? Double) ?? 14
        showHiddenFiles = defaults.bool(forKey: "showHiddenFiles")
        wrapLines = defaults.bool(forKey: "wrapLines")
        fetchOnOpen = defaults.bool(forKey: "fetchOnOpen")
        pushAfterCommit = defaults.bool(forKey: "pushAfterCommit")
        pullWithRebase = defaults.bool(forKey: "pullWithRebase")
        syntaxColors = defaults.isOn("syntaxColors")
        cloneSubmodules = defaults.isOn("cloneSubmodules")
        appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        confirmPush = defaults.bool(forKey: "confirmPush")
        scanSecrets = defaults.isOn("scanSecrets")
        signCommits = defaults.bool(forKey: "signCommits")
        signingKeyID = defaults.string(forKey: "signingKeyID") ?? ""
        backgroundFetch = BackgroundRefresh.isEnabled
        autoSnapshots = defaults.isOn("autoSnapshots")
        accent = AccentTheme(rawValue: defaults.string(forKey: "accent") ?? "") ?? .ocean
        projectColors = defaults.isOn("projectColors")
    }

    var identity: GitIdentity {
        GitIdentity(name: authorName.trimmingCharacters(in: .whitespaces),
                    email: authorEmail.trimmingCharacters(in: .whitespaces))
    }
}
