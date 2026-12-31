import UIKit

/// Schnelles, regelbasiertes Syntax-Highlighting für gängige Sprachen.
struct SyntaxLanguage {
    let name: String
    let keywords: [String]
    let lineComment: String?
    let blockComment: (start: String, end: String)?
    let stringDelimiters: [Character]
    var highlightsTypes = true
    var extraPatterns: [(String, UIColor)] = []

    // MARK: Sprachen

    static func detect(fileName: String) -> SyntaxLanguage? {
        let lower = fileName.lowercased()
        if lower == "dockerfile" { return .shell }
        if lower == "makefile" { return .shell }
        switch (lower as NSString).pathExtension {
        case "swift": return .swift
        case "js", "mjs", "cjs", "jsx", "ts", "tsx": return .javascript
        case "py": return .python
        case "rb": return .ruby
        case "go": return .go
        case "rs": return .rust
        case "c", "h", "m", "mm", "cpp", "hpp", "cc", "cs", "java", "kt", "kts", "dart", "scala", "php": return .cLike
        case "sh", "bash", "zsh", "fish", "env": return .shell
        case "json": return .json
        case "yml", "yaml", "toml", "ini", "cfg", "conf", "properties": return .yaml
        case "html", "htm", "xml", "plist", "svg", "vue": return .markup
        case "css", "scss", "less": return .css
        case "md", "markdown": return .markdown
        case "sql": return .sql
        case "lua": return .lua
        default: return nil
        }
    }

    static let swift = SyntaxLanguage(
        name: "Swift",
        keywords: ["import", "let", "var", "func", "class", "struct", "enum", "protocol", "extension", "return", "if", "else",
                   "guard", "switch", "case", "default", "for", "while", "repeat", "in", "do", "try", "catch", "throw",
                   "throws", "async", "await", "self", "Self", "super", "init", "deinit", "nil", "true", "false", "public",
                   "private", "fileprivate", "internal", "open", "static", "final", "override", "mutating", "where",
                   "some", "any", "inout", "typealias", "associatedtype", "defer", "break", "continue", "is", "as",
                   "weak", "unowned", "lazy", "get", "set", "willSet", "didSet", "actor", "nonisolated", "consuming"],
        lineComment: "//", blockComment: ("/*", "*/"), stringDelimiters: ["\""],
        extraPatterns: [("@\\w+", .systemPurple), ("#\\w+", .systemPink)])

    static let javascript = SyntaxLanguage(
        name: "JavaScript",
        keywords: ["const", "let", "var", "function", "return", "if", "else", "for", "while", "do", "switch", "case",
                   "default", "break", "continue", "new", "class", "extends", "super", "this", "import", "export",
                   "from", "as", "async", "await", "try", "catch", "finally", "throw", "typeof", "instanceof", "in",
                   "of", "null", "undefined", "true", "false", "interface", "type", "enum", "implements", "public",
                   "private", "protected", "readonly", "static", "yield", "void", "delete"],
        lineComment: "//", blockComment: ("/*", "*/"), stringDelimiters: ["\"", "'", "`"])

    static let python = SyntaxLanguage(
        name: "Python",
        keywords: ["def", "class", "return", "if", "elif", "else", "for", "while", "in", "not", "and", "or", "is",
                   "import", "from", "as", "try", "except", "finally", "raise", "with", "yield", "lambda", "pass",
                   "break", "continue", "global", "nonlocal", "None", "True", "False", "async", "await", "self", "del"],
        lineComment: "#", blockComment: nil, stringDelimiters: ["\"", "'"],
        extraPatterns: [("@\\w+", .systemPurple)])

    static let ruby = SyntaxLanguage(
        name: "Ruby",
        keywords: ["def", "class", "module", "end", "if", "elsif", "else", "unless", "while", "until", "for", "in", "do",
                   "return", "yield", "begin", "rescue", "ensure", "raise", "nil", "true", "false", "self", "require",
                   "attr_accessor", "attr_reader", "then", "case", "when", "and", "or", "not"],
        lineComment: "#", blockComment: nil, stringDelimiters: ["\"", "'"])

