import Foundation
import libgit2

/// Initialisiert libgit2 genau einmal pro Prozess.
enum GitRuntime {
    private static let initialized: Bool = {
        git_libgit2_init()
        GitLFS.registerFilter()
        SSHTransport.register()
        return true
    }()

    static func ensureInitialized() {
        _ = initialized
    }
}

/// Führt blockierende libgit2-Arbeit auf einer seriellen Hintergrund-Queue aus,
/// damit der Main-Thread frei bleibt und Zugriffe auf ein Repository nicht kollidieren.
final class GitWorker: @unchecked Sendable {
    private let queue: DispatchQueue

    init(label: String) {
        queue = DispatchQueue(label: "kodri.worker.\(label)", qos: .userInitiated)
    }

    func run<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

/// Stellt ein temporäres `git_strarray` für die Dauer von `body` bereit.
func withGitStrArray<R>(_ strings: [String], _ body: (inout git_strarray) throws -> R) rethrows -> R {
    var cStrings: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
    defer { cStrings.forEach { free($0) } }
    return try cStrings.withUnsafeMutableBufferPointer { buffer in
        var array = git_strarray(strings: buffer.baseAddress, count: strings.count)
        return try body(&array)
    }
}

/// Liest ein von libgit2 befülltes `git_strarray` und gibt es frei.
func consumeGitStrArray(_ array: inout git_strarray) -> [String] {
    defer { git_strarray_dispose(&array) }
    guard let strings = array.strings else { return [] }
    var result: [String] = []
    for index in 0..<array.count {
        if let value = strings[index] {
            result.append(String(cString: value))
        }
    }
    return result
}

extension git_oid {
    var hexString: String {
        var copy = self
        return String(cString: git_oid_tostr_s(&copy))
    }
}

func makeOID(_ hex: String) throws -> git_oid {
    var oid = git_oid()
    try gitCheck(git_oid_fromstrp(&oid, hex), "Commit-ID")
    return oid
}

func dateFrom(_ time: git_time) -> Date {
    Date(timeIntervalSince1970: TimeInterval(time.time))
}

extension UserDefaults {
    /// Schalter, die von Anfang an eingeschaltet sind.
    func isOn(_ key: String) -> Bool { object(forKey: key) == nil || bool(forKey: key) }
}
