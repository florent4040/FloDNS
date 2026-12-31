import BackgroundTasks
import Foundation
import LocalAuthentication
import Network
import NetworkExtension
import Observation
import UserNotifications

struct EngineState: Decodable {
	struct ServerState: Decodable {
		var id: String
		var state: String
		var ms: Int
		/// Protocole réellement utilisé : DoH quand DoH3 ne passe pas sur le réseau.
		var proto: String?
	}

	struct Sample: Decodable {
		var t: Int
		var ms: Int
		var server: String
	}

	var servers: [ServerState]
	var samples: [Sample]
	var total: Int
	var cached: Int
	var blocked: Int
	var rule: String
	var allDown: Bool
	var last: EngineLog.Event?
	var filterEntries: Int
	var engine: String
	var memory: Int
	/// Fin de la pause des filtres, 0 sans pause.
	var pausedUntil: Int
	/// Nouvelle version de dnscrypt-proxy, vide si le moteur est à jour.
	var update: String
	/// Premier serveur utilisable sur le réseau en cours.
	var first: String
	var level: Int
	/// Bascules entre serveurs sur 24 heures, et la dernière.
	var switches: Int
	var switched: ServingSpan?
	/// Connexions refusées depuis le démarrage.
	var refused: Int
	var full: Bool

	var current: ServerState? { servers.first { $0.state == "current" } }
}

struct EngineLog: Decodable {
	struct Event: Decodable {
		var t: Int
		var kind: String
		var title: String
		var detail: String
	}

	struct Query: Decodable {
		var t: Int
		var name: String
		var type: String
		var source: String
		var status: String
		var ms: Int
	}

	var events: [Event] = []
	var queries: [Query] = []
	var details: [Event] = []
	var seq = 0
}

/// Période pendant laquelle le même serveur a servi, avec le même protocole et sur le même réseau.
struct ServingSpan: Decodable, Identifiable {
	var t: Int
	var end: Int
	var server: String
	var name: String
	var proto: String
	var iface: String
	var kind: String
	var why: String

	var id: String { "\(t) \(server) \(proto) \(iface)" }
	var start: Date { Date(timeIntervalSince1970: TimeInterval(t)) }
	var stop: Date { end == 0 ? Date() : Date(timeIntervalSince1970: TimeInterval(end)) }
}

private struct HistoryReply: Decodable {
	var spans: [ServingSpan]
}

struct DiskUse: Decodable {
	var log: Int
	var history: Int
	var stats: Int
	var lists: Int
}

struct Inspection: Decodable {
	struct Service: Decodable {
		var name: String
		var domain: String
		var addr: String
		var learn: Bool
	}

	var services: [Service]
	var noBypass: Bool
}

struct EngineStats: Decodable {
	struct Health: Decodable {
		var server: String
		var proto: String
		var iface: String
		var ok: Int
		var fail: Int
		var ms: Int
	}

	struct Day: Decodable {
		var day: String
		var total: Int
		var blocked: Int
	}

	struct Top: Decodable {
		var name: String
		var count: Int
	}

	var health: [Health]
	var days: [Day]
	var top: [Top]
}

struct RecentBlock: Decodable {
	var t: Int
	var name: String
	var source: String
}

private struct RecentReply: Decodable {
	var recent: [RecentBlock]
}

struct CatalogueEntry: Decodable, Identifiable {
	var name: String
	var desc: String
	var nofilter: Bool
	var server: Server?

	var id: String { name }

	private enum Keys: String, CodingKey {
		case name, desc, nofilter
	}

	init(from decoder: Decoder) throws {
		let values = try decoder.container(keyedBy: Keys.self)
		name = try values.decode(String.self, forKey: .name)
		desc = try values.decode(String.self, forKey: .desc)
		nofilter = try values.decode(Bool.self, forKey: .nofilter)
		let engine = try CatalogueServer(from: decoder)
		server = Server(engine: engine.server)
		server?.note = nofilter ? "sans filtre" : "filtré"
	}
}

private struct CatalogueServer: Decodable {
	var server = EngineConfig.Server()

	private enum Keys: String, CodingKey {
		case name, proto, url, host, ips, port, stamp, dnssec, nolog
	}