    static let go = SyntaxLanguage(
        name: "Go",
        keywords: ["package", "import", "func", "return", "if", "else", "for", "range", "switch", "case", "default",
                   "break", "continue", "go", "defer", "chan", "select", "struct", "interface", "map", "type", "var",
                   "const", "nil", "true", "false", "fallthrough", "goto"],
        lineComment: "//", blockComment: ("/*", "*/"), stringDelimiters: ["\"", "`", "'"])

    static let rust = SyntaxLanguage(
        name: "Rust",
        keywords: ["fn", "let", "mut", "pub", "struct", "enum", "impl", "trait", "use", "mod", "crate", "self", "Self",
                   "super", "return", "if", "else", "match", "for", "while", "loop", "in", "break", "continue", "as",
                   "ref", "move", "async", "await", "dyn", "where", "type", "const", "static", "unsafe", "true", "false"],
        lineComment: "//", blockComment: ("/*", "*/"), stringDelimiters: ["\""],
        extraPatterns: [("#!?\\[[^\\]]*\\]", .systemPurple), ("\\w+!", .systemPink)])

    static let cLike = SyntaxLanguage(
        name: String(localized: "C-Familie"),
        keywords: ["int", "char", "float", "double", "long", "short", "unsigned", "signed", "void", "bool", "auto",
                   "const", "static", "struct", "union", "enum", "typedef", "return", "if", "else", "for", "while", "do",
                   "switch", "case", "default", "break", "continue", "goto", "sizeof", "class", "public", "private",
                   "protected", "virtual", "override", "new", "delete", "this", "namespace", "using", "template",
                   "typename", "try", "catch", "throw", "true", "false", "null", "nullptr", "NULL", "import", "package",
                   "extends", "implements", "interface", "final", "abstract", "fun", "val", "var", "string", "object",
                   "function", "echo", "self", "nil", "YES", "NO", "id", "instancetype"],
        lineComment: "//", blockComment: ("/*", "*/"), stringDelimiters: ["\"", "'"],
        extraPatterns: [("^\\s*#\\s*\\w+", .systemPink), ("@\\w+", .systemPurple)])

    static let shell = SyntaxLanguage(
        name: "Shell",
        keywords: ["if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case", "esac", "in",
                   "function", "return", "export", "local", "readonly", "echo", "exit", "source", "set", "unset",
                   "FROM", "RUN", "COPY", "ADD", "CMD", "ENTRYPOINT", "ENV", "ARG", "WORKDIR", "EXPOSE", "USER", "VOLUME"],
        lineComment: "#", blockComment: nil, stringDelimiters: ["\"", "'"], highlightsTypes: false,
        extraPatterns: [("\\$\\{?\\w+\\}?", .systemTeal)])

    static let json = SyntaxLanguage(
        name: "JSON", keywords: ["true", "false", "null"], lineComment: nil, blockComment: nil,
        stringDelimiters: ["\""], highlightsTypes: false,
        extraPatterns: [("\"[^\"\\n]*\"(?=\\s*:)", .systemBlue)])

    static let yaml = SyntaxLanguage(
        name: "YAML/TOML", keywords: ["true", "false", "null", "yes", "no", "on", "off"], lineComment: "#",
        blockComment: nil, stringDelimiters: ["\"", "'"], highlightsTypes: false,
        extraPatterns: [("^\\s*[\\w\\-\\.]+(?=\\s*[:=])", .systemBlue), ("^\\s*\\[[^\\]]+\\]", .systemPurple)])

    static let markup = SyntaxLanguage(
        name: "HTML/XML", keywords: [], lineComment: nil, blockComment: ("<!--", "-->"), stringDelimiters: ["\""],
        highlightsTypes: false,
        extraPatterns: [("</?[\\w:\\-]+", .systemPink), ("\\s[\\w:\\-]+(?==)", .systemOrange), ("/?>", .systemPink)])

    static let css = SyntaxLanguage(
        name: "CSS", keywords: ["important", "media", "import", "keyframes"], lineComment: nil,
        blockComment: ("/*", "*/"), stringDelimiters: ["\"", "'"], highlightsTypes: false,
        extraPatterns: [("[\\w\\-]+(?=\\s*:)", .systemBlue), ("#[0-9a-fA-F]{3,8}\\b", .systemOrange), ("[.#][\\w\\-]+(?=[^{}]*\\{)", .systemPurple)])

