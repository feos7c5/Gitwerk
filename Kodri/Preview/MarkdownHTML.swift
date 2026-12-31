import Foundation

/// Wandelt Markdown (CommonMark-Grundlagen + GitHub-Tabellen, Aufgabenlisten und Mermaid) in HTML um.
enum MarkdownHTML {
    static func page(title: String, markdown: String, liveReload: Bool) -> String {
        let body = render(markdown)
        let usesMermaid = body.contains("class=\"mermaid\"")
        return """
        <!doctype html>
        <html lang="\(Bundle.main.preferredLocalizations.first ?? "en")"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(title))</title>
        <style>\(css)</style>
        </head><body><article>
        \(body)
        </article>
        \(usesMermaid ? mermaidScript : "")
        \(liveReload ? WebPreviewServer.reloadScript : "")
        </body></html>
        """
    }

    static func render(_ markdown: String) -> String {
        var html = ""
        var lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")[...]
        var paragraph: [String] = []

        func flushParagraph() {
            if !paragraph.isEmpty {
                html += "<p>" + inline(paragraph.joined(separator: " ")) + "</p>\n"
                paragraph = []
            }
        }

        while let line = lines.first {
            lines = lines.dropFirst()
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Codeblöcke
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushParagraph()
                let fence = String(trimmed.prefix(3))
                let language = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                while let next = lines.first {
                    lines = lines.dropFirst()
                    if next.trimmingCharacters(in: .whitespaces).hasPrefix(fence) { break }
                    code.append(next)
                }
                let content = escape(code.joined(separator: "\n"))
                if language == "mermaid" {
                    html += "<pre class=\"mermaid\">\(content)</pre>\n"
                } else {
                    let cls = language.isEmpty ? "" : " class=\"language-\(escape(language))\""
                    html += "<pre><code\(cls)>\(content)</code></pre>\n"
                }
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            // Überschriften
            if trimmed.hasPrefix("#") {
                let level = trimmed.prefix { $0 == "#" }.count
                if level <= 6, trimmed.dropFirst(level).first == " " {
                    flushParagraph()
                    let text = trimmed.dropFirst(level).trimmingCharacters(in: CharacterSet(charactersIn: " #"))
                    html += "<h\(level) id=\"\(slug(text))\">\(inline(text))</h\(level)>\n"
                    continue
                }
            }

            // Setext-Überschriften
            if !paragraph.isEmpty, !trimmed.isEmpty, trimmed.allSatisfy({ $0 == "=" }) || trimmed.allSatisfy({ $0 == "-" }) && trimmed.count >= 2 {
                let level = trimmed.first == "=" ? 1 : 2
                let text = paragraph.joined(separator: " ")
                paragraph = []
                html += "<h\(level) id=\"\(slug(text))\">\(inline(text))</h\(level)>\n"
                continue
            }

            // Trennlinie
            if ["---", "***", "___"].contains(trimmed.replacingOccurrences(of: " ", with: "")) {
                flushParagraph()
                html += "<hr>\n"
                continue
            }

            // Zitate
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quote = [String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)]
                while let next = lines.first, next.trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    lines = lines.dropFirst()
                    quote.append(String(next.trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(in: .whitespaces))
                }
                html += "<blockquote>" + render(quote.joined(separator: "\n")) + "</blockquote>\n"
                continue
            }