	init(from decoder: Decoder) throws {
		let values = try decoder.container(keyedBy: Keys.self)
		server.name = try values.decode(String.self, forKey: .name)
		server.proto = try values.decode(String.self, forKey: .proto)
		server.url = try values.decode(String.self, forKey: .url)
		server.host = try values.decode(String.self, forKey: .host)
		server.ips = try values.decodeIfPresent([String].self, forKey: .ips)
		server.port = try values.decode(Int.self, forKey: .port)
		server.stamp = try values.decode(String.self, forKey: .stamp)
		server.dnssec = try values.decode(Bool.self, forKey: .dnssec)
		server.nolog = try values.decode(Bool.self, forKey: .nolog)
	}
}

private struct Command: Encodable {
	var cmd: String
	var config: EngineConfig?
	var stamp: String?
	var path: String?
	var port: Int?
	var token: String?
	var action: String?
	var domain: String?
	var minutes: Int?
	var level: Int?
	var since: Int?
}

private struct TestReply: Decodable {
	var ms: Int?
	var error: String?
}

private struct LatestReply: Decodable {
	var latest: String?
	var newer: Bool?
	var error: String?
}

private struct StampReply: Decodable {
	var server: EngineConfig.Server?
	var error: String?
}

private struct CatalogueReply: Decodable {
	var entries: [CatalogueEntry]
}

enum UpdateCheck: Equatable {
	case checking
	case upToDate
	case available(String)
	case failed(String)
}

enum Latency: Equatable {
	case testing
	case ok(Int)
	case failed(String)
}

@MainActor @Observable
final class Store {
	/// Partagé avec les raccourcis, qui peuvent s'exécuter sans écran.
	static let shared = Store()
	nonisolated static let resumeTask = "app.flodns.reprise"

	var settings = AppSettings.load()
	var error: String?
	private(set) var status = NEVPNStatus.invalid
	private(set) var isOn = false
	private(set) var isBusy = false
	private(set) var nativeActivated = false
	/// Vrai quand iOS a désactivé FloDNS au profit d'un autre VPN.
	private(set) var isReplaced = false
	private(set) var hasOtherVPN = false
	private(set) var backupError: String?
	private(set) var state: EngineState?
	private(set) var log = EngineLog()
	private(set) var stats: EngineStats?
	private(set) var history: [ServingSpan] = []
	private(set) var storage: DiskUse?
	private(set) var recent: [RecentBlock] = []
	private(set) var radar: RadarReport?
	/// Enregistrement en cours, puis son résultat tant qu'il n'est pas fermé.
	private(set) var capture: Capture?
	var inquiry: Inquiry?
	private(set) var inquiries = Inquiry.load()
	private(set) var unlocked = false
	private(set) var updateCheck: UpdateCheck?
	private(set) var latency: [String: Latency] = [:]
	private(set) var catalogue: [CatalogueEntry] = []
	/// Raison pour laquelle l'état du moteur est illisible, après plusieurs essais.
	private(set) var linkError: String?

	@ObservationIgnored private var manager: NETunnelProviderManager?
	@ObservationIgnored private var applied: AppSettings?
	@ObservationIgnored private var pending: Task<Void, Never>?
	@ObservationIgnored private var link: (port: Int, token: String)?
	@ObservationIgnored private var failures = 0
	@ObservationIgnored private var loading: Task<Void, Never>?

	/// Lu dans le bundle : reste juste si Feather change l'identifiant à la signature.
	private let tunnelID = Bundle.main.builtInPlugInsURL
		.flatMap { Bundle(url: $0.appendingPathComponent("Tunnel.appex")) }?
		.bundleIdentifier

	/// Choix de l'utilisateur, conservé même quand iOS désactive FloDNS.
	private var wanted: Bool {
		get { UserDefaults.standard.bool(forKey: "wanted") }
		set { UserDefaults.standard.set(newValue, forKey: "wanted") }
	}

	var isConnected: Bool { status == .connected }

	/// Serveur qui répond en ce moment, ou nil si l'état du moteur n'est pas encore lu.
	var servingServer: Server? {
		if settings.mode == .native { return nativeActivated ? settings.nativeServer : nil }
		guard let id = state?.current?.id else { return nil }
		return settings.servers.first { $0.id == id }
	}

	/// Vrai quand un autre serveur que le premier est en service.
	var isRelayed: Bool {
		guard settings.mode == .relay, let state, let id = state.current?.id else { return false }
		return id != state.first
	}

