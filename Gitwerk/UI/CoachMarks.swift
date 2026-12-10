import SwiftUI
import UIKit

// MARK: - Modell

/// Ein Schritt einer Einführungs-Tour: dunkelt den Bildschirm ab, hebt ein Element hervor und erklärt es.
struct CoachStep: Identifiable {
    enum Target {
        /// Ein Element, das mit `.coachMarkTarget(_:)` markiert ist.
        case anchor(String)
        /// Knöpfe in der Navigationsleiste (die Leiste gehört nicht zur Ansicht, daher ungefähre Position).
        case toolbarLeading
        case toolbarTrailing
        /// Tab-Leiste unten (iPhone) bzw. Seitenleiste (iPad/Mac).
        case tabBar
        /// Allgemeiner Tipp ohne Hervorhebung.
        case none
    }

    let id = UUID()
    let target: Target
    let symbol: String
    let title: String
    let text: String
}

struct CoachTour {
    let id: String
    let steps: [CoachStep]
}

/// Merkt sich, welche Touren schon gezeigt wurden.
enum CoachMarks {
    private static let prefix = "coachmarks.seen."
    static let allTourIDs = ["repositories", "sidebar", "repository2", "changes"]

    static func hasSeen(_ id: String) -> Bool {
        UserDefaults.standard.bool(forKey: prefix + id)
    }

    static func markSeen(_ id: String) {
        UserDefaults.standard.set(true, forKey: prefix + id)
    }

    /// „Tipps erneut zeigen“ in der Hilfe.
    static func resetAll() {
        for id in allTourIDs { UserDefaults.standard.removeObject(forKey: prefix + id) }
    }
}

// MARK: - Markieren

struct CoachMarkAnchorKey: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// Markiert ein Element, damit eine Tour darauf zeigen kann.
    func coachMarkTarget(_ id: String) -> some View {
        anchorPreference(key: CoachMarkAnchorKey.self, value: .bounds) { [id: $0] }
    }

    /// Zeigt die Tour einmalig, wenn die Ansicht zum ersten Mal erscheint.
    func coachMarks(_ tour: CoachTour) -> some View {
        modifier(CoachMarkHost(tour: tour))
    }
}

// MARK: - Anzeige

private struct CoachMarkHost: ViewModifier {
    let tour: CoachTour
    @State private var index: Int?

    func body(content: Content) -> some View {
        content
            .overlayPreferenceValue(CoachMarkAnchorKey.self) { anchors in
                GeometryReader { proxy in
                    if let index, tour.steps.indices.contains(index) {
                        CoachMarkOverlay(step: tour.steps[index],
                                         highlight: highlightRect(for: tour.steps[index], anchors: anchors, proxy: proxy),
                                         size: proxy.size,
                                         position: index + 1,
                                         total: tour.steps.count,
                                         onNext: next,
                                         onSkip: finish)
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.25), value: index)
            }
            .task {
                guard !CoachMarks.hasSeen(tour.id) else { return }
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled, !CoachMarks.hasSeen(tour.id) else { return }
                index = 0
            }
    }

    private func next() {
        guard let index else { return }
        if index + 1 < tour.steps.count {
            self.index = index + 1
        } else {
            finish()
        }
    }

    private func finish() {
        CoachMarks.markSeen(tour.id)
        index = nil
    }

    /// Bereich, der hervorgehoben wird – in Koordinaten der Ansicht.
    private func highlightRect(for step: CoachStep, anchors: [String: Anchor<CGRect>], proxy: GeometryProxy) -> CGRect? {
        let windowTop = Self.windowTopInset
        let navRowY = windowTop + 2
        switch step.target {
        case .anchor(let id):
            guard let anchor = anchors[id] else { return nil }
            return proxy[anchor]
        case .toolbarLeading:
            return CGRect(x: 8, y: navRowY, width: 96, height: 44)
        case .toolbarTrailing:
            return CGRect(x: proxy.size.width - 128, y: navRowY, width: 120, height: 44)
        case .tabBar:
            let bottom = proxy.size.height + proxy.safeAreaInsets.bottom
            return CGRect(x: 16, y: bottom - 90, width: proxy.size.width - 32, height: 70)
        case .none:
            return nil
        }
    }

    /// Höhe der Statusleiste bzw. Dynamic Island.
    private static var windowTopInset: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow }
        return window?.safeAreaInsets.top ?? 47
    }
}

private struct CoachMarkOverlay: View {
    let step: CoachStep
    let highlight: CGRect?
    let size: CGSize
    let position: Int
    let total: Int
    let onNext: () -> Void
    let onSkip: () -> Void

    private var hole: CGRect? { highlight?.insetBy(dx: -8, dy: -8) }
    private var isLast: Bool { position == total }

    /// Sprechblase unterhalb des Elements – oder darüber, wenn das Element in der unteren Hälfte liegt.
    private var bubbleBelow: Bool {
        guard let hole else { return true }
        return hole.midY < size.height / 2
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            DimShape(hole: hole)
                .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                .contentShape(Rectangle())
                .onTapGesture(perform: onNext)
                .accessibilityHidden(true)

            if let hole {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.white.opacity(0.9), lineWidth: 2)
                    .frame(width: hole.width, height: hole.height)
                    .offset(x: hole.minX, y: hole.minY)
                    .allowsHitTesting(false)
                arrow(for: hole)
            }

            bubble
                .frame(maxWidth: 380)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .offset(y: bubbleY)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private var bubbleY: CGFloat {
        guard let hole else { return max(size.height / 2 - 110, 40) }
        if bubbleBelow {
            return min(hole.maxY + 48, size.height - 240)
        }
        return max(hole.minY - 48 - 210, 20)
    }

