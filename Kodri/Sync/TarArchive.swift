import Foundation

/// Liest und schreibt TAR-Archive (USTAR mit GNU-Langnamen). Damit lassen sich komplette Repositories
/// inklusive `.git` offline per AirDrop, Nachrichten oder USB-Stick weitergeben.
enum TarArchive {
    enum TarError: LocalizedError {
        case unsafePath(String)
        case corrupt
        var errorDescription: String? {
            switch self {
            case .unsafePath(let path): String(localized: "Ungültiger Pfad im Archiv: \(path)")
            case .corrupt: String(localized: "Das Archiv ist beschädigt oder kein TAR-Archiv.")
            }
        }
    }

    // MARK: Schreiben

    /// Packt den Ordner `directory` (inklusive versteckter Dateien) als `<Ordnername>/…` in `destination`.
    static func create(from directory: URL, to destination: URL, progress: ((Double) -> Void)? = nil) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        fm.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        let base = directory.lastPathComponent
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: keys, options: []) else {
            throw TarError.corrupt
        }
        let items = enumerator.compactMap { $0 as? URL }
        let rootPath = directory.standardizedFileURL.path
        try writeEntry(handle: handle, name: base + "/", type: "5", size: 0, mode: 0o755, date: Date(), link: nil)

        for (index, item) in items.enumerated() {
            let values = try item.resourceValues(forKeys: Set(keys))
            var relative = String(item.standardizedFileURL.path.dropFirst(rootPath.count))
            while relative.hasPrefix("/") { relative.removeFirst() }
            let name = base + "/" + relative
            let date = values.contentModificationDate ?? Date()
            if values.isSymbolicLink == true {
                let target = try fm.destinationOfSymbolicLink(atPath: item.path)
                try writeEntry(handle: handle, name: name, type: "2", size: 0, mode: 0o777, date: date, link: target)
            } else if values.isDirectory == true {
                try writeEntry(handle: handle, name: name + "/", type: "5", size: 0, mode: 0o755, date: date, link: nil)
            } else {
                let attributes = try? fm.attributesOfItem(atPath: item.path)
                let permissions = (attributes?[.posixPermissions] as? NSNumber)?.intValue ?? 0o644
                let size = values.fileSize ?? 0
                try writeEntry(handle: handle, name: name, type: "0", size: size, mode: permissions, date: date, link: nil)
                let input = try FileHandle(forReadingFrom: item)
                defer { try? input.close() }
                var written = 0
                while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
                    try handle.write(contentsOf: chunk)
                    written += chunk.count
                }
                guard written == size else { throw TarError.corrupt }
                let padding = (512 - size % 512) % 512
                if padding > 0 { try handle.write(contentsOf: Data(count: padding)) }
            }
            if index % 50 == 0 { progress?(Double(index) / Double(max(items.count, 1))) }
        }
        try handle.write(contentsOf: Data(count: 1024))
        progress?(1)
    }

    private static func writeEntry(handle: FileHandle, name: String, type: Character, size: Int, mode: Int,
                                   date: Date, link: String?) throws {
        var nameField = name
        var prefixField = ""
        let nameBytes = Array(name.utf8)
        if nameBytes.count > 100 {
            // USTAR: Pfad in Präfix (155) + Name (100) aufteilen, sonst GNU-Langname
            if let split = ustarSplit(name) {
                prefixField = split.prefix
                nameField = split.name
            } else {
                var longName = Data(name.utf8)
                longName.append(0)
                try handle.write(contentsOf: header(name: "././@LongLink", prefix: "", type: "L", size: longName.count,
                                                    mode: 0, date: date, link: nil))
                try handle.write(contentsOf: longName)
                let padding = (512 - longName.count % 512) % 512
                if padding > 0 { try handle.write(contentsOf: Data(count: padding)) }
                nameField = String(decoding: nameBytes.prefix(99), as: UTF8.self)
            }
        }
        if let link, link.utf8.count > 100 {
            var longLink = Data(link.utf8)
            longLink.append(0)
            try handle.write(contentsOf: header(name: "././@LongLink", prefix: "", type: "K", size: longLink.count,
                                                mode: 0, date: date, link: nil))
            try handle.write(contentsOf: longLink)
            let padding = (512 - longLink.count % 512) % 512
            if padding > 0 { try handle.write(contentsOf: Data(count: padding)) }
        }
        try handle.write(contentsOf: header(name: nameField, prefix: prefixField, type: type, size: size,
                                            mode: mode, date: date, link: link))
    }

    private static func ustarSplit(_ path: String) -> (prefix: String, name: String)? {
        let bytes = Array(path.utf8)
        guard bytes.count <= 255 else { return nil }
        for index in stride(from: min(bytes.count - 1, 155), to: 0, by: -1) where bytes[index] == UInt8(ascii: "/") {
            let prefix = bytes[..<index]
            let name = bytes[(index + 1)...]
            if prefix.count <= 155 && name.count <= 100 && !name.isEmpty {
                return (String(decoding: prefix, as: UTF8.self), String(decoding: name, as: UTF8.self))
            }
        }
        return nil
    }

    private static func header(name: String, prefix: String, type: Character, size: Int, mode: Int,
                               date: Date, link: String?) -> Data {
        var block = [UInt8](repeating: 0, count: 512)
        func put(_ text: String, at offset: Int, length: Int) {
            let bytes = Array(text.utf8.prefix(length))
            for (index, byte) in bytes.enumerated() { block[offset + index] = byte }
        }
        func octal(_ value: Int, length: Int) -> String {
            let digits = String(value, radix: 8)
            return String(repeating: "0", count: max(length - 1 - digits.count, 0)) + digits
        }
        put(name, at: 0, length: 100)
        put(octal(mode & 0o7777, length: 8), at: 100, length: 7)
        put(octal(501, length: 8), at: 108, length: 7)
        put(octal(20, length: 8), at: 116, length: 7)
        if size > 0o77777777777 {
            // Base-256 für Dateien über 8 GB
            block[124] = 0x80
            var value = size
            for index in stride(from: 135, through: 125, by: -1) {
                block[index] = UInt8(value & 0xff)
                value >>= 8
            }
        } else {
            put(octal(size, length: 12), at: 124, length: 11)
        }
        put(octal(Int(date.timeIntervalSince1970), length: 12), at: 136, length: 11)
        for index in 148..<156 { block[index] = 0x20 }
        block[156] = UInt8(String(type).utf8.first ?? 48)
        if let link { put(link, at: 157, length: 100) }
        put("ustar", at: 257, length: 6)
        put("00", at: 263, length: 2)
        put("mobile", at: 265, length: 32)
        put("staff", at: 297, length: 32)
        put(prefix, at: 345, length: 155)
        let checksum = block.reduce(0) { $0 + Int($1) }
        put(octal(checksum, length: 7), at: 148, length: 6)
        block[154] = 0
        block[155] = 0x20
        return Data(block)
    }

    // MARK: Lesen

    /// Entpackt `archive` nach `directory`. Gibt die Namen der obersten Einträge zurück.
    @discardableResult
    static func extract(_ archive: URL, to directory: URL) throws -> [String] {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let handle = try FileHandle(forReadingFrom: archive)
        defer { try? handle.close() }
        var topLevel: [String] = []
        var longName: String?
        var longLink: String?
        var paxPath: String?
        let root = directory.standardizedFileURL.path

        while true {
            guard let block = try handle.read(upToCount: 512), block.count == 512 else { break }
            if block.allSatisfy({ $0 == 0 }) { break }
            let bytes = [UInt8](block)
            guard verifyChecksum(bytes) else { throw TarError.corrupt }

            let type = Character(UnicodeScalar(bytes[156]))
            let size = parseSize(bytes)
            let dataBlocks = (size + 511) / 512 * 512

            func readData() throws -> Data {
                let data = try handle.read(upToCount: dataBlocks) ?? Data()
                guard data.count == dataBlocks else { throw TarError.corrupt }
                return data.prefix(size)
            }

            switch type {
            case "L":
                longName = String(decoding: try readData().prefix { $0 != 0 }, as: UTF8.self)
                continue
            case "K":
                longLink = String(decoding: try readData().prefix { $0 != 0 }, as: UTF8.self)
                continue
            case "x":
                paxPath = parsePax(try readData())["path"]
                continue
            case "g":
                _ = try readData()
                continue
            default:
                break
            }

            var name: String
            if let paxPath {
                name = paxPath
            } else if let longName {
                name = longName
            } else {
                let base = string(bytes, 0, 100)
                let prefix = string(bytes, 345, 155)
                name = prefix.isEmpty ? base : prefix + "/" + base
            }
            let link = longLink ?? string(bytes, 157, 100)
            longName = nil; longLink = nil; paxPath = nil

            while name.hasPrefix("./") { name.removeFirst(2) }
            guard !name.isEmpty else {
                if size > 0 { _ = try readData() }
                continue
            }
            // Schutz vor Pfaden außerhalb des Zielordners
            if name.hasPrefix("/") || name.split(separator: "/").contains("..") { throw TarError.unsafePath(name) }
            let target = directory.appendingPathComponent(name)
            guard target.standardizedFileURL.path.hasPrefix(root) else { throw TarError.unsafePath(name) }
            if let first = name.split(separator: "/").first.map({ String($0) }), !topLevel.contains(first) {
                topLevel.append(first)
            }
            let mode = Int(string(bytes, 100, 8).trimmingCharacters(in: .whitespaces), radix: 8) ?? 0o644

            switch type {
            case "5":
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
            case "2":
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if link.hasPrefix("/") || link.split(separator: "/").contains("..") && !isInside(link, relativeTo: target, root: root) {
                    continue
                }
                try? fm.removeItem(at: target)
                try fm.createSymbolicLink(atPath: target.path, withDestinationPath: link)
            case "0", "\0", "7":
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                fm.createFile(atPath: target.path, contents: nil, attributes: [.posixPermissions: mode & 0o777])
                let output = try FileHandle(forWritingTo: target)
                var remaining = size
                while remaining > 0 {
                    let chunk = try handle.read(upToCount: min(remaining, 1 << 20)) ?? Data()
                    guard !chunk.isEmpty else { try? output.close(); throw TarError.corrupt }
                    try output.write(contentsOf: chunk)
                    remaining -= chunk.count
                }
                try output.close()
                let padding = dataBlocks - size
                if padding > 0 { _ = try handle.read(upToCount: padding) }
            default:
                // Andere Typen (Geräte, Hardlinks, …) überspringen
                if size > 0 { _ = try readData() }
            }
        }
        return topLevel
    }

    private static func isInside(_ link: String, relativeTo file: URL, root: String) -> Bool {
        let resolved = file.deletingLastPathComponent().appendingPathComponent(link).standardizedFileURL.path
        return resolved.hasPrefix(root)
    }

    private static func string(_ bytes: [UInt8], _ offset: Int, _ length: Int) -> String {
        let slice = bytes[offset..<(offset + length)].prefix { $0 != 0 }
        return String(decoding: slice, as: UTF8.self)
    }

    private static func parseSize(_ bytes: [UInt8]) -> Int {
        if bytes[124] & 0x80 != 0 {
            var value = 0
            for index in 125..<136 { value = (value << 8) | Int(bytes[index]) }
            return value
        }
        let text = string(bytes, 124, 12).trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
        return Int(text, radix: 8) ?? 0
    }

    private static func verifyChecksum(_ bytes: [UInt8]) -> Bool {
        let stored = Int(string(bytes, 148, 8).trimmingCharacters(in: CharacterSet(charactersIn: " \0")), radix: 8)
        var sum = 0
        for (index, byte) in bytes.enumerated() {
            sum += (148..<156).contains(index) ? 0x20 : Int(byte)
        }
        return stored == nil || stored == sum
    }

    private static func parsePax(_ data: Data) -> [String: String] {
        var result: [String: String] = [:]
        for record in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            guard let space = record.firstIndex(of: " ") else { continue }
            let keyValue = record[record.index(after: space)...]
            guard let equals = keyValue.firstIndex(of: "=") else { continue }
            result[String(keyValue[..<equals])] = String(keyValue[keyValue.index(after: equals)...])
        }
        return result
    }
}
