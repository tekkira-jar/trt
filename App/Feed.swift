import Foundation

struct Feed: Codable, Identifiable {
    var id = UUID()
    var source: URL?
    var links: [String]
    var updated = Date()
    var usage: String?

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
        var usage: String?
        if body.lowercased().hasPrefix("https://"), !body.contains(where: \.isNewline),
           let url = URL(string: body), url.host != nil {
            source = url
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("Luma/0.2 iOS", forHTTPHeaderField: "User-Agent")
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
                var fields = [String:Int64]()
                for pair in header.split(separator: ";") {
                    let p = pair.split(separator: "=")
                    if p.count == 2 { fields[p[0].trimmingCharacters(in: .whitespaces)] = Int64(p[1].trimmingCharacters(in: .whitespaces)) }
                }
                var labels = [String]()
                if let total = fields["total"], total > 0 {
                    let used = Double(fields["upload"] ?? 0) + Double(fields["download"] ?? 0)
                    labels.append(String(format: "%.2f из %.2f ГБ", used/1e9, Double(total)/1e9))
                }
                if let t = fields["expire"], t > 0, t < 253402300800 { labels.append("до " + Date(timeIntervalSince1970: Double(t)).formatted(date: .numeric, time: .omitted)) }
                usage = labels.joined(separator: " · ")
            }
        }
        let links = parse(body)
        guard !links.isEmpty else { throw URLError(.cannotParseResponse) }
        return Feed(source: source, links: links, usage: usage)
    }
}