	var isConnecting: Bool {
		isOn && settings.mode == .relay && (status == .connecting || status == .reasserting)
	}

	var tone: Tone {
		if !isOn { return .off }
		if settings.mode == .native { return nativeActivated ? .safe : .warning }
		guard isConnected else { return .off }
		return state?.allDown == true || isRelayed ? .warning : .safe
	}

	var statusText: String {
		if !isOn { return "Protection arrêtée" }
		if settings.mode == .native { return nativeActivated ? "Protégé" : "À activer dans iOS" }
		switch status {
		case .connected:
			if state?.allDown == true { return "Aucun serveur ne répond" }
			return isRelayed ? "Protégé par le relais" : "Protégé"
		case .connecting, .reasserting: return "Connexion…"
		case .disconnecting: return "Arrêt…"
		default:
			if isReplaced { return hasOtherVPN ? "Un autre VPN est actif" : "Reprise…" }
			return "En pause sur ce réseau"
		}
	}

	var statusDetail: String {
		if !isOn { return "Toucher le cercle pour activer" }
		if settings.mode == .native { return settings.nativeServer?.shortLabel ?? "Aucun serveur DoH ou DoT actif" }
		if isReplaced { return hasOtherVPN ? "FloDNS reprendra une fois ce VPN coupé" : "L'autre VPN est coupé" }
		if status == .disconnected || status == .invalid { return "D'après les règles de réseau" }
		guard isConnected else { return settings.activeServers.first?.shortLabel ?? "" }
		if let linkError { return "État du moteur illisible : \(linkError)" }
		guard let server = servingServer else { return "Lecture de l'état…" }
		let label = "\(server.name), \(state?.current?.proto ?? server.proto.rawValue)"
		if isRelayed, let first = settings.servers.first(where: { $0.id == state?.first }) {
			return "\(label). \(first.name) ne répond plus"
		}
		return label
	}

	// MARK: Démarrage

	func observe() async {
		await ready()
		for await _ in NotificationCenter.default.notifications(named: .NEVPNStatusDidChange) {
			statusChanged()
		}
	}

	/// Charge une seule fois la configuration d'iOS, puis relit l'état du tunnel.
	func ready() async {
		if loading == nil { loading = Task { await load() } }
		await loading?.value
		statusChanged()
	}

	private func load() async {
		do {
			manager = try await NETunnelProviderManager.loadAllFromPreferences().first
		} catch {
			self.error = Self.describe(error)
		}
		if
			let proto = manager?.protocolConfiguration as? NETunnelProviderProtocol,
			let text = proto.providerConfiguration?["config"] as? String,
			let config = EngineConfig.decode(text), config.port != 0
		{
			link = (config.port, config.token)
		}
		await loadNative()
		let hasNative = NEDNSSettingsManager.shared().dnsSettings != nil
		if UserDefaults.standard.object(forKey: "wanted") == nil {
			wanted = settings.mode == .native ? hasNative : manager?.isOnDemandEnabled ?? false
		}
		if settings.mode == .native {
			isOn = wanted && hasNative
		} else if let manager {
			isReplaced = wanted && !manager.isEnabled
			isOn = isReplaced || (manager.isEnabled && manager.isOnDemandEnabled)
		}
		applied = isOn ? settings : nil
		statusChanged()
		// Après une mise à jour, le tunnel doit recevoir une configuration au nouveau format.
		let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
		if isOn, !isReplaced, UserDefaults.standard.string(forKey: "build") != build { await toggle(true) }
		UserDefaults.standard.set(build, forKey: "build")
	}

	private func loadNative() async {
		try? await NEDNSSettingsManager.shared().loadFromPreferences()
		nativeActivated = NEDNSSettingsManager.shared().isEnabled
	}

	private func statusChanged() {
		let previous = status
		status = manager?.connection.status ?? .invalid
		if status == .connected {
			Task { await refresh() }
		} else {
			state = nil
			linkError = nil
			failures = 0
		}
		if status == .disconnected, previous == .connecting {
			manager?.connection.fetchLastDisconnectError { @Sendable error in
				guard let error else { return }
				let text = Self.describe(error)
				Task { @MainActor in self.error = text }
			}
		}
	}

	// MARK: Marche et arrêt

