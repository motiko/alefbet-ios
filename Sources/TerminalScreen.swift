// The terminal: SwiftTerm's view on an ssh pty. Reconnects when the app comes back (iOS drops the
// socket in the background); attached to tmux, that just redraws where you were.

import SwiftTerm
import SwiftUI
import UIKit

struct TerminalScreen: View {
    let host: Host
    /// A tmux session to attach (made if missing), or nil for a plain login shell.
    let tmux: String?

    var body: some View {
        TerminalRepresentable(host: host, tmux: tmux)
            .ignoresSafeArea(.container, edges: .bottom)
            .navigationTitle(tmux ?? host.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
    }
}

private struct TerminalRepresentable: UIViewControllerRepresentable {
    let host: Host
    let tmux: String?
    func makeUIViewController(context: Context) -> TerminalController { TerminalController(host: host, tmux: tmux) }
    func updateUIViewController(_: TerminalController, context: Context) {}
}

final class TerminalController: UIViewController, TerminalViewDelegate {
    let host: Host
    let tmux: String?
    private var tv: TerminalView!
    private let banner = UIButton(configuration: .filled())
    private var connection: SSHConnection?
    private var terminal: PTY?
    /// The view's size in characters, from sizeChanged (80x24 until it reports).
    private var size = (cols: 80, rows: 24)
    private var connecting = false
    /// Bumped on each connection, so a late close from an old one is ignored.
    private var generation = 0

    init(host: Host, tmux: String?) {
        self.host = host
        self.tmux = tmux
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        tv = TerminalView(frame: view.bounds, font: UIFont.monospacedSystemFont(ofSize: 13, weight: .regular))
        tv.terminalDelegate = self
        tv.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tv)
        NSLayoutConstraint.activate([
            tv.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tv.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            tv.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            tv.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])

        banner.translatesAutoresizingMaskIntoConstraints = false
        banner.isHidden = true
        banner.addAction(UIAction { [weak self] _ in self?.connect() }, for: .touchUpInside)
        view.addSubview(banner)
        NSLayoutConstraint.activate([
            banner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            banner.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 16),
            banner.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -16),
            banner.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
        ])

        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.terminal == nil else { return }
                self.connect()
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if terminal == nil && !connecting { connect() }
        tv.becomeFirstResponder()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Popped off the stack: hang up (tmux keeps the session on the Mac).
        if isMovingFromParent || parent == nil { hangUp() }
    }

    deinit { connection?.close() }

    private func hangUp() {
        generation += 1
        terminal?.close(); terminal = nil
        connection?.close(); connection = nil
    }

    private func show(_ text: String?) {
        banner.isHidden = text == nil
        var c = banner.configuration
        c?.title = text
        c?.titleLineBreakMode = .byWordWrapping
        banner.configuration = c
    }

    func connect() {
        guard !connecting else { return }
        hangUp()
        connecting = true
        generation += 1
        let gen = generation
        show("Connecting to \(host.name)…")
        let (cols, rows) = size
        let command = tmux.map(Tmux.attach)
        Task { @MainActor in
            defer { connecting = false }
            do {
                let key = try Keys.privateKey()
                let conn = try await SSHConnection.connect(host, key: key)
                let term = try await conn.terminal(command: command, cols: cols, rows: rows, onData: { [weak self] bytes in
                    DispatchQueue.main.async { self?.tv.feed(byteArray: bytes[...]) }
                }, onClose: { [weak self] error in
                    DispatchQueue.main.async { self?.closed(gen, error, conn) }
                })
                guard gen == generation else { term.close(); conn.close(); return }
                if let k = conn.hostKey { Hosts.shared.remember(hostKey: k, for: host.id) }
                connection = conn
                terminal = term
                // The view may have resized while connecting (the keyboard coming up): those
                // changes had no pty to go to, so send the size it has now.
                if size != (cols, rows) { term.resize(cols: size.cols, rows: size.rows) }
                tv.feed(text: "\u{1b}c")  // reset: a reattach redraws the whole screen
                show(nil)
                tv.becomeFirstResponder()
            } catch {
                guard gen == generation else { return }
                Exchange.log("\(host.user)@\(host.hostname):\(host.port) terminal: \(error) | \(error.localizedDescription)")
                show("\(error.localizedDescription)\n\nTap to try again.")
            }
        }
    }

    private func closed(_ gen: Int, _ error: Error?, _ conn: SSHConnection) {
        guard gen == generation else { return }
        terminal = nil
        connection?.close(); connection = nil
        let why = error.map { conn.failure($0).localizedDescription } ?? (tmux == nil ? "The shell ended." : "Detached from \(tmux!).")
        // Back from the background with a dead socket: reconnect without asking.
        if UIApplication.shared.applicationState == .active, error != nil, tmux != nil { connect(); return }
        show("\(why)\n\nTap to reconnect.")
    }

    // MARK: TerminalViewDelegate

    func send(source: TerminalView, data: ArraySlice<UInt8>) { terminal?.send(data) }
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        size = (newCols, newRows)
        terminal?.resize(cols: newCols, rows: newRows)
    }
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        if let url = URL(string: link) { UIApplication.shared.open(url) }
    }
    func bell(source: TerminalView) { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    func clipboardCopy(source: TerminalView, content: Data) {
        if let s = String(data: content, encoding: .utf8) { UIPasteboard.general.string = s }
    }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
