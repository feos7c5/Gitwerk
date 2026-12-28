import Foundation

/// Sammelt die Dateien eines Projekts, die ein Vorschlags-Motor kennen muss.
enum ProjectFiles {
    private static let skippedFolders: Set<String> = [
        ".git", "bin", "obj", "node_modules", "bower_components", "Pods", "Carthage", "DerivedData", "build", "dist", "out",
        "target", "vendor", ".vs", ".idea", ".gradle", ".build", ".next", ".nuxt", ".venv", "venv", "__pycache__",
    ]
    private static let maxFiles = 1500
    private static let maxFileBytes = 400_000
    private static let maxTotalBytes = 8_000_000

    /// Endungen, die zusammengehören: Aus einer C++-Datei heraus zählen auch die Header.
    private static let families: [Set<String>] = [
        ["c", "h", "cc", "cpp", "cxx", "hh", "hpp", "hxx", "m", "mm", "ino", "metal"],
        ["kt", "kts", "java", "groovy", "gradle", "scala"],
        ["html", "htm", "css", "scss", "sass", "less", "vue", "svelte"],
        ["php", "phtml", "html", "css"],
        ["rb", "rake", "erb", "gemspec"],
        ["ex", "exs", "erl", "hrl"], ["ml", "mli"], ["fs", "fsx"], ["clj", "cljs", "cljc"],
        ["sh", "bash", "zsh"], ["ps1", "psm1", "psd1"], ["tf", "tfvars", "hcl"], ["pas", "pp", "dpr"],
    ]

    /// JSON { Pfad: Inhalt }, Pfade relativ zum Projekt.
    nonisolated static func json(for location: CodeLocation, engine: CodeAssistant.Engine) -> String {
        let own = (location.path as NSString).pathExtension.lowercased()
        let isWanted: (String) -> Bool
        switch engine {
        case .csharp:
            isWanted = { ["cs", "csproj", "props"].contains(($0 as NSString).pathExtension.lowercased()) }
        case .typescript:
            let endings: Set<String> = ["ts", "tsx", "js", "jsx", "mts", "cts", "mjs", "cjs"]
            isWanted = { name in
                if name.hasSuffix(".min.js") { return false }
                return endings.contains((name as NSString).pathExtension.lowercased())
                    || (name.hasSuffix(".json") && (name.hasPrefix("tsconfig") || name.hasPrefix("jsconfig")))
            }
        case .python:
            isWanted = { ["py", "pyi"].contains(($0 as NSString).pathExtension.lowercased()) || $0 == "pyrightconfig.json" || $0 == "pyproject.toml" }
        case .general:
            let endings = families.filter { $0.contains(own) }.reduce(into: Set([own])) { $0.formUnion($1) }
            let ownName = (location.path as NSString).lastPathComponent
            isWanted = { name in
                own.isEmpty ? name == ownName : endings.contains((name as NSString).pathExtension.lowercased())
            }
        }

        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey]
        let rootPath = location.root.standardizedFileURL.path
        var found: [(path: String, url: URL)] = []
        if let enumerator = FileManager.default.enumerator(at: location.root, includingPropertiesForKeys: keys) {
            for case let url as URL in enumerator {
                let name = url.lastPathComponent
                let values = try? url.resourceValues(forKeys: Set(keys))
                if values?.isDirectory == true {
                    if skippedFolders.contains(name) { enumerator.skipDescendants() }
                    continue
                }
                guard isWanted(name), (values?.fileSize ?? 0) <= maxFileBytes else { continue }
                let relative = String(url.standardizedFileURL.path.dropFirst(rootPath.count).drop { $0 == "/" })
                found.append((relative, url))
            }
        }
        // Bei sehr großen Projekten zählt, was der geöffneten Datei am nächsten liegt.
        let folders = location.path.split(separator: "/").dropLast()
        let nearness = Dictionary(found.map { file in
            (file.path, zip(folders, file.path.split(separator: "/")).prefix { $0 == $1 }.count)
        }, uniquingKeysWith: max)
        found.sort { (nearness[$0.path] ?? 0, $1.path) > (nearness[$1.path] ?? 0, $0.path) }

        var files: [String: String] = [:]
        var total = 0
        for file in found.prefix(maxFiles) where total < maxTotalBytes {
            guard let data = try? Data(contentsOf: file.url), !data.prefix(4000).contains(0) else { continue }
            total += data.count
            files[file.path] = String(decoding: data, as: UTF8.self).withPlainLineEndings
        }
        guard let data = try? JSONSerialization.data(withJSONObject: files) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
