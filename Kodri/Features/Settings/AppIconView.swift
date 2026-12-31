import SwiftUI
import UIKit

/// Die mitgelieferten App-Icons. Graphit ist das Standard-Icon.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case graphite = "Graphite"
    case forest = "Forest"
    case blue = "Blue"
    case violet = "Violet"
    case sunset = "Sunset"
    case rose = "Rose"
    case ocean = "Ocean"
    case night = "Night"
    case ember = "Ember"
    case neon = "Neon"
    case light = "Light"
    case mint = "Mint"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .graphite: String(localized: "Graphit")
        case .forest: String(localized: "Wald")
        case .blue: String(localized: "Blau")
        case .violet: String(localized: "Violett")
        case .sunset: String(localized: "Abendrot")
        case .rose: "Rose"
        case .ocean: String(localized: "Ozean")
        case .night: String(localized: "Nacht")
        case .ember: String(localized: "Glut")
        case .neon: "Neon"
        case .light: String(localized: "Hell")
        case .mint: String(localized: "Minze")
        }
    }

    /// Name im Asset-Katalog; `nil` steht für das Standard-Icon.
    var iconName: String? { self == .graphite ? nil : "AppIcon-\(rawValue)" }

    var previewName: String { "IconPreview-\(rawValue)" }

    @MainActor
    static var current: AppIconChoice {
        let name = UIApplication.shared.alternateIconName
        return allCases.first { $0.iconName == name } ?? .graphite
    }
}

/// Auswahl des App-Icons für den Home-Bildschirm.
struct AppIconView: View {
    @State private var selection = AppIconChoice.current
    @State private var errorMessage: String?

    private let columns = [GridItem(.adaptive(minimum: 76, maximum: 110), spacing: 16)]

    var body: some View {
        Form {
            Section {
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(AppIconChoice.allCases) { choice in
                        iconButton(choice)
                    }
                }
                .padding(.vertical, 8)
            }
        }
        .navigationTitle("App-Icon")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Icon nicht geändert", isPresented: showsError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var showsError: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func iconButton(_ choice: AppIconChoice) -> some View {
        let isSelected = choice == selection
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return Button {
            select(choice)
        } label: {
            VStack(spacing: 8) {
                Image(choice.previewName)
                    .resizable()
                    .frame(width: 64, height: 64)
                    .clipShape(shape)
                    .overlay { shape.stroke(Color.primary.opacity(0.12), lineWidth: 0.5) }
                    .padding(4)
                    .overlay {
                        RoundedRectangle(cornerRadius: 19, style: .continuous)
                            .stroke(isSelected ? Color.primary : Color.clear, lineWidth: 2)
                    }
                Text(choice.label)
                    .font(.rowDetail)
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        // Mehrere Knöpfe in einer Zeile: ohne eigenen Stil würde ein Tipp alle auslösen.
        .buttonStyle(.plain)
        .accessibilityLabel(choice.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func select(_ choice: AppIconChoice) {
        guard choice != selection else { return }
        let previous = selection
        selection = choice
        Task { @MainActor in
            do {
                try await UIApplication.shared.setAlternateIconName(choice.iconName)
            } catch {
                selection = previous
                errorMessage = error.localizedDescription
            }
        }
    }
}
