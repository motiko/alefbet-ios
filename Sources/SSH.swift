// One ssh connection to a Mac (Apple's swift-nio-ssh), and the channels alefbet opens on it:
// a terminal (a pty running a shell or a command) and a plain command whose output we read.

import Foundation
import NIOCore
import NIOPosix
import NIOSSH

enum SSHError: LocalizedError {
    case hostKeyChanged(expected: String, got: String)
    case authFailed
    case closed(String)

    var errorDescription: String? {
        switch self {
        case let .hostKeyChanged(expected, got):
            "The Mac's host key changed. Someone may be in the middle, or the Mac was reinstalled.\nKnown: \(expected)\nNow: \(got)\nIf you trust the change, forget the key in the host's settings."
        case .authFailed:
            "The Mac didn't accept alefbet's key. Add it to ~/.ssh/authorized_keys on the Mac (Key screen)."
        case let .closed(why): why
        }
    }
}

/// Trust on first use: a host without a known key accepts the one it shows and reports it to be
/// saved; after that only that key is accepted.
final class HostKeyCheck: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let known: String?
    var seen: String?
    var mismatch: SSHError?

    init(known: String?) { self.known = known }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let key = String(openSSHPublicKey: hostKey)
        seen = key
        if let known, known != key {
            mismatch = .hostKeyChanged(expected: known, got: key)
            validationCompletePromise.fail(mismatch!)
        } else {
            validationCompletePromise.succeed(())
        }
    }
}

/// Offers alefbet's key once; nothing else (no passwords).
final class KeyAuth: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    let user: String
    let key: NIOSSHPrivateKey
    var offered = false

    init(user: String, key: NIOSSHPrivateKey) { self.user = user; self.key = key }

    func nextAuthenticationType(availableMethods: NIOSSHAvailableUserAuthenticationMethods,
                                nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>) {
        guard !offered, availableMethods.contains(.publicKey) else { return nextChallengePromise.succeed(nil) }
        offered = true
        nextChallengePromise.succeed(.init(username: user, serviceName: "", offer: .privateKey(.init(privateKey: key))))
    }
}

/// Remembers why the connection failed, so the user sees more than "closed".
final class ErrorCatcher: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = Any
    var error: Error?
    func errorCaught(context: ChannelHandlerContext, error: Error) {
        self.error = self.error ?? error
        context.close(promise: nil)
    }
}

final class SSHConnection: @unchecked Sendable {
    let channel: Channel
    let hostKeySeen: String?
    private let catcher: ErrorCatcher
    private let hostCheck: HostKeyCheck

    private init(channel: Channel, catcher: ErrorCatcher, hostCheck: HostKeyCheck) {
        self.channel = channel; self.catcher = catcher; self.hostCheck = hostCheck
        hostKeySeen = hostCheck.seen
    }

    var isOpen: Bool { channel.isActive }

    static func connect(_ host: Host, key: NIOSSHPrivateKey) async throws -> SSHConnection {
        let catcher = ErrorCatcher()
        let hostCheck = HostKeyCheck(known: host.hostKey)
        let auth = KeyAuth(user: host.user, key: key)
        let bootstrap = ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .connectTimeout(.seconds(10))
            .channelOption(ChannelOptions.socket(IPPROTO_TCP, TCP_NODELAY), value: 1)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    let ssh = NIOSSHHandler(role: .client(.init(userAuthDelegate: auth, serverAuthDelegate: hostCheck)),
                                            allocator: channel.allocator, inboundChildChannelInitializer: nil)
                    try channel.pipeline.syncOperations.addHandler(ssh)
                    try channel.pipeline.syncOperations.addHandler(catcher)
                }
            }
        let channel = try await bootstrap.connect(host: host.hostname, port: host.port).get()
        return SSHConnection(channel: channel, catcher: catcher, hostCheck: hostCheck)
    }

    /// Why a channel couldn't open: the host key, the key being refused, or what NIO said.
    func failure(_ error: Error) -> Error {
        if let m = hostCheck.mismatch { return m }
        let e = catcher.error ?? error
        if "\(e)".contains("allAuthenticationOptionsFailed") || "\(e)".contains("AuthenticationFailed") { return SSHError.authFailed }
        return e
    }

    /// The key the Mac showed, once the handshake is past (for trust on first use).
    var hostKey: String? { hostCheck.seen }

    private func session(_ handler: ChannelHandler & Sendable) async throws -> Channel {
        do {
            let ssh = try await channel.pipeline.handler(type: NIOSSHHandler.self).get()
            let promise = channel.eventLoop.makePromise(of: Channel.self)
            channel.eventLoop.execute {
                ssh.createChannel(promise, channelType: .session) { child, _ in
                    child.eventLoop.makeCompletedFuture {
                        try child.pipeline.syncOperations.addHandler(handler)
                    }
                }
            }
            return try await promise.futureResult.get()
        } catch {
            throw failure(error)
        }
    }

    /// A terminal: a pty with the user's login shell, or `command` run by it.
    func terminal(command: String?, cols: Int, rows: Int,
                  onData: @escaping @Sendable ([UInt8]) -> Void,
                  onClose: @escaping @Sendable (Error?) -> Void) async throws -> PTY {
        let handler = PTYHandler(command: command, cols: cols, rows: rows, onData: onData, onClose: onClose)
        return PTY(channel: try await session(handler))
    }

    /// Runs a command without a pty and returns what it printed (stdout and stderr).
    func run(_ command: String) async throws -> String {
        let done = channel.eventLoop.makePromise(of: String.self)
        let handler = ExecHandler(command: command, done: done)
        _ = try await session(handler)
        return try await done.futureResult.get()
    }

    func close() { channel.close(promise: nil) }
}