            // Tabellen
            if trimmed.hasPrefix("|"), let separator = lines.first, isTableSeparator(separator) {
                flushParagraph()
                lines = lines.dropFirst()
                let headerCells: [String] = cells(trimmed).map { (cell: String) -> String in "<th>" + inline(cell) + "</th>" }
                let headerRow: String = headerCells.joined()
                html += "<table><thead><tr>" + headerRow + "</tr></thead><tbody>\n"
                while let row = lines.first, row.trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    lines = lines.dropFirst()
                    let rowCells: [String] = cells(row).map { (cell: String) -> String in "<td>" + inline(cell) + "</td>" }
                    let rowHTML: String = rowCells.joined()
                    html += "<tr>" + rowHTML + "</tr>\n"
                }
                html += "</tbody></table>\n"
                continue
            }

            // Listen
            if let item = listItem(line) {
                flushParagraph()
                let ordered = item.ordered
                html += ordered ? "<ol>\n" : "<ul>\n"
                var current: ListItem? = item
                var pending: [String] = []
                func closeItem(_ text: String, _ extra: [String]) {
                    var content = inline(text)
                    if text.hasPrefix("[ ] ") {
                        content = "<input type=\"checkbox\" disabled> " + inline(String(text.dropFirst(4)))
                    } else if text.lowercased().hasPrefix("[x] ") {
                        content = "<input type=\"checkbox\" checked disabled> " + inline(String(text.dropFirst(4)))
                    }
                    if !extra.isEmpty { content += render(extra.joined(separator: "\n")) }
                    html += "<li>\(content)</li>\n"
                }
                while let active = current {
                    pending = []
                    current = nil
                    while let next = lines.first {
                        if let nextItem = listItem(next), nextItem.indent <= active.indent, nextItem.ordered == ordered {
                            lines = lines.dropFirst()
                            current = nextItem
                            break
                        }
                        let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                        let indent = next.prefix { $0 == " " }.count
                        if nextTrimmed.isEmpty {
                            if let after = lines.dropFirst().first, listItem(after) != nil || after.prefix(while: { $0 == " " }).count > active.indent {
                                lines = lines.dropFirst()
                                continue
                            }
                            break
                        }
                        if indent > active.indent || (listItem(next) == nil && !pending.isEmpty && indent > 0) {
                            lines = lines.dropFirst()
                            pending.append(String(next.dropFirst(min(indent, active.indent + 2))))
                        } else if listItem(next) == nil && indent == 0 && !nextTrimmed.hasPrefix("#") && pending.isEmpty {
                            // Fortsetzungszeile ohne Einrückung („lazy continuation“)
                            lines = lines.dropFirst()
                            pending.append(nextTrimmed)
                        } else {
                            break
                        }
                    }
                    // Fortsetzungszeilen ohne Unterliste gehören zum Text
                    if !pending.isEmpty, pending.allSatisfy({ listItem($0) == nil && !$0.hasPrefix("```") }) {
                        closeItem(active.text + " " + pending.joined(separator: " "), [])
                    } else {
                        closeItem(active.text, pending)
                    }
                }
                html += ordered ? "</ol>\n" : "</ul>\n"
                continue
            }

            // Rohes HTML durchreichen
            if trimmed.hasPrefix("<") && trimmed.hasSuffix(">") && paragraph.isEmpty {
                html += line + "\n"
                continue
            }

            paragraph.append(trimmed)
        }
        flushParagraph()
        return html
    }

    // MARK: Listen & Tabellen

    private struct ListItem {
        let indent: Int
        let ordered: Bool
        let text: String
    }

    private static func listItem(_ line: String) -> ListItem? {
        let indent = line.prefix { $0 == " " }.count
        let rest = line.dropFirst(indent)
        if let first = rest.first, "-*+".contains(first), rest.dropFirst().first == " " {
            return ListItem(indent: indent, ordered: false, text: String(rest.dropFirst(2)))
        }
        let digits = rest.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count < 10 {
            let after = rest.dropFirst(digits.count)
            if let marker = after.first, marker == "." || marker == ")", after.dropFirst().first == " " {
                return ListItem(indent: indent, ordered: true, text: String(after.dropFirst(2)))
            }
        }
        return nil
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-"), trimmed.hasPrefix("|") || trimmed.contains("|") else { return false }
        return trimmed.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    // MARK: Inline

    static func inline(_ text: String) -> String {
        var output = ""
        var index = text.startIndex
        var buffer = ""

        func flush() {
            output += emphasis(escape(buffer))
            buffer = ""
        }

        while index < text.endIndex {
            let character = text[index]
            // Inline-Code
            if character == "`" {
                let ticks = text[index...].prefix { $0 == "`" }
                let afterTicks = text.index(index, offsetBy: ticks.count)
                if let close = text[afterTicks...].range(of: String(ticks)) {
                    flush()
                    output += "<code>" + escape(String(text[afterTicks..<close.lowerBound])) + "</code>"
                    index = close.upperBound
                    continue
                }
            }
            // Bilder und Links
            if character == "!" || character == "[" {
                let isImage = character == "!"
                let labelStart = isImage ? text.index(after: index) : index
                if labelStart < text.endIndex, text[labelStart] == "[",
                   let labelEnd = text[labelStart...].firstIndex(of: "]"),
                   text.index(after: labelEnd) < text.endIndex, text[text.index(after: labelEnd)] == "(",
                   let urlEnd = text[labelEnd...].firstIndex(of: ")") {
                    flush()
                    let label = String(text[text.index(after: labelStart)..<labelEnd])
                    var target = String(text[text.index(labelEnd, offsetBy: 2)..<urlEnd])
                    var title = ""
                    if let space = target.firstIndex(of: " ") {
                        title = String(target[space...]).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                        target = String(target[..<space])
                    }
                    let safeTarget = target.lowercased().hasPrefix("javascript:") ? "#" : escape(target)
                    let titleAttribute = title.isEmpty ? "" : " title=\"\(escape(title))\""
                    if isImage {
                        output += "<img src=\"\(safeTarget)\" alt=\"\(escape(label))\"\(titleAttribute)>"
                    } else {
                        output += "<a href=\"\(safeTarget)\"\(titleAttribute)>\(inline(label))</a>"
                    }
                    index = text.index(after: urlEnd)
                    continue
                }
            }
            // Automatische Links
            if character == "h", text[index...].hasPrefix("https://") || text[index...].hasPrefix("http://") {
                let url = text[index...].prefix { !$0.isWhitespace && $0 != ")" && $0 != "<" }
                flush()
                output += "<a href=\"\(escape(String(url)))\">\(escape(String(url)))</a>"
                index = text.index(index, offsetBy: url.count)
                continue
            }
            buffer.append(character)
            index = text.index(after: index)
        }
        flush()
        return output
    }

    /// Fett, kursiv und durchgestrichen (auf bereits escaptem Text).
    private static func emphasis(_ text: String) -> String {
        var result = text
        let patterns: [(String, String)] = [
            (#"\*\*(.+?)\*\*"#, "<strong>$1</strong>"),
            (#"__(.+?)__"#, "<strong>$1</strong>"),
            (#"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])"#, "<em>$1</em>"),
            (#"(?<![\w_])_(?!\s)(.+?)(?<!\s)_(?![\w_])"#, "<em>$1</em>"),
            (#"~~(.+?)~~"#, "<del>$1</del>"),
        ]
        for (pattern, template) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            result = regex.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result),
                                                    withTemplate: template)
        }
        return result
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func slug(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
    }

    // MARK: Stil & Skripte

    static let css = """
    :root { color-scheme: light dark; --fg: #1f2328; --muted: #59636e; --border: #d1d9e0; --code: #f6f8fa; --accent: #0969da; }
    @media (prefers-color-scheme: dark) { :root { --fg: #e6edf3; --muted: #9198a1; --border: #3d444d; --code: #151b23; --accent: #4493f8; } }
    body { font: 17px/1.6 -apple-system, system-ui, sans-serif; color: var(--fg); margin: 0; padding: 20px; }
    article { max-width: 860px; margin: 0 auto; }
    h1, h2 { border-bottom: 1px solid var(--border); padding-bottom: .3em; }
    a { color: var(--accent); }
    code { font: 85% ui-monospace, Menlo, monospace; background: var(--code); padding: .2em .4em; border-radius: 6px; }
    pre { background: var(--code); padding: 14px; border-radius: 10px; overflow-x: auto; }
    pre code { background: none; padding: 0; }
    blockquote { margin: 0; padding: 0 1em; color: var(--muted); border-left: .25em solid var(--border); }
    table { border-collapse: collapse; display: block; overflow-x: auto; }
    th, td { border: 1px solid var(--border); padding: 6px 13px; }
    img { max-width: 100%; }
    hr { border: 0; border-top: 1px solid var(--border); }
    li > input { margin-right: .4em; }
    pre.mermaid { background: none; text-align: center; }
    """

    static let mermaidScript = """
    <script type="module">
    import mermaid from 'https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.esm.min.mjs';
    mermaid.initialize({ startOnLoad: true, theme: matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'default' });
    </script>
    """
}
