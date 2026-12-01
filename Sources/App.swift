// alefbet: an ssh terminal for my Macs, made for attaching to tmux sessions (Claude Code runs in
// them). MyWork opens it with alefbet://attach?host=<mac>&session=<tmux session>.

import SwiftUI

@main
struct AlefbetApp: App {
    @State private var path: [Route] = []
    @State private var unknownHost: (name: String, session: String?)?

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $path) {
                HostList()
                    .navigationDestination(for: Route.self) { r in
                        switch r {
                        case let .sessions(h): SessionsView(host: h)
                        case let .terminal(h, s): TerminalScreen(host: h, tmux: s)
                        }
                    }
            }
            .onOpenURL(perform: open)
            .task { Exchange.run() }
            .sheet(isPresented: Binding(get: { unknownHost != nil }, set: { if !$0 { unknownHost = nil } })) {
                if let u = unknownHost {
                    HostEditor(host: Host(name: u.name, hostname: u.name, user: "")) { h in
                        unknownHost = nil
                        path = [.terminal(h, u.session)]
                    }
                }
            }
        }
    }

    /// alefbet://attach?host=mkpro&session=claude-x  (no session: the host's tmux list)
    private func open(_ url: URL) {
        guard url.scheme == "alefbet", let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let q = Dictionary((c.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        guard let name = q["host"], !name.isEmpty else { return }
        let session = q["session"].flatMap { $0.isEmpty ? nil : $0 }
        guard let h = Hosts.shared.find(name) else { unknownHost = (name, session); return }
        path = session.map { [.terminal(h, $0)] } ?? [.sessions(h)]
    }
}

enum Route: Hashable {
    case sessions(Host)
    case terminal(Host, String?)
}

struct HostList: View {
    @State private var hosts = Hosts.shared
    @State private var editing: Host?
    @State private var showKey = false

    var body: some View {
        List {
            ForEach(hosts.list) { h in
                NavigationLink(value: Route.sessions(h)) {
                    VStack(alignment: .leading) {
                        Text(h.name).font(.headline)
                        Text("\(h.user)@\(h.hostname)\(h.port == 22 ? "" : ":\(h.port)")").font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
                .swipeActions(edge: .leading) { Button("Edit") { editing = h }.tint(.blue) }
            }
            .onDelete { idx in hosts.delete(idx.map { hosts.list[$0].id }) }
            if hosts.list.isEmpty {
                Section {
                    Text("Add a Mac: its Tailscale name (e.g. mkpro) and your user name there. Then put alefbet's key in ~/.ssh/authorized_keys on it (key button).")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("alefbet")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button { showKey = true } label: { Image(systemName: "key") } }
            ToolbarItem(placement: .topBarTrailing) {
                Button { editing = Host(name: "", hostname: "", user: "") } label: { Image(systemName: "plus") }
            }
        }
        .sheet(item: $editing) { h in HostEditor(host: h) { _ in editing = nil } }
        .sheet(isPresented: $showKey) { KeyView() }
    }
}

struct HostEditor: View {
    @State var host: Host
    var done: (Host) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (as MyWork calls it, e.g. mkpro)", text: $host.name)
                TextField("Hostname (Tailscale name or IP)", text: $host.hostname)
                    .keyboardType(.URL)
                TextField("User", text: $host.user)
                TextField("Port", value: $host.port, format: .number.grouping(.never)).keyboardType(.numberPad)
                if let k = host.hostKey {
                    Section("Host key (trusted since the first connection)") {
                        Text(k).font(.caption2.monospaced()).textSelection(.enabled)
                        Button("Forget it", role: .destructive) { host.hostKey = nil }
                    }
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .navigationTitle(host.name.isEmpty ? "New host" : host.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if host.name.isEmpty { host.name = host.hostname }
                        Hosts.shared.save(host)
                        done(host)
                        dismiss()
                    }
                    .disabled(host.hostname.isEmpty || host.user.isEmpty)
                }
            }
        }
    }
}

struct KeyView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var line = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(line).font(.caption.monospaced()).textSelection(.enabled)
                    Button("Copy") { UIPasteboard.general.string = line }
                    ShareLink(item: line)
                } footer: {
                    Text("Made on this iPhone; the private half stays in its Secure Enclave. Add this line to ~/.ssh/authorized_keys on each Mac.")
                }
                Section("Or run this on the Mac") {
                    let cmd = "echo '\(line)' >> ~/.ssh/authorized_keys"
                    Text(cmd).font(.caption2.monospaced()).textSelection(.enabled)
                    Button("Copy command") { UIPasteboard.general.string = cmd }
                }
            }
            .navigationTitle("alefbet's key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { line = Keys.publicKeyLine() }
        }
    }
}

