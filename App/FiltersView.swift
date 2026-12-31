import SwiftUI

struct FiltersView: View {
	@Environment(Store.self) private var store
	@State private var adding = false

	var body: some View {
		@Bindable var store = store
		NavigationStack {
			GlassList {
				if store.settings.mode == .native {
					Section {
						Text("Les filtres fonctionnent avec le mode Relais automatique. En DNS natif iOS, ils sont ignorés.")
							.foregroundStyle(Color.relay)
					}
				}
				Section {
					ForEach($store.settings.lists) { $list in
						Toggle(isOn: $list.enabled) { Described(title: list.name, detail: list.detail) }
							.deleteDisabled(!list.custom)
					}
					.onDelete { store.settings.lists.remove(atOffsets: $0) }
					Button("Ajouter une liste par URL") { adding = true }
				} header: {
					Text("Listes de blocage")
				} footer: {
					Text(listStatus)
				}
				Section("Règles personnelles") {
					NavigationLink {
						ServicesView()
					} label: {
						LabeledContent { Text("\(store.settings.services.count)") } label: {
							Described(title: "Services", detail: "TikTok, YouTube, Netflix, etc.", symbol: "square.grid.2x2.fill")
						}
					}
					texts("Domaines bloqués", "hand.raised.fill", "exemple.com", "Le domaine et tous ses sous-domaines sont bloqués.", $store.settings.blocked)
					texts("Domaines autorisés", "checkmark", "exemple.com", "Ces domaines ne sont jamais bloqués, même s'ils sont dans une liste.", $store.settings.allowed)
					texts("Adresses IP bloquées", "number", "203.0.113.0/24", "Une réponse qui contient l'une de ces adresses est bloquée.", $store.settings.blockedIPs)
					pairs(
						"Redirections", "Associer un nom à une adresse", "arrow.turn.up.right", "nas.lan", "192.168.1.10",
						"FloDNS répond lui-même avec cette adresse.", $store.settings.cloaks)
					pairs(
						"Domaines transférés", "Envoyer « lan » au routeur, par exemple", "wifi.router", "lan", "192.168.1.1",
						"Ces domaines sont demandés à ce serveur DNS, sans chiffrement.", $store.settings.forwards)
					NavigationLink {
						SchedulesView()
					} label: {
						LabeledContent { Text("\(store.settings.schedules.count)") } label: {
							Described(title: "Horaires", detail: "Bloquer selon le jour et l'heure", symbol: "clock.fill")
						}
					}
				}
				Section("Requêtes inutiles") {
					Toggle(isOn: $store.settings.blockIPv6) {
						Described(title: "Bloquer IPv6", detail: "Seulement si le réseau n'a pas d'IPv6")
					}
					Toggle("Bloquer les noms sans domaine", isOn: $store.settings.blockUnqualified)
					Toggle("Bloquer les zones inexistantes", isOn: $store.settings.blockUndelegated)
				}
			}
			.navigationTitle("Filtres")
			.toolbar {
				Button("Ajouter une liste", systemImage: "plus") { adding = true }
			}
			.sheet(isPresented: $adding) { AddListView() }
		}
	}

	private var listStatus: String {
		if let entries = store.state?.filterEntries, entries > 0 {
			return "\(entries.formatted()) domaines chargés. Mise à jour automatique chaque jour."
		}
		if !store.settings.lists.contains(where: \.enabled) { return "Aucune liste active." }
		return "Les listes sont téléchargées une fois la protection active, puis chaque jour."
	}

	private func texts(_ title: String, _ symbol: String, _ prompt: String, _ help: String, _ items: Binding<[String]>) -> some View {
		NavigationLink {
			TextListView(title: title, prompt: prompt, help: help, items: items)
		} label: {
			LabeledContent { Text("\(items.wrappedValue.count)") } label: { Described(title: title, symbol: symbol) }
		}
	}

