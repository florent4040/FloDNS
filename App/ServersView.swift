import SwiftUI

struct ServersView: View {
	@Environment(Store.self) private var store
	@State private var adding = false
	@State private var importing = false
	@State private var stamp = ""
	@State private var problem: String?

	var body: some View {
		@Bindable var store = store
		NavigationStack {
			GlassList {
				Section {
					ProfileMenu()
					NavigationLink {
						ProfilesView()
					} label: {
						Described(
							title: "Gérer les profils", detail: "Plusieurs jeux de serveurs, à dupliquer et à changer en un geste",
							symbol: "square.stack.3d.up.fill")
					}
				}
				Section {
					ForEach($store.settings.servers) { $server in
						NavigationLink {
							ServerDetail(id: server.id)
						} label: {
							ServerRow(server: $server, rank: rank(server))
						}
						.swipeActions(edge: .leading) {
							Button("Dupliquer", systemImage: "plus.square.on.square") { store.settings.duplicateServer(server.id) }
								.tint(Color.flo)
						}
						.swipeActions(edge: .trailing) {
							Button("Supprimer", systemImage: "trash", role: .destructive) {
								store.settings.servers.removeAll { $0.id == server.id }
							}
						}
					}
					.onMove { store.settings.servers.move(fromOffsets: $0, toOffset: $1) }
				} header: {
					Text("Mes serveurs")
				} footer: {
					Text("Le premier serveur actif est utilisé. S'il ne répond plus, le suivant prend le relais. Appuyer longuement et glisser pour changer l'ordre, balayer vers la droite pour dupliquer.")
				}
				if !suggestions.isEmpty {
					Section("Même philosophie") {
						ForEach(suggestions) { server in
							HStack(spacing: 12) {
								FlagBadge(server: server)
								Described(title: server.name, detail: server.subtitle)
								Spacer()
								Button("Ajouter") { store.add(server) }
									.buttonStyle(.bordered)
									.buttonBorderShape(.capsule)
							}
						}
					}
				}
				Section("Autres serveurs") {
					Button {
						adding = true
					} label: {
						Described(title: "Serveur personnalisé", detail: "DoH, DoH3, DoT, DoQ, DNSCrypt, ODoH", symbol: "plus")
					}
					NavigationLink {
						CatalogueView()
					} label: {
						Described(title: "Catalogue dnscrypt", detail: "Serveurs publics DNSCrypt et DoH", symbol: "globe")
					}
					Button {
						importing = true
					} label: {
						Described(title: "Importer un lien sdns://", symbol: "link")
					}
				}
				Section {
					Button("Tester tous les serveurs") { Task { await store.testAll() } }
					Button("Rétablir la présélection") { restore() }
				}
			}
			.navigationTitle("Serveurs")
			.toolbar {
				Button("Ajouter un serveur", systemImage: "plus") { adding = true }
			}
			.sheet(isPresented: $adding) { AddServerView() }
			.alert("Lien sdns://", isPresented: $importing) {
				TextField("sdns://", text: $stamp)
				Button("Ajouter") { importStamp() }
				Button("Annuler", role: .cancel) { stamp = "" }
			}
			.alert("Lien refusé", isPresented: failed) {
				Button("OK") { problem = nil }
			} message: {
				Text(problem ?? "")
			}
		}
	}

	private var suggestions: [Server] {
		Server.suggestions.filter { !store.has($0) }
	}

	private var failed: Binding<Bool> {
		Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
	}

	private func rank(_ server: Server) -> Int {
		(store.settings.servers.firstIndex { $0.id == server.id } ?? 0) + 1
	}

	private func restore() {
		let missing = Server.preselection.filter { preset in !store.settings.servers.contains { $0.id == preset.id } }
		store.settings.servers.append(contentsOf: missing)
	}

	private func importStamp() {
		let text = stamp
		stamp = ""
		Task {
			do {
				store.add(try await store.server(from: text))
			} catch {
				problem = Store.describe(error)
			}
		}
	}
}

private struct ServerRow: View {
	@Environment(Store.self) private var store
	@Binding var server: Server
	let rank: Int

