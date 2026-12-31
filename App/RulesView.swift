import NetworkExtension
import SwiftUI

struct RulesView: View {
	@Environment(Store.self) private var store
	@State private var path: [String] = []

	var body: some View {
		@Bindable var store = store
		NavigationStack(path: $path) {
			GlassList {
				Section {
					ForEach(store.settings.rules) { rule in
						NavigationLink(value: rule.id) { RuleRow(rule: rule) }
							.swipeActions(edge: .leading) {
								Button("Dupliquer", systemImage: "plus.square.on.square") { store.settings.duplicateRule(rule.id) }
									.tint(Color.flo)
							}
							.swipeActions(edge: .trailing) {
								Button("Supprimer", systemImage: "trash", role: .destructive) {
									store.settings.rules.removeAll { $0.id == rule.id }
								}
							}
					}
					.onMove { store.settings.rules.move(fromOffsets: $0, toOffset: $1) }
					Button("Ajouter une règle", action: add)
				} footer: {
					Text("Choisir quand FloDNS s'applique selon le réseau. La première règle qui correspond l'emporte. Exemple : ne pas appliquer sur le Wi-Fi de la maison.")
				}
				Section("Si aucune règle ne correspond") {
					Picker("Action", selection: $store.settings.applyByDefault) {
						Text("Appliquer").tag(true)
						Text("Ne pas appliquer").tag(false)
					}
				}
			}
			.navigationTitle("Règles")
			.navigationDestination(for: String.self) { RuleDetail(id: $0) }
			.toolbar {
				Button("Ajouter une règle", systemImage: "plus", action: add)
			}
		}
	}

	private func add() {
		let rule = Rule()
		store.settings.rules.append(rule)
		path.append(rule.id)
	}
}

private struct RuleRow: View {
	let rule: Rule

	var body: some View {
		HStack(spacing: 14) {
			Badge(symbol: rule.interface.symbol, color: rule.action == .skip ? .relay : .flo)
			VStack(alignment: .leading, spacing: 1) {
				Text(rule.name).font(.headline)
				Text(rule.summary).font(.subheadline).foregroundStyle(.secondary)
				Text(rule.actionSummary)
					.font(.subheadline)
					.foregroundStyle(rule.action == .skip ? Color.relay : Color.flo)
			}
		}
	}
}

struct RuleDetail: View {
	@Environment(Store.self) private var store
	@Environment(\.dismiss) private var dismiss
	let id: String
	@State private var currentNetwork: String?

	private var rule: Binding<Rule> {
		Binding(
			get: { store.settings.rules.first { $0.id == id } ?? Rule() },
			set: { new in
				if let index = store.settings.rules.firstIndex(where: { $0.id == id }) {
					store.settings.rules[index] = new
				}
			})
	}

	var body: some View {
		GlassList {
			Section("Nom") {
				TextField("Nom", text: rule.name)
			}
			Section("Type d'interface") {
				Picker("Interface", selection: rule.interface) {
					ForEach(Rule.Interface.allCases) { Text($0.label).tag($0) }
				}
				.pickerStyle(.segmented)
			}
			if rule.wrappedValue.interface != .cellular { networks }
			Section("Action") {
				Picker("Action", selection: rule.action) {
					ForEach(Rule.Action.allCases) { Text($0.label).tag($0) }
				}
				.pickerStyle(.inline)
				.labelsHidden()
			}
			if rule.wrappedValue.action == .except { excluded }
			Section {
				NavigationLink {
					TextListView(
						title: "Domaine de recherche DNS", prompt: "maison.lan",
						help: "La règle s'applique si le réseau annonce l'un de ces domaines.", items: rule.searchDomains)
				} label: {
					LabeledContent("Domaine de recherche DNS", value: count(rule.wrappedValue.searchDomains))
				}
				NavigationLink {
					TextListView(
						title: "Adresse du serveur DNS", prompt: "192.168.1.1",
						help: "La règle s'applique si le réseau utilise l'un de ces serveurs. L'étoile est acceptée à la fin : 192.168.*",
						items: rule.dnsServers)
				} label: {
					LabeledContent("Adresse du serveur DNS", value: count(rule.wrappedValue.dnsServers))
				}
				TextField("URL de test, facultatif", text: rule.probeURL)
					.keyboardType(.URL)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
			} header: {
				Text("Autres conditions")
			} footer: {
				Text("Toutes les conditions remplies doivent correspondre. L'URL de test doit répondre avec le code 200.")
			}
			Section {
				Button("Dupliquer la règle") {
					store.settings.duplicateRule(id)
					dismiss()
				}
				Button("Supprimer la règle", role: .destructive) {
					dismiss()
					store.settings.rules.removeAll { $0.id == id }
				}
			}
		}
		.navigationTitle(rule.wrappedValue.name)
		.navigationBarTitleDisplayMode(.inline)
		.task {
			currentNetwork = await NEHotspotNetwork.fetchCurrent()?.ssid
		}
	}

	private var networks: some View {
		Section {
			TextRows(items: rule.ssids, prompt: "Nom du Wi-Fi", lowercase: false)
			if let name = currentNetwork, !rule.wrappedValue.ssids.contains(name) {
				Button("Ajouter « \(name) »") { rule.wrappedValue.ssids.append(name) }
			}
		} header: {
			Text("Noms Wi-Fi (SSID)")
		} footer: {
			Text("Sans nom, la règle vaut pour tous les réseaux Wi-Fi. Respecter les majuscules.")
		}
	}

	private var excluded: some View {
		Section {
			TextRows(items: rule.excluded, prompt: "exemple.lan")
		} header: {
			Text("Domaines exclus")
		} footer: {
			Text("Ces domaines et leurs sous-domaines sont résolus par le DNS du réseau.")
		}
	}

	private func count(_ items: [String]) -> String {
		items.isEmpty ? "Non utilisé" : "\(items.count)"
	}
}