	private func pairs(
		_ title: String, _ detail: String, _ symbol: String, _ name: String, _ value: String, _ help: String, _ items: Binding<[Pair]>
	) -> some View {
		NavigationLink {
			PairListView(title: title, namePrompt: name, valuePrompt: value, help: help, items: items)
		} label: {
			LabeledContent { Text("\(items.wrappedValue.count)") } label: { Described(title: title, detail: detail, symbol: symbol) }
		}
	}
}

private struct AddListView: View {
	@Environment(Store.self) private var store
	@Environment(\.dismiss) private var dismiss
	@State private var name = ""
	@State private var url = "https://"

	private var valid: Bool {
		!name.isEmpty && url.hasPrefix("https://") && URL(string: url)?.host != nil
	}

	var body: some View {
		NavigationStack {
			GlassList {
				Section {
					TextField("Nom", text: $name)
					TextField("https://", text: $url)
						.keyboardType(.URL)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
				} footer: {
					Text("Formats acceptés : un domaine par ligne, fichier hosts, ou règles AdBlock simples.")
				}
			}
			.navigationTitle("Liste par URL")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Annuler") { dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button("Ajouter") {
						let host = URL(string: url)?.host ?? ""
						store.settings.lists.append(BlockList(name: name, detail: host, url: url, custom: true))
						dismiss()
					}
					.disabled(!valid)
				}
			}
		}
	}
}

private struct SchedulesView: View {
	@Environment(Store.self) private var store

	var body: some View {
		@Bindable var store = store
		GlassList {
			ForEach($store.settings.schedules) { $schedule in
				NavigationLink {
					ScheduleDetail(schedule: $schedule)
				} label: {
					Described(
						title: schedule.name,
						detail: summary(schedule))
				}
				.swipeActions(edge: .leading) {
					Button("Dupliquer", systemImage: "plus.square.on.square") { store.settings.duplicateSchedule(schedule.id) }
						.tint(Color.flo)
				}
				.swipeActions(edge: .trailing) {
					Button("Supprimer", systemImage: "trash", role: .destructive) {
						store.settings.schedules.removeAll { $0.id == schedule.id }
					}
				}
			}
			Button("Ajouter un horaire") { store.settings.schedules.append(Schedule()) }
		}
		.navigationTitle("Horaires")
		.navigationBarTitleDisplayMode(.inline)
	}

	private func summary(_ schedule: Schedule) -> String {
		let services = schedule.services ?? []
		return "\(Schedule.text(schedule.from)) à \(Schedule.text(schedule.to)), \(schedule.domains.count) domaine(s), \(services.count) service(s)"
	}
}

private struct ScheduleDetail: View {
	@Binding var schedule: Schedule

	private static let names = ["Dimanche", "Lundi", "Mardi", "Mercredi", "Jeudi", "Vendredi", "Samedi"]

	var body: some View {
		GlassList {
			Section("Nom") { TextField("Nom", text: $schedule.name) }
			Section("Plage de blocage") {
				DatePicker("De", selection: time($schedule.from), displayedComponents: .hourAndMinute)
				DatePicker("À", selection: time($schedule.to), displayedComponents: .hourAndMinute)
			}
			Section("Jours") {
				ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { day in
					Toggle(Self.names[day], isOn: enabled(day))
				}
			}
			Section("Domaines bloqués") {
				TextRows(items: $schedule.domains, prompt: "exemple.com")
			}
			Section("Services bloqués") {
				ServiceRows(selected: services)
			}
		}
		.navigationTitle(schedule.name)
		.navigationBarTitleDisplayMode(.inline)
	}

	private var services: Binding<[String]> {
		Binding(get: { schedule.services ?? [] }, set: { schedule.services = $0 })
	}

	private func enabled(_ day: Int) -> Binding<Bool> {
		Binding(
			get: { schedule.days.contains(day) },
			set: { on in
				schedule.days.removeAll { $0 == day }
				if on { schedule.days.append(day) }
			})
	}

	private func time(_ minutes: Binding<Int>) -> Binding<Date> {
		Binding(
			get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(minutes.wrappedValue * 60)) },
			set: { date in
				let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
				minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
			})
	}
}
