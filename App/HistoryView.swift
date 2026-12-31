import Charts
import SwiftUI

struct HistoryView: View {
	private enum Period: Int, CaseIterable {
		case day = 1, week = 7, month = 30

		var label: String {
			switch self {
			case .day: "24 h"
			case .week: "7 jours"
			case .month: "30 jours"
			}
		}
	}

	private struct Day: Identifiable {
		let id: Date
		var spans: [ServingSpan]
	}

	@Environment(Store.self) private var store
	@State private var period = Period.day
	@State private var clearing = false

	private var start: Date { Date().addingTimeInterval(-Double(period.rawValue) * 86400) }

	var body: some View {
		let spans = store.history.filter { $0.stop > start }
		GlassList {
			Section {
				Picker("Période", selection: $period) {
					ForEach(Period.allCases, id: \.self) { Text($0.label).tag($0) }
				}
				.pickerStyle(.segmented)
				if spans.isEmpty {
					Text(empty).foregroundStyle(.secondary)
				} else {
					timeline(spans).frame(height: CGFloat(names(spans).count) * 34 + 30).padding(.vertical, 6)
					summary(spans)
				}
			}
			ForEach(days(spans)) { day in
				Section(day.id.formatted(.dateTime.weekday(.wide).day().month(.wide))) {
					ForEach(day.spans) { row($0) }
				}
			}
		}
		.navigationTitle("Bascules")
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			Button("Effacer", systemImage: "trash") { clearing = true }.disabled(spans.isEmpty)
		}
		.confirmationDialog("Effacer l'historique des bascules ?", isPresented: $clearing, titleVisibility: .visible) {
			Button("Effacer", role: .destructive) { Task { await store.clearHistory() } }
		}
		.refreshing(every: 5) { await store.refreshHistory() }
	}

	private var empty: String {
		if !store.isConnected { return "L'historique se lit quand la protection est active." }
		if store.settings.logLevel == .none { return "Le niveau de journal « Aucun » n'enregistre rien, pas même les bascules." }
		return "Le premier serveur apparaîtra ici dès qu'il aura répondu."
	}

	private func label(_ span: ServingSpan) -> String {
		span.kind == "offline" ? "Sans réseau" : span.server.isEmpty ? "Panne" : span.name
	}

	private func names(_ spans: [ServingSpan]) -> [String] {
		var result: [String] = []
		for span in spans where !result.contains(label(span)) { result.append(label(span)) }
		return result
	}

	private func color(_ span: ServingSpan) -> Color {
		if span.kind == "offline" { return .gray }
		if span.server.isEmpty { return .red }
		return span.server == store.settings.activeServers.first?.id ? .flo : .relay
	}

	private func timeline(_ spans: [ServingSpan]) -> some View {
		Chart(spans) { span in
			BarMark(
				xStart: .value("Début", max(span.start, start)),
				xEnd: .value("Fin", span.stop),
				y: .value("Serveur", label(span)),
				height: .fixed(16)
			)
			.foregroundStyle(color(span))
			.cornerRadius(3)
		}
		.chartXScale(domain: start...Date())
		.chartYScale(domain: names(spans))
		.chartPlotStyle { $0.clipped() }
		.chartXAxis {
			AxisMarks(values: .automatic(desiredCount: 4)) { _ in
				AxisGridLine()
				if period == .day {
					AxisValueLabel(format: .dateTime.hour(), anchor: .topTrailing)
				} else {
					AxisValueLabel(format: .dateTime.day().month(.abbreviated), anchor: .topTrailing)
				}
			}
		}
		.accessibilityLabel("Serveurs utilisés sur la période")
	}

	private func summary(_ spans: [ServingSpan]) -> some View {
		let switches = spans.filter { ["relay", "back"].contains($0.kind) && $0.start > start }.count
		let outages = spans.filter { $0.kind == "down" && $0.start > start }.count
		let total = spans.filter { $0.kind != "offline" }.reduce(0) { $0 + seconds($1) }
		let first = store.settings.activeServers.first
		let share = spans.filter { $0.server == first?.id }.reduce(0) { $0 + seconds($1) }
		return VStack(alignment: .leading, spacing: 6) {
			LabeledContent("Bascules entre serveurs", value: "\(switches)")
			LabeledContent("Pannes de tous les serveurs", value: "\(outages)")
			if let first, total > 0 {
				LabeledContent("Temps sur \(first.name)", value: (share / total).formatted(.percent.precision(.fractionLength(0...1))))
			}
		}
	}

	private func seconds(_ span: ServingSpan) -> Double {
		max(0, span.stop.timeIntervalSince(max(span.start, start)))
	}

	private func days(_ spans: [ServingSpan]) -> [Day] {
		var result: [Day] = []
		for span in spans.reversed() {
			let day = Calendar.current.startOfDay(for: span.start)
			if result.last?.id == day {
				result[result.count - 1].spans.append(span)
			} else {
				result.append(Day(id: day, spans: [span]))
			}
		}
		return result
	}

	private func row(_ span: ServingSpan) -> some View {
		HStack(spacing: 12) {
			Badge(symbol: symbol(span), color: ["relay", "down"].contains(span.kind) ? .relay : .flo)
			VStack(alignment: .leading, spacing: 1) {
				Text(title(span))
				Text(detail(span)).font(.footnote).foregroundStyle(.secondary)
			}
			Spacer(minLength: 8)
			VStack(alignment: .trailing, spacing: 1) {
				Text(span.start.formatted(date: .omitted, time: .standard)).font(.subheadline)
				Text(span.end == 0 ? "en cours" : duration(span)).font(.footnote).foregroundStyle(.secondary)
			}
			.monospacedDigit()
		}
	}

	private func network(_ span: ServingSpan) -> String {
		switch span.iface {
		case "wifi": "Wi-Fi"
		case "cellular": "réseau mobile"
		case "none": "hors ligne"
		default: "autre réseau"
		}
	}

	private func title(_ span: ServingSpan) -> String {
		switch span.kind {
		case "relay": "\(span.name) prend le relais"
		case "back": "Retour sur \(span.name)"
		case "proto": "\(span.name) passe en \(span.proto)"
		case "network": "Passage en \(network(span))"
		case "down": "Aucun serveur ne répond"
		case "offline": "Plus aucun réseau"
		default: "Démarrage sur \(span.name)"
		}
	}

	private func detail(_ span: ServingSpan) -> String {
		let place = span.server.isEmpty ? network(span) : "\(span.name) en \(span.proto), \(network(span))"
		return span.why.isEmpty ? place : "\(place). \(span.why)"
	}

	private func symbol(_ span: ServingSpan) -> String {
		switch span.kind {
		case "relay": "arrow.triangle.swap"
		case "back": "arrow.uturn.backward"
		case "proto": "arrow.left.arrow.right"
		case "network": span.iface == "wifi" ? "wifi" : "antenna.radiowaves.left.and.right"
		case "down": "exclamationmark"
		case "offline": "antenna.radiowaves.left.and.right.slash"
		default: "power"
		}
	}

	private func duration(_ span: ServingSpan) -> String {
		let seconds = span.end - span.t
		if seconds < 60 { return "\(seconds) s" }
		if seconds < 3600 { return "\(seconds / 60) min" }
		return "\(seconds / 3600) h \(seconds / 60 % 60) min"
	}
}
