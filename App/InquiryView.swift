import SwiftUI

struct Seen: Codable, Identifiable, Equatable {
	var name: String
	var count: Int
	var first: Int
	var blocked: Bool
	/// Déjà demandé avant l'ouverture de l'appli.
	var calm: Bool
	var company: String
	var home: String
	var land: String

	var id: String { name }

	/// Les services d'iOS tournent en permanence : ils comptent comme bruit de fond.
	var isNoise: Bool { calm || company == "Apple" }

	/// « a.b.exemple.co.uk » donne « exemple.co.uk ».
	var parent: String {
		let parts = name.split(separator: ".")
		guard parts.count > 2, let last = parts.last else { return name }
		let second = parts[parts.count - 2]
		let long = last.count == 2 && ["co", "com", "org", "net", "gouv", "gov", "ac", "edu"].contains(String(second))
		return parts.suffix(long ? 3 : 2).joined(separator: ".")
	}
}

struct Capture: Decodable {
	var on: Bool
	var started: Int
	var seen: [Seen]
}

struct Inquiry: Codable, Identifiable, Equatable {
	static let file = LocalFile.url("enquetes.json")

	var id = UUID().uuidString
	var name = ""
	var date: Date
	var seconds: Int
	var seen: [Seen]

	static func load() -> [Inquiry] { LocalFile.read(file) }
}

struct InquiryView: View {
	@Environment(Store.self) private var store
	@State private var checked = false

	var body: some View {
		GlassList {
			if let capture = store.capture {
				recording(capture)
			} else {
				Section {
					Button {
						Task { await store.startInquiry() }
					} label: {
						Label("Commencer l'enregistrement", systemImage: "record.circle").frame(maxWidth: .infinity)
					}
					.buttonStyle(.glassProminent)
					.disabled(!store.isConnected)
					.listRowSeparator(.hidden)
					if !store.isConnected {
						Text("L'enquête a besoin que la protection soit active sur ce réseau.").foregroundStyle(.secondary)
					}
				} footer: {
					Text("Avant de commencer, fermer complètement l'appli à examiner. iOS ne dit pas quelle appli pose une question : ce qui est demandé pendant les 10 premières secondes, et ce qui vient d'Apple, est mis à part.")
				}
			}
			if !store.inquiries.isEmpty {
				Section("Enquêtes gardées") {
					ForEach(store.inquiries) { inquiry in
						NavigationLink {
							InquiryResult(inquiry: inquiry)
						} label: {
							Described(title: inquiry.name, detail: summary(inquiry), symbol: "app.badge.checkmark.fill")
						}
					}
					.onDelete { store.removeInquiries(at: $0) }
				}
			}
		}
		.navigationTitle("Enquête")
		.navigationBarTitleDisplayMode(.inline)
		.sheet(item: Bindable(store).inquiry) { inquiry in
			NavigationStack { InquiryResult(inquiry: inquiry, isNew: true) }
		}
		.refreshing(every: 1) {
			// Relu une fois à l'ouverture, puis seulement pendant un enregistrement.
			guard store.capture != nil || !checked else { return }
			checked = true
			await store.refreshInquiry()
		}
	}

	private func recording(_ capture: Capture) -> some View {
		let start = Date(timeIntervalSince1970: TimeInterval(capture.started))
		let left = 10 - Int(Date().timeIntervalSince(start))
		return Section {
			VStack(spacing: 10) {
				Text(left > 0 ? "\(left)" : "\(capture.seen.filter { !$0.isNoise }.count)")
					.font(.system(size: 64, weight: .bold))
					.monospacedDigit()
					.contentTransition(.numericText())
					.foregroundStyle(Color.flo)
				Text(left > 0 ? "Écoute du bruit de fond, ne rien ouvrir" : "domaines vus. Ouvrir l'appli maintenant, s'en servir, puis revenir ici")
					.multilineTextAlignment(.center)
					.foregroundStyle(.secondary)
				Button("Terminer") { Task { await store.stopInquiry() } }
					.buttonStyle(.glassProminent)
					.disabled(left > 0)
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 8)
		}
	}

