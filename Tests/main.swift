import Foundation

let a = "vless://00000000-0000-4000-8000-000000000001@example.org:443?security=reality#New%20York"
let b = "trojan://demo@example.org:443#Москва"
let raw = "\(a)\r\n\(b)\n\(a)\ninvalid"
precondition(Feed.parse(raw) == [a,b])
let encoded = Data(raw.utf8).base64EncodedString()
precondition(Feed.parse(encoded) == [a,b])
precondition(Feed.parse(encoded.replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")) == [a,b])
precondition(Feed.parse("\u{feff}" + raw) == [a,b])
precondition(Feed.name(a) == "New York")
precondition(Feed.name(b) == "Москва")
precondition(Feed.parse("proxies: []").isEmpty)
precondition(Feed.parse("https://example.org\nss://\nvmess://").isEmpty)
let vmess = "vmess://" + Data(#"{"ps":"Tokyo","add":"example.org","port":443}"#.utf8).base64EncodedString()
precondition(Feed.parse("ss://abc\n" + vmess).count == 2)
precondition(Feed.name(vmess) == "Tokyo")
precondition(Feed.parse("vless://" + String(repeating: "a", count: 33000)).isEmpty)
let feed = Feed(source: nil, links: [a,b])
let restored = try JSONDecoder().decode(Feed.self, from: JSONEncoder().encode(feed))
precondition(restored.id == feed.id && restored.links == [a,b])
print("12 feed checks passed")
