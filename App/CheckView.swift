import Network
import SwiftUI

/// Vérifie depuis l'iPhone ce que le moteur annonce : le chemin réel du DNS et l'effet réel des blocages.
struct CheckView: View {
	private enum Verdict {
		case good, bad, unknown

		var color: Color {
			switch self {
			case .good: .flo
			case .bad: .relay
			case .unknown: .secondary
			}
		}

		var symbol: String {
			switch self {
			case .good: "checkmark"
			case .bad: "exclamationmark"
			case .unknown: "questionmark"
			}
		}
	}

	private struct Result: Identifiable {
		let id: String
		let detail: String
		let verdict: Verdict
	}

	@Environment(Store.self) private var store
	@State private var results: [Result] = []
	@State private var running = false

	var body: some View {
		GlassList {
			Section {
				ForEach(results) { result in
					Described(title: result.id, detail: result.detail, symbol: result.verdict.symbol, color: result.verdict.color)
						.textSelection(.enabled)
				}
				if running {
					HStack(spacing: 12) {
						ProgressView()
						Text("Contrôle en cours").foregroundStyle(.secondary)
					}
				}
			} footer: {
				Text("Le contrôle ouvre vraiment une connexion vers chaque service bloqué, une seule fois, pour voir si elle passe.")
			}
			if results.contains(where: { $0.verdict == .bad }) {
				Section("Que faire") {
					Text("Si une réponse arrive par le réseau mobile alors que le Wi-Fi est actif, couper Connectivity Assist dans Réglages, Wi-Fi.")
					Text("Si un blocage passe encore, activer le coupe-circuit dans les réglages de FloDNS.")
				}
			}
			Section {
				Button("Relancer le contrôle") { Task { await run() } }.disabled(running || !store.isConnected)
			}
		}
		.navigationTitle("Contrôle")
		.navigationBarTitleDisplayMode(.inline)
		.task { if results.isEmpty { await run() } }
	}

	private func add(_ title: String, _ detail: String, _ verdict: Verdict) {
		results.append(Result(id: title, detail: detail, verdict: verdict))
	}

	private func run() async {
		guard !running else { return }
		results = []
		guard store.isConnected else {
			add("Protection arrêtée", "Activer FloDNS, puis relancer le contrôle.", .unknown)
			return
		}
		running = true
		defer { running = false }

		// Ce nom n'existe que dans le moteur : seule une réponse de FloDNS peut donner cette adresse.
		let own = await Probe.addresses("\(UUID().uuidString.lowercased()).flodns.example.com")
		// Sur un réseau mobile sans IPv4, iOS la présente en IPv6, avec la même fin.
		if own.contains(where: { $0 == "198.18.0.2" || $0.hasSuffix(":c612:2") }) {
			add("DNS de l'iPhone", "Les questions d'iOS arrivent bien à FloDNS.", .good)
		} else {
			add("DNS de l'iPhone", "La question n'est pas passée par FloDNS.", .bad)
		}

		if let current = store.state?.current, let server = store.servingServer {
			add("Chiffrement", "\(server.name) en \(current.proto ?? server.proto.rawValue).", .good)
		} else {
			add("Chiffrement", "Aucun serveur en service.", .unknown)
		}

		let reachable = await !Probe.addresses("example.com").isEmpty
		let forged = await Probe.addresses("dnssec-failed.org")
		if !reachable {
			add("DNSSEC", "Pas de réponse pour un nom normal, contrôle impossible.", .unknown)
		} else if forged.isEmpty {
			add("DNSSEC", "Un nom à la signature fausse est refusé.", .good)
		} else {
			add("DNSSEC", "Un nom à la signature fausse est accepté par ce serveur.", .bad)
		}

		guard let inspection = await store.inspect() else {
			add("Blocages", "Le moteur n'a pas répondu.", .unknown)
			return
		}
		if inspection.noBypass {
			let refused = await Probe.isRefused("8.8.8.8", port: 443)
			add("DNS publics", refused ? "La connexion directe à Google DNS est refusée." : "Google DNS est joignable directement.", refused ? .good : .bad)
		}
		for service in inspection.services { await check(service) }
	}

