import SwiftUI
import CryptoKit
import NetworkExtension

@MainActor final class Client: ObservableObject {
    @Published var feeds = [Feed]()
    @Published var selected = ""
    @Published var busy = true
    @Published var status = NEVPNStatus.invalid
    @Published var error = ""
    @Published var lastFailure = ""
    private var attempt = UUID()
    private var connecting = false
    private var reachedConnected = false
    @Published var refreshNotice = ""
    private var setupComplete = false
    private var lastAttempt = Date.distantPast
    private var manager = NETunnelProviderManager()
    private let file = URL.applicationSupportDirectory.appending(path: "profiles.json")
    private var tunnelID: String? {
        guard let directory = Bundle.main.builtInPlugInsURL,
              let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return nil }
        for url in urls where url.pathExtension == "appex" {
            guard let plugin = Bundle(url: url),
                  let spec = plugin.object(forInfoDictionaryKey: "NSExtension") as? [String: Any],
                  spec["NSExtensionPointIdentifier"] as? String == "com.apple.networkextension.packet-tunnel",
                  let identifier = plugin.bundleIdentifier, !identifier.isEmpty else { continue }
            return identifier
        }
        return nil
    }

    private let missingExtension = "В установленной MoggVPN не найдено расширение VPN (Tunnel.appex). Проверьте, что при установке сохранены PlugIns."

    private func report(_ failure: Error, stage: String) {
        let detail = failure as NSError
        let code = "\(detail.domain) / \(detail.code)"
        var reason = "Проверьте разрешение на добавление VPN и подпись приложения и расширения."
        if detail.domain == "NEConfigurationErrorDomain" && detail.code == 10 {
            reason = "iOS отказала в доступе к конфигурации VPN. Проверьте право Network Extensions в профилях приложения и расширения."
        }
        lastFailure = "\(stage) · \(code)"
        error = "\(stage)\n\(code)\n\(reason)"
    }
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
        } catch {
            self.error = "Не удалось прочитать локальный список серверов."
            return
        }
        guard let tunnelID else { error = missingExtension; return }
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            if let own = managers.first(where: { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == tunnelID }) {
                manager = own
                sync()
            }
        } catch { report(error, stage: "Чтение профилей VPN") }
    }

    static func fingerprint(_ link: String) -> String {
        Data(SHA256.hash(data: Data(link.utf8))).base64EncodedString()
    }

    func choose(_ link: String) {
        lastFailure = ""
        selected = link
        UserDefaults.standard.set(Self.fingerprint(link), forKey: "lastServer")
    }

    func sync() {
        let old = status
        status = manager.connection.status
        if status == .connected {
            reachedConnected = true
            connecting = false
            lastFailure = ""
        }
        if status == .connecting { connecting = true }
        guard status == .disconnected || status == .invalid else { return }
        guard !requestedStop, connecting || old == .connected || old == .disconnecting || old == .reasserting else { return }
        connecting = false
        let requestID = attempt
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self, self.attempt == requestID, !self.active, !self.requestedStop else { return }
            var detail: NSError?
            do { try await self.manager.connection.fetchLastDisconnectError() }
            catch { detail = error as NSError }
            guard self.attempt == requestID, !self.active, !self.requestedStop else { return }
            self.lastFailure = self.disconnectText(detail)
        }
    }

    private func disconnectText(_ failure: NSError?) -> String {
        guard let failure else { return "Туннель остановился. iOS не передала код ошибки." }
        let underlying = failure.userInfo[NSUnderlyingErrorKey] as? NSError
        let issue = underlying?.domain == "Luma.Tunnel" ? underlying! : failure
        let code = "\(issue.domain) / \(issue.code)"
        if issue.domain == "NEVPNConnectionErrorDomain", issue.code == 12 {
            let when = reachedConnected ? "после подключения" : "при запуске"
            return "Сбой VPN-расширения \(when).\n\(code) · MoggVPN 0.3.1"
        }
        guard issue.domain == "Luma.Tunnel" else { return "Отключение VPN · \(code)" }
        let explanation: String
        switch issue.code {
        case 1: explanation = "Не передан сервер. Подключитесь из MoggVPN."
        case 2: explanation = "Не удалось разобрать ссылку сервера."
        case 3: explanation = "iOS не применила настройки сети."
        case 4: explanation = "Не удалось создать канал для пакетов."
        case 5: explanation = "Xray не запустился. Причина не распознана."
        case 6: explanation = "Не удалось создать временную конфигурацию."
        case 7: explanation = "Неверный исходящий адрес Xray."
        case 8: explanation = "Xray не распознал параметр fingerprint."
        case 9: explanation = "Проверьте параметры доступа сервера и short ID."
        case 10: explanation = "Xray отклонил параметры Reality."
        case 11: explanation = "Xray отклонил параметры VLESS или flow."
        case 12: explanation = "Xray не получил доступ к туннелю."
        case 13: explanation = "Не удалось прочитать ответ ядра Xray."
        case 14: explanation = "Xray отклонил транспорт сервера."
        default: explanation = "Сбой запуска туннеля."
        }
        return "\(explanation)\n\(code)"
    }

    private var requestedStop = false

    func refreshIfNeeded() async {
        guard setupComplete, !active, !busy, Date().timeIntervalSince(lastAttempt) > 900 else { return }
        let stale = feeds.filter { $0.source != nil && ($0.plan == nil || Date().timeIntervalSince($0.updated) >= 900) }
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

    // Do not change the active server or replace its credentials during a connection.
    func refresh(_ feed: Feed) async {
        guard let url = feed.source, !busy else { return }
        if !active { await add(url.absoluteString); return }
        let oldID = feed.id
        do {
            let update = try await Feed.load(url.absoluteString)
            guard let index = feeds.firstIndex(where: { $0.id == oldID }) else { return }
            var next = feeds
            next[index].plan = update.plan
            next[index].title = update.title
            try save(next)
            refreshNotice = ""
        } catch { refreshNotice = "Не удалось обновить остаток тарифа." }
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
        guard let tunnelID else { error = missingExtension; return }
        attempt = UUID()
        reachedConnected = false
        lastFailure = ""
        var stage = "Сохранение профиля VPN"
        busy = true
        defer { busy = false; sync() }
        do {
            requestedStop = false
            choose(selected)
            // Preserve a matching installed profile rather than replacing it on every attempt.
            let installed = manager.protocolConfiguration as? NETunnelProviderProtocol
            if installed?.providerBundleIdentifier != tunnelID || !manager.isEnabled || manager.localizedDescription != "MoggVPN" {
                let config = NETunnelProviderProtocol()
                config.providerBundleIdentifier = tunnelID
                config.serverAddress = "MoggVPN"
                manager.protocolConfiguration = config
                manager.localizedDescription = "MoggVPN"
                manager.isEnabled = true
                try await manager.saveToPreferences()
            }
            stage = "Чтение сохранённого профиля VPN"
            try await manager.loadFromPreferences()
            stage = "Запуск VPN-расширения"
            guard let session = manager.connection as? NETunnelProviderSession else { throw URLError(.unknown) }
            try session.startTunnel(options: ["link": selected as NSString])
            let requestID = attempt
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, self.attempt == requestID, !self.requestedStop, !self.active, self.lastFailure.isEmpty else { return }
                self.connecting = true
                self.sync()
            }
        } catch { report(error, stage: stage) }
    }
}