    private func arrow(for hole: CGRect) -> some View {
        let symbol = bubbleBelow ? "arrow.up" : "arrow.down"
        let y = bubbleBelow ? hole.maxY + 6 : hole.minY - 42
        return Image(systemName: symbol)
            .font(.system(size: 28, weight: .bold))
            .foregroundStyle(.white)
            .shadow(radius: 4)
            .frame(width: 36, height: 36)
            .offset(x: min(max(hole.midX - 18, 12), size.width - 48), y: y)
            .symbolEffect(.bounce, options: .repeating)
            .allowsHitTesting(false)
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: step.symbol)
                    .font(.title3)
                    .foregroundStyle(.tint)
                Text(step.title)
                    .font(.headline)
                Spacer()
                Text("\(position)/\(total)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(step.text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if !isLast {
                    Button("Überspringen", action: onSkip)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(isLast ? "Verstanden" : "Weiter", action: onNext)
                    .buttonStyle(.glassProminent)
            }
            .font(.subheadline)
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .accessibilityElement(children: .contain)
    }
}

/// Fläche über dem ganzen Bildschirm mit einem Loch an der hervorgehobenen Stelle.
private struct DimShape: Shape {
    let hole: CGRect?

    func path(in rect: CGRect) -> Path {
        var path = Path()
        // Bewusst größer als die Ansicht, damit auch Navigations- und Tab-Leiste abgedunkelt sind.
        path.addRect(rect.insetBy(dx: -400, dy: -400))
        if let hole {
            path.addRoundedRect(in: hole, cornerSize: CGSize(width: 14, height: 14))
        }
        return path
    }
}

// MARK: - Touren

extension CoachTour {
    static func repositories(isEmpty: Bool) -> CoachTour {
        CoachTour(id: "repositories", steps: [
            CoachStep(target: isEmpty ? .anchor("clone") : .toolbarTrailing,
                      symbol: "square.and.arrow.down",
                      title: "Projekt holen",
                      text: isEmpty
                        ? "Hier holst du ein Projekt vom Server – oder legst daneben ein neues an."
                        : "Über „+“ holst du ein weiteres Projekt vom Server oder legst ein neues an."),
            CoachStep(target: .toolbarLeading,
                      symbol: "questionmark.circle",
                      title: "Hilfe",
                      text: "Hier findest du Schritt-für-Schritt-Anleitungen und einfache Erklärungen aller Begriffe."),
            CoachStep(target: .tabBar,
                      symbol: "gearshape",
                      title: "Einstellungen",
                      text: "Unter „Einstellungen“ verbindest du deine Konten (GitHub, GitLab, Codeberg …) und wählst Hell oder Dunkel."),
            CoachStep(target: .none,
                      symbol: "hand.tap",
                      title: "Tipp",
                      text: "Halte Einträge gedrückt – fast überall gibt es ein Menü mit weiteren Möglichkeiten."),
        ])
    }

    /// iPad und Mac: Seitenleiste mit allen Projekten.
    static let sidebar = CoachTour(id: "sidebar", steps: [
        CoachStep(target: .anchor("sidebarAdd"),
                  symbol: "plus.circle",
                  title: "Projekt hinzufügen",
                  text: "Hol dir ein Projekt vom Server (z. B. GitHub) oder leg ein neues an. Alle Projekte stehen dann hier links – ein Klick öffnet sie."),
        CoachStep(target: .anchor("sidebarSettings"),
                  symbol: "gearshape",
                  title: "Einstellungen & Konten",
                  text: "Hier verbindest du GitHub, GitLab oder Codeberg und wählst Hell, Dunkel und deine Lieblingsfarbe."),
        CoachStep(target: .anchor("sidebarHelp"),
                  symbol: "questionmark.circle",
                  title: "Hilfe",
                  text: "Schritt-für-Schritt-Anleitungen und einfache Erklärungen aller Git-Begriffe."),
    ])

    static let repository = CoachTour(id: "repository2", steps: [
        CoachStep(target: .anchor("sections"),
                  symbol: "square.grid.2x2",
                  title: "Bereiche",
                  text: "Hier wechselst du zwischen Dateien, Änderungen, Verlauf, Branches und Team."),
        CoachStep(target: .anchor("sync"),
                  symbol: "arrow.up.arrow.down",
                  title: "Ein Knopf für alles",
                  text: "Zeigt immer den nächsten Schritt: Pull, wenn es Neues gibt – Push, wenn deine Commits warten – sonst Fetch. Links daneben wählst du den Branch und wohin synchronisiert wird – Server, Cloud oder Ordner."),
        CoachStep(target: .toolbarTrailing,
                  symbol: "ellipsis.circle",
                  title: "Weitere Aktionen",
                  text: "Unter „…“ findest du Rebase, Force-Push, den Rückgängig-Verlauf und mehr."),
    ])

    static let changes = CoachTour(id: "changes", steps: [
        CoachStep(target: .none,
                  symbol: "hand.draw",
                  title: "Änderungen prüfen",
                  text: "Tippe auf eine Datei, um zu sehen, was sich geändert hat. Nach rechts wischen stagt sie, nach links wischen verwirft die Änderung."),
        CoachStep(target: .anchor("commit"),
                  symbol: "checkmark.circle",
                  title: "Speichern",
                  text: "Wenn alles passt: Hier speicherst du den Stand als Commit – auf Wunsch gleich mit Push."),
    ])
}