/// The writing side of a terminal channel.
struct PTY: Sendable {
    let channel: Channel

    func send(_ bytes: ArraySlice<UInt8>) {
        var buf = channel.allocator.buffer(capacity: bytes.count)
        buf.writeBytes(bytes)
        channel.writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(buf)), promise: nil)
    }

    func resize(cols: Int, rows: Int) {
        let e = SSHChannelRequestEvent.WindowChangeRequest(terminalCharacterWidth: cols, terminalRowHeight: rows,
                                                           terminalPixelWidth: 0, terminalPixelHeight: 0)
        channel.triggerUserOutboundEvent(e, promise: nil)
    }

    func close() { channel.close(promise: nil) }
}

final class PTYHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = SSHChannelData
    let command: String?
    let cols: Int, rows: Int
    let onData: @Sendable ([UInt8]) -> Void
    let onClose: @Sendable (Error?) -> Void
    private var error: Error?

    init(command: String?, cols: Int, rows: Int, onData: @escaping @Sendable ([UInt8]) -> Void, onClose: @escaping @Sendable (Error?) -> Void) {
        self.command = command; self.cols = cols; self.rows = rows; self.onData = onData; self.onClose = onClose
    }

    func handlerAdded(context: ChannelHandlerContext) {
        context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { _ in }
    }

    func channelActive(context: ChannelHandlerContext) {
        let pty = SSHChannelRequestEvent.PseudoTerminalRequest(
            wantReply: true, term: "xterm-256color", terminalCharacterWidth: cols, terminalRowHeight: rows,
            terminalPixelWidth: 0, terminalPixelHeight: 0, terminalModes: SSHTerminalModes([:]))
        context.triggerUserOutboundEvent(pty, promise: nil)
        context.triggerUserOutboundEvent(SSHChannelRequestEvent.EnvironmentRequest(wantReply: false, name: "LANG", value: "en_US.UTF-8"), promise: nil)
        if let command {
            context.triggerUserOutboundEvent(SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true), promise: nil)
        } else {
            context.triggerUserOutboundEvent(SSHChannelRequestEvent.ShellRequest(wantReply: true), promise: nil)
        }
        context.fireChannelActive()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let d = unwrapInboundIn(data)
        guard case let .byteBuffer(buf) = d.data else { return }
        onData(Array(buf.readableBytesView))
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let e = event as? ChannelEvent, e == .inputClosed { context.close(promise: nil) }
        if event is ChannelFailureEvent { error = SSHError.closed("The Mac refused to open a terminal.") }
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        self.error = self.error ?? error
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) { onClose(error) }
}

final class ExecHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = SSHChannelData
    let command: String
    let done: EventLoopPromise<String>
    private var out = ""
    private var finished = false

    init(command: String, done: EventLoopPromise<String>) { self.command = command; self.done = done }

    func handlerAdded(context: ChannelHandlerContext) {
        context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { _ in }
    }

    func channelActive(context: ChannelHandlerContext) {
        context.triggerUserOutboundEvent(SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true), promise: nil)
        context.fireChannelActive()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let d = unwrapInboundIn(data)
        guard case let .byteBuffer(buf) = d.data else { return }
        out += String(buffer: buf)
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let e = event as? ChannelEvent, e == .inputClosed { context.close(promise: nil) }
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        if !finished { finished = true; done.fail(error) }
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        if !finished { finished = true; done.succeed(out) }
    }
}
