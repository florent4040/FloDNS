import NetworkExtension
import SwiftUI

struct ContentView: View {
    let tunnel: TunnelController

    private var isActive: Bool {
        [.connected, .connecting, .reasserting].contains(tunnel.status)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Tunnel") {
                    LabeledContent("État", value: tunnel.status.label)
                    LabeledContent("Mémoire libre de l'extension", value: memory)
                    Button(isActive ? "Arrêter" : "Démarrer") {
                        if isActive {
                            tunnel.stop()
                        } else {
                            Task { await tunnel.start() }
                        }
                    }
                }
                if let error = tunnel.error {
                    Section("Dernière erreur") {
                        Text(error).foregroundStyle(.red).textSelection(.enabled)
                    }
                }
                Section("Signature") {
                    LabeledContent("Appli", value: Bundle.main.bundleIdentifier ?? "absente")
                    LabeledContent("Extension", value: tunnel.tunnelBundleID ?? "absente")
                    if let profile = SigningProfile.embedded {
                        LabeledContent("Identifiant du profil", value: profile.applicationID)
                        LabeledContent("packet-tunnel-provider", value: profile.allowsPacketTunnel ? "accordé" : "absent")
                    } else {
                        LabeledContent("Profil", value: "illisible")
                    }
                }
            }
            .navigationTitle("FloDNS")
        }
    }

    private var memory: String {
        tunnel.availableMemory.map { "\($0 / 1_048_576) Mo" } ?? "—"
    }
}

private extension NEVPNStatus {
    var label: String {
        switch self {
        case .invalid: "Non configuré"
        case .disconnected: "Déconnecté"
        case .connecting: "Connexion…"
        case .connected: "Connecté"
        case .reasserting: "Reconnexion…"
        case .disconnecting: "Déconnexion…"
        @unknown default: "Inconnu"
        }
    }
}
