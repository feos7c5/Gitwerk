// Renders the widgets with example data to PNG files, to look at the design without a device.
import AppKit
import SwiftUI
import WidgetKit

@main
@MainActor
struct Preview {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for dark in [false, true] {
            ColorPair.previewIsDark = dark
            let data = WidgetSnapshot.example
            let all = data.repositories
            for family in [WidgetFamily.systemSmall, .systemMedium, .systemLarge] {
                let size = family == .systemSmall ? CGSize(width: 170, height: 170)
                    : family == .systemMedium ? CGSize(width: 364, height: 170) : CGSize(width: 364, height: 382)
                var views: [AnyView] = [
                    AnyView(OverviewView(snapshot: data, family: family)),
                    AnyView(RepositoryDetailView(repository: all[0], family: family)),
                    AnyView(ActivityView(repositories: all, title: "Aktivität", color: WidgetPalette.added.color, onlyMine: true, family: family)),
                    AnyView(TeamItemsView(items: data.items, title: "Offen", family: family)),
                ]
                if family != .systemLarge {
                    views.append(AnyView(StatsView(repositories: all, title: "Statistik", color: data.accent.color, onlyMine: true, family: family)))
                }
                if family != .systemSmall { views.append(AnyView(CommitsView(repositories: all, title: "Letzte Commits", accent: data.accent.color, family: family))) }
                if family == .systemSmall {
                    views.append(AnyView(WidgetMessage(symbol: "lock", title: "Kein Zugriff", detail: "Beim Signieren fehlt die App Group. App neu signieren.")))
                }
                let sheet = HStack(spacing: 16) {
                    ForEach(0..<views.count, id: \.self) { index in
                        views[index]
                            .padding(16)
                            .frame(width: size.width, height: size.height)
                            .background(dark ? Color(white: 0.11) : .white, in: .rect(cornerRadius: 24, style: .continuous))
                    }
                }
                .padding(16)
                .background(dark ? Color(white: 0.25) : Color(white: 0.8))
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.locale, Locale(identifier: "de"))
                let renderer = ImageRenderer(content: sheet)
                renderer.scale = 2
                guard let image = renderer.cgImage,
                      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { continue }
                let name = "\(family == .systemSmall ? "small" : family == .systemMedium ? "medium" : "large")-\(dark ? "dark" : "light").png"
                try png.write(to: folder.appendingPathComponent(name))
                print(name)
            }
        }
    }
}
