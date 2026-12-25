import Foundation

struct Plan: Codable {
    let upload: UInt64?
    let download: UInt64?
    let total: UInt64?
    let expires: UInt64?

    init(_ header: String) {
        var fields: [String:UInt64] = [:]
        for field in header.split(whereSeparator: { $0 == ";" || $0 == "," }) {
            let pair = field.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            let key = pair[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            fields[key] = UInt64(pair[1].trimmingCharacters(in: .whitespacesAndNewlines))
        }
        upload = fields["upload"]
        download = fields["download"]
        total = fields["total"]
        let value = fields["expire"] ?? fields["expires"]
        if let n = value {
            let seconds = n >= 1_000_000_000_000 ? n / 1000 : n
            expires = seconds <= 253402300799 ? seconds : nil
        } else { expires = nil }
    }

    var remaining: UInt64? {
        guard let total, total > 0, let upload, let download else { return nil }
        guard upload < total, download < total - upload else { return 0 }
        return total - upload - download
    }

    var fraction: Double? {
        guard let remaining, let total else { return nil }
        return Double(remaining) / Double(total)
    }

    var expiryDate: Date? {
        guard let expires, expires > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(expires))
    }

    func left(at now: Date) -> String {
        guard let date = expiryDate else { return expires == 0 ? "Бессрочно" : "Нет данных" }
        let seconds = Int(ceil(date.timeIntervalSince(now)))
        if seconds <= 0 { return "Истекла" }
        if seconds >= 86400 { return "\(seconds / 86400) д \(seconds / 3600 % 24) ч" }
        if seconds >= 3600 { return "\(seconds / 3600) ч \(seconds / 60 % 60) мин" }
        if seconds >= 60 { return "\(seconds / 60) мин" }
        return "< 1 мин"
    }

    func binary(_ preference: String) -> Bool {
        if preference != "auto" { return preference == "binary" }
        guard let total, total > 0 else { return false }
        return total % 1_048_576 == 0 && total % 1_000_000 != 0
    }

    func format(_ bytes: UInt64?, unit: String) -> String {
        guard let bytes else { return "Нет данных" }
        let useBinary = binary(unit)
        let size = Double(bytes) / (useBinary ? 1_073_741_824 : 1_000_000_000)
        let suffix = useBinary ? " ГиБ" : " ГБ"
        if bytes > 0 && size < 0.01 { return "< 0,01" + suffix }
        let number = size.formatted(.number.locale(Locale(identifier: "ru_RU")).precision(.fractionLength(0...2)))
        return number + suffix
    }

    func balance(_ unit: String) -> String {
        if total == 0 { return "Безлимит" }
        return format(remaining, unit: unit)
    }
}

struct ServerEndpoint: Hashable {
    let host: String
    let port: UInt16

    init?(_ link: String) {
        let base = String(link.prefix { $0 != "#" && $0 != "?" })
        var address = base
        if base.hasPrefix("vmess://"), let payload = Feed.decode(String(base.dropFirst(8))),
           let obj = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String:Any],
           let server = obj["add"] as? String, let field = obj["port"],
           let p = UInt16(String(describing: field)), p > 0, !server.isEmpty {
            host = server.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            port = p
            return
        }
        if base.hasPrefix("ss://"), !base.contains("@"),
           let value = Feed.decode(String(base.dropFirst(5)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))) {
            address = "ss://" + value
        }
        guard let scheme = address.range(of: "://") else { return nil }
        let raw = address[scheme.upperBound...].split(separator: "@").last
        guard let raw, let parts = URLComponents(string: "tcp://" + String(raw)),
              let server = parts.host, !server.isEmpty, let n = parts.port,
              let p = UInt16(exactly: n), p > 0 else { return nil }
        host = server.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        port = p
    }
}
