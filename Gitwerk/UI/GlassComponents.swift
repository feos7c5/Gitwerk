import SwiftUI

// MARK: - Farben & Badges

extension ChangeKind {
    var color: Color {
        switch self {
        case .added: Theme.added
        case .modified: Theme.modified
        case .deleted: Theme.deleted
        case .renamed: Theme.renamed
        case .typeChange: Theme.typeChange
        case .untracked: Theme.untracked
        case .conflicted: Theme.conflicted
        }
    }
}

/// Kleines Status-Badge (A, M, D …) im Glas-Look.
struct StatusBadge: View {
    let kind: ChangeKind

    var body: some View {
        Text(kind.letter)
            .font(.caption2.weight(.bold).monospaced())
            .foregroundStyle(kind.color)
            .frame(width: 22, height: 22)
            .glassEffect(.regular.tint(kind.color.opacity(0.18)), in: .rect(cornerRadius: 7))
            .accessibilityLabel(kind.label)
    }
}

/// Ahead/Behind-Anzeige für Branches.
struct AheadBehindView: View {
    let ahead: Int
    let behind: Int

    var body: some View {
        if ahead > 0 || behind > 0 {
            HStack(spacing: 6) {
                if ahead > 0 {
                    Label("\(ahead)", systemImage: "arrow.up")
                }
                if behind > 0 {
                    Label("\(behind)", systemImage: "arrow.down")
                }
            }
            .labelStyle(.titleAndIcon)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}

/// Kapsel mit kurzer Commit-ID.
struct SHAChip: View {
    let sha: String

    var body: some View {
        Text(String(sha.prefix(7)))
            .font(.caption.monospaced())
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .glassEffect(.regular, in: .capsule)
    }
}

// MARK: - Schwebende Bereichsauswahl

/// Schwebende Liquid-Glass-Leiste zur Auswahl eines Bereichs mit morphender Markierung.
struct GlassSectionPicker<Item: Hashable & Identifiable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> String
    let systemImage: (Item) -> String
    var badge: (Item) -> Int = { _ in 0 }

    @Namespace private var glassNamespace

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(items) { item in
                    itemButton(item)
                }
            }
            .padding(5)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func badgeText(_ count: Int) -> String {
        count > 99 ? "99+" : "\(count)"
    }

    @ViewBuilder
    private func badgeView(_ item: Item) -> some View {
        let count = badge(item)
        if count > 0 {
            Text(badgeText(count))
                .font(.system(size: 10, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Color.red, in: .capsule)
                .offset(x: 12, y: -8)
        }
    }

    private func itemLabel(_ item: Item, isSelected: Bool) -> some View {
        let variant: SymbolVariants = isSelected ? .fill : .none
        let weight: Font.Weight = isSelected ? .semibold : .regular
        let color: Color = isSelected ? Color.accentColor : Color.primary
        return VStack(spacing: 2) {
            Image(systemName: systemImage(item))
                .font(.system(size: 17, weight: .semibold))
                .symbolVariant(variant)
                .overlay(alignment: .topTrailing) {
                    badgeView(item)
                }
            Text(title(item))
                .font(.caption2.weight(weight))
        }
        .foregroundStyle(color)
        .frame(minWidth: 64)
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .contentShape(.capsule)
    }

    @ViewBuilder
    private func selectionBackground(isSelected: Bool) -> some View {
        if isSelected {
            Capsule()
                .fill(.clear)
                .glassEffect(.regular.tint(Color.accentColor.opacity(0.22)).interactive(), in: .capsule)
                .glassEffectID("selection", in: glassNamespace)
        }
    }

    private func itemButton(_ item: Item) -> some View {
        let isSelected = item == selection
        let traits: AccessibilityTraits = isSelected ? .isSelected : []
        return Button {
            withAnimation(.bouncy(duration: 0.35)) { selection = item }
        } label: {
            itemLabel(item, isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .background {
            selectionBackground(isSelected: isSelected)
        }
        .accessibilityAddTraits(traits)
    }
}

// MARK: - Banner

/// Zeigt kurzzeitig einen Glas-Banner mit Erfolg oder Fehler oben im Bild.
struct BannerModifier: ViewModifier {
    @Binding var banner: Banner?

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let banner {
                bannerView(banner)
            }
        }
        .animation(.spring(duration: 0.35), value: banner)
    }

    private func bannerView(_ banner: Banner) -> some View {
        let icon = banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
        let color: Color = banner.isError ? Theme.deleted : Theme.added
        let feedback: SensoryFeedback = banner.isError ? .error : .success
        let delay: Double = banner.isError ? 6 : 2.5
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(color)
            Text(banner.message)
                .font(.subheadline)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular.tint(color.opacity(0.12)).interactive(), in: .rect(cornerRadius: 20))
        .padding(.horizontal)
        .padding(.top, 4)
        .transition(.move(edge: .top).combined(with: .opacity))
        .onTapGesture { withAnimation { self.banner = nil } }
        .task(id: banner.id) {
            try? await Task.sleep(for: .seconds(delay))
            withAnimation { self.banner = nil }
        }
        .sensoryFeedback(feedback, trigger: banner.id)
    }
}