	func toggle(_ on: Bool) async {
		guard !isBusy else { return }
		isBusy = true
		defer { isBusy = false }
		error = nil
		do {
			if on {
				try await turnOn()
			} else {
				try await turnOff()
			}
		} catch {
			self.error = Self.describe(error)
			isOn = false
			applied = nil
		}
		statusChanged()
	}

	private func turnOn() async throws {
		guard !settings.activeServers.isEmpty else {
			throw Self.failure("Aucun serveur actif. Activer au moins un serveur dans l'onglet Serveurs.")
		}
		if settings.mode == .native {
			try await stopTunnel()
			try await saveNative()
		} else {
			if !settings.backup { try await removeNative() }
			do {
				try await saveTunnel()
			} catch where NEDNSSettingsManager.shared().dnsSettings != nil {
				// iOS peut refuser un VPN et un DNS natif dans la même appli (forum Apple 674464) : le tunnel passe d'abord.
				try await removeNative()
				try await saveTunnel()
				settings.backup = false
			}
			if settings.backup { await saveBackup(paused: false) }
		}
		isOn = true
		isReplaced = false
		wanted = true
		applied = settings
	}

	private func turnOff() async throws {
		try await stopTunnel()
		if settings.mode == .relay, settings.backup, NEDNSSettingsManager.shared().dnsSettings != nil {
			await saveBackup(paused: true)
		} else {
			try await removeNative()
		}
		isOn = false
		isReplaced = false
		wanted = false
		applied = nil
	}

	// MARK: Reprise après un autre VPN

	/// iOS n'évalue plus les règles d'une configuration désactivée par un autre VPN : seule l'appli peut la réactiver.
	func resume() async {
		guard isOn, !isBusy, settings.mode == .relay, let manager else { return }
		do { try await manager.loadFromPreferences() } catch { return }
		guard !isBusy, manager.protocolConfiguration != nil else { return }
		isReplaced = !manager.isEnabled
		hasOtherVPN = Self.findOtherVPN()
		guard isReplaced, !hasOtherVPN, error == nil else { return }
		// Un VPN en cours de connexion n'a pas encore d'adresse.
		try? await Task.sleep(for: .seconds(4))
		hasOtherVPN = Self.findOtherVPN()
		guard !Task.isCancelled, isOn, isReplaced, !isBusy, !hasOtherVPN else { return }
		await toggle(true)
	}

