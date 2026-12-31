import Foundation
import libgit2
import NIOCore
import NIOPosix
import NIOSSH

enum SSHTransportError: LocalizedError {
    case noKey
    case authenticationFailed(String)
    case hostKeyMismatch(String)
    case timeout
    case remote(String)
    case connection(String)
    case invalidURL(String)

    var errorDescription: String? {
        switch self {
        case .noKey:
            String(localized: "Für diese git@-Adresse fehlt ein SSH-Schlüssel. Einfacher: Konto unter Einstellungen → Konten verbinden – dann lädt Kodri über HTTPS. Alternativ einen SSH-Schlüssel erzeugen und beim Server hinterlegen.")
        case .authenticationFailed(let host):
            String(localized: "SSH-Anmeldung bei \(host) abgelehnt. Ist der öffentliche Schlüssel beim Server hinterlegt?")
        case .hostKeyMismatch(let host):
            String(localized: "Der Host-Schlüssel von \(host) hat sich geändert. Falls das erwartet ist, den Eintrag unter Einstellungen → Konten → SSH-Schlüssel → Bekannte Hosts löschen.")
        case .timeout:
            String(localized: "Zeitüberschreitung bei der SSH-Verbindung.")
        case .remote(let message):
            message.isEmpty ? String(localized: "Der Server hat die Anfrage abgelehnt.") : message.trimmingCharacters(in: .whitespacesAndNewlines)
        case .connection(let message):
            String(localized: "SSH-Verbindung fehlgeschlagen: \(message)")
        case .invalidURL(let url):
            String(localized: "Ungültige SSH-Adresse: \(url)")
        }
    }
}

/// Puffer zwischen dem Netzwerk-Thread und libgit2. Ist er voll, wartet das Netzwerk, damit große Klone nicht den Speicher füllen.
final class SSHInboundBuffer: @unchecked Sendable {
    private static let capacity = 32 * 1024 * 1024

    private let condition = NSCondition()
    private var data = Data()
    private var reachedEnd = false
    private var isClosed = false
    private var failure: Error?
    private var stderr = ""
    private var exitStatus: Int?

    private func change(_ work: () -> Void) {
        condition.lock()
        work()
        condition.broadcast()
        condition.unlock()
    }

    func append(_ bytes: [UInt8]) {
        change {
            while data.count > Self.capacity && !isClosed { condition.wait() }
            data.append(contentsOf: bytes)
        }
    }

    func appendStderr(_ text: String) { change { stderr += text } }

    func setExitStatus(_ code: Int) { change { exitStatus = code } }

    /// Der Server schickt nichts mehr; der Rückgabewert kann noch folgen.
    func finish() { change { reachedEnd = true } }

    /// Warum die Verbindung zu Ende ging.
    var error: Error? {
        condition.lock()
        defer { condition.unlock() }
        return failure
    }

    func close(_ error: Error? = nil) {
        change {
            failure = failure ?? error
            isClosed = true
        }
    }

    /// Liest blockierend bis zu `maxLength` Bytes. 0 bedeutet Ende des Datenstroms.
    func read(into pointer: UnsafeMutableRawPointer, maxLength: Int, timeout: TimeInterval = 120) throws -> Int {
        condition.lock()
        defer { condition.unlock() }
        let deadline = Date().addingTimeInterval(timeout)
        while data.isEmpty && !reachedEnd && !isClosed {
            if !condition.wait(until: deadline) { throw SSHTransportError.timeout }
        }
        if !data.isEmpty {
            let count = min(maxLength, data.count)
            data.copyBytes(to: pointer.assumingMemoryBound(to: UInt8.self), count: count)
            data = count == data.count ? Data() : data.dropFirst(count)
            condition.broadcast()
            return count
        }
        let grace = Date().addingTimeInterval(3)
        while exitStatus == nil && !isClosed {
            if !condition.wait(until: grace) { break }
        }
        if let exitStatus, exitStatus != 0 { throw SSHTransportError.remote(stderr) }
        if let failure { throw failure }
        return 0
    }
}

private final class GitExecHandler: ChannelInboundHandler {
    typealias InboundIn = SSHChannelData

    let buffer: SSHInboundBuffer

    init(buffer: SSHInboundBuffer) { self.buffer = buffer }

