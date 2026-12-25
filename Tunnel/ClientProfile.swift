import Foundation

enum ClientProfile {
    // Preserve false, zero, array positions and non-null values.
    // Go's json.RawMessage treats the literal 'null' as a present value.
    static func withoutNullFields(_ value: Any) -> Any {
        if let object = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (key, item) in object where !(item is NSNull) {
                result[key] = withoutNullFields(item)
            }
            return result
        }
        if let list = value as? [Any] { return list.map(withoutNullFields) }
        return value
    }

    static func prepare(_ json: String) throws -> String {
        let config = try JSONSerialization.jsonObject(with: Data(json.utf8))
        guard var clean = withoutNullFields(config) as? [String: Any],
              var routes = clean["outbounds"] as? [[String: Any]], !routes.isEmpty
        else { throw URLError(.cannotParseResponse) }
        for i in routes.indices {
            // LibXray serializes an unset local bind address as an empty string.
            // Xray's loader treats a present key as an explicit bind request.
            if routes[i]["sendThrough"] as? String == "" {
                routes[i].removeValue(forKey: "sendThrough")
            }
        }
        clean["outbounds"] = routes
        return String(decoding: try JSONSerialization.data(withJSONObject: clean), as: UTF8.self)
    }
}
