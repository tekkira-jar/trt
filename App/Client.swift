import SwiftUI
import CryptoKit
import NetworkExtension

@MainActor final class Client: ObservableObject {
    @Published var feeds = [Feed]()
    @Published var selected = ""
    @Published var busy = true
    @Published var status = NEVPNStatus.invalid
    @Published var error = ""
    @Published var refreshNotice = ""
    private var setupComplete = false
    private var lastAttempt = Date.distantPast
    private var manager = NETunnelProviderManager()
    private let file = URL.applicationSupportDirectory.appending(path: "profiles.json")
    private var tunnelID: String { Bundle.main.bundleIdentifier! + ".Tunnel" }
    var active: Bool { status != .invalid && status != .disconnected }

    func setup() async {
        guard !setupComplete else { return }
        defer { busy = false; setupComplete = true }
        do {
            if FileManager.default.fileExists(atPath: file.path) {
                feeds = try JSONDecoder().decode([Feed].self, from: Data(contentsOf: file))
                let previous = UserDefaults.standard.string(forKey: "lastServer")
                selected = feeds.lazy.flatMap { $0.links }.first(where: { Self.fingerprint($0) == previous }) ?? feeds.first?.links.first ?? ""
            }
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            if let own = managers.first(where: { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == tunnelID }) {
                manager = own
                sync()

            }
        } catch { self.error = "Не удалось загрузить профили. Проверьте подпись и разрешения VPN." }
    }

    static func fingerprint(_ link: String) -> String {
        Data(SHA256.hash(data: Data(link.utf8))).base64EncodedString()
    }

    func choose(_ link: String) {
        selected = link
        UserDefaults.standard.set(Self.fingerprint(link), forKey: "lastServer")
    }

    func sync() {
        let old = status
        status = manager.connection.status
        if old == .connecting && status == .disconnected && !requestedStop {
            error = "Туннель не запустился. Проверьте конфигурацию сервера и доступ приложения к VPN."
        }
    }

    private var requestedStop = false

    func refreshIfNeeded() async {
        guard setupComplete, !active, !busy, Date().timeIntervalSince(lastAttempt) > 900 else { return }
        let stale = feeds.filter { $0.source != nil && Date().timeIntervalSince($0.updated) >= 21600 }
        guard !stale.isEmpty else { return }
        lastAttempt = Date()
        busy = true
        defer { busy = false }
        var failed = false
        var next = feeds
        for item in stale {
            guard !Task.isCancelled, !active else { return }
            guard let url = item.source, let index = next.firstIndex(where: { $0.id == item.id }) else { continue }
            do {
                var update = try await Feed.load(url.absoluteString)
                update.id = item.id
                next[index] = update
            } catch { failed = true }
        }
        guard !active else { return }
        do { try save(next) } catch { failed = true }
        refreshNotice = failed ? "Часть подписок не обновилась. Сохранены предыдущие данные." : ""
    }


    func save(_ items: [Feed]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(items).write(to: file, options: [.atomic, .completeFileProtection])
        var path = file
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try path.setResourceValues(flags)
        feeds = items
        if !items.contains(where: { $0.links.contains(selected) }) { choose(items.first?.links.first ?? "") }
    }

    func add(_ text: String) async {
        guard !busy && !active else { return }
        busy = true
        defer { busy = false }
        do {
            var next = feeds
            var feed = try await Feed.load(text)
            if let i = next.firstIndex(where: { feed.source != nil ? $0.source == feed.source : $0.links == feed.links }) {
                feed.id = next[i].id
                next[i] = feed
            } else { next.append(feed) }
            guard !active else { return }
            try save(next)
            refreshNotice = ""
        } catch { self.error = "Не удалось импортировать. Проверьте HTTPS-адрес, доступ к сети и формат списка." }
    }

    func toggle() async {
        guard !busy else { return }
        if active { requestedStop = true; manager.connection.stopVPNTunnel(); return }
        guard !selected.isEmpty else { return }
        busy = true
        defer { busy = false; sync() }
        do {
            requestedStop = false
            choose(selected)
            let config = NETunnelProviderProtocol()
            config.providerBundleIdentifier = tunnelID
            config.serverAddress = "Luma"
            manager.protocolConfiguration = config
            manager.localizedDescription = "Luma"
            manager.isEnabled = true
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()
            guard let session = manager.connection as? NETunnelProviderSession else { throw URLError(.unknown) }
            try session.startTunnel(options: ["link": selected as NSString])
        } catch { self.error = "Не удалось запустить VPN. Проверьте разрешение iOS и подпись расширения." }
    }
}