extension View {
    func banner(_ banner: Binding<Banner?>) -> some View {
        modifier(BannerModifier(banner: banner))
    }
}

// MARK: - Aktivitätsanzeige

/// Glas-Kapsel mit laufender Operation, Fortschritt und Abbrechen-Knopf.
struct ActivityCapsule: View {
    let title: String
    let transfer: TransferStats?
    var onCancel: (() -> Void)?

    static func transferText(_ transfer: TransferStats) -> String {
        let bytes = ByteCountFormatter.string(fromByteCount: Int64(transfer.receivedBytes), countStyle: .file)
        return "\(transfer.receivedObjects)/\(transfer.totalObjects) Objekte · \(bytes)"
    }

    var body: some View {
        HStack(spacing: 12) {
            if let transfer, transfer.totalObjects > 0 {
                ProgressView(value: transfer.fraction)
                    .progressViewStyle(.circular)
                    .controlSize(.small)
            } else {
                ProgressView().controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                if let transfer, transfer.totalObjects > 0 {
                    Text(Self.transferText(transfer))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if let onCancel {
                Button(role: .cancel, action: onCancel) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
    }
}

// MARK: - Formatierung

extension Date {
    var relativeDescription: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: self, relativeTo: .now)
    }
}

enum FileIcon {
    static func systemImage(for name: String, isDirectory: Bool) -> String {
        if isDirectory { return "folder.fill" }
        switch (name as NSString).pathExtension.lowercased() {
        case "swift", "js", "ts", "tsx", "jsx", "py", "rb", "go", "rs", "c", "h", "m", "mm", "cpp", "hpp",
             "java", "kt", "cs", "php", "sh", "zsh", "lua", "dart", "scala", "sql":
            return "chevron.left.forwardslash.chevron.right"
        case "md", "markdown", "txt", "rtf", "org", "adoc":
            return "doc.text"
        case "json", "yml", "yaml", "toml", "xml", "plist", "ini", "env":
            return "curlybraces"
        case "html", "htm", "css", "scss":
            return "globe"
        case "png", "jpg", "jpeg", "gif", "heic", "webp", "svg", "bmp", "tiff":
            return "photo"
        case "pdf":
            return "doc.richtext"
        case "zip", "gz", "tar", "rar", "7z":
            return "archivebox"
        case "mp3", "wav", "m4a", "aac":
            return "waveform"
        case "mp4", "mov", "m4v":
            return "film"
        default:
            return "doc"
        }
    }

    static func color(for name: String, isDirectory: Bool) -> Color {
        if isDirectory { return .accentColor }
        switch (name as NSString).pathExtension.lowercased() {
        case "swift": return .orange
        case "md", "markdown", "txt": return .secondary
        case "json", "yml", "yaml", "toml": return .purple
        case "png", "jpg", "jpeg", "gif", "heic", "webp", "svg": return .pink
        case "js", "ts", "tsx", "jsx": return .yellow
        case "py": return .blue
        default: return .secondary
        }
    }
}

// MARK: - Schritt-für-Schritt-Hinweise

/// Nummerierter Schritt für leicht verständliche Anleitungen.
struct GuideStep: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold).monospacedDigit())
                .frame(width: 22, height: 22)
                .glassEffect(.regular.tint(Color.accentColor.opacity(0.25)), in: .circle)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