    func handlerAdded(context: ChannelHandlerContext) {
        _ = context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true)
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let message = unwrapInboundIn(data)
        guard case .byteBuffer(var bytes) = message.data else { return }
        let readable = bytes.readBytes(length: bytes.readableBytes) ?? []
        if message.type == .channel {
            buffer.append(readable)
        } else if message.type == .stdErr {
            buffer.appendStderr(String(decoding: readable, as: UTF8.self))
        }
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let status = event as? SSHChannelRequestEvent.ExitStatus {
            buffer.setExitStatus(status.exitStatus)
        } else if let channelEvent = event as? ChannelEvent, channelEvent == .inputClosed {
            buffer.finish()
        } else {
            context.fireUserInboundEventTriggered(event)
        }
    }

    func channelInactive(context: ChannelHandlerContext) {
        buffer.close()
        context.fireChannelInactive()
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        buffer.close(error)
        context.close(promise: nil)
    }
}

private final class ConnectionErrorHandler: ChannelInboundHandler {
    typealias InboundIn = Any
    let buffer: SSHInboundBuffer
    init(buffer: SSHInboundBuffer) { self.buffer = buffer }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        buffer.close(error)
        context.close(promise: nil)
    }
}

private final class KeyAuthenticator: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private let user: String
    private var pending: [NIOSSHPrivateKey]
    private let onRejected: () -> Void

    init(user: String, keys: [NIOSSHPrivateKey], onRejected: @escaping () -> Void) {
        self.user = user
        self.pending = keys
        self.onRejected = onRejected
    }

    /// Bietet alle gespeicherten Schlüssel nacheinander an. Danach bliebe die Verbindung ohne Antwort offen, `onRejected` schließt sie.
    func nextAuthenticationType(availableMethods: NIOSSHAvailableUserAuthenticationMethods,
                                nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>) {
        if availableMethods.contains(.publicKey), !pending.isEmpty {
            let key = pending.removeFirst()
            nextChallengePromise.succeed(NIOSSHUserAuthenticationOffer(
                username: user, serviceName: "", offer: .privateKey(.init(privateKey: key))))
        } else {
            nextChallengePromise.succeed(nil)
            onRejected()
        }
    }
}

private final class HostKeyValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let hostID: String

    init(hostID: String) { self.hostID = hostID }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let presented = String(openSSHPublicKey: hostKey)
        if let known = KnownHosts.hostKey(for: hostID) {
            if known == presented {
                validationCompletePromise.succeed()
            } else {
                validationCompletePromise.fail(SSHTransportError.hostKeyMismatch(hostID))
            }
        } else {
            KnownHosts.trust(host: hostID, key: presented)
            validationCompletePromise.succeed()
        }
    }
}

/// Eine SSH-Verbindung, die genau einen Befehl (git-upload-pack / git-receive-pack) ausführt.
final class SSHGitConnection: @unchecked Sendable {
    private static let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)

    let buffer = SSHInboundBuffer()
    private var parent: Channel?
    private var child: Channel?

    func connect(url: SSHURL, command: String) throws {
        let keys = SSHKeyStore.all().compactMap { try? $0.nioPrivateKey() }
        guard !keys.isEmpty else { throw SSHTransportError.noKey }
        let validator = HostKeyValidator(hostID: url.hostID)
        let buffer = self.buffer

        let bootstrap = ClientBootstrap(group: Self.group)
            .connectTimeout(.seconds(20))
            .channelInitializer { channel in
                let authenticator = KeyAuthenticator(user: url.user ?? "git", keys: keys) {
                    buffer.close(SSHTransportError.authenticationFailed(url.host))
                    channel.close(promise: nil)
                }
                return channel.eventLoop.makeCompletedFuture {
                    let handler = NIOSSHHandler(
                        role: .client(.init(userAuthDelegate: authenticator, serverAuthDelegate: validator)),
                        allocator: channel.allocator,
                        inboundChildChannelInitializer: nil)
                    try channel.pipeline.syncOperations.addHandler(handler)
                    try channel.pipeline.syncOperations.addHandler(ConnectionErrorHandler(buffer: buffer))
                }
            }

        do {
            let channel = try bootstrap.connect(host: url.host, port: url.port).wait()
            parent = channel
            let deadline = channel.eventLoop.scheduleTask(in: .seconds(60)) {
                buffer.close(SSHTransportError.timeout)
                channel.close(promise: nil)
            }
            defer { deadline.cancel() }

            let childFuture: EventLoopFuture<Channel> = channel.eventLoop.flatSubmit {
                let promise = channel.eventLoop.makePromise(of: Channel.self)
                do {
                    let ssh = try channel.pipeline.syncOperations.handler(type: NIOSSHHandler.self)
                    ssh.createChannel(promise) { childChannel, channelType in
                        guard channelType == .session else {
                            return childChannel.eventLoop.makeFailedFuture(SSHTransportError.connection(String(localized: "Unerwarteter Kanaltyp")))
                        }
                        return childChannel.eventLoop.makeCompletedFuture {
                            try childChannel.pipeline.syncOperations.addHandler(GitExecHandler(buffer: buffer))
                        }
                    }
                } catch {
                    promise.fail(error)
                }
                return promise.futureResult
            }
            let childChannel = try childFuture.wait()
            child = childChannel
            try childChannel.triggerUserOutboundEvent(
                SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true)).wait()
        } catch {
            let cause = buffer.error ?? error
            close()
            if let cause = cause as? SSHTransportError { throw cause }
            throw SSHTransportError.connection(String(describing: cause))
        }
    }

    func read(into pointer: UnsafeMutableRawPointer, maxLength: Int) throws -> Int {
        try buffer.read(into: pointer, maxLength: maxLength)
    }

    func write(_ bytes: UnsafeRawBufferPointer) throws {
        guard let child else { throw SSHTransportError.connection(String(localized: "Kanal ist geschlossen")) }
        var outgoing = child.allocator.buffer(capacity: bytes.count)
        outgoing.writeBytes(bytes)
        try child.writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(outgoing))).wait()
    }

    func close() {
        buffer.close()
        child?.close(promise: nil)
        parent?.close(promise: nil)
        child = nil
        parent = nil
    }

    deinit { close() }
}

