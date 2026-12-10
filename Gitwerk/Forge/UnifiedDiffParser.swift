import Foundation

/// Wandelt Unified-Diff-Text (z. B. von der GitHub-API) in `FileDiff`-Werte um.
enum UnifiedDiffParser {
    /// Kompletter Diff mit `diff --git`-Kopfzeilen.
    static func parse(_ text: String) -> [FileDiff] {
        var files: [FileDiff] = []
        var block: [String] = []
        func flush() {
            if !block.isEmpty, let file = parseFileBlock(block) { files.append(file) }
            block = []
        }
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("diff --git ") { flush() }
            block.append(line)
        }
        flush()
        return files
    }

    private static func parseFileBlock(_ lines: [String]) -> FileDiff? {
        guard let first = lines.first, first.hasPrefix("diff --git ") else { return nil }
        var oldPath = ""
        var newPath = ""
        var kind = ChangeKind.modified
        var isBinary = false
        var hunkStart = lines.count

        // Pfade aus „diff --git a/x b/y“ als Rückfall
        let header = first.dropFirst("diff --git ".count)
        if let range = header.range(of: " b/") {
            oldPath = String(header[..<range.lowerBound]).removingPrefix("a/")
            newPath = String(header[range.upperBound...])
        }
        for (index, line) in lines.enumerated().dropFirst() {
            if line.hasPrefix("@@") { hunkStart = index; break }
            if line.hasPrefix("new file mode") { kind = .added }
            else if line.hasPrefix("deleted file mode") { kind = .deleted }
            else if line.hasPrefix("rename from ") { oldPath = String(line.dropFirst("rename from ".count)); kind = .renamed }
            else if line.hasPrefix("rename to ") { newPath = String(line.dropFirst("rename to ".count)); kind = .renamed }
            else if line.hasPrefix("Binary files") || line.hasPrefix("GIT binary patch") { isBinary = true }
            else if line.hasPrefix("--- ") {
                let path = String(line.dropFirst(4))
                if path != "/dev/null" { oldPath = path.removingPrefix("a/") }
            } else if line.hasPrefix("+++ ") {
                let path = String(line.dropFirst(4))
                if path != "/dev/null" { newPath = path.removingPrefix("b/") }
            }
        }
        if kind == .added && oldPath.isEmpty { oldPath = newPath }
        if kind == .deleted && newPath.isEmpty { newPath = oldPath }
        let body = hunkStart < lines.count ? Array(lines[hunkStart...]) : []
        return makeFile(oldPath: oldPath, newPath: newPath, kind: kind, isBinary: isBinary, hunkLines: body)
    }

    /// Nur Hunks (z. B. GitLab liefert Pfade getrennt).
    static func makeFile(oldPath: String, newPath: String, kind: ChangeKind, isBinary: Bool, hunkText: String) -> FileDiff {
        makeFile(oldPath: oldPath, newPath: newPath, kind: kind, isBinary: isBinary,
                 hunkLines: hunkText.components(separatedBy: "\n"))
    }

    private static func makeFile(oldPath: String, newPath: String, kind: ChangeKind, isBinary: Bool,
                                 hunkLines: [String]) -> FileDiff {
        var hunks: [DiffHunk] = []
        var current: [DiffLine] = []
        var currentHeader = ""
        var oldStart = 0, oldCount = 0, newStart = 0, newCount = 0
        var oldLine = 0, newLine = 0
        var lineID = 0
        var additions = 0, deletions = 0
        var truncated = false

        func closeHunk() {
            guard !currentHeader.isEmpty else { return }
            hunks.append(DiffHunk(id: hunks.count, header: currentHeader, lines: current,
                                  oldStart: oldStart, oldLines: oldCount, newStart: newStart, newLines: newCount))
            current = []
            currentHeader = ""
        }

        var lines = hunkLines
        if lines.last == "" { lines.removeLast() }
        for line in lines {
            if lineID > 5000 { truncated = true; break }
            if line.hasPrefix("@@") {
                closeHunk()
                currentHeader = line
                let numbers = parseHunkHeader(line)
                oldStart = numbers.0; oldCount = numbers.1; newStart = numbers.2; newCount = numbers.3
                oldLine = oldStart
                newLine = newStart
                continue
            }
            guard !currentHeader.isEmpty else { continue }
            if line.hasPrefix("+") {
                current.append(DiffLine(id: lineID, kind: .addition, oldLineNumber: nil, newLineNumber: newLine,
                                        content: String(line.dropFirst())))
                newLine += 1; additions += 1
            } else if line.hasPrefix("-") {
                current.append(DiffLine(id: lineID, kind: .deletion, oldLineNumber: oldLine, newLineNumber: nil,
                                        content: String(line.dropFirst())))
                oldLine += 1; deletions += 1
            } else if line.hasPrefix("\\") {
                current.append(DiffLine(id: lineID, kind: .noNewline, oldLineNumber: nil, newLineNumber: nil,
                                        content: String(line.dropFirst(2))))
            } else {
                current.append(DiffLine(id: lineID, kind: .context, oldLineNumber: oldLine, newLineNumber: newLine,
                                        content: line.isEmpty ? "" : String(line.dropFirst())))
                oldLine += 1; newLine += 1
            }
            lineID += 1
        }
        closeHunk()
        return FileDiff(oldPath: oldPath, newPath: newPath, kind: kind, isBinary: isBinary, hunks: hunks,
                        additions: additions, deletions: deletions, isTruncated: truncated)
    }

    /// „@@ -12,7 +12,9 @@ …“ → (12, 7, 12, 9)
    static func parseHunkHeader(_ header: String) -> (Int, Int, Int, Int) {
        let parts = header.split(separator: " ")
        func range(_ part: Substring?) -> (Int, Int) {
            guard let part else { return (0, 0) }
            let numbers = part.dropFirst().split(separator: ",")
            let start = Int(numbers.first ?? "") ?? 0
            let count = numbers.count > 1 ? Int(numbers[1]) ?? 1 : 1
            return (start, count)
        }
        let old = range(parts.count > 1 ? parts[1] : nil)
        let new = range(parts.count > 2 ? parts[2] : nil)
        return (old.0, old.1, new.0, new.1)
    }
}

private extension String {
    func removingPrefix(_ prefix: String) -> String {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : self
    }
}