    static let markdown = SyntaxLanguage(
        name: "Markdown", keywords: [], lineComment: nil, blockComment: nil, stringDelimiters: [],
        highlightsTypes: false,
        extraPatterns: [("^#{1,6} .*$", .systemBlue), ("`[^`\\n]+`", .systemPink), ("\\*\\*[^*\\n]+\\*\\*", .systemOrange),
                        ("^\\s*[-*+] ", .systemPurple), ("\\[[^\\]\\n]+\\]\\([^)\\n]+\\)", .systemTeal), ("^```.*$", .systemGray)])

    static let sql = SyntaxLanguage(
        name: "SQL",
        keywords: ["select", "from", "where", "insert", "into", "values", "update", "set", "delete", "create", "table",
                   "drop", "alter", "index", "join", "left", "right", "inner", "outer", "on", "and", "or", "not", "null",
                   "as", "order", "by", "group", "having", "limit", "primary", "key", "foreign", "references", "SELECT",
                   "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE", "CREATE", "TABLE", "JOIN",
                   "AND", "OR", "NOT", "NULL", "AS", "ORDER", "BY", "GROUP", "LIMIT", "PRIMARY", "KEY"],
        lineComment: "--", blockComment: ("/*", "*/"), stringDelimiters: ["'", "\""], highlightsTypes: false)

    static let lua = SyntaxLanguage(
        name: "Lua",
        keywords: ["local", "function", "end", "if", "then", "else", "elseif", "for", "while", "do", "repeat", "until",
                   "return", "break", "in", "and", "or", "not", "nil", "true", "false"],
        lineComment: "--", blockComment: nil, stringDelimiters: ["\"", "'"])
}

final class SyntaxHighlighter {
    private struct Rule {
        let regex: NSRegularExpression
        let color: UIColor
    }

    private let rules: [Rule]
    private let lateRules: [Rule]

    init(language: SyntaxLanguage) {
        var rules: [Rule] = []
        func add(_ pattern: String, _ color: UIColor, options: NSRegularExpression.Options = [.anchorsMatchLines]) {
            if let regex = try? NSRegularExpression(pattern: pattern, options: options) {
                rules.append(Rule(regex: regex, color: color))
            }
        }
        add("\\b(0x[0-9a-fA-F]+|\\d+(\\.\\d+)?)\\b", .systemOrange)
        if language.highlightsTypes {
            add("\\b[A-Z][A-Za-z0-9_]*\\b", .systemTeal)
        }
        if !language.keywords.isEmpty {
            let words = language.keywords.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
            add("\\b(\(words))\\b", .systemPink)
        }
        for (pattern, color) in language.extraPatterns {
            add(pattern, color)
        }

        var late: [Rule] = []
        func addLate(_ pattern: String, _ color: UIColor, options: NSRegularExpression.Options = [.anchorsMatchLines]) {
            if let regex = try? NSRegularExpression(pattern: pattern, options: options) {
                late.append(Rule(regex: regex, color: color))
            }
        }
        for delimiter in language.stringDelimiters {
            let d = NSRegularExpression.escapedPattern(for: String(delimiter))
            if delimiter == "`" {
                addLate("\(d)(?:\\\\.|[^\(d)\\\\])*\(d)", .systemRed, options: [])
            } else {
                addLate("\(d)(?:\\\\.|[^\(d)\\\\\\n])*\(d)", .systemRed)
            }
        }
        if let line = language.lineComment {
            addLate("\(NSRegularExpression.escapedPattern(for: line)).*$", .systemGreen)
        }
        if let block = language.blockComment {
            addLate("\(NSRegularExpression.escapedPattern(for: block.start))[\\s\\S]*?\(NSRegularExpression.escapedPattern(for: block.end))",
                    .systemGreen, options: [])
        }
        self.rules = rules
        self.lateRules = late
    }

    /// Färbt den gesamten Text neu ein (nur Attribute, der Text bleibt unverändert).
    func highlight(_ storage: NSTextStorage, font: UIFont) {
        let range = NSRange(location: 0, length: storage.length)
        let text = storage.string
        storage.beginEditing()
        storage.setAttributes([.font: font, .foregroundColor: UIColor.label], range: range)
        for rule in rules + lateRules {
            rule.regex.enumerateMatches(in: text, range: range) { match, _, _ in
                if let match { storage.addAttribute(.foregroundColor, value: rule.color, range: match.range) }
            }
        }
        storage.endEditing()
    }
}
