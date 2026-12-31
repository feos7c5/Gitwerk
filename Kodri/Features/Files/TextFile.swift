import Foundation

/// Text einer Datei mit gespeichertem Stand. Behält die Kodierung, damit Umlaute in alten Dateien heil bleiben.
struct TextFile {
    var text = ""
    private var saved = ""
    private var encoding = String.Encoding.utf8

    var isDirty: Bool { text != saved }

    /// Übernimmt den Inhalt; ungesicherte Änderungen haben Vorrang.
    mutating func read(_ data: Data) {
        guard !isDirty else { return }
        encoding = String(data: data, encoding: .utf8) == nil ? .isoLatin1 : .utf8
        text = String(data: data, encoding: encoding) ?? ""
        saved = text
    }

    /// Schreibt, falls sich etwas geändert hat. Passt ein neues Zeichen nicht in die alte Kodierung, wird es UTF-8.
    /// Liefert `true`, wenn geschrieben wurde.
    mutating func save(to url: URL) throws -> Bool {
        guard isDirty else { return false }
        if !text.canBeConverted(to: encoding) { encoding = .utf8 }
        try text.write(to: url, atomically: true, encoding: encoding)
        saved = text
        return true
    }
}