	private func check(_ service: Inspection.Service) async {
		let title = service.name.replacingOccurrences(of: "Service : ", with: "")
		let addresses = await Probe.addresses(service.domain).filter { $0 != "127.0.0.1" && $0 != "::1" }
		if let path = await Probe.fetch("https://\(service.domain)/") {
			add(title, "\(service.domain) répond encore : \(path).", .bad)
			return
		}
		if !addresses.isEmpty {
			add(title, "\(service.domain) donne encore \(addresses[0]), mais la connexion échoue.", .bad)
			return
		}
		guard !service.addr.isEmpty else {
			add(title, service.learn ? "Nom bloqué. Aucune adresse apprise pour l'instant." : "Nom bloqué.", .good)
			return
		}
		let refused = await Probe.isRefused(service.addr, port: 443)
		add(title, refused ? "Nom bloqué, et adresse \(service.addr) refusée." : "Nom bloqué, mais \(service.addr) reste joignable.", refused ? .good : .bad)
	}
}

private enum Probe {
	/// Adresses données par le DNS d'iOS, comme pour n'importe quelle appli.
	static func addresses(_ host: String) async -> [String] {
		await Task.detached { () -> [String] in
			var hints = addrinfo()
			hints.ai_socktype = SOCK_STREAM
			var list: UnsafeMutablePointer<addrinfo>?
			guard getaddrinfo(host, nil, &hints, &list) == 0 else { return [] }
			defer { freeaddrinfo(list) }
			var found: [String] = []
			var item = list
			while let info = item?.pointee {
				var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
				if getnameinfo(info.ai_addr, info.ai_addrlen, &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 {
					found.append(String(cString: name))
				}
				item = info.ai_next
			}
			return found
		}.value
	}

	private final class Once: @unchecked Sendable {
		private let lock = NSLock()
		private var continuation: CheckedContinuation<Bool, Never>?

		init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }

		func finish(_ value: Bool) {
			lock.lock()
			defer { lock.unlock() }
			continuation?.resume(returning: value)
			continuation = nil
		}
	}

	/// Vrai si aucune connexion ne s'ouvre en 4 secondes.
	static func isRefused(_ address: String, port: UInt16) async -> Bool {
		guard let number = NWEndpoint.Port(rawValue: port) else { return false }
		let connection = NWConnection(host: NWEndpoint.Host(address), port: number, using: .tcp)
		let refused = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
			let once = Once(continuation)
			connection.stateUpdateHandler = { state in
				switch state {
				case .ready: once.finish(false)
				case .failed: once.finish(true)
				default: break
				}
			}
			let queue = DispatchQueue(label: "flodns.probe")
			connection.start(queue: queue)
			queue.asyncAfter(deadline: .now() + 4) { once.finish(true) }
		}
		connection.cancel()
		return refused
	}

	private final class Metrics: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
		var path = ""

		func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
			guard let last = metrics.transactionMetrics.last else { return }
			path = "\(last.remoteAddress ?? "adresse inconnue"), par \(last.isCellular ? "le réseau mobile" : "le Wi-Fi")"
		}
	}

	/// Ouvre la page comme le ferait un navigateur. Rend le chemin suivi si elle répond, nil si elle est bloquée.
	static func fetch(_ address: String) async -> String? {
		guard let url = URL(string: address) else { return nil }
		let configuration = URLSessionConfiguration.ephemeral
		configuration.timeoutIntervalForRequest = 8
		let session = URLSession(configuration: configuration)
		defer { session.invalidateAndCancel() }
		let metrics = Metrics()
		guard (try? await session.data(from: url, delegate: metrics)) != nil else { return nil }
		return metrics.path.isEmpty ? "chemin inconnu" : metrics.path
	}
}
