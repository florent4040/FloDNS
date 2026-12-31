import AppIntents
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
	@Environment(Store.self) private var store
	@State private var importing = false
	@State private var wiping = false

	var body: some View {
		@Bindable var store = store
		GlassList {
			Section {
				NavigationLink { AppearanceView() } label: {
					Described(title: "Apparence", detail: "Thème \(Theme.find(store.settings.theme).name)", symbol: "paintpalette.fill")
				}
				NavigationLink { ToolsView() } label: {
					Described(title: "Outils", detail: "Radar, enquête, carte des coupures", symbol: "scope")
				}
			}
			Section {
				Picker("Mode", selection: $store.settings.mode) {
					Described(title: "Relais automatique", detail: "Tunnel local, bascule entre serveurs, filtres et journal")
						.tag(AppSettings.Mode.relay)
					Described(title: "DNS natif iOS", detail: "Un seul serveur DoH ou DoT, sans tunnel ni bascule. Le plus économe en batterie")
						.tag(AppSettings.Mode.native)
				}
				.pickerStyle(.inline)
				.labelsHidden()
			} header: {
				Text("Mode")
			}
			if store.settings.mode == .relay {
				killSwitch
				backup
			}
			failover
			privacy
			access
			Section {
				Picker("Réponses gardées en mémoire", selection: $store.settings.cacheSize) {
					Text("Aucune").tag(0)
					Text("512").tag(512)
					Text("4 096").tag(4096)
				}
			} header: {
				Text("Batterie")
			} footer: {
				Text("Une réponse en mémoire évite une requête réseau. Les serveurs de secours ne sont testés qu'en cas de panne. Sans requête depuis 2 minutes, le moteur s'endort jusqu'à la suivante.")
			}
			Section {
				Picker("Niveau", selection: $store.settings.logLevel) {
					ForEach(LogLevel.allCases) { Text($0.label).tag($0) }
				}
				Picker("Conserver les événements", selection: $store.settings.keepDays) {
					Text("1 jour").tag(1)
					Text("7 jours").tag(7)
					Text("30 jours").tag(30)
				}
				Picker("Requêtes gardées", selection: $store.settings.maxQueries) {
					Text("500, environ 60 Ko").tag(500)
					Text("1 000, environ 120 Ko").tag(1000)
					Text("2 500, environ 300 Ko").tag(2500)
					Text("5 000, environ 600 Ko").tag(5000)
				}
				Toggle(isOn: $store.settings.keepQueries) {
					Described(title: "Garder les requêtes sur le disque", detail: "Sinon elles disparaissent quand la protection s'arrête")
				}
			} header: {
				Text("Journal")
			} footer: {
				Text(store.settings.logLevel.help + " Tout reste sur cet iPhone, hors de la sauvegarde iCloud.")
			}
			storage
			Section {
				ShareLink("Exporter la configuration", item: AppSettings.file)
				Button("Importer une configuration", systemImage: "square.and.arrow.down") { importing = true }
			} header: {
				Text("Configuration")
			}
			updates
			about
		}
		.navigationTitle("Réglages")
		.navigationBarTitleDisplayMode(.inline)
		.fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
			if case .success(let url) = result { store.importSettings(from: url) }
		}
		.onAppear { store.settings.save() }
		.task { await store.refreshStorage() }
		.confirmationDialog("Effacer toutes les traces ?", isPresented: $wiping, titleVisibility: .visible) {
			Button("Tout effacer", role: .destructive) {
				Task {
					await store.wipe()
					await store.refreshStorage()
				}
			}
		} message: {
			Text("Journal, historique des bascules, statistiques, radar, enquêtes et trajets. Les réglages sont conservés.")
		}
	}

	private var killSwitch: some View {
		@Bindable var store = store
		return Section {
			Toggle(isOn: $store.settings.killSwitch) {
				Described(title: "Coupe-circuit", detail: "Rien ne sort sans passer par FloDNS", symbol: "bolt.shield.fill")
			}
			Toggle(isOn: $store.settings.noBypass) {
				Described(title: "Empêcher le contournement", detail: "Bloque les DNS publics et le Relais privé iCloud", symbol: "nosign")
			}
			.disabled(store.settings.killSwitch)
		} header: {
			Text("Étanchéité")
		} footer: {
			Text("Avec le coupe-circuit, tout le trafic de l'iPhone traverse FloDNS avant de rejoindre directement sa destination, sans serveur intermédiaire. Toute question DNS envoyée ailleurs est reprise par les serveurs choisis, et si le tunnel tombe, Internet est coupé. Il consomme plus de batterie. Le couper avant d'installer une mise à jour, sinon iOS peut perdre tout accès à Internet jusqu'au redémarrage. Il ne s'applique pas sur les réseaux où une règle arrête FloDNS.")
		}
	}

	private var backup: some View {
		@Bindable var store = store
		return Section {
			Toggle(isOn: $store.settings.backup) {
				Described(title: "DNS de secours", detail: "Le DNS natif d'iOS sert après la coupure d'un autre VPN", symbol: "lifepreserver")
			}
			Toggle(isOn: $store.settings.wakes) {
				Described(title: "Reprise en arrière-plan", detail: "iOS réveille FloDNS au plus toutes les 30 min", symbol: "alarm.fill")
			}
		} header: {
			Text("Autre VPN")
		} footer: {
			Text("Un autre VPN désactive le tunnel de FloDNS. Une fois ce VPN coupé, iOS utilise le premier serveur DoH ou DoT actif, avec les mêmes règles de réseau mais sans filtres ni journal, jusqu'à la reprise du tunnel. À activer une fois dans Réglages, Général, VPN et gestion de l'appareil, DNS.")
		}
	}

	private var storage: some View {
		Section {
			if let use = store.storage {
				LabeledContent("Journal", value: size(use.log))
				LabeledContent("Historique des bascules", value: size(use.history))
				LabeledContent("Statistiques", value: size(use.stats))
				LabeledContent("Listes de blocage", value: size(use.lists))
			}
			Button("Effacer toutes les traces", role: .destructive) { wiping = true }
				.disabled(!store.isConnected)
		} header: {
			Text("Stockage")
		}
	}

	private func size(_ bytes: Int) -> String { Int64(bytes).formatted(.byteCount(style: .file)) }

	private var failover: some View {
		@Bindable var store = store
		return Section {
			Picker(selection: $store.settings.timeout) {
				ForEach([1, 2, 3, 5, 8], id: \.self) { Text("\($0) s").tag($0) }
			} label: {
				Described(title: "Délai avant bascule", symbol: "timer")
			}
			Picker(selection: $store.settings.tries) {
				ForEach([1, 2, 3, 5], id: \.self) { Text("\($0)").tag($0) }
			} label: {
				Described(title: "Nombre d'essais", symbol: "arrow.clockwise")
			}
			Toggle(isOn: $store.settings.returnToFirst) {
				Described(title: "Revenir au premier serveur", detail: "Dès qu'il répond de nouveau", symbol: "arrow.uturn.backward")
			}
			Toggle(isOn: $store.settings.reopen) {
				Described(title: "Rouvrir les connexions", detail: "À chaque changement de réseau", symbol: "point.3.connected.trianglepath.dotted")
			}
			Toggle(isOn: $store.settings.fallbackSystem) {
				Described(title: "DNS de l'opérateur en dernier recours", detail: "Si aucun serveur ne répond. Non chiffré", symbol: "lock.open.fill", color: .relay)
			}
		} header: {
			Text("Bascule")
		} footer: {
			Text("Un seul serveur est utilisé à la fois. Le suivant prend le relais uniquement si le premier est muet alors que lui répond.")
		}
	}

	private var privacy: some View {
		@Bindable var store = store
		return Section {
			Toggle(isOn: $store.settings.requireDNSSEC) { Described(title: "Exiger DNSSEC", symbol: "checkmark.seal.fill") }
			Toggle(isOn: $store.settings.requireNoLog) { Described(title: "Serveurs sans journaux uniquement", symbol: "eye.slash.fill") }
			Toggle(isOn: $store.settings.anonymize) {
				Described(title: "Relais anonymes", detail: "Cache l'adresse IP au serveur. DNSCrypt uniquement", symbol: "theatermasks.fill")
			}
			Toggle(isOn: $store.settings.ephemeral) {
				Described(title: "Clés à usage unique", detail: "DNSCrypt uniquement", symbol: "key.fill")
			}
			Toggle(isOn: $store.settings.rebind) {
				Described(title: "Refuser les adresses locales piégées", detail: "Un site public ne peut plus viser la box ou le NAS", symbol: "house.lodge.fill")
			}
			Toggle(isOn: $store.settings.hideScreen) {
				Described(title: "Masquer dans le sélecteur d'applis", symbol: "eye.slash.fill")
			}
		} header: {
			Text("Confidentialité")
		}
	}

	private var notify: Binding<Bool> {
		Binding(get: { store.settings.notify }, set: { on in Task { await store.setNotify(on) } })
	}

	private var lock: Binding<Bool> {
		Binding(get: { store.settings.lock }, set: { on in Task { await store.setLock(on) } })
	}

	private var access: some View {
		Section {
			Toggle(isOn: notify) {
				Described(title: "Alertes", detail: "Tous les serveurs muets depuis 1 min, ou relais depuis 10 min", symbol: "bell.fill")
			}
			Toggle(isOn: lock) {
				Described(title: "Verrouiller par Face ID", detail: "Journal, filtres, statistiques et réglages", symbol: "faceid")
			}
			ShortcutsLink()
		} header: {
			Text("Alertes et accès")
		} footer: {
			Text("Raccourcis et Siri : activer, arrêter, mettre les filtres en pause, changer de profil, obtenir l'état.")
		}
	}

	private var updates: some View {
		@Bindable var store = store
		return Section {
			LabeledContent("Moteur", value: "dnscrypt-proxy " + (Bundle.main.infoDictionary?["FloEngineVersion"] as? String ?? ""))
			Button("Vérifier les mises à jour") { Task { await store.checkUpdate() } }
				.disabled(store.updateCheck == .checking)
			switch store.updateCheck {
			case .checking?: ProgressView()
			case .upToDate?: Label("Le moteur est à jour", systemImage: "checkmark.circle.fill").foregroundStyle(Color.flo)
			case .failed(let reason)?: Text("Vérification impossible : \(reason)").foregroundStyle(Color.relay)
			default: EmptyView()
			}
			if let version = store.availableUpdate { UpdateLink(version: version) }
			Toggle("Vérification automatique", isOn: $store.settings.checkUpdates)
			if store.settings.checkUpdates {
				Picker("Fréquence", selection: $store.settings.updateHours) {
					Text("Toutes les 4 h").tag(4)
					Text("2 fois par jour").tag(12)
					Text("1 fois par jour").tag(24)
					Text("1 fois par semaine").tag(168)
				}
			}
		} header: {
			Text("Mises à jour")
		} footer: {
			Text("Lit la dernière version de dnscrypt-proxy sur GitHub, qui voit alors l'adresse IP de l'iPhone. Rien d'autre n'est envoyé.")
		}
	}

	private var about: some View {
		Section("À propos") {
			LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
			if let memory = store.state?.memory {
				LabeledContent("Mémoire utilisée par le moteur", value: "\(memory / 1_048_576) Mo")
			}
			LabeledContent("Télémétrie", value: "Aucune")
			NavigationLink("Licences") { LicencesView() }
			if let url = URL(string: "https://github.com/florent4040/FloDNS") {
				Link("Code source", destination: url)
			}
		}
	}
}

/// Ouvre la page du build, qui prend toujours la dernière version.
struct UpdateLink: View {
	let version: String

	var body: some View {
		if let url = URL(string: "https://github.com/florent4040/FloDNS/actions/workflows/build.yml") {
			Link(destination: url) {
				Described(
					title: "dnscrypt-proxy \(version) est disponible", detail: "Ouvrir la page du build pour le relancer",
					symbol: "arrow.down.circle.fill", color: .relay)
			}
		}
	}
}

private struct LicencesView: View {
	private var text: String {
		guard let url = Bundle.main.url(forResource: "licences", withExtension: "txt") else { return "" }
		return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
	}

	var body: some View {
		ScrollView {
			Text(text).font(.footnote).textSelection(.enabled).padding()
		}
		.background { Backdrop() }
		.navigationTitle("Licences")
		.navigationBarTitleDisplayMode(.inline)
	}
}