struct SessionsView: View {
    let host: Host
    @State private var sessions: [TmuxSession] = []
    @State private var error: String?
    @State private var loading = false
    @State private var newName = ""

    var body: some View {
        List {
            if let error { Section { Text(error).foregroundStyle(.red).font(.callout) } }
            Section("tmux") {
                ForEach(sessions) { s in
                    NavigationLink(value: Route.terminal(host, s.name)) {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(s.name).font(.body.monospaced())
                                Text("\(s.windows) window\(s.windows == 1 ? "" : "s") · \(s.activity.formatted(.relative(presentation: .named)))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if s.attached { Image(systemName: "display").foregroundStyle(.secondary) }
                        }
                    }
                }
                if sessions.isEmpty && !loading && error == nil { Text("No tmux sessions.").foregroundStyle(.secondary) }
                HStack {
                    TextField("New session", text: $newName).textInputAutocapitalization(.never).autocorrectionDisabled()
                    NavigationLink("Start", value: Route.terminal(host, newName.trimmingCharacters(in: .whitespaces)))
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section { NavigationLink("Plain shell", value: Route.terminal(host, nil)) }
        }
        .navigationTitle(host.name)
        .overlay { if loading && sessions.isEmpty { ProgressView() } }
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let conn = try await SSHConnection.connect(host, key: try Keys.privateKey())
            defer { conn.close() }
            let out = try await conn.run(Tmux.list)
            if let k = conn.hostKey { Hosts.shared.remember(hostKey: k, for: host.id) }
            sessions = Tmux.parse(out)
            error = nil
        } catch {
            Exchange.log("\(host.user)@\(host.hostname):\(host.port) list: \(error) | \(error.localizedDescription)")
            self.error = error.localizedDescription
        }
    }
}

/// Setting up from the Mac without typing on the phone (`xcrun devicectl device copy`, app data
/// container): alefbet leaves its public key in Documents/alefbet.pub, and takes hosts from
/// Documents/hosts-import.json ([{"name","hostname","user","port"}]), added or updated by name.
@MainActor enum Exchange {
    static func run() {
        let docs = URL.documentsDirectory
        let line = Keys.publicKeyLine()
        if !line.isEmpty { try? (line + "\n").write(to: docs.appending(path: "alefbet.pub"), atomically: true, encoding: .utf8) }
        let file = docs.appending(path: "hosts-import.json")
        struct Entry: Decodable { var name: String; var hostname: String; var user: String; var port: Int? }
        guard let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([Entry].self, from: data) else { return }
        for e in list {
            var h = Hosts.shared.find(e.name) ?? Host(name: e.name, hostname: e.hostname, user: e.user)
            if h.hostname != e.hostname || h.user != e.user { h.hostKey = nil }
            h.hostname = e.hostname; h.user = e.user; h.port = e.port ?? 22
            Hosts.shared.save(h)
        }
        try? FileManager.default.removeItem(at: file)
    }

    /// Documents/alefbet.log: what failed, for reading from the Mac.
    nonisolated static func log(_ text: String) {
        let url = URL.documentsDirectory.appending(path: "alefbet.log")
        let line = "\(Date().formatted(.iso8601)) \(text)\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    }
}