	var body: some View {
		HStack(spacing: 12) {
			FlagBadge(server: server, ring: serving ? store.tone.color : Color.line)
				.opacity(server.enabled ? 1 : 0.45)
				.overlay(alignment: .bottomTrailing) {
					Text("\(rank)")
						.font(.caption2.bold())
						.frame(width: 18, height: 18)
						.background(Color.line, in: Circle())
						.offset(x: 4, y: 4)
				}
			VStack(alignment: .leading, spacing: 1) {
				Text(server.name).font(.headline)
				Text(server.subtitle).font(.subheadline).foregroundStyle(.secondary)
				if excluded {
					Text("Écarté par les réglages de confidentialité").font(.subheadline).foregroundStyle(Color.relay)
				} else if serving {
					Label("En service", systemImage: "checkmark.circle.fill")
						.font(.subheadline.weight(.medium))
						.foregroundStyle(store.tone.color)
				} else {
					LatencyLabel(latency: store.latency[server.id]).font(.subheadline).monospacedDigit()
				}
			}
			Spacer()
			Toggle(server.name, isOn: $server.enabled).labelsHidden()
		}
	}

	private var serving: Bool { store.isOn && store.servingServer?.id == server.id }

	private var excluded: Bool {
		server.enabled && !store.settings.activeServers.contains { $0.id == server.id }
	}
}

/// Champs communs à l'ajout et à la modification d'un serveur.
struct ServerFields: View {
	@Binding var server: Server

	var body: some View {
		Section {
			Picker("Protocole", selection: $server.proto) {
				ForEach(server.protos) { Text($0.rawValue).tag($0) }
			}
			if !server.mobileProtos.isEmpty {
				Picker("En réseau mobile", selection: $server.mobileProto) {
					Text("Le même").tag(Proto?.none)
					ForEach(server.mobileProtos) { Text($0.rawValue).tag(Proto?.some($0)) }
				}
			}
		} footer: {
			Text(server.mobileProtos.isEmpty ? server.proto.help : server.proto.help + " Sur un réseau mobile faible, DoH est souvent plus stable.")
		}
		.onChange(of: server.proto) { old, new in
			if new.usesStamp || server.mobileProto == new { server.mobileProto = nil }
			convert(from: old, to: new)
		}

		Section {
			TextField("Nom", text: $server.name)
			TextField("Pays, facultatif", text: $server.place)
			TextField("Note, facultative", text: $server.note)
			if server.proto.usesURL {
				TextField("https://dns.exemple.org/dns-query", text: $server.url)
					.keyboardType(.URL)
			} else if server.proto.usesHost {
				TextField("dns.exemple.org", text: $server.host)
					.keyboardType(.URL)
			} else {
				TextField("sdns://", text: $server.stamp, axis: .vertical)
					.lineLimit(1...6)
			}
			if !server.proto.usesStamp {
				TextField("Port, \(server.proto.defaultPort) par défaut", text: port)
					.keyboardType(.numberPad)
			}
		} header: {
			Text("Serveur")
		}
		.textInputAutocapitalization(.never)
		.autocorrectionDisabled()

		if !server.proto.usesStamp {
			Section {
				Picker("Utiliser", selection: $server.ipMode) {
					ForEach(IPMode.allCases) { Text($0.label).tag($0) }
				}
				TextRows(items: $server.ips, prompt: "192.0.2.1 ou 2001:db8::1")
				if !server.ips.isEmpty, server.usableIPs.isEmpty {
					Text("Aucune adresse ne correspond à « \(server.ipMode.label) ».").foregroundStyle(Color.relay)
				}
			} header: {
				Text("Adresses IP")
			} footer: {
				Text("Adresses facultatives. Avec elles, le serveur est joint sans passer par le DNS de l'opérateur.")
			}
		}

		Section {
			Picker("Utiliser sur", selection: $server.network) {
				ForEach(Rule.Interface.allCases) { Text($0 == .any ? "Tous les réseaux" : $0.label).tag($0) }
			}
			Picker("Délai avant bascule", selection: $server.timeout) {
				Text("Réglage général").tag(0)
				ForEach([1, 2, 3, 5, 8, 12], id: \.self) { Text("\($0) s").tag($0) }
			}
			if server.proto == .doh3 || server.mobileProto == .doh3 {
				Toggle(isOn: $server.fallsBack) {
					Described(title: "Continuer en DoH", detail: "Si DoH3 ne passe pas. Sinon, passage direct au serveur suivant")
				}
			}
			if server.proto.usesURL {
				Toggle(isOn: $server.usesGet) {
					Described(title: "Requêtes en GET", detail: "Pour un serveur DoH qui refuse POST")
				}
			}
			if server.proto == .doh || server.proto == .dot {
				Toggle("TLS 1.3 uniquement", isOn: $server.requiresTLS13)
			}
		} header: {
			Text("Utilisation")
		} footer: {
			Text("Si aucun serveur actif ne convient au réseau en cours, FloDNS les utilise tous plutôt que de couper Internet.")
		}

		Section {
			Toggle("Vérifie DNSSEC", isOn: $server.dnssec)
			Toggle("Sans journaux", isOn: $server.nolog)
		} header: {
			Text("Confidentialité")
		} footer: {
			Text("Informations déclarées par l'exploitant du serveur. FloDNS ne peut pas les vérifier.")
		}
	}

