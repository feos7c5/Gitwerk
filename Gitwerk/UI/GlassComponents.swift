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

/// Kleines Status-Badge (A, M, D …) mit dezent getönter Fläche.
struct StatusBadge: View {
    let kind: ChangeKind

    var body: some View {
        Text(kind.letter)
            .font(.badge)
            .foregroundStyle(kind.color)
            .frame(width: 22, height: 22)
            .background(kind.color.opacity(0.15), in: .rect(cornerRadius: 6))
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
            .font(.rowDetail.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}

/// Kapsel mit kurzer Commit-ID.
struct SHAChip: View {
    let sha: String

    var body: some View {
        Text(String(sha.prefix(7)))
            .font(.code)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color(uiColor: .tertiarySystemFill), in: .capsule)
    }
}

// MARK: - Banner

/// Kurze Rückmeldung oben im Bild, wie die Kapsel von iOS bei AirPods oder Stummschalten.
/// Erfolg bleibt neutral und verschwindet schnell, ein Fehler bleibt länger stehen.
struct BannerModifier: ViewModifier {
    @Binding var banner: Banner?

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let banner {
                capsule(banner)
                    .id(banner.id)
                    .transition(.move(edge: .top).combined(with: .scale(scale: 0.7, anchor: .top)).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.45, bounce: 0.25), value: banner)
        .sensoryFeedback(trigger: banner) { _, new in new.map { $0.isError ? .error : .success } }
    }

    /// Ein kurzer Hinweis braucht keinen Punkt am Ende.
    private func text(_ banner: Banner) -> String {
        guard !banner.isError, banner.message.hasSuffix("."), banner.message.filter({ $0 == "." }).count == 1 else { return banner.message }
        return String(banner.message.dropLast())
    }

    private func capsule(_ banner: Banner) -> some View {
        HStack(spacing: 10) {
            Image(systemName: banner.isError ? "exclamationmark" : "checkmark")
                .font(.footnote.weight(.bold))
                .foregroundStyle(banner.isError ? Color.white : Color.primary)
                .frame(width: 26, height: 26)
                .background(banner.isError ? AnyShapeStyle(Theme.deleted) : AnyShapeStyle(.primary.opacity(0.1)), in: .circle)
            Text(text(banner))
                .font(.subheadline.weight(.medium))
                .lineLimit(banner.isError ? 6 : 3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 10)
        .padding(.trailing, 18)
        .padding(.vertical, 9)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 23))
        .frame(maxWidth: 460)
        .padding(.horizontal, 24)
        .padding(.top, 2)
        .onTapGesture { self.banner = nil }
        .gesture(DragGesture(minimumDistance: 8).onEnded { if $0.translation.height < 0 { self.banner = nil } })
        .task(id: banner.id) {
            AccessibilityNotification.Announcement(banner.message).post()
            try? await Task.sleep(for: .seconds(banner.isError ? 6 : 2))
            if !Task.isCancelled { self.banner = nil }
        }
        .accessibilityElement(children: .combine)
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
                        .font(.rowDetail.monospacedDigit())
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
        if isDirectory { return Theme.accent }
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
                .font(.badge.monospacedDigit())
                .frame(width: 22, height: 22)
                .background(Color(uiColor: .tertiarySystemFill), in: .circle)
            Text(text)
                .font(.note)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
