import Foundation
import libgit2

/// Zeilenweiser Unterschied zweier Texte; unterschiedliche Zeilenenden zählen nicht.
struct LineChanges: Equatable, Sendable {
    /// Neue Zeilen, ab 1 gezählt.
    var addedLines: [Int] = []
    var removed = 0

    init() {}

    init(old: String, new: String) {
        GitRuntime.ensureInitialized()
        let before = Array((old.withPlainLineEndings + "\n").utf8), after = Array((new.withPlainLineEndings + "\n").utf8)
        var options = git_diff_options()
        git_diff_options_init(&options, UInt32(GIT_DIFF_OPTIONS_VERSION))
        options.context_lines = 0
        options.flags = UInt32(GIT_DIFF_FORCE_TEXT.rawValue)
        withUnsafeMutablePointer(to: &self) { result in
            _ = git_diff_buffers(before, before.count, nil, after, after.count, nil, &options, nil, nil, nil, { _, _, line, payload in
                guard let line = line?.pointee, let result = payload?.assumingMemoryBound(to: LineChanges.self) else { return 0 }
                switch UInt32(bitPattern: Int32(line.origin)) {
                case GIT_DIFF_LINE_ADDITION.rawValue: result.pointee.addedLines.append(Int(line.new_lineno))
                case GIT_DIFF_LINE_DELETION.rawValue: result.pointee.removed += 1
                default: break
                }
                return 0
            }, result)
        }
    }
}

extension String {
    /// Alle Zeilenenden als „\\n“ (Windows-Dateien nutzen „\\r\\n“).
    var withPlainLineEndings: String {
        guard utf8.contains(13) else { return self }
        return replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
}
