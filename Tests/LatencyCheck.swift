import Foundation
import Network

@main struct LatencyCheck {
    @MainActor static func main() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { connection in connection.cancel() }
        listener.start(queue: .main)
        defer { listener.cancel() }
        for _ in 0..<100 {
            if listener.port != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        guard let port = listener.port?.rawValue else { fatalError("Missing listener") }
        let link = "vless://demo@127.0.0.1:\(port)#Test"
        let second = link + "2"
        let latency = Latency()
        latency.measure([link, second, "ss://invalid"])
        while latency.checking { try await Task.sleep(nanoseconds: 10_000_000) }
        guard case .value(let ms) = latency.readings[link],
              case .value(let other) = latency.readings[second], ms == other, ms > 0,
              case .unsupported = latency.readings["ss://invalid"] else { fatalError("Loopback measurement failed") }
        latency.reset()
        precondition(latency.readings.isEmpty)
        print("TCP latency loopback, deduplication and reset passed")
    }
}
