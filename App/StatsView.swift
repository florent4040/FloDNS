import Charts
import SwiftUI

struct StatsView: View {
	private struct Line: Identifiable {
		let id: String
		let proto: String
		let iface: String
		var ok = 0
		var fail = 0
		var ms = 0

		var tries: Int { ok + fail }
		var rate: Double { tries == 0 ? 0 : Double(ok) / Double(tries) }

		var network: String {
			switch iface {
			case "wifi": "Wi-Fi"
			case "cellular": "réseau mobile"
			default: "autre réseau"
			}
		}

		var symbol: String { iface == "wifi" ? "wifi" : "antenna.radiowaves.left.and.right" }

		var detail: String {
			let average = ok == 0 ? "aucune réponse" : "\(ms / ok) ms en moyenne"
			return "\(average), \(tries.formatted()) essais"
		}
	}

	@Environment(Store.self) private var store
	@State private var clearing = false

	var body: some View {
		@Bindable var store = store
		GlassList {
			if let stats = store.stats {
				if stats.health.isEmpty {
					Section("Fiabilité") {
						Text("Les premiers résultats arrivent après quelques minutes d'utilisation.").foregroundStyle(.secondary)
					}
				}
				ForEach(servers(stats), id: \.self) { id in
					Section(name(id)) {
						ForEach(lines(stats, server: id)) { line in
							row(line)
						}
					}
				}
				if !stats.days.isEmpty {
					Section("Requêtes par jour") {
						chart(stats.days).frame(height: 160).padding(.vertical, 8)
					}
				}
				Section {
					Toggle(isOn: $store.settings.blockStats) {
						Described(title: "Compter les domaines bloqués", detail: "Garde leur nom 7 jours, sur cet iPhone", symbol: "hand.raised.fill")
					}
					ForEach(stats.top, id: \.name) { item in
						LabeledContent(item.name, value: item.count.formatted())
					}
				} header: {
					Text("Domaines les plus bloqués")
				}
				Section {
					Button("Effacer les statistiques", role: .destructive) { clearing = true }
				} footer: {
					Text("Sur 7 jours, uniquement sur cet iPhone. Un essai raté ne compte que si le réseau marchait à ce moment-là : les zones sans réseau ne faussent pas le résultat.")
				}
			} else {
				Text("Les statistiques se lisent quand la protection est active.").foregroundStyle(.secondary)
			}
		}
		.navigationTitle("Statistiques")
		.navigationBarTitleDisplayMode(.inline)
		.confirmationDialog("Effacer toutes les statistiques ?", isPresented: $clearing, titleVisibility: .visible) {
			Button("Tout effacer", role: .destructive) { Task { await store.clearStats() } }
		}
		.refreshing(every: 5) { await store.refreshStats() }
	}

	private func row(_ line: Line) -> some View {
		HStack {
			Described(title: "\(line.proto), \(line.network)", detail: line.detail, symbol: line.symbol)
			Spacer()
			Text(line.rate.formatted(.percent.precision(.fractionLength(0...1))))
				.font(.headline)
				.monospacedDigit()
				.foregroundStyle(line.rate >= 0.97 ? Color.flo : Color.relay)
		}
	}

	private func servers(_ stats: EngineStats) -> [String] {
		let known = store.settings.servers.map(\.id)
		let seen = Set(stats.health.map(\.server))
		return known.filter { seen.contains($0) }
	}

	private func name(_ id: String) -> String {
		store.settings.servers.first { $0.id == id }?.name ?? id
	}

	private func lines(_ stats: EngineStats, server: String) -> [Line] {
		var result: [String: Line] = [:]
		for item in stats.health where item.server == server {
			let key = item.proto + item.iface
			var line = result[key] ?? Line(id: key, proto: item.proto, iface: item.iface)
			line.ok += item.ok
			line.fail += item.fail
			line.ms += item.ms
			result[key] = line
		}
		return result.values.sorted { $0.tries > $1.tries }
	}

	private func chart(_ days: [EngineStats.Day]) -> some View {
		Chart(days, id: \.day) { day in
			BarMark(x: .value("Jour", label(day.day)), y: .value("Requêtes", day.total - day.blocked))
				.foregroundStyle(Color.flo)
			BarMark(x: .value("Jour", label(day.day)), y: .value("Bloquées", day.blocked))
				.foregroundStyle(Color.relay)
		}
		.accessibilityLabel("Requêtes et blocages par jour")
	}

	/// « 2026-12-22 » devient « 22/12 ».
	private func label(_ day: String) -> String {
		let parts = day.split(separator: "-")
		return parts.count == 3 ? "\(parts[2])/\(parts[1])" : day
	}
}
