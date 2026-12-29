import Foundation

/// Workflow von GitHub Actions oder Forgejo/Gitea Actions, der sich von Hand starten lässt.
struct WorkflowFile: Identifiable, Hashable, Sendable {
    struct Input: Identifiable, Hashable, Sendable {
        var id: String { name }
        let name: String
        var description = ""
        var isRequired = false
        var defaultValue = ""
        var type = "string"
        var options: [String] = []
    }

    var id: String { fileName }
    let fileName: String
    let name: String
    let inputs: [Input]

    /// `nil`, wenn es keinen `workflow_dispatch`-Auslöser gibt. Liest nur die wenigen nötigen Teile der YAML-Datei.
    init?(fileName: String, yaml: String) {
        struct Line {
            let indent: Int
            let text: String
        }
        let lines: [Line] = yaml.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").compactMap { raw in
            let text = raw.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, !text.hasPrefix("#") else { return nil }
            return Line(indent: raw.prefix { $0 == " " }.count, text: Self.withoutComment(text))
        }
        self.fileName = fileName
        name = lines.first { $0.indent == 0 && $0.text.hasPrefix("name:") }.map { Self.value($0.text) } ?? fileName

        guard let trigger = lines.firstIndex(where: { line in
            line.indent == 0 && ["on:", "\"on\":", "'on':"].contains(where: { line.text.hasPrefix($0) })
        }) else { return nil }
        let inline = Self.value(lines[trigger].text)
        if !inline.isEmpty {
            // on: workflow_dispatch  ·  on: [push, workflow_dispatch]
            let names = inline.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard names.contains("workflow_dispatch") else { return nil }
            inputs = []
            return
        }
        let block = lines[(trigger + 1)...].prefix { $0.indent > 0 || $0.text.hasPrefix("- ") }
        guard let dispatch = block.firstIndex(where: { $0.text == "- workflow_dispatch" || $0.text.hasPrefix("workflow_dispatch:") }) else { return nil }
        let own = block[(dispatch + 1)...].prefix { $0.indent > block[dispatch].indent }
        guard let head = own.firstIndex(where: { $0.text == "inputs:" }) else {
            inputs = []
            return
        }
        let fields = own[(head + 1)...].prefix { $0.indent > own[head].indent }
        var result: [Input] = []
        let level = fields.first?.indent ?? 0
        var inOptions = false
        for line in fields {
            if line.indent == level, line.text.hasSuffix(":") || line.text.contains(": ") {
                result.append(Input(name: Self.unquoted(String(line.text.prefix { $0 != ":" }))))
                inOptions = false
                continue
            }
            guard !result.isEmpty else { continue }
            let last = result.count - 1
            if inOptions, line.text.hasPrefix("- ") {
                result[last].options.append(Self.unquoted(String(line.text.dropFirst(2)).trimmingCharacters(in: .whitespaces)))
                continue
            }
            inOptions = false
            let value = Self.value(line.text)
            switch line.text.prefix(while: { $0 != ":" }) {
            case "description": result[last].description = value
            case "required": result[last].isRequired = value == "true"
            case "default": result[last].defaultValue = value
            case "type": result[last].type = value
            case "options":
                inOptions = value.isEmpty
                result[last].options = value.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")).split(separator: ",")
                    .map { Self.unquoted($0.trimmingCharacters(in: .whitespaces)) }
            default: break
            }
        }
        inputs = result
    }

    /// Text hinter dem ersten Doppelpunkt, ohne Anführungszeichen.
    private static func value(_ text: String) -> String {
        guard let colon = text.firstIndex(of: ":") else { return "" }
        return unquoted(text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces))
    }

    private static func unquoted(_ text: String) -> String {
        guard text.count >= 2, let first = text.first, first == text.last, first == "\"" || first == "'" else { return text }
        return String(text.dropFirst().dropLast())
    }

    private static func withoutComment(_ text: String) -> String {
        guard let range = text.range(of: " #"), !text.contains("\""), !text.contains("'") else { return text }
        return text[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
    }
}
