import Foundation

enum Proto: String, Codable, CaseIterable, Identifiable {
	case doh = "DoH"
	case doh3 = "DoH3"
	case dot = "DoT"
	case doq = "DoQ"
	case dnscrypt = "DNSCrypt"
	case odoh = "ODoH"

	var id: String { rawValue }
	var usesURL: Bool { self == .doh || self == .doh3 }
	var usesHost: Bool { self == .dot || self == .doq }
	var usesStamp: Bool { self == .dnscrypt || self == .odoh }
	var defaultPort: Int { usesHost ? 853 : 443 }

	var help: String {
		switch self {
		case .doh: "DNS over HTTPS. Se fond dans le trafic web."
		case .doh3: "DNS over HTTPS sur HTTP/3. Résiste mieux aux changements de réseau."
		case .dot: "DNS over TLS. Simple et rapide, parfois bloqué par un Wi-Fi public."
		case .doq: "DNS over QUIC. Conçu pour les réseaux mobiles, parfois bloqué par un Wi-Fi public."
		case .dnscrypt: "Compatible avec les relais anonymes."
		case .odoh: "DoH via un relais : le serveur ne voit pas l'adresse IP de l'iPhone."
		}
	}
}

enum IPMode: String, Codable, CaseIterable, Identifiable {
	case all = ""
	case v4, v6, v4first, v6first

	var id: String { rawValue }
	var label: String {
		switch self {
		case .all: "IPv4 et IPv6"
		case .v4: "IPv4 seulement"
		case .v6: "IPv6 seulement"
		case .v4first: "IPv4 d'abord"
		case .v6first: "IPv6 d'abord"
		}
	}
}

struct Server: Codable, Identifiable, Equatable, Hashable {
	var id = UUID().uuidString
	var name = ""
	var place = ""
	var note = ""
	var proto = Proto.doh
	var url = ""
	var host = ""
	var ips: [String] = []
	var port = 0
	var stamp = ""
	var dnssec = true
	var nolog = true
	var enabled = true
	/// Protocole en réseau mobile, nil pour garder le même partout.
	var mobileProto: Proto?
	/// Serveur d'origine d'une copie : garde la liste des protocoles qu'il propose.
	var base: String?
	var ipMode = IPMode.all
	var network = Rule.Interface.any
	/// Secondes avant de soupçonner une panne, 0 pour le réglage général.
	var timeout = 0
	var usesGet = false
	/// Un serveur DoH3 continue en DoH quand DoH3 ne passe pas.
	var fallsBack = true
	var requiresTLS13 = false

	var subtitle: String {
		var parts = [place, proto.rawValue, note]
		if !proto.usesStamp, ipMode != .all { parts.append(ipMode.label) }
		if network != .any { parts.append(network == .wifi ? "Wi-Fi seulement" : "réseau mobile seulement") }
		return parts.filter { !$0.isEmpty }.joined(separator: ", ")
	}

	var shortLabel: String { "\(name), \(proto.rawValue)" }

	var flag: String? {
		Self.flags[place.trimmingCharacters(in: .whitespaces).lowercased()]
	}

	/// « suisse » donne 🇨🇭, pour tous les pays.
	private static let flags: [String: String] = {
		let french = Locale(identifier: "fr_FR")
		var result: [String: String] = [:]
		for region in Locale.Region.isoRegions where region.identifier.count == 2 {
			guard let name = french.localizedString(forRegionCode: region.identifier) else { continue }
			let letters = region.identifier.unicodeScalars.compactMap { Unicode.Scalar(127_397 + $0.value) }
			result[name.lowercased()] = String(String.UnicodeScalarView(letters))
		}
		return result
	}()

	/// Adresses utilisables, selon le choix IPv4 ou IPv6.
	var usableIPs: [String] {
		let v4 = ips.filter { !$0.contains(":") }
		let v6 = ips.filter { $0.contains(":") }
		switch ipMode {
		case .all: return ips
		case .v4: return v4
		case .v6: return v6
		case .v4first: return v4 + v6
		case .v6first: return v6 + v4
		}
	}

