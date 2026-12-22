import Foundation

struct SigningProfile {
    let applicationID: String
    let networkExtensions: [String]

    var allowsPacketTunnel: Bool { networkExtensions.contains("packet-tunnel-provider") }

    static let embedded = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap(SigningProfile.init)

    init?(_ data: Data) {
        guard
            let start = data.range(of: Data("<?xml".utf8)),
            let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
            let object = try? PropertyListSerialization.propertyList(
                from: data.subdata(in: start.lowerBound..<end.upperBound), options: [], format: nil),
            let entitlements = (object as? [String: Any])?["Entitlements"] as? [String: Any]
        else { return nil }
        applicationID = entitlements["application-identifier"] as? String ?? "absent"
        networkExtensions = entitlements["com.apple.developer.networking.networkextension"] as? [String] ?? []
    }
}
