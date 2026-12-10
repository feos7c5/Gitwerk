import SwiftUI

/// Hilfe-Übersicht: Anleitungen und Begriffe, durchsuchbar.
struct HelpView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    var showsCloseButton = false

    private var topics: [HelpTopic] {
        guard !query.isEmpty else { return HelpTopic.allCases }
        return HelpTopic.allCases.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.short.localizedCaseInsensitiveContains(query)
        }
    }

    private var guides: [HelpGuide] {
        guard !query.isEmpty else { return HelpGuide.all }
        return HelpGuide.all.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.steps.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        listContent
            .searchable(text: $query, prompt: "Begriff oder Frage")
            .navigationTitle("Hilfe")
            .toolbar {
                if showsCloseButton {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fertig", role: .close) { dismiss() }
                    }
                }
            }
    }

    private var listContent: some View {
        List {
            if query.isEmpty {
                introSection
            }
            if !guides.isEmpty {
                guidesSection
            }
            if !topics.isEmpty {
                topicsSection
            }
            if query.isEmpty {
                Section {
                    Button {
                        CoachMarks.resetAll()
                        dismiss()
                    } label: {
                        Label("Tipps erneut zeigen", systemImage: "hand.point.up.left")
                    }
                }
            }
        }
    }

    private var introSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("Git in 30 Sekunden")
                    .font(.headline)
                GuideStep(number: 1, text: "Du änderst Dateien in deinem Projekt.")
                GuideStep(number: 2, text: "Mit einem Commit legst du einen Speicherpunkt an.")
                GuideStep(number: 3, text: "Mit Push lädst du ihn hoch, mit Pull holst du die Arbeit der anderen.")
            }
            .padding(.vertical, 4)
        }
    }

    private var guidesSection: some View {
        Section("Anleitungen") {
            ForEach(guides) { guide in
                NavigationLink {
                    HelpGuideView(guide: guide)
                } label: {
                    Label(guide.title, systemImage: guide.symbol)
                }
            }
        }
    }

    private var topicsSection: some View {
        Section("Begriffe einfach erklärt") {
            ForEach(topics) { topic in
                NavigationLink {
                    HelpTopicView(topic: topic)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Label(topic.title, systemImage: topic.symbol)
                        Text(topic.short)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
        }
    }
}

struct HelpGuideView: View {
    let guide: HelpGuide

    var body: some View {
        List {
            Section {
                ForEach(Array(guide.steps.enumerated()), id: \.offset) { item in
                    GuideStep(number: item.offset + 1, text: item.element)
                        .padding(.vertical, 4)
                }
            }
        }
        .navigationTitle(guide.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct HelpTopicView: View {
    let topic: HelpTopic

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Image(systemName: topic.symbol)
                    .font(.system(size: 40))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 80, height: 80)
                    .glassEffect(.regular.tint(Color.accentColor.opacity(0.15)), in: .rect(cornerRadius: 22))
                Text(topic.short)
                    .font(.title3.weight(.semibold))
                Text(topic.details)
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(topic.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Kleiner „?“-Knopf, der einen Begriff direkt an Ort und Stelle erklärt.
struct HelpButton: View {
    let topic: HelpTopic
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Image(systemName: "questionmark.circle")
                .accessibilityLabel("Was bedeutet \(topic.title)?")
        }
        .buttonStyle(.borderless)
        .popover(isPresented: $isPresented) {
            VStack(alignment: .leading, spacing: 10) {
                Label(topic.title, systemImage: topic.symbol)
                    .font(.headline)
                Text(topic.short)
                    .font(.subheadline)
                Text(topic.details)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .frame(idealWidth: 320)
            .presentationCompactAdaptation(.popover)
        }
    }
}

extension View {
    /// Fügt einen Hilfe-Knopf in die Toolbar ein.
    func helpToolbar(_ topic: HelpTopic) -> some View {
        toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HelpButton(topic: topic)
            }
        }
    }
}