	private func summary(_ inquiry: Inquiry) -> String {
		let seen = inquiry.seen.filter { !$0.isNoise }
		let companies = Set(seen.map(\.company).filter { !$0.isEmpty }).count
		return "\(seen.count) domaines, \(companies) entreprises, \(inquiry.date.formatted(.dateTime.day().month(.abbreviated).hour().minute()))"
	}
}

private struct InquiryResult: View {
	private struct Bunch: Identifiable {
		let id: String
		let home: String
		var seen: [Seen]
	}

	@Environment(Store.self) private var store
	@Environment(\.dismiss) private var dismiss
	@State var inquiry: Inquiry
	var isNew = false

	var body: some View {
		let noise = inquiry.seen.filter(\.isNoise)
		GlassList {
			if isNew {
				Section {
					TextField("Nom de l'appli examinée", text: $inquiry.name)
				} footer: {
					Text("Donner un nom et garder l'enquête pour la relire plus tard. Sinon, elle est oubliée à la fermeture.")
				}
			}
			if groups.isEmpty {
				Section { Text("Aucun domaine vu en dehors du bruit de fond.").foregroundStyle(.secondary) }
			}
			ForEach(groups) { group in
				Section(group.id.isEmpty ? "Autres domaines" : "\(Land.flag(group.home))  \(group.id)") {
					ForEach(group.seen) { row($0) }
				}
			}
			if !noise.isEmpty {
				Section {
					DisclosureGroup("Bruit de fond probable (\(noise.count))") {
						ForEach(noise) { row($0) }
					}
				}
			}
		}
		.navigationTitle(isNew ? "Résultat" : inquiry.name)
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			if isNew {
				ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } }
				ToolbarItem(placement: .confirmationAction) {
					Button("Garder") {
						store.keep(inquiry)
						dismiss()
					}
					.disabled(inquiry.name.trimmingCharacters(in: .whitespaces).isEmpty)
				}
			}
		}
	}

	/// L'entreprise la plus sollicitée d'abord, les inconnues à la fin.
	private var groups: [Bunch] {
		var result: [String: Bunch] = [:]
		for seen in inquiry.seen where !seen.isNoise {
			result[seen.company, default: Bunch(id: seen.company, home: seen.home, seen: [])].seen.append(seen)
		}
		return result.values.sorted { a, b in
			if a.id.isEmpty != b.id.isEmpty { return b.id.isEmpty }
			return a.seen.count == b.seen.count ? a.id < b.id : a.seen.count > b.seen.count
		}
	}

	private func isBlocked(_ name: String) -> Bool {
		store.settings.blocked.contains { name == $0 || name.hasSuffix("." + $0) }
	}

	private func row(_ seen: Seen) -> some View {
		let blocked = isBlocked(seen.name)
		return HStack {
			VStack(alignment: .leading, spacing: 1) {
				Text(seen.name).textSelection(.enabled)
				Text(detail(seen, blocked)).font(.footnote).foregroundStyle(blocked || seen.blocked ? Color.relay : Color.secondary)
			}
			Spacer(minLength: 8)
			Menu {
				if blocked {
					Button("Débloquer", systemImage: "checkmark") { unblock(seen.name) }
				} else {
					Button("Bloquer \(seen.name)", systemImage: "hand.raised") { store.settings.blocked.append(seen.name) }
					if seen.parent != seen.name {
						Button("Bloquer tout \(seen.parent)", systemImage: "hand.raised.fill") { store.settings.blocked.append(seen.parent) }
					}
				}
			} label: {
				Image(systemName: blocked ? "hand.raised.fill" : "ellipsis.circle").foregroundStyle(blocked ? Color.relay : Color.flo)
			}
			.accessibilityLabel("Actions pour \(seen.name)")
		}
	}

	private func detail(_ seen: Seen, _ blocked: Bool) -> String {
		var parts = [seen.count == 1 ? "1 fois" : "\(seen.count) fois"]
		if !seen.land.isEmpty { parts.append(Land.name(seen.land)) }
		if blocked { parts.append("bloqué") } else if seen.blocked { parts.append("déjà bloqué par un filtre") }
		return parts.joined(separator: ", ")
	}

	private func unblock(_ name: String) {
		store.settings.blocked.removeAll { name == $0 || name.hasSuffix("." + $0) }
	}
}
