import Foundation
import Darwin
import LibXray

func decode(_ text: String?) throws -> [String:Any] {
    guard let text, let data = Data(base64Encoded: text),
          let result = try JSONSerialization.jsonObject(with: data) as? [String:Any]
    else { throw URLError(.cannotDecodeContentData) }
    return result
}
let base = "vless://00000000-0000-4000-8000-000000000001@192.0.2.1:443?encryption=none&type=tcp"
let reality = base + "&security=reality&sni=example.org&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE&sid=0123&flow=xtls-rprx-vision"
let samples = [base, reality + "&fp=chrome", reality, "trojan://demo@192.0.2.2:443?security=tls&sni=example.org"]
let dir = FileManager.default.temporaryDirectory
let url = dir.appendingPathComponent("luma-test-\(UUID().uuidString).json")
defer { try? FileManager.default.removeItem(at: url) }
let request = try JSONSerialization.data(withJSONObject: ["datDir":dir.path,"configPath":url.path]).base64EncodedString()
var failures = 0
for (i,link) in samples.enumerated() {
    let source = try decode(LibXrayConvertShareLinksToXrayJson(Data(link.utf8).base64EncodedString()))
    guard let config = source["data"] as? [String:Any] else { fatalError("Fixture \(i) conversion failed") }
    let raw = String(decoding: try JSONSerialization.data(withJSONObject: config), as: UTF8.self)
    let normalized = try ClientProfile.prepare(raw)
    var fixed = try JSONSerialization.jsonObject(with: Data(normalized.utf8)) as! [String:Any]
    let inbound: [String:Any] = ["protocol":"tun","settings":["name":"utun","MTU":1360] as [String:Any],"tag":"in_proxy"]
    try Data(normalized.utf8).write(to: url)
    let standalone = try decode(LibXrayTestXray(request))
    print("Validation outbound", i, standalone)
    fflush(stdout)
    var sockets: [Int32] = [-1, -1]
    precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0)
    defer { Darwin.close(sockets[0]); Darwin.close(sockets[1]) }
    LibXraySetTunFd(sockets[0])
    fixed["inbounds"] = [inbound]
    try JSONSerialization.data(withJSONObject: fixed).write(to: url)
    let result = try decode(LibXrayTestXray(request))
    if i == 1 {
        var pair: [Int32] = [-1, -1]
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        defer { Darwin.close(pair[0]); Darwin.close(pair[1]) }
        LibXraySetTunFd(pair[0])
        LibXraySetMemoryLimitMB(30)
        let started = try decode(LibXrayRunXray(request))
        print("Offline core start", started)
        fflush(stdout)
        precondition(started["success"] as? Bool == true)
        let stopped = try decode(LibXrayStopXray())
        precondition(stopped["success"] as? Bool == true)
        print("Offline VLESS Reality start and stop passed")
    }
    print("Validation", i, result)
    fflush(stdout)
    if result["success"] as? Bool != true || standalone["success"] as? Bool != true { failures += 1 }
}
let explicit = try ClientProfile.prepare(#"{"outbounds":[{"sendThrough":"192.0.2.5","settings":{"test":false,"id":0}}]}"#)
precondition(explicit.contains("192.0.2.5") && explicit.contains("false"))
precondition(failures == 0, "Xray rejected \(failures) fixtures")
print("All profile checks passed")