	var isComplete: Bool {
		if name.trimmingCharacters(in: .whitespaces).isEmpty { return false }
		if proto.usesURL { return URL(string: url)?.host != nil && url.hasPrefix("https://") }
		if proto.usesHost { return host.contains(".") }
		return stamp.hasPrefix("sdns://")
	}

	var engine: EngineConfig.Server {
		EngineConfig.Server(
			id: id, name: name, proto: proto.rawValue, url: url, host: host, ips: ips,
			port: port, stamp: stamp, dnssec: dnssec, nolog: nolog,
			mobileProto: proto.usesStamp ? "" : mobileProto?.rawValue ?? "", ipMode: ipMode.rawValue,
			network: network == .any ? "" : network.rawValue, timeoutMs: timeout * 1000, get: usesGet,
			noFallback: !fallsBack, tls13: requiresTLS13)
	}

	init() {}

	/// Une option ajoutée dans une nouvelle version prend sa valeur par défaut.
	init(from decoder: Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		id = try values.decode(String.self, forKey: .id)
		name = try values.decode(String.self, forKey: .name)
		proto = try values.decode(Proto.self, forKey: .proto)
		place = try values.decodeIfPresent(String.self, forKey: .place) ?? ""
		note = try values.decodeIfPresent(String.self, forKey: .note) ?? ""
		url = try values.decodeIfPresent(String.self, forKey: .url) ?? ""
		host = try values.decodeIfPresent(String.self, forKey: .host) ?? ""
		ips = try values.decodeIfPresent([String].self, forKey: .ips) ?? []
		port = try values.decodeIfPresent(Int.self, forKey: .port) ?? 0
		stamp = try values.decodeIfPresent(String.self, forKey: .stamp) ?? ""
		dnssec = try values.decodeIfPresent(Bool.self, forKey: .dnssec) ?? true
		nolog = try values.decodeIfPresent(Bool.self, forKey: .nolog) ?? true
		enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
		mobileProto = try values.decodeIfPresent(Proto.self, forKey: .mobileProto)
		base = try values.decodeIfPresent(String.self, forKey: .base)
		ipMode = try values.decodeIfPresent(IPMode.self, forKey: .ipMode) ?? .all
		network = try values.decodeIfPresent(Rule.Interface.self, forKey: .network) ?? .any
		timeout = try values.decodeIfPresent(Int.self, forKey: .timeout) ?? 0
		usesGet = try values.decodeIfPresent(Bool.self, forKey: .usesGet) ?? false
		fallsBack = try values.decodeIfPresent(Bool.self, forKey: .fallsBack) ?? true
		requiresTLS13 = try values.decodeIfPresent(Bool.self, forKey: .requiresTLS13) ?? false
	}

	/// Copie indépendante, désactivée pour ne rien changer avant d'être réglée.
	func copy(named name: String) -> Server {
		var copy = self
		copy.id = UUID().uuidString
		copy.base = base ?? id
		copy.name = name
		copy.enabled = false
		return copy
	}

	init(
		id: String, name: String, place: String, note: String, proto: Proto, url: String = "", host: String = "",
		ips: [String] = [], port: Int = 0, stamp: String = "", nolog: Bool = true, enabled: Bool = true
	) {
		self.id = id
		self.name = name
		self.place = place
		self.note = note
		self.proto = proto
		self.url = url
		self.host = host
		self.ips = ips
		self.port = port
		self.stamp = stamp
		self.nolog = nolog
		self.enabled = enabled
	}

	init?(engine: EngineConfig.Server) {
		guard let proto = Proto(rawValue: engine.proto) else { return nil }
		name = engine.name
		self.proto = proto
		url = engine.url
		host = engine.host
		ips = engine.ips ?? []
		port = engine.port
		stamp = engine.stamp
		dnssec = engine.dnssec
		nolog = engine.nolog
	}

