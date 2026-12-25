import Foundation
import NetworkExtension
import SwiftyXrayKit

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private var bridge: XrayBridge?
    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        guard let link = options?["link"] as? String else {
            completionHandler(URLError(.badURL))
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
            if let error { completionHandler(error); return }
            let dir = FileManager.default.temporaryDirectory
            let config = dir.appendingPathComponent("active.json")
            defer { try? FileManager.default.removeItem(at: config) }
            do {
                let engine = XrayBridge(packetFlow: self.packetFlow)
                try engine.start(config: .url(link), dataDir: dir, finalConfigPath: config)
                self.bridge = engine
                completionHandler(nil)
            } catch { completionHandler(URLError(.cannotConnectToHost)) }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        bridge?.stop()
        bridge = nil
        completionHandler()
    }
}