/// Registriert einen eigenen SSH-Transport für libgit2 (ssh://, scp-Form, ssh+git://, git+ssh://).
enum SSHTransport {
    private static let definition: UnsafeMutablePointer<git_smart_subtransport_definition> = {
        let pointer = UnsafeMutablePointer<git_smart_subtransport_definition>.allocate(capacity: 1)
        var value = git_smart_subtransport_definition()
        value.callback = subtransportFactory
        value.rpc = 0
        value.param = nil
        pointer.initialize(to: value)
        return pointer
    }()

    private static var registered = false

    static func register() {
        guard !registered else { return }
        registered = true
        for scheme in ["ssh", "ssh+git", "git+ssh"] {
            _ = git_transport_register(scheme, transportFactory, UnsafeMutableRawPointer(definition))
        }
    }

    static let contextOffset = MemoryLayout<git_smart_subtransport>.stride

    static func session(from subtransport: UnsafeMutablePointer<git_smart_subtransport>) -> SSHSubtransportSession {
        let raw = UnsafeMutableRawPointer(subtransport).load(fromByteOffset: contextOffset, as: UnsafeMutableRawPointer.self)
        return Unmanaged<SSHSubtransportSession>.fromOpaque(raw).takeUnretainedValue()
    }

    static func setError(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        _ = git_error_set_str(Int32(GIT_ERROR_NET.rawValue), message)
    }
}

/// Zustand eines Subtransports: Verbindung und aktueller Stream.
final class SSHSubtransportSession {
    var connection: SSHGitConnection?
    var stream: UnsafeMutablePointer<git_smart_subtransport_stream>?

    func start(urlString: String, service: String) throws {
        guard let url = SSHURL(urlString) else { throw SSHTransportError.invalidURL(urlString) }
        let quotedPath = url.path.replacingOccurrences(of: "'", with: "'\\''")
        let connection = SSHGitConnection()
        try connection.connect(url: url, command: "\(service) '\(quotedPath)'")
        self.connection = connection
    }
}

private let transportFactory: git_transport_cb = { out, owner, param in
    git_transport_smart(out, owner, param)
}

private let subtransportFactory: git_smart_subtransport_cb = { out, _, _ in
    guard let out else { return -1 }
    let session = SSHSubtransportSession()
    let offset = SSHTransport.contextOffset
    let raw = UnsafeMutableRawPointer.allocate(byteCount: offset + MemoryLayout<UnsafeMutableRawPointer>.stride,
                                               alignment: MemoryLayout<UnsafeMutableRawPointer>.alignment)
    let subtransport = raw.bindMemory(to: git_smart_subtransport.self, capacity: 1)
    var value = git_smart_subtransport()
    value.action = subtransportAction
    value.close = subtransportClose
    value.free = subtransportFree
    subtransport.initialize(to: value)
    raw.storeBytes(of: Unmanaged.passRetained(session).toOpaque(), toByteOffset: offset, as: UnsafeMutableRawPointer.self)
    out.pointee = subtransport
    return 0
}