	/// Protocoles annoncés par l'exploitant, du préféré au moins bon. Vérifié sur leurs sites en décembre 2026.
	private static let offered: [String: [Proto]] = [
		"digitale": [.doh3, .doq, .doh, .dot],
		"quad9": [.doh3, .doq, .doh, .dot],
		"switch": [.doh, .dot],
		"applied": [.dot],
		"nwps": [.dnscrypt],
		"cznic": [.doh, .dot],
		"restena": [.doh, .dot],
	]

	/// Protocoles à proposer : ceux du serveur s'il est connu, sinon tous.
	var protos: [Proto] {
		let known = Self.offered[base ?? id] ?? Proto.allCases
		return known.contains(proto) ? known : [proto] + known
	}

	/// DNSCrypt et ODoH passent par un lien sdns://, pas par un simple changement de protocole.
	var mobileProtos: [Proto] { proto.usesStamp ? [] : protos.filter { !$0.usesStamp && $0 != proto } }

	static let preselection: [Server] = [
		Server(
			id: "digitale", name: "Digitale Gesellschaft", place: "Suisse", note: "sans filtre", proto: .doh3,
			url: "https://dns.digitale-gesellschaft.ch/dns-query",
			ips: ["185.95.218.42", "185.95.218.43", "2a05:fc84::42", "2a05:fc84::43"]),
		Server(
			id: "applied", name: "Applied Privacy", place: "Autriche", note: "sans filtre", proto: .dot,
			host: "dot1.applied-privacy.net", ips: ["146.255.56.98", "2a02:1b8:10:234::2"], port: 443),
		Server(
			id: "nwps", name: "NWPS.fi", place: "Finlande", note: "sans filtre", proto: .dnscrypt,
			stamp: "sdns://AQcAAAAAAAAAEzk1LjIxNi4xMzguMTQxOjg0NDMguorzbtc_JWEU0KBhGLZWuvInIeGd-R5CcEHYS-SIz7cXMi5kbnNjcnlwdC1jZXJ0Lm53cHMuZmk"),
		// Archive les noms demandés sous forme agrégée : pas « sans journaux ».
		Server(
			id: "switch", name: "SWITCH", place: "Suisse", note: "anti-malware", proto: .doh,
			url: "https://dns.switch.ch/dns-query",
			ips: ["130.59.31.248", "130.59.31.251", "2001:620:0:ff::2", "2001:620:0:ff::3"], nolog: false, enabled: false),
		Server(
			id: "quad9", name: "Quad9", place: "Suisse", note: "anti-malware", proto: .doh3,
			url: "https://dns.quad9.net/dns-query", ips: ["9.9.9.9", "149.112.112.112", "2620:fe::fe", "2620:fe::9"],
			enabled: false),
	]

	static let suggestions: [Server] = [
		Server(
			id: "cznic", name: "CZ.NIC", place: "Tchéquie", note: "association", proto: .doh,
			url: "https://odvr.nic.cz/dns-query", ips: ["185.43.135.1", "193.17.47.1"]),
		Server(
			id: "restena", name: "Restena", place: "Luxembourg", note: "fondation", proto: .doh,
			url: "https://dnspub.restena.lu/dns-query", ips: ["158.64.1.29"]),
	]
}

struct Rule: Codable, Identifiable, Equatable, Hashable {
	enum Interface: String, Codable, CaseIterable, Identifiable {
		case any, wifi, cellular
		var id: String { rawValue }
		var label: String {
			switch self {
			case .any: "Toutes"
			case .wifi: "Wi-Fi"
			case .cellular: "Réseau mobile"
			}
		}
		var symbol: String {
			switch self {
			case .any: "network"
			case .wifi: "wifi"
			case .cellular: "antenna.radiowaves.left.and.right"
			}
		}
	}

