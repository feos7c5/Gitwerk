import Foundation

/// Kleiner Helfer für JSON-Antworten ohne starre Codable-Modelle (die APIs unterscheiden sich stark).
struct JSONObject {
    let values: [String: Any]

    init(_ values: [String: Any]) { self.values = values }

    subscript(key: String) -> Any? {
        let value = values[key]
        return value is NSNull ? nil : value
    }

    func string(_ key: String) -> String { optionalString(key) ?? "" }
    func optionalString(_ key: String) -> String? { self[key] as? String }
    func int(_ key: String) -> Int { (self[key] as? NSNumber)?.intValue ?? 0 }
    func bool(_ key: String) -> Bool { (self[key] as? NSNumber)?.boolValue ?? false }
    func object(_ key: String) -> JSONObject {
        let dictionary: [String: Any]? = self[key] as? [String: Any]
        return JSONObject(dictionary ?? [:])
    }

    func array(_ key: String) -> [JSONObject] {
        let items: [[String: Any]]? = self[key] as? [[String: Any]]
        return (items ?? []).map(JSONObject.init)
    }
    func url(_ key: String) -> URL? { optionalString(key).flatMap(URL.init(string:)) }

    func date(_ key: String) -> Date? {
        guard let text = optionalString(key) else { return nil }
        return JSONObject.parseDate(text)
    }

    static func parseDate(_ text: String) -> Date? {
        (try? Date(text, strategy: fractional)) ?? (try? Date(text, strategy: .iso8601))
    }

    private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
}
