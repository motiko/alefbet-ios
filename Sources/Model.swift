// alefbet's key (made on this iPhone, in the Secure Enclave where there is one) and the hosts it
// knows, with each host's key once seen.

import CryptoKit
import Foundation
import NIOSSH
import Observation
import Security

struct Host: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var hostname: String
    var user: String
    var port: Int = 22
    /// The Mac's host key, saved on the first connection (trust on first use).
    var hostKey: String?
}

enum Keys {
    private static let service = "dev.moti.alefbet.key"

    /// The private key for ssh. In the Secure Enclave it can't be copied off the phone; the
    /// Keychain only keeps the enclave's wrapped handle. The Simulator has no enclave: a plain P-256 key.
    static func privateKey() throws -> NIOSSHPrivateKey {
        if SecureEnclave.isAvailable {
            if let data = load() { return NIOSSHPrivateKey(secureEnclaveP256Key: try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: data)) }
            let k = try SecureEnclave.P256.Signing.PrivateKey()
            save(k.dataRepresentation)
            return NIOSSHPrivateKey(secureEnclaveP256Key: k)
        }
        if let data = load() { return NIOSSHPrivateKey(p256Key: try P256.Signing.PrivateKey(rawRepresentation: data)) }
        let k = P256.Signing.PrivateKey()
        save(k.rawRepresentation)
        return NIOSSHPrivateKey(p256Key: k)
    }

    /// The line for ~/.ssh/authorized_keys.
    static func publicKeyLine() -> String {
        guard let k = try? privateKey() else { return "" }
        return String(openSSHPublicKey: k.publicKey) + " alefbet"
    }

    private static func load() -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecReturnData as String: true]
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    private static func save(_ data: Data) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecValueData as String: data,
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemDelete(q as CFDictionary)
        SecItemAdd(q as CFDictionary, nil)
    }
}

@MainActor @Observable
final class Hosts {
    static let shared = Hosts()
    private(set) var list: [Host] = []

    init() {
        if let d = UserDefaults.standard.data(forKey: "hosts"), let l = try? JSONDecoder().decode([Host].self, from: d) { list = l }
    }

    func save(_ h: Host) {
        if let i = list.firstIndex(where: { $0.id == h.id }) { list[i] = h } else { list.append(h) }
        persist()
    }

    func delete(_ ids: [UUID]) { list.removeAll { ids.contains($0.id) }; persist() }

    /// By name (as MyWork calls the Mac) or hostname, ignoring case.
    func find(_ name: String) -> Host? {
        let n = name.lowercased()
        return list.first { $0.name.lowercased() == n } ?? list.first { $0.hostname.lowercased() == n }
    }

    func remember(hostKey: String, for id: UUID) {
        guard var h = list.first(where: { $0.id == id }), h.hostKey == nil else { return }
        h.hostKey = hostKey
        save(h)
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: "hosts")
    }
}

/// A tmux session on a host, from `tmux ls`.
struct TmuxSession: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let windows: Int
    let attached: Bool
    let activity: Date
}

enum Tmux {
    /// Through a login shell, so Homebrew's tmux is on the PATH.
    static func login(_ cmd: String) -> String { "exec \"$SHELL\" -lc \(quote(cmd))" }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static let list = login("tmux ls -F '#{session_name}\t#{session_windows}\t#{session_attached}\t#{session_activity}' 2>/dev/null || true")

    static func attach(_ name: String) -> String { login("tmux new-session -A -s \(quote(name))") }

    static func parse(_ out: String) -> [TmuxSession] {
        out.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 4 else { return nil }
            return TmuxSession(name: f[0], windows: Int(f[1]) ?? 1, attached: f[2] != "0",
                               activity: Date(timeIntervalSince1970: Double(f[3]) ?? 0))
        }.sorted { $0.activity > $1.activity }
    }
}
