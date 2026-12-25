import Foundation

struct Feed: Codable, Identifiable {
    var id = UUID()
    var source: URL?
    var links: [String]
    var updated = Date()
    var plan: Plan?
    var title: String?
    var displayName: String { title ?? source?.host ?? "Вручную" }

    static func decode(_ text: String) -> String? {
        var s = text.filter { !$0.isWhitespace }.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        s += String(repeating: "=", count: (4 - s.count % 4) % 4)
        guard let data = Data(base64Encoded: s) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func parse(_ raw: String) -> [String] {
        let clean = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
        let body = decode(clean) ?? clean
        var seen = Set<String>()
        return body.split(whereSeparator: \.isNewline).compactMap {
            let line = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.utf8.count <= 32768, ["vless://","vmess://","trojan://","ss://"].contains(where: { line.hasPrefix($0) && line.count > $0.count }),
                  seen.insert(line).inserted else { return nil }
            return line
        }
    }

    static func name(_ link: String) -> String {
        if let i = link.firstIndex(of: "#") {
            let s = String(link[link.index(after: i)...])
            if !s.isEmpty { return s.removingPercentEncoding ?? s }
        }
        if link.hasPrefix("vmess://"), let json = decode(String(link.dropFirst(8))),
           let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String:Any],
           let name = obj["ps"] as? String { return name }
        if !link.hasPrefix("ss://"), !link.hasPrefix("vmess://"), let host = URLComponents(string: link)?.host { return host }
        return String(link.prefix(while: { $0 != ":" })).uppercased()
    }

    static func load(_ input: String) async throws -> Feed {
        guard input.utf8.count <= 2097152 else { throw URLError(.dataLengthExceedsMaximum) }
        var body = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var source: URL?
        var plan: Plan?
        var title: String?
        if body.lowercased().hasPrefix("https://"), !body.contains(where: \.isNewline),
           let url = URL(string: body), url.host != nil {
            source = url
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("MoggVPN/0.3 iOS", forHTTPHeaderField: "User-Agent")
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url?.scheme == "https" else { throw URLError(.badServerResponse) }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 2097152 else { throw URLError(.dataLengthExceedsMaximum) }
                data.append(byte)
            }
            body = String(decoding: data, as: UTF8.self)
            if let header = http.value(forHTTPHeaderField: "Subscription-Userinfo") {
                plan = Plan(header)
            }
            if let value = http.value(forHTTPHeaderField: "Profile-Title") {
                let name = value.lowercased().hasPrefix("base64:") ? decode(String(value.dropFirst(7))) : value
                if let name, !name.isEmpty { title = String(name.prefix(100)) }
            }
        }
        let links = parse(body)
        guard !links.isEmpty else { throw URLError(.cannotParseResponse) }
        return Feed(source: source, links: links, plan: plan, title: title)
    }
}
