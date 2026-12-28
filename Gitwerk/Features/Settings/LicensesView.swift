import SwiftUI

/// Fremder Baustein der App mit seinem Lizenztext. Quelle: `licenses.json`, erzeugt von `ci/licenses.py`.
struct LicenseEntry: Decodable, Identifiable, Hashable {
    var group: String
    var name: String
    var license: String
    var url: String
    var text: String

    var id: String { name }

    static func load() -> [LicenseEntry] {
        guard let url = Bundle.main.url(forResource: "licenses", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([LicenseEntry].self, from: data)) ?? []
    }
}

/// Alle Bausteine, die in Gitwerk stecken.
struct LicensesView: View {
    @State private var entries: [LicenseEntry] = []

    private var groups: [String] {
        entries.map(\.group).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    var body: some View {
        List {
            ForEach(groups, id: \.self) { group in
                Section(group) {
                    ForEach(entries.filter { $0.group == group }) { entry in
                        NavigationLink {
                            LicenseTextView(entry: entry)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                Text(entry.license)
                                    .font(.rowDetail)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Lizenzen")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if entries.isEmpty { entries = LicenseEntry.load() }
        }
    }
}

private struct LicenseTextView: View {
    let entry: LicenseEntry

    /// Absatzweise, damit auch lange Texte sofort erscheinen.
    private var paragraphs: [String] { entry.text.components(separatedBy: "\n\n") }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    if isRule(paragraph) {
                        Divider()
                    } else {
                        Text(verbatim: paragraph)
                            .font(.footnote)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding()
        }
        .navigationTitle(entry.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let url = URL(string: entry.url) {
                ToolbarItem(placement: .topBarTrailing) {
                    Link(destination: url) {
                        Label("Quellcode", systemImage: "safari")
                    }
                }
            }
        }
    }

    private func isRule(_ paragraph: String) -> Bool {
        paragraph.count > 4 && paragraph.allSatisfy { "-=*_ ".contains($0) }
    }
}
