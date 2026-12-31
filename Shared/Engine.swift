import Foundation

/// Accès au moteur Go. Les échanges se font en JSON.
enum Engine {
	static func start(_ config: String) -> String? {
		guard let message = config.withCString({ FloStart($0) }) else { return nil }
		defer { FloFree(message) }
		return String(cString: message)
	}

	static func command(_ json: Data) -> Data {
		guard let reply = String(decoding: json, as: UTF8.self).withCString({ FloCommand($0) }) else { return Data() }
		defer { FloFree(reply) }
		return Data(String(cString: reply).utf8)
	}
}

/// Configuration envoyée au moteur (mêmes noms de champs que floConfig en Go).
struct EngineConfig: Codable, Equatable {
	struct Server: Codable, Equatable {
		var id = ""
		var name = ""
		var proto = ""
		var url = ""
		var host = ""
		var ips: [String]?
		var port = 0
		var stamp = ""
		var dnssec = false
		var nolog = false
		var mobileProto = ""
		var ipMode = ""
		var network = ""
		var timeoutMs = 0
		var get = false
		var noFallback = false
		var tls13 = false
	}

	struct Rule: Codable, Equatable {
		var name: String
		var iface: String
		var ssids: [String]
		var excluded: [String]
	}

	struct List: Codable, Equatable {
		var name: String
		var url: String
	}

	struct Service: Codable, Equatable {
		var name: String
		var domains: [String]
		var learn: Bool?
		var nets: [String]?
		var seeds: [String]?
		var spare: [String]?
	}

	struct Pair: Codable, Equatable {
		var name: String
		var value: String
	}

	struct Schedule: Codable, Equatable {
		var days: [Int]
		var from: String
		var to: String
		var domains: [String]
		var services: [Service]?
	}

	var dir = ""
	var relays: [String] = []
	var tzOffset = 0
	var servers: [Server] = []
	var timeoutMs = 3000
	var tries = 2
	var returnToFirst = true
	var reopen = true
	var fallbackSystem = false
	var anonymize = false
	var ephemeral = false
	var cacheSize = 4096
	var lists: [List] = []
	var services: [Service] = []
	var blockStats = false
	var notify = false
	var updateHours = 24
	var blocked: [String] = []
	var allowed: [String] = []
	var blockedIPs: [String] = []
	var cloaks: [Pair] = []
	var forwards: [Pair] = []
	var schedules: [Schedule] = []
	var blockIPv6 = false
	var blockUnqualified = true
	var blockUndelegated = true
	var rules: [Rule] = []
	var logLevel = 2
	var keepDays = 7
	var maxQueries = 1000
	var keepQueries = false
	var noBypass = true
	var full = false
	var known: [String] = []
	var rebind = false
	var radar = false
	var lands = ""
	var port = 0
	var token = ""

	/// Un champ absent (configuration d'une version précédente) prend sa valeur par défaut.
	static func decode(_ text: String) -> EngineConfig? {
		guard
			let base = try? JSONEncoder().encode(EngineConfig()),
			var merged = try? JSONSerialization.jsonObject(with: base) as? [String: Any],
			let saved = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
		else { return nil }
		merged.merge(saved) { _, new in new }
		guard let json = try? JSONSerialization.data(withJSONObject: merged) else { return nil }
		return try? JSONDecoder().decode(EngineConfig.self, from: json)
	}

	/// Complète les champs qui dépendent du processus : dossier de travail, relais, fuseau horaire.
	mutating func localize(folder: String) {
		let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
		var work = base.appendingPathComponent(folder)
		dir = work.path
		// Le journal et l'historique ne partent pas dans la sauvegarde iCloud.
		try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
		var values = URLResourceValues()
		values.isExcludedFromBackup = true
		try? work.setResourceValues(values)
		relays = ["relays", "odoh-relays"].compactMap { Bundle.main.path(forResource: $0, ofType: "md") }
		lands = Bundle.main.path(forResource: "pays", ofType: "bin") ?? ""
		tzOffset = TimeZone.current.secondsFromGMT()
	}
}
