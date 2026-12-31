import SwiftUI

/// Petits fichiers de l'appli : hors sauvegarde iCloud, lisibles seulement après le premier déverrouillage.
enum LocalFile {
	static func url(_ name: String) -> URL {
		var folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("outils")
		try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		var values = URLResourceValues()
		values.isExcludedFromBackup = true
		try? folder.setResourceValues(values)
		return folder.appendingPathComponent(name)
	}

	static func write<Value: Encodable>(_ value: [Value], to url: URL) {
		guard !value.isEmpty else {
			try? FileManager.default.removeItem(at: url)
			return
		}
		guard let data = try? JSONEncoder().encode(value) else { return }
		try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
	}

	static func read<Value: Decodable>(_ url: URL) -> [Value] {
		guard let data = try? Data(contentsOf: url) else { return [] }
		return (try? JSONDecoder().decode([Value].self, from: data)) ?? []
	}
}

/// Fonctions à la carte. Éteinte, une fonction ne fait rien du tout.
enum Tool: CaseIterable {
	case radar, inquiry, trips

	var title: String {
		switch self {
		case .radar: "Radar"
		case .inquiry: "Enquête sur une appli"
		case .trips: "Carte des coupures"
		}
	}

	var detail: String {
		switch self {
		case .radar: "Entreprises et pays contactés, et rapport de nuit"
		case .inquiry: "Tout ce qu'une appli contacte quand on l'ouvre"
		case .trips: "Où le DNS et le réseau lâchent en voiture"
		}
	}

	var battery: String {
		switch self {
		case .radar: "Batterie : aucune requête ni minuterie en plus. Les demandes sont comptées par entreprise et par heure, pendant 7 jours, sans garder le nom des sites."
		case .inquiry: "Batterie : rien tant qu'aucun enregistrement n'est lancé. L'arrêt est automatique après 10 minutes."
		case .trips: "Batterie : c'est la seule fonction qui consomme, et seulement pendant un trajet lancé à la main. La position est relevée tous les 250 m environ, avec une précision réduite."
		}
	}

	var symbol: String {
		switch self {
		case .radar: "dot.radiowaves.left.and.right"
		case .inquiry: "magnifyingglass"
		case .trips: "map.fill"
		}
	}

	var key: WritableKeyPath<AppSettings, Bool> {
		switch self {
		case .radar: \.radar
		case .inquiry: \.inquiry
		case .trips: \.trips
		}
	}

	func isOn(_ settings: AppSettings) -> Bool { settings[keyPath: key] }
}

struct ToolsView: View {
	@Environment(Store.self) private var store

	var body: some View {
		GlassList {
			if store.settings.mode == .native {
				Section {
					Text("Les outils fonctionnent avec le mode Relais automatique.").foregroundStyle(Color.relay)
				}
			} else if store.settings.mayPause(on: .wifi) {
				Section {
					Described(
						title: "Rien n'est vu en Wi-Fi", detail: "Une règle y arrête FloDNS : les outils ne travaillent qu'en réseau mobile",
						symbol: "wifi.slash", color: .relay)
				}
			}
			ForEach(Tool.allCases, id: \.self) { tool in
				Section {
					Toggle(isOn: isOn(tool)) {
						Described(title: tool.title, detail: tool.detail, symbol: tool.symbol)
					}
					if tool.isOn(store.settings) {
						NavigationLink("Ouvrir") { screen(tool) }
					}
				} footer: {
					Text(tool.battery)
				}
			}
		}
		.navigationTitle("Outils")
		.navigationBarTitleDisplayMode(.inline)
	}

	private func isOn(_ tool: Tool) -> Binding<Bool> {
		Binding(
			get: { tool.isOn(store.settings) },
			set: { on in
				store.settings[keyPath: tool.key] = on
				if tool == .trips, !on { TripRecorder.shared.stop() }
			})
	}

	@ViewBuilder
	private func screen(_ tool: Tool) -> some View {
		switch tool {
		case .radar: RadarView()
		case .inquiry: InquiryView()
		case .trips: TripsView()
		}
	}
}

enum Land {
	/// « FR » donne 🇫🇷.
	static func flag(_ code: String) -> String {
		guard code.count == 2 else { return "🌐" }
		return String(String.UnicodeScalarView(code.unicodeScalars.compactMap { Unicode.Scalar(127_397 + $0.value) }))
	}

	static func name(_ code: String) -> String {
		code.isEmpty ? "Pays inconnu" : Locale(identifier: "fr_FR").localizedString(forRegionCode: code) ?? code
	}
}