	/// iOS choisit l'heure du réveil, au plus tôt dans 30 minutes.
	func scheduleResume() {
		guard isOn, settings.mode == .relay, settings.wakes else {
			BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.resumeTask)
			return
		}
		let request = BGAppRefreshTaskRequest(identifier: Self.resumeTask)
		request.earliestBeginDate = Date(timeIntervalSinceNow: 1800)
		try? BGTaskScheduler.shared.submit(request)
	}

	/// Les tunnels internes d'iOS n'ont pas d'adresse IPv4. FloDNS étant désactivé, un utun en IPv4 est un autre VPN.
	private nonisolated static func findOtherVPN() -> Bool {
		var list: UnsafeMutablePointer<ifaddrs>?
		guard getifaddrs(&list) == 0 else { return true }
		defer { freeifaddrs(list) }
		var next = list
		while let item = next?.pointee {
			next = item.ifa_next
			guard let address = item.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
			if String(cString: item.ifa_name).hasPrefix("utun") { return true }
		}
		return false
	}

	private func saveTunnel() async throws {
		let manager = self.manager ?? NETunnelProviderManager()
		try? await manager.loadFromPreferences()
		var engine = settings.engine
		engine.port = Int.random(in: 49152...65000)
		engine.token = UUID().uuidString + UUID().uuidString
		let config = try JSONEncoder().encode(engine)
		let proto = NETunnelProviderProtocol()
		proto.providerBundleIdentifier = tunnelID
		proto.serverAddress = "FloDNS"
		proto.providerConfiguration = ["config": String(decoding: config, as: UTF8.self)]
		proto.includeAllNetworks = settings.killSwitch
		proto.excludeLocalNetworks = true
		// Ferme aussi les connexions déjà ouvertes vers un service qui vient d'être bloqué.
		proto.enforceRoutes = !settings.killSwitch && settings.blocksServices
		manager.protocolConfiguration = proto
		manager.localizedDescription = "FloDNS"
		manager.isEnabled = true
		manager.onDemandRules = settings.tunnelRules
		manager.isOnDemandEnabled = true
		try await manager.saveToPreferences()
		try await manager.loadFromPreferences()
		self.manager = manager
		link = (engine.port, engine.token)
		if manager.connection.status != .disconnected {
			manager.connection.stopVPNTunnel()
			for _ in 0..<25 where manager.connection.status != .disconnected {
				try? await Task.sleep(for: .milliseconds(200))
			}
		}
		// Avec une règle d'arrêt possible sur ce réseau, un démarrage forcé passerait outre : iOS applique les règles seul.
		if settings.mayPause(on: await Self.currentInterface()) { return }
		try? manager.connection.startVPNTunnel()
	}

	private static func currentInterface() async -> Rule.Interface {
		let monitor = NWPathMonitor()
		monitor.start(queue: .global())
		defer { monitor.cancel() }
		try? await Task.sleep(for: .milliseconds(300))
		return monitor.currentPath.usesInterfaceType(.wifi) ? .wifi : .cellular
	}

	private func stopTunnel() async throws {
		guard let manager else { return }
		// Sans relecture, enregistrer un ancien état réactiverait FloDNS et couperait l'autre VPN.
		try? await manager.loadFromPreferences()
		manager.isOnDemandEnabled = false
		try await manager.saveToPreferences()
		try await manager.loadFromPreferences()
		manager.connection.stopVPNTunnel()
	}

	private func saveBackup(paused: Bool) async {
		do {
			try await saveNative(paused: paused)
			backupError = nil
		} catch {
			backupError = Self.describe(error)
			try? await removeNative()
		}
	}

	private func saveNative(paused: Bool = false) async throws {
		guard let server = settings.nativeServer, let dns = server.nativeSettings else {
			throw Self.failure("Le mode natif d'iOS demande un serveur DoH ou DoT actif.")
		}
		let native = NEDNSSettingsManager.shared()
		native.localizedDescription = "FloDNS, \(server.name)"
		native.dnsSettings = dns
		native.onDemandRules = paused ? AppSettings.pausedRules : settings.nativeRules
		do {
			try await native.saveToPreferences()
		} catch let error as NSError where error.domain == "NEConfigurationErrorDomain" && error.code == 9 {
			// Rien n'a changé.
		}
		await loadNative()
	}

	private func removeNative() async throws {
		let native = NEDNSSettingsManager.shared()
		guard native.dnsSettings != nil else { return }
		try await native.removeFromPreferences()
		nativeActivated = false
	}

	private var needsApply: Bool {
		guard let applied else { return true }
		return settings.differs(from: applied)
	}

	/// Pour les raccourcis : applique tout de suite, sans attendre l'écran.
	func use(_ profile: Profile) async {
		settings.switchProfile(to: profile.id)
		settings.save()
		pending?.cancel()
		if isOn, !isReplaced, needsApply { await toggle(true) }
	}

	/// Enregistre, puis applique les changements une fois l'utilisateur arrêté de modifier.
	func settingsChanged() {
		settings.save()
		pending?.cancel()
		guard isOn, !isReplaced, needsApply else { return }
		pending = Task {
			try? await Task.sleep(for: .seconds(2))
			guard !Task.isCancelled, isOn, !isReplaced, needsApply else { return }
			await toggle(true)
		}
	}

	// MARK: Échanges avec le tunnel

	func poll() async {
		var round = 0
		while !Task.isCancelled {
			if let status = manager?.connection.status, status != self.status { statusChanged() }
			if settings.mode == .native || settings.backup, round % 5 == 0 { await loadNative() }
			round += 1
			if settings.mode == .relay {
				if isConnected { await refresh() } else { await resume() }
			}
			try? await Task.sleep(for: .seconds(2))
		}
	}

	func refresh() async {
		guard let data = await remote("state") else { return }
		if let state = try? JSONDecoder().decode(EngineState.self, from: data) {
			self.state = state
			linkError = nil
			failures = 0
			if state.level != settings.logLevel.rawValue { _ = await remote("level", level: settings.logLevel.rawValue) }
			return
		}
		failures += 1
		if failures >= 3 {
			state = nil
			linkError = (try? JSONDecoder().decode(TestReply.self, from: data))?.error ?? "Réponse illisible"
		}
	}

	func refreshLog() async {
		guard let data = await remote("log", since: log.seq) else { return }
		if let log = try? JSONDecoder().decode(EngineLog.self, from: data) { self.log = log }
	}

	func clearLog() async {
		_ = await remote("clear")
		await refreshLog()
	}

	/// Journal, historique, statistiques et fichiers exportés.
	func wipe() async {
		_ = await remote("wipe")
		try? FileManager.default.removeItem(at: LogFile.folder)
		log = EngineLog()
		history = []
		stats = nil
		radar = nil
		inquiries = []
		inquiry = nil
		saveInquiries()
		TripRecorder.shared.clear()
		await refresh()
	}

	func refreshHistory() async {
		guard let data = await remote("history") else { return }
		if let reply = try? JSONDecoder().decode(HistoryReply.self, from: data) { history = reply.spans }
	}

	func clearHistory() async {
		_ = await remote("clearHistory")
		await refreshHistory()
	}

	func refreshStorage() async {
		guard let data = await remote("storage") else { return }
		if let storage = try? JSONDecoder().decode(DiskUse.self, from: data) { self.storage = storage }
	}

	func inspect() async -> Inspection? {
		guard let data = await remote("inspect") else { return nil }
		return try? JSONDecoder().decode(Inspection.self, from: data)
	}

	func refreshStats() async {
		guard let data = await remote("stats") else { return }
		if let stats = try? JSONDecoder().decode(EngineStats.self, from: data) { self.stats = stats }
	}

	func clearStats() async {
		_ = await remote("clearStats")
		await refreshStats()
	}

	func refreshRecent() async {
		guard let data = await remote("recent") else { return }
		if let reply = try? JSONDecoder().decode(RecentReply.self, from: data) { recent = reply.recent.reversed() }
	}

	/// 0 minute met fin à la pause. Rend faux si le moteur n'a pas répondu.
	@discardableResult
	func pauseFilters(minutes: Int) async -> Bool {
		guard let data = await remote("pause", minutes: minutes) else { return false }
		await refresh()
		guard let reply = try? JSONDecoder().decode(TestReply.self, from: data) else { return false }
		return reply.error == nil
	}

	/// Débloque tout de suite, puis enregistre le domaine si c'est pour toujours.
	func allow(_ domain: String, forever: Bool) async {
		_ = await remote("allow", domain: domain, minutes: 10)
		if forever, !settings.allowed.contains(domain) { settings.allowed.append(domain) }
		await refreshRecent()
	}

	private func remote(_ action: String, domain: String? = nil, minutes: Int? = nil, level: Int? = nil, since: Int? = nil) async -> Data? {
		guard status == .connected, let link else { return nil }
		return await Self.local(
			Command(
				cmd: "remote", port: link.port, token: link.token, action: action, domain: domain, minutes: minutes, level: level,
				since: since))
	}

	// MARK: Radar et enquête

	func refreshRadar() async {
		guard let data = await remote("radar") else { return }
		if let report = try? JSONDecoder().decode(RadarReport.self, from: data) { radar = report }
	}

	func clearRadar() async {
		_ = await remote("clearRadar")
		await refreshRadar()
	}

	func startInquiry() async {
		inquiry = nil
		capture = await captured("captureStart")
		if capture == nil { error = "FloDNS n'est pas actif : l'enquête a besoin du tunnel." }
	}

	/// Relit l'enregistrement. S'il s'est arrêté seul, son résultat est gardé.
	func refreshInquiry() async {
		guard let current = await captured("capture") else { return }
		capture = current.on ? current : nil
		if !current.on, !current.seen.isEmpty { await stopInquiry() }
	}

	func stopInquiry() async {
		guard let result = await captured("captureStop") else { return }
		capture = nil
		let start = Date(timeIntervalSince1970: TimeInterval(result.started))
		inquiry = Inquiry(date: start, seconds: min(600, Int(Date().timeIntervalSince(start))), seen: result.seen)
	}

	func keep(_ inquiry: Inquiry) {
		inquiries.removeAll { $0.id == inquiry.id }
		inquiries.insert(inquiry, at: 0)
		inquiries = Array(inquiries.prefix(20))
		saveInquiries()
	}

	func removeInquiries(at offsets: IndexSet) {
		inquiries.remove(atOffsets: offsets)
		saveInquiries()
	}

	private func saveInquiries() { LocalFile.write(inquiries, to: Inquiry.file) }

	private func captured(_ action: String) async -> Capture? {
		guard let data = await remote(action) else { return nil }
		return try? JSONDecoder().decode(Capture.self, from: data)
	}

	// MARK: Mise à jour du moteur

	/// Trouvée par le bouton ou par la vérification automatique.
	var availableUpdate: String? {
		if case .available(let version)? = updateCheck { return version }
		guard let version = state?.update, !version.isEmpty else { return nil }
		return version
	}

	func checkUpdate() async {
		updateCheck = .checking
		let data = await Self.local(Command(cmd: "latest"))
		let reply = try? JSONDecoder().decode(LatestReply.self, from: data)
		if let latest = reply?.latest {
			updateCheck = reply?.newer == true ? .available(latest) : .upToDate
		} else {
			updateCheck = .failed(reply?.error ?? "Pas de réponse")
		}
	}

	// MARK: Alertes et verrouillage

	func setNotify(_ on: Bool) async {
		guard on else {
			settings.notify = false
			return
		}
		let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) ?? false
		settings.notify = granted
		if !granted { error = "Notifications refusées. Les autoriser dans Réglages, Apps, FloDNS." }
	}

	func setLock(_ on: Bool) async {
		if await authenticate() {
			settings.lock = on
			unlocked = true
		}
	}

	func unlock() async {
		if await authenticate() { unlocked = true }
	}

	func relock() { unlocked = false }

	private func authenticate() async -> Bool {
		let context = LAContext()
		let reason = "Accéder au journal et aux réglages"
		return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
	}

	// MARK: Moteur dans l'appli : tests, liens, catalogue

	private nonisolated static func local(_ command: Command) async -> Data {
		guard let json = try? JSONEncoder().encode(command) else { return Data() }
		return await Task.detached(priority: .userInitiated) { Engine.command(json) }.value
	}

	func test(_ server: Server) async {
		latency[server.id] = .testing
		var config = EngineConfig()
		config.servers = [server.engine]
		config.timeoutMs = 5000
		config.anonymize = settings.anonymize
		config.localize(folder: "test")
		let data = await Self.local(Command(cmd: "test", config: config))
		let reply = try? JSONDecoder().decode(TestReply.self, from: data)
		if let ms = reply?.ms {
			latency[server.id] = .ok(ms)
		} else {
			latency[server.id] = .failed(reply?.error ?? "Pas de réponse")
		}
	}

	func testAll() async {
		for server in settings.servers where server.isComplete {
			await test(server)
		}
	}

	func server(from stamp: String) async throws -> Server {
		let data = await Self.local(Command(cmd: "stamp", stamp: stamp))
		let reply = try JSONDecoder().decode(StampReply.self, from: data)
		guard let engine = reply.server, let server = Server(engine: engine) else {
			throw Self.failure(reply.error ?? "Lien illisible")
		}
		return server
	}

	func loadCatalogue() async {
		guard catalogue.isEmpty, let path = Bundle.main.path(forResource: "public-resolvers", ofType: "md") else { return }
		let data = await Self.local(Command(cmd: "catalogue", path: path))
		catalogue = (try? JSONDecoder().decode(CatalogueReply.self, from: data))?.entries ?? []
	}

	// MARK: Réglages

	func add(_ server: Server) {
		guard !settings.servers.contains(where: { $0.id == server.id }) else { return }
		settings.servers.append(server)
	}

	func has(_ server: Server) -> Bool {
		settings.servers.contains { saved in
			saved.id == server.id
				|| (server.proto.usesURL && saved.url == server.url)
				|| (server.proto.usesHost && saved.host == server.host)
				|| (server.proto.usesStamp && saved.stamp == server.stamp)
		}
	}

	func importSettings(from url: URL) {
		let secured = url.startAccessingSecurityScopedResource()
		defer { if secured { url.stopAccessingSecurityScopedResource() } }
		guard let data = try? Data(contentsOf: url), let imported = AppSettings.decode(data) else {
			error = "Ce fichier n'est pas une configuration FloDNS."
			return
		}
		settings = imported
	}

	nonisolated static func describe(_ error: Error) -> String {
		let error = error as NSError
		return error.domain == "FloDNS" ? error.localizedDescription : "\(error.localizedDescription) (\(error.domain) \(error.code))"
	}

	nonisolated static func failure(_ message: String) -> NSError {
		NSError(domain: "FloDNS", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
	}
}