private let subtransportAction: @convention(c) (
    UnsafeMutablePointer<UnsafeMutablePointer<git_smart_subtransport_stream>?>?,
    UnsafeMutablePointer<git_smart_subtransport>?,
    UnsafePointer<CChar>?,
    git_smart_service_t
) -> Int32 = { out, subtransport, url, action in
    guard let out, let subtransport, let url else { return -1 }
    let session = SSHTransport.session(from: subtransport)
    do {
        switch action {
        case GIT_SERVICE_UPLOADPACK_LS, GIT_SERVICE_RECEIVEPACK_LS:
            let service = action == GIT_SERVICE_UPLOADPACK_LS ? "git-upload-pack" : "git-receive-pack"
            try session.start(urlString: String(cString: url), service: service)
            let stream = UnsafeMutablePointer<git_smart_subtransport_stream>.allocate(capacity: 1)
            var value = git_smart_subtransport_stream()
            value.subtransport = subtransport
            value.read = streamRead
            value.write = streamWrite
            value.free = streamFree
            stream.initialize(to: value)
            session.stream = stream
        case GIT_SERVICE_UPLOADPACK, GIT_SERVICE_RECEIVEPACK:
            guard session.stream != nil else { throw SSHTransportError.connection(String(localized: "Kein offener Datenstrom")) }
        default:
            throw SSHTransportError.connection(String(localized: "Unbekannte Aktion"))
        }
        out.pointee = session.stream
        return 0
    } catch {
        SSHTransport.setError(error)
        return -1
    }
}

private let subtransportClose: @convention(c) (UnsafeMutablePointer<git_smart_subtransport>?) -> Int32 = { subtransport in
    guard let subtransport else { return 0 }
    let session = SSHTransport.session(from: subtransport)
    session.connection?.close()
    session.connection = nil
    return 0
}

private let subtransportFree: @convention(c) (UnsafeMutablePointer<git_smart_subtransport>?) -> Void = { subtransport in
    guard let subtransport else { return }
    let raw = UnsafeMutableRawPointer(subtransport)
    let context = raw.load(fromByteOffset: SSHTransport.contextOffset, as: UnsafeMutableRawPointer.self)
    let session = Unmanaged<SSHSubtransportSession>.fromOpaque(context).takeRetainedValue()
    session.connection?.close()
    subtransport.deinitialize(count: 1)
    raw.deallocate()
}

private let streamRead: @convention(c) (
    UnsafeMutablePointer<git_smart_subtransport_stream>?, UnsafeMutablePointer<CChar>?, Int, UnsafeMutablePointer<Int>?
) -> Int32 = { stream, buffer, size, bytesRead in
    guard let stream, let buffer, let bytesRead, let subtransport = stream.pointee.subtransport else { return -1 }
    let session = SSHTransport.session(from: subtransport)
    guard let connection = session.connection else {
        SSHTransport.setError(SSHTransportError.connection(String(localized: "Verbindung geschlossen")))
        return -1
    }
    do {
        bytesRead.pointee = try connection.read(into: UnsafeMutableRawPointer(buffer), maxLength: size)
        return 0
    } catch {
        SSHTransport.setError(error)
        return -1
    }
}

private let streamWrite: @convention(c) (
    UnsafeMutablePointer<git_smart_subtransport_stream>?, UnsafePointer<CChar>?, Int
) -> Int32 = { stream, buffer, length in
    guard let stream, let buffer, let subtransport = stream.pointee.subtransport else { return -1 }
    let session = SSHTransport.session(from: subtransport)
    guard let connection = session.connection else {
        SSHTransport.setError(SSHTransportError.connection(String(localized: "Verbindung geschlossen")))
        return -1
    }
    do {
        try connection.write(UnsafeRawBufferPointer(start: UnsafeRawPointer(buffer), count: length))
        return 0
    } catch {
        SSHTransport.setError(error)
        return -1
    }
}

private let streamFree: @convention(c) (UnsafeMutablePointer<git_smart_subtransport_stream>?) -> Void = { stream in
    guard let stream else { return }
    if let subtransport = stream.pointee.subtransport {
        let session = SSHTransport.session(from: subtransport)
        if session.stream == stream { session.stream = nil }
    }
    stream.deinitialize(count: 1)
    stream.deallocate()
}
