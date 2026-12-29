import SwiftUI
import UIKit

/// Setzt Hell/Dunkel für alle Fenster der App – auch für UIKit-Teile wie Editor, Web-Vorschau, Teilen-Blatt,
/// Dialoge und Anmeldefenster. „System“ folgt automatisch der iPhone-Einstellung (auch „Automatisch“ nach Tageszeit).
@MainActor
enum AppearanceController {
    static func apply(_ appearance: AppSettings.Appearance) {
        let style = interfaceStyle(for: appearance)
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows where window.overrideUserInterfaceStyle != style {
                window.overrideUserInterfaceStyle = style
            }
        }
    }

    static func interfaceStyle(for appearance: AppSettings.Appearance) -> UIUserInterfaceStyle {
        switch appearance {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

extension AppSettings.Appearance {
    var systemImage: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }
}

/// Wendet die gewählte Darstellung auf das Fenster an, in dem diese Ansicht liegt.
struct AppearanceModifier: ViewModifier {
    let appearance: AppSettings.Appearance
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onAppear { AppearanceController.apply(appearance) }
            .onChange(of: appearance) { _, newValue in
                withAnimation(.easeInOut(duration: 0.25)) {
                    AppearanceController.apply(newValue)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { AppearanceController.apply(appearance) }
            }
    }
}

extension View {
    func appAppearance(_ appearance: AppSettings.Appearance) -> some View {
        modifier(AppearanceModifier(appearance: appearance))
    }
}