	private var port: Binding<String> {
		Binding(
			get: { server.port == 0 ? "" : String(server.port) },
			set: { server.port = min(65535, Int($0) ?? 0) })
	}

	private func convert(from old: Proto, to new: Proto) {
		guard old.usesURL != new.usesURL || old.usesHost != new.usesHost else { return }
		server.port = 0
		if new.usesHost, server.host.isEmpty, let host = URL(string: server.url)?.host {
			server.host = host
		} else if new.usesURL, server.url.isEmpty, !server.host.isEmpty {
			server.url = "https://\(server.host)/dns-query"
		}
	}
}

struct AddServerView: View {
	@Environment(Store.self) private var store
	@Environment(\.dismiss) private var dismiss
	@State private var server = Server()

	var body: some View {
		NavigationStack {
			GlassList {
				ServerFields(server: $server)
				Section {
					Button("Tester la connexion") { Task { await store.test(server) } }
					if let latency = store.latency[server.id] {
						LatencyLabel(latency: latency)
					}
				}
				.disabled(!server.isComplete)
			}
			.navigationTitle("Serveur personnalisé")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Annuler") { dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button("Ajouter") {
						store.add(server)
						dismiss()
					}
					.disabled(!server.isComplete)
				}
			}
		}
	}
}

struct ServerDetail: View {
	@Environment(Store.self) private var store
	@Environment(\.dismiss) private var dismiss
	let id: String

	private var server: Binding<Server> {
		Binding(
			get: { store.settings.servers.first { $0.id == id } ?? Server() },
			set: { new in
				if let index = store.settings.servers.firstIndex(where: { $0.id == id }) {
					store.settings.servers[index] = new
				}
			})
	}

	var body: some View {
		GlassList {
			Section {
				Toggle("Utiliser ce serveur", isOn: server.enabled)
			}
			ServerFields(server: server)
				.onChange(of: server.wrappedValue.proto) {
					if server.wrappedValue.isComplete { Task { await store.test(server.wrappedValue) } }
				}
			Section {
				Button("Tester ce serveur") { Task { await store.test(server.wrappedValue) } }
				if let latency = store.latency[id] {
					LatencyLabel(latency: latency)
				}
			}
			Section {
				Button("Dupliquer ce serveur") {
					store.settings.duplicateServer(id)
					dismiss()
				}
				Button("Supprimer ce serveur", role: .destructive) {
					dismiss()
					store.settings.servers.removeAll { $0.id == id }
				}
			}
		}
		.navigationTitle(server.wrappedValue.name)
		.navigationBarTitleDisplayMode(.inline)
	}
}

struct CatalogueView: View {
	@Environment(Store.self) private var store
	@State private var search = ""

	private var entries: [CatalogueEntry] {
		guard !search.isEmpty else { return store.catalogue }
		return store.catalogue.filter {
			$0.name.localizedCaseInsensitiveContains(search) || $0.desc.localizedCaseInsensitiveContains(search)
		}
	}

	var body: some View {
		GlassList {
			Section {
				ForEach(entries) { entry in
					if let server = entry.server {
						CatalogueRow(entry: entry, server: server)
					}
				}
			} footer: {
				Text("Liste publique du projet dnscrypt-resolvers, mise à jour à chaque build.")
			}
		}
		.overlay {
			if store.catalogue.isEmpty { ProgressView() }
		}
		.searchable(text: $search, prompt: "Nom, pays, exploitant")
		.navigationTitle("Catalogue")
		.navigationBarTitleDisplayMode(.inline)
		.task { await store.loadCatalogue() }
	}
}

private struct CatalogueRow: View {
	@Environment(Store.self) private var store
	let entry: CatalogueEntry
	let server: Server

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			HStack {
				Text(entry.name).font(.headline)
				Spacer()
				if store.has(server) {
					Image(systemName: "checkmark").foregroundStyle(Color.flo)
				} else {
					Button("Ajouter") { store.add(server) }
						.buttonStyle(.bordered)
						.buttonBorderShape(.capsule)
				}
			}
			Text(properties).font(.footnote).foregroundStyle(Color.flo)
			Text(entry.desc).font(.footnote).foregroundStyle(.secondary).lineLimit(4)
		}
	}

	private var properties: String {
		var parts = [server.proto.rawValue]
		if server.dnssec { parts.append("DNSSEC") }
		if server.nolog { parts.append("sans journaux") }
		parts.append(entry.nofilter ? "sans filtre" : "filtré")
		return parts.joined(separator: ", ")
	}
}