	enum Action: String, Codable, CaseIterable, Identifiable {
		case apply, skip, except
		var id: String { rawValue }
		var label: String {
			switch self {
			case .apply: "Appliquer"
			case .skip: "Ne pas appliquer"
			case .except: "Appliquer sauf domaines exclus"
			}
		}
	}

	var id = UUID().uuidString
	var name = "Nouvelle règle"
	var interface = Interface.wifi
	var ssids: [String] = []
	var searchDomains: [String] = []
	var dnsServers: [String] = []
	var probeURL = ""
	var action = Action.skip
	var excluded: [String] = []

	var summary: String {
		var parts = [interface.label]
		if !ssids.isEmpty && interface != .cellular { parts.append("« " + ssids.joined(separator: " », « ") + " »") }
		if !searchDomains.isEmpty || !dnsServers.isEmpty || !probeURL.isEmpty { parts.append("autres conditions") }
		return parts.joined(separator: " ")
	}

	var actionSummary: String {
		action == .except ? "Appliquer sauf \(excluded.count) domaine\(excluded.count > 1 ? "s" : "")" : action.label
	}
}

struct BlockList: Codable, Identifiable, Equatable {
	var id = UUID().uuidString
	var name: String
	var detail: String
	var url: String
	var enabled = true
	var custom = false
}

struct Pair: Codable, Identifiable, Equatable {
	var id = UUID().uuidString
	var name = ""
	var value = ""
}

struct Schedule: Codable, Identifiable, Equatable {
	var id = UUID().uuidString
	var name = "Nouvel horaire"
	var days = [1, 2, 3, 4, 5]
	var from = 22 * 60
	var to = 7 * 60
	var domains: [String] = []
	var services: [String]?

	static func text(_ minutes: Int) -> String {
		String(format: "%d:%02d", minutes / 60, minutes % 60)
	}
}

/// « Digitale » donne « Digitale 2 », puis « Digitale 3 ».
func nextName(_ name: String, among names: [String]) -> String {
	var words = name.split(separator: " ").map(String.init)
	if words.count > 1, let last = words.last, Int(last) != nil { words.removeLast() }
	let stem = words.joined(separator: " ")
	var number = 2
	while names.contains("\(stem) \(number)") { number += 1 }
	return "\(stem) \(number)"
}

struct Profile: Codable, Identifiable, Equatable {
	var id = UUID().uuidString
	var name: String
	var servers: [Server]
	var timeout = 3
	var tries = 2
	var returnToFirst = true
	var reopen = true
	var fallbackSystem = false
	var requireDNSSEC = true
	var requireNoLog = true
	var anonymize = false
	var ephemeral = false
}

enum LogLevel: Int, Codable, CaseIterable, Identifiable {
	case none, major, normal, detailed, debug

	var id: Int { rawValue }
	var label: String {
		switch self {
		case .none: "Aucun"
		case .major: "Essentiel"
		case .normal: "Normal"
		case .detailed: "Détaillé"
		case .debug: "Débogage"
		}
	}
	var help: String {
		switch self {
		case .none: "Rien n'est enregistré."
		case .major: "Pannes, relais et erreurs."
		case .normal: "En plus : réseau, protocole, filtres, et requêtes bloquées ou échouées."
		case .detailed: "En plus : toutes les requêtes, donc les sites consultés."
		case .debug: "En plus : chaque essai et chaque contrôle du moteur. À réserver à la recherche d'un problème."
		}
	}
}

struct AppSettings: Codable, Equatable {
	enum Mode: String, Codable {
		case relay, native
	}

	var mode = Mode.relay
	/// Serveurs du profil actif. Sa copie dans profiles n'est mise à jour qu'au changement de profil.
	var servers = Server.preselection
	var profiles = [Profile(id: "main", name: "Principal", servers: Server.preselection)]
	var profileID = "main"
	/// Format des réglages : 1 depuis la 0.3.2, 2 depuis la 0.4.0, 3 depuis la 0.5.0, 4 depuis la 0.6.0.
	var revision = 4
	var rules: [Rule] = []
	var applyByDefault = true

