import Charts
import SwiftUI

struct RadarReport: Decodable {
	struct Row: Decodable {
		var c: String
		var l: String
		var n: Int
		var b: Int
	}

	struct Hour: Decodable {
		var t: Int
		var r: [Row]
	}

	var hours: [Hour]
	/// Pays du siège de chaque entreprise connue.
	var homes: [String: String]
}

/// Une nuit, de l'heure de début à l'heure de fin choisies.
struct Night {
	let start: Date
	let end: Date

	/// La nuit en cours, ou la dernière terminée. back : nombre de nuits en arrière.
	init(from: Int, to: Int, now: Date = Date(), back: Int = 0, calendar: Calendar = .current) {
		let today = calendar.startOfDay(for: now)
		func at(_ hour: Int, _ day: Int) -> Date {
			let base = calendar.date(byAdding: .day, value: day, to: today) ?? today
			return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: base) ?? base
		}
		let span = from < to ? 0 : -1
		var day = 0
		if at(from, day + span + 1) <= now, span == -1 { day = 1 } else if at(from, span) > now { day = -1 }
		start = at(from, day + span - back)
		end = at(to, day - back)
	}

	func contains(_ t: Int) -> Bool {
		let date = Date(timeIntervalSince1970: TimeInterval(t))
		return date >= start && date < end
	}
}

struct RadarView: View {
	private enum Period: String, CaseIterable {
		case day = "24 h"
		case week = "7 jours"
		case night = "Nuit"
	}

	struct Company: Identifiable {
		let id: String
		let home: String
		var count = 0
		var blocked = 0
	}

	private struct Country: Identifiable {
		let id: String
		var count = 0
	}

	private struct Slot: Identifiable {
		let id: Int
		var count = 0
		var date: Date { Date(timeIntervalSince1970: TimeInterval(id)) }
	}

	@Environment(Store.self) private var store
	@State private var period = Period.day
	@State private var clearing = false

	private var night: Night { Night(from: store.settings.nightFrom, to: store.settings.nightTo) }

	private var hours: [RadarReport.Hour] {
		let all = store.radar?.hours ?? []
		switch period {
		case .week: return all
		case .day:
			let oldest = Int(Date().timeIntervalSince1970) - 86400
			return all.filter { $0.t > oldest }
		case .night:
			let night = self.night
			return all.filter { night.contains($0.t) }
		}
	}

