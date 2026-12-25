import Foundation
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
for (i,link) in samples.enumerated() {
    let source = try decode(LibXrayConvertShareLinksToXrayJson(Data(link.utf8).base64EncodedString()))
    guard var config = source["data"] as? [String:Any] else { print("Conversion failed", i, source); continue }
    print("Fixture", i, String(decoding: try JSONSerialization.data(withJSONObject: config), as: UTF8.self))
    for withTun in [false,true] {
        if withTun {
            let inbound: [String:Any] = ["protocol":"tun","settings":["name":"utun","MTU":1360] as [String:Any],"tag":"in_proxy"]
            config["inbounds"] = [inbound]
        }
        try JSONSerialization.data(withJSONObject: config).write(to: url)
        print("Validation",i,withTun,try decode(LibXrayTestXray(request)))
    }
}