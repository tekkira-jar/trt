import Foundation
import NetworkExtension
import SwiftyXrayKit

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private var bridge: XrayBridge?
    private func failure(_ code: Int) -> NSError {
        // Never forward the original Xray response, which may contain secrets.
        NSError(domain: "Luma.Tunnel", code: code, userInfo: nil)
    }

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        guard let link = options?["link"] as? String else {
            completionHandler(failure(1))
            return
        }
        // A URI fragment is the display name only. An unescaped % there can break URL parsing.
        let address = String(link.prefix { $0 != "#" })
        let json: String
        do {
            let converted = try SwiftyXray.xrayShareLinkToJson(url: address)
            json = try ClientProfile.prepare(converted)
        } catch {
            completionHandler(failure(2))
            return
        }
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        let ip = NEIPv4Settings(addresses: ["198.18.0.1"], subnetMasks: ["255.255.255.252"])
        ip.includedRoutes = [NEIPv4Route.default()]
        settings.ipv4Settings = ip
        let v6 = NEIPv6Settings(addresses: ["fd12:3456::1"], networkPrefixLengths: [64])
        v6.includedRoutes = [NEIPv6Route.default()]
        settings.ipv6Settings = v6
        let dns = NEDNSSettings(servers: ["1.1.1.1", "1.0.0.1"])
        dns.matchDomains = [""]
        settings.dnsSettings = dns
        settings.mtu = 1360
        setTunnelNetworkSettings(settings) { error in
            if error != nil { completionHandler(self.failure(3)); return }
            let dir = FileManager.default.temporaryDirectory
            let config = dir.appendingPathComponent("active.json")
            defer { try? FileManager.default.removeItem(at: config) }
            let engine = XrayBridge(packetFlow: self.packetFlow)
            do {
                try engine.start(config: .json(json), dataDir: dir, finalConfigPath: config)
                self.bridge = engine
                completionHandler(nil)
            } catch {
                engine.stop()
                switch error {
                case XrayBridgeError.socketPairFailed: completionHandler(self.failure(4))
                case XrayBridgeError.invalidConfig: completionHandler(self.failure(2))
                case SwiftyXRayError.invalidResponse(let response):
                    completionHandler(self.failure(self.safeErrorCode(response)))
                case is DecodingError: completionHandler(self.failure(13))
                case is CocoaError: completionHandler(self.failure(6))
                default: completionHandler(self.failure(5))
                }
            }
        }
    }

    private func safeErrorCode(_ response: String) -> Int {
        guard let data = Data(base64Encoded: response),
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = (body["error"] as? String)?.lowercased() else { return 5 }
        if message.contains("unable to send through") { return 7 }
        if message.contains("fingerprint") { return 8 }
        if message.contains("shortid") || message.contains("publickey") || message.contains("password") { return 9 }
        if message.contains("servernames") || message.contains("reality") { return 10 }
        if message.contains("vless") || message.contains("flow") { return 11 }
        if message.contains("tun:") || message.contains("file descriptor") { return 12 }
        if message.contains("transport") || message.contains("stream settings") { return 14 }
        return 5
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        bridge?.stop()
        bridge = nil
        completionHandler()
    }
}