	var body: some View {
		let hours = self.hours
		let companies = self.companies(hours)
		let known = companies.filter { !$0.id.isEmpty }
		GlassList {
			Section {
				Picker("Période", selection: $period) {
					ForEach(Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
				}
				.pickerStyle(.segmented)
				if companies.isEmpty {
					Text(empty).foregroundStyle(.secondary)
				} else {
					RadarDisc(companies: Array(known.prefix(9)))
						.id(period)
						.listRowSeparator(.hidden)
					if period == .night { nightReport(hours, known) }
				}
			}
			if period == .night { nightHours }
			if !companies.isEmpty {
				Section("Entreprises") {
					ForEach(companies) { row($0, most: companies.map(\.count).max() ?? 1) }
				}
				Section {
					ForEach(countries(hours)) { country in
						LabeledContent {
							Text(country.count.formatted()).monospacedDigit()
						} label: {
							Text("\(Land.flag(country.id))  \(Land.name(country.id))")
						}
					}
				} header: {
					Text("Pays des serveurs")
				} footer: {
					Text("Là où répond le serveur, d'après une base publique embarquée dans l'appli. Le drapeau d'une entreprise est celui de son siège.")
				}
				Section {
					Button("Effacer le radar", role: .destructive) { clearing = true }
				}
			}
		}
		.navigationTitle("Radar")
		.navigationBarTitleDisplayMode(.inline)
		.confirmationDialog("Effacer les 7 jours du radar ?", isPresented: $clearing, titleVisibility: .visible) {
			Button("Effacer", role: .destructive) { Task { await store.clearRadar() } }
		}
		.refreshing(every: 15) { await store.refreshRadar() }
	}

	private var empty: String {
		if !store.isConnected { return "Le radar se lit quand la protection est active." }
		if period == .night { return "Aucune demande vue la nuit dernière. En Wi-Fi, si une règle arrête FloDNS, le radar ne voit rien." }
		return "Les premières entreprises apparaîtront dès les prochaines demandes."
	}

	private func companies(_ hours: [RadarReport.Hour]) -> [Company] {
		var result: [String: Company] = [:]
		for row in hours.flatMap(\.r) {
			var company = result[row.c] ?? Company(id: row.c, home: store.radar?.homes[row.c] ?? "")
			company.count += row.n
			company.blocked += row.b
			result[row.c] = company
		}
		// Les noms hors de la table ferment la marche.
		return result.values.sorted { ($0.id.isEmpty ? 0 : 1, $0.count, $1.id) > ($1.id.isEmpty ? 0 : 1, $1.count, $0.id) }
	}

	private func countries(_ hours: [RadarReport.Hour]) -> [Country] {
		var result: [String: Int] = [:]
		for row in hours.flatMap(\.r) where row.n > row.b { result[row.l, default: 0] += row.n - row.b }
		return result.map { Country(id: $0.key, count: $0.value) }.sorted { ($0.count, $1.id) > ($1.count, $0.id) }
	}

	private func row(_ company: Company, most: Int) -> some View {
		VStack(alignment: .leading, spacing: 6) {
			HStack {
				Text(company.id.isEmpty ? "🌐  Autres sites" : "\(Land.flag(company.home))  \(company.id)")
				Spacer()
				Text(company.count.formatted()).monospacedDigit()
			}
			GeometryReader { box in
				Capsule().fill(company.blocked * 2 > company.count ? Color.relay : Color.flo)
					.frame(width: max(4, box.size.width * CGFloat(company.count) / CGFloat(max(most, 1))))
			}
			.frame(height: 4)
			if company.blocked > 0 {
				Text("dont \(company.blocked.formatted()) bloquées").font(.footnote).foregroundStyle(.secondary)
			}
		}
		.accessibilityElement(children: .combine)
	}

	// MARK: Nuit

	private func total(_ hours: [RadarReport.Hour]) -> Int { hours.flatMap(\.r).reduce(0) { $0 + $1.n } }

	/// Moyenne des nuits précédentes qui ont des données.
	private var usual: Int? {
		let all = store.radar?.hours ?? []
		let counts = (1...6).compactMap { back -> Int? in
			let night = Night(from: store.settings.nightFrom, to: store.settings.nightTo, back: back)
			let count = total(all.filter { night.contains($0.t) })
			return count == 0 ? nil : count
		}
		return counts.isEmpty ? nil : counts.reduce(0, +) / counts.count
	}

	@ViewBuilder
	private func nightReport(_ hours: [RadarReport.Hour], _ known: [Company]) -> some View {
		let count = total(hours)
		VStack(alignment: .leading, spacing: 6) {
			Text("\(count.formatted()) demandes cette nuit").font(.title3.bold())
			if let first = known.first {
				Text("Surtout \(known.prefix(3).map(\.id).joined(separator: ", ")). \(first.id) à elle seule : \(share(first.count, count)).")
					.foregroundStyle(.secondary)
			}
			if let usual {
				Text(compare(count, usual)).foregroundStyle(count > usual * 3 / 2 ? Color.relay : Color.secondary)
			}
		}
		.listRowSeparator(.hidden)
		Chart(slots(hours)) { slot in
			BarMark(x: .value("Heure", slot.date, unit: .hour), y: .value("Demandes", slot.count))
				.foregroundStyle(Color.flo)
				.cornerRadius(3)
		}
		.chartXScale(domain: night.start...night.end)
		.frame(height: 120)
		.padding(.vertical, 6)
		.accessibilityLabel("Demandes par heure pendant la nuit")
	}

	private func slots(_ hours: [RadarReport.Hour]) -> [Slot] {
		hours.map { hour in Slot(id: hour.t, count: hour.r.reduce(0) { $0 + $1.n }) }
	}

	private func share(_ part: Int, _ whole: Int) -> String {
		(Double(part) / Double(max(whole, 1))).formatted(.percent.precision(.fractionLength(0)))
	}

	private func compare(_ count: Int, _ usual: Int) -> String {
		if count > usual * 3 / 2 { return "Plus agité que d'habitude (\(usual.formatted()) en moyenne)" }
		if count * 3 / 2 < usual { return "Plus calme que d'habitude (\(usual.formatted()) en moyenne)" }
		return "Comme d'habitude (\(usual.formatted()) en moyenne)"
	}

	private var nightHours: some View {
		@Bindable var store = store
		return Section {
			hourPicker("Début de la nuit", $store.settings.nightFrom)
			hourPicker("Fin de la nuit", $store.settings.nightTo)
		}
	}

	private func hourPicker(_ title: String, _ hour: Binding<Int>) -> some View {
		Picker(title, selection: hour) {
			ForEach(0..<24, id: \.self) { Text("\($0) h").tag($0) }
		}
	}
}

/// Les entreprises autour de l'iPhone. L'animation joue une seule fois, à l'ouverture.
private struct RadarDisc: View {
	let companies: [RadarView.Company]
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var shown = false

	var body: some View {
		GeometryReader { box in
			let size = min(box.size.width, box.size.height)
			ZStack {
				ForEach(1..<4, id: \.self) { ring in
					Circle().strokeBorder(Color.flo.opacity(0.22), lineWidth: 1).frame(width: size * CGFloat(ring) / 3)
				}
				Circle()
					.fill(AngularGradient(colors: [Color.flo.opacity(0), Color.flo.opacity(0), Color.flo.opacity(0.45)], center: .center))
					.frame(width: size)
					.rotationEffect(.degrees(shown ? 630 : -90))
					.opacity(shown ? 0 : 1)
					.animation(reduceMotion ? nil : .easeOut(duration: 2.4), value: shown)
				Image(systemName: "iphone").font(.title2).foregroundStyle(Color.flo)
				ForEach(Array(companies.enumerated()), id: \.element.id) { index, company in
					blip(company, index: index, size: size)
				}
			}
			.frame(width: box.size.width, height: box.size.height)
		}
		.frame(height: 320)
		.onAppear { shown = true }
		.accessibilityHidden(true)
	}

	private func blip(_ company: RadarView.Company, index: Int, size: CGFloat) -> some View {
		let most = CGFloat(companies.first?.count ?? 1)
		let width = 12 + 26 * (CGFloat(company.count) / max(most, 1)).squareRoot()
		let angle = Double(index) * 137.5 * .pi / 180
		let distance = size * (0.20 + 0.24 * CGFloat(index) / CGFloat(max(companies.count - 1, 1)))
		let color = company.blocked * 2 > company.count ? Color.relay : Color.flo
		return VStack(spacing: 2) {
			Circle().fill(color.opacity(0.85)).frame(width: width, height: width).shadow(color: color.opacity(0.6), radius: 6)
			Text(company.id).font(.caption2.weight(.semibold)).lineLimit(1).fixedSize()
		}
		.offset(x: distance * CGFloat(cos(angle)), y: distance * CGFloat(sin(angle)))
		.scaleEffect(shown || reduceMotion ? 1 : 0.2)
		.opacity(shown || reduceMotion ? 1 : 0)
		.animation(reduceMotion ? nil : .spring(duration: 0.6).delay(0.3 + Double(index) * 0.18), value: shown)
	}
}