	var timeout = 3
	var tries = 2
	var returnToFirst = true
	var reopen = true
	var fallbackSystem = false

	var requireDNSSEC = true
	var requireNoLog = true
	var anonymize = false
	var ephemeral = false
	/// Coupe-circuit : tout le trafic passe par le tunnel, et rien ne sort sans lui.
	var killSwitch = false
	var noBypass = true
	/// DNS natif d'iOS, qui sert quand le tunnel a été remplacé par un autre VPN puis que celui-ci se coupe.
	var backup = true
	var rebind = false
	var hideScreen = true
	/// Réveil de l'appli par iOS, pour reprendre après un autre VPN.
	var wakes = true
	var cacheSize = 4096

	var lists = [
		BlockList(
			id: "light", name: "Publicités et traqueurs", detail: "HaGeZi Light",
			url: "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/light-onlydomains.txt", enabled: false),
		BlockList(
			id: "tif", name: "Menaces", detail: "HaGeZi Threat Intelligence, version mini",
			url: "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/tif.mini-onlydomains.txt", enabled: false),
		BlockList(
			id: "oisd", name: "Publicités, liste réduite", detail: "OISD Small",
			url: "https://small.oisd.nl/domainswild2", enabled: false),
		BlockList(
			id: "apple", name: "Pistage par Apple", detail: "HaGeZi Native Tracker, Apple",
			url: "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/native.apple-onlydomains.txt", enabled: false),
		BlockList(
			id: "tiktok", name: "Pistage par TikTok", detail: "HaGeZi Native Tracker, dans toutes les applis",
			url: "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/native.tiktok-onlydomains.txt", enabled: false),
		BlockList(
			id: "doh", name: "Serveurs DNS publics", detail: "HaGeZi DoH, complète « Empêcher le contournement »",
			url: "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/doh-onlydomains.txt", enabled: false),
	]
	var services: [String] = []
	/// Bloque tout le réseau de Meta quand Instagram ou Facebook est bloqué.
	var strictMeta = false
	var blocked: [String] = []
	var allowed: [String] = []
	var blockedIPs: [String] = []
	var cloaks: [Pair] = []
	var forwards: [Pair] = []
	var schedules: [Schedule] = []
	var blockIPv6 = false
	var blockUnqualified = true
	var blockUndelegated = true

	var logLevel = LogLevel.normal
	var keepDays = 7
	var maxQueries = 1000
	var keepQueries = false
	var blockStats = false
	var notify = false
	var lock = false
	var checkUpdates = true
	/// Heures entre deux recherches de mise à jour.
	var updateHours = 24

	// Éteints au départ : rien ne consomme sans avoir été choisi.
	var radar = false
	var inquiry = false
	var trips = false
	/// Fond de carte d'Apple, sinon simple tracé.
	var tripMap = true
	var nightFrom = 23
	var nightTo = 7
	var theme = "aurore"
	var animated = true

	// MARK: Profils

	var profileName: String { profiles.first { $0.id == profileID }?.name ?? "" }

	private mutating func storeProfile() {
		guard let index = profiles.firstIndex(where: { $0.id == profileID }) else { return }
		profiles[index] = Profile(
			id: profileID, name: profiles[index].name, servers: servers, timeout: timeout, tries: tries,
			returnToFirst: returnToFirst, reopen: reopen, fallbackSystem: fallbackSystem, requireDNSSEC: requireDNSSEC,
			requireNoLog: requireNoLog, anonymize: anonymize, ephemeral: ephemeral)
	}

	mutating func switchProfile(to id: String) {
		guard id != profileID, let profile = profiles.first(where: { $0.id == id }) else { return }
		storeProfile()
		profileID = id
		servers = profile.servers
		timeout = profile.timeout
		tries = profile.tries
		returnToFirst = profile.returnToFirst
		reopen = profile.reopen
		fallbackSystem = profile.fallbackSystem
		requireDNSSEC = profile.requireDNSSEC
		requireNoLog = profile.requireNoLog
		anonymize = profile.anonymize
		ephemeral = profile.ephemeral
	}

