import Foundation
import NetworkExtension
import Observation

@MainActor @Observable
final class TunnelController {
    private(set) var status = NEVPNStatus.invalid
    private(set) var error: String?
    private(set) var availableMemory: Int?

    // Lu dans le bundle : reste juste si Feather change l'identifiant à la signature.
    let tunnelBundleID = Bundle.main.builtInPlugInsURL
        .flatMap { Bundle(url: $0.appendingPathComponent("Tunnel.appex")) }?
        .bundleIdentifier

    private var manager: NETunnelProviderManager?

    func observe() async {
        do {
            manager = try await NETunnelProviderManager.loadAllFromPreferences().first
        } catch {
            self.error = Self.describe(error)
        }
        await refresh()
        for await _ in NotificationCenter.default.notifications(named: .NEVPNStatusDidChange) {
            await refresh()
        }
    }

    func start() async {
        error = nil
        do {
            let manager = self.manager ?? NETunnelProviderManager()
            let proto = NETunnelProviderProtocol()
            proto.providerBundleIdentifier = tunnelBundleID
            proto.serverAddress = "FloDNS"
            manager.protocolConfiguration = proto
            manager.localizedDescription = "FloDNS"
            manager.isEnabled = true
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()
            self.manager = manager
            try manager.connection.startVPNTunnel()
        } catch {
            self.error = Self.describe(error)
        }
    }

    func stop() {
        manager?.connection.stopVPNTunnel()
    }

    private func refresh() async {
        guard let connection = manager?.connection else { return }
        status = connection.status
        switch status {
        case .connected:
            error = nil
            availableMemory = await requestAvailableMemory()
        case .disconnected:
            availableMemory = nil
            connection.fetchLastDisconnectError { @Sendable error in
                guard let error else { return }
                let text = Self.describe(error)
                Task { @MainActor in self.error = text }
            }
        default:
            break
        }
    }

    private func requestAvailableMemory() async -> Int? {
        guard let session = manager?.connection as? NETunnelProviderSession else { return nil }
        let reply: Data? = await withCheckedContinuation { continuation in
            do {
                try session.sendProviderMessage(Data()) { @Sendable data in
                    continuation.resume(returning: data)
                }
            } catch {
                continuation.resume(returning: nil)
            }
        }
        return reply.flatMap { Int(String(decoding: $0, as: UTF8.self)) }
    }

    nonisolated private static func describe(_ error: Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code) : \(error.localizedDescription)"
    }
}