	mutating func duplicateProfile(_ id: String) {
		storeProfile()
		guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
		var copy = profiles[index]
		copy.id = UUID().uuidString
		copy.name = nextName(copy.name, among: profiles.map(\.name))
		profiles.insert(copy, at: index + 1)
	}

	mutating func renameProfile(_ id: String, to name: String) {
		let name = name.trimmingCharacters(in: .whitespaces)
		guard !name.isEmpty, let index = profiles.firstIndex(where: { $0.id == id }) else { return }
		profiles[index].name = name
	}

	mutating func deleteProfile(_ id: String) {
		guard profiles.count > 1 else { return }
		if id == profileID, let other = profiles.first(where: { $0.id != id }) { switchProfile(to: other.id) }
		profiles.removeAll { $0.id == id }
	}

	// MARK: Copies

	mutating func duplicateServer(_ id: String) {
		guard let index = servers.firstIndex(where: { $0.id == id }) else { return }
		let name = nextName(servers[index].name, among: servers.map(\.name))
		servers.insert(servers[index].copy(named: name), at: index + 1)
	}

	mutating func duplicateRule(_ id: String) {
		guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
		var copy = rules[index]
		copy.id = UUID().uuidString
		copy.name = nextName(copy.name, among: rules.map(\.name))
		rules.insert(copy, at: index + 1)
	}

	mutating func duplicateSchedule(_ id: String) {
		guard let index = schedules.firstIndex(where: { $0.id == id }) else { return }
		var copy = schedules[index]
		copy.id = UUID().uuidString
		copy.name = nextName(copy.name, among: schedules.map(\.name))
		schedules.insert(copy, at: index + 1)
	}

	/// Vrai si le tunnel doit recevoir une nouvelle configuration. Renommer un profil n'en a pas besoin.
	func differs(from other: AppSettings) -> Bool {
		// Le niveau du journal se change sans redémarrer le tunnel.
		var target = other.engine
		target.logLevel = logLevel.rawValue
		return mode != other.mode || rules != other.rules || applyByDefault != other.applyByDefault || backup != other.backup
			|| engine != target
	}

	var blocksServices: Bool {
		!services.isEmpty || schedules.contains { !($0.services ?? []).isEmpty }
	}

	var hasFilters: Bool {
		!services.isEmpty || !blocked.isEmpty || !blockedIPs.isEmpty || lists.contains(where: \.enabled)
			|| schedules.contains { !$0.domains.isEmpty || !($0.services ?? []).isEmpty }
	}

	/// Vrai si une règle peut arrêter FloDNS sur ce type de réseau : iOS décide alors seul du démarrage.
	func mayPause(on interface: Rule.Interface) -> Bool {
		!applyByDefault || rules.contains { $0.action == .skip && ($0.interface == .any || $0.interface == interface) }
	}

	var activeServers: [Server] {
		servers.filter { $0.enabled && $0.isComplete && (!requireDNSSEC || $0.dnssec) && (!requireNoLog || $0.nolog) }
	}

	/// Le DNS natif d'iOS ne connaît que DoH et DoT.
	var nativeServer: Server? {
		activeServers.first { $0.proto.usesURL || $0.proto == .dot }
	}

	var engine: EngineConfig {
		var c = EngineConfig()
		c.servers = activeServers.map(\.engine)
		c.timeoutMs = timeout * 1000
		c.tries = tries
		c.returnToFirst = returnToFirst
		c.reopen = reopen
		c.fallbackSystem = fallbackSystem
		c.anonymize = anonymize
		c.ephemeral = ephemeral
		c.cacheSize = cacheSize
		c.lists = lists.filter(\.enabled).map { EngineConfig.List(name: $0.name, url: $0.url) }
		c.services = Service.engine(services, strictMeta: strictMeta)
		c.full = killSwitch
		c.noBypass = noBypass
		c.known = servers.flatMap(\.usableIPs)
		c.rebind = rebind
		c.maxQueries = maxQueries
		c.keepQueries = keepQueries
		c.blockStats = blockStats
		c.notify = notify
		c.updateHours = checkUpdates ? updateHours : 0
		c.blocked = blocked
		c.allowed = allowed
		c.blockedIPs = blockedIPs
		c.cloaks = cloaks.map { EngineConfig.Pair(name: $0.name, value: $0.value) }
		c.forwards = forwards.map { EngineConfig.Pair(name: $0.name, value: $0.value) }
		c.schedules = schedules.map {
			EngineConfig.Schedule(
				days: $0.days, from: Schedule.text($0.from), to: Schedule.text($0.to),
				domains: $0.domains, services: Service.engine($0.services ?? [], strictMeta: strictMeta))
		}
		c.blockIPv6 = blockIPv6
		c.blockUnqualified = blockUnqualified
		c.blockUndelegated = blockUndelegated
		c.rules = rules.map { rule in
			EngineConfig.Rule(
				name: rule.name, iface: rule.interface.rawValue, ssids: rule.interface == .cellular ? [] : rule.ssids,
				excluded: rule.action == .except ? rule.excluded : [])
		}
		c.logLevel = logLevel.rawValue
		c.keepDays = keepDays
		c.radar = radar
		return c
	}

	// MARK: Fichier

	static let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
		.appendingPathComponent("reglages.json")

	func save() {
		if let data = try? Self.encoder.encode(self) {
			try? data.write(to: Self.file, options: .atomic)
		}
	}

	static let encoder: JSONEncoder = {
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
		return encoder
	}()

	/// Un réglage ajouté dans une nouvelle version prend sa valeur par défaut au lieu de tout perdre.
	static func decode(_ data: Data) -> AppSettings? {
		guard
			let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			let base = try? encoder.encode(AppSettings()),
			var merged = try? JSONSerialization.jsonObject(with: base) as? [String: Any],
			saved["servers"] != nil
		else { return nil }
		merged.merge(saved) { _, new in new }
		guard let json = try? JSONSerialization.data(withJSONObject: merged) else { return nil }
		guard var settings = try? JSONDecoder().decode(AppSettings.self, from: json) else { return nil }
		let revision = saved["revision"] as? Int ?? 0
		if revision < 1 {
			// Ces deux serveurs étaient présélectionnés en DoH alors qu'ils proposent DoH3.
			for index in settings.servers.indices
			where ["digitale", "quad9"].contains(settings.servers[index].id) && settings.servers[index].proto == .doh {
				settings.servers[index].proto = .doh3
			}
		}
		if revision < 2 {
			// Les listes ne s'activent plus d'office. SWITCH passe en dernier et n'est plus annoncé sans journaux.
			for index in settings.lists.indices where !settings.lists[index].custom {
				settings.lists[index].enabled = false
			}
			if let index = settings.servers.firstIndex(where: { $0.id == "switch" }) {
				var server = settings.servers.remove(at: index)
				server.nolog = false
				settings.servers.append(server)
			}
		}
		if revision < 3 {
			// Deux interrupteurs sont devenus un niveau.
			if saved["logQueries"] as? Bool == true {
				settings.logLevel = .detailed
			} else if saved["logEvents"] as? Bool == false {
				settings.logLevel = .none
			}
		}
		if revision < 4 {
			for list in AppSettings().lists where !settings.lists.contains(where: { $0.id == list.id }) {
				settings.lists.append(list)
			}
			settings.revision = 4
		}
		// « Jamais », « 10 s » et « En continu » sont devenus un interrupteur.
		if saved["motion"] as? String == "never", saved["animated"] == nil { settings.animated = false }
		return settings
	}

	static func load() -> AppSettings {
		guard let data = try? Data(contentsOf: file) else { return AppSettings() }
		return decode(data) ?? AppSettings()
	}
}
