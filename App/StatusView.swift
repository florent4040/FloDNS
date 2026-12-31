import Charts
import SwiftUI

struct StatusView: View {
	@Environment(Store.self) private var store
	@Environment(\.scenePhase) private var phase
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(spacing: 12) {
					PowerButton().padding(.top, 8)
					VStack(spacing: 3) {
						Text(store.statusText)
							.font(.title.bold())
							.contentTransition(.opacity)
						Text(store.statusDetail)
							.foregroundStyle(.secondary)
					}
					.multilineTextAlignment(.center)
					.padding(.horizontal, 12)
					.modifier(Panel(tilted: true))
					if let error = store.error { problem(error) }
					if store.isOn, store.settings.mode == .native, !store.nativeActivated { nativeHelp }
					if store.isOn, store.settings.mode == .relay, store.settings.backup, !store.nativeActivated { backupHelp }
					if store.settings.mode == .relay {
						ServerChain().padding(.vertical, 6).modifier(Panel())
						LatencyCard()
						tiles
					}
					if store.isConnected { FilterCard() }
					if store.isConnected, store.state?.full == true { killSwitch }
					if let version = store.availableUpdate { Card { UpdateLink(version: version) } }
					links
				}
				.padding(.horizontal, 16)
				.padding(.bottom, 24)
				.animation(.smooth, value: store.statusText)
			}
			.background { Backdrop(tone: store.tone, live: true) }
			.task(id: "\(store.settings.animated) \(phase == .active)") {
				if phase == .active { await Stage.shared.play(store.settings.animated, still: reduceMotion) }
			}
			.navigationTitle("FloDNS")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					NavigationLink {
						Locked { SettingsView() }
					} label: {
						Image(systemName: "slider.horizontal.3")
					}
					.accessibilityLabel("Réglages")
				}
			}
		}
	}

	private func problem(_ text: String) -> some View {
		Card {
			HStack(alignment: .top, spacing: 12) {
				Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.relay)
				Text(text).textSelection(.enabled)
				Spacer(minLength: 0)
				Button {
					store.error = nil
				} label: {
					Image(systemName: "xmark").foregroundStyle(.secondary)
				}
				.accessibilityLabel("Fermer")
			}
		}
	}

	private var nativeHelp: some View {
		Card {
			Text("Dernière étape dans iOS").font(.headline)
			Text("Ouvrir Réglages, puis Général, VPN et gestion de l'appareil, DNS, et choisir FloDNS.")
				.foregroundStyle(.secondary)
				.padding(.top, 4)
		}
	}

	private var backupHelp: some View {
		Card {
			Text("DNS de secours à activer").font(.headline)
			Text(store.backupError.map { "Refusé par iOS : \($0)" }
				?? "Ouvrir Réglages, puis Général, VPN et gestion de l'appareil, DNS, et choisir FloDNS. À faire une fois. iOS remettra ainsi ce DNS seul après la coupure d'un autre VPN.")
				.foregroundStyle(.secondary)
				.padding(.top, 4)
		}
	}

	private var killSwitch: some View {
		Card {
			Described(title: "Coupe-circuit actif", detail: "Tout le trafic passe par FloDNS, aucun autre DNS n'est joignable", symbol: "bolt.shield.fill")
		}
	}

	private var tiles: some View {
		HStack(spacing: 10) {
			Tile(symbol: "waveform.path.ecg", value: store.state.map { $0.total.formatted() }, label: "requêtes")
			Tile(symbol: "bolt.fill", value: store.state.map { share($0.cached, of: $0.total) }, label: "en mémoire")
			Tile(symbol: "hand.raised.fill", value: store.state.map { $0.blocked.formatted() }, label: "bloquées")
		}
	}

	private func share(_ part: Int, of total: Int) -> String {
		total == 0 ? "0 %" : "\(part * 100 / total) %"
	}

	private var links: some View {
		Card {
			if store.settings.profiles.count > 1 {
				ProfileMenu()
				Divider().padding(.vertical, 12)
			}
			if store.isConnected, let rule = store.state?.rule, !rule.isEmpty {
				HStack {
					Described(title: "Règle active", symbol: "arrow.triangle.branch")
					Spacer()
					Text(rule).foregroundStyle(.secondary)
				}
				Divider().padding(.vertical, 12)
			}
			if store.settings.mode == .relay {
				link("Historique des bascules", switches, "arrow.triangle.swap") { HistoryView() }
				Divider().padding(.vertical, 12)
				link("Contrôle de protection", "Vérifier le DNS, les fuites et les blocages", "checkmark.shield.fill") { CheckView() }
				Divider().padding(.vertical, 12)
				link("Outils", tools, "scope") { ToolsView() }
				Divider().padding(.vertical, 12)
				link("Statistiques", "Fiabilité des serveurs sur 7 jours", "chart.bar.fill") { StatsView() }
				Divider().padding(.vertical, 12)
			}
			link("Mode", store.settings.mode == .relay ? "Relais automatique" : "DNS natif iOS", "shield.lefthalf.filled") { SettingsView() }
		}
	}

	private var tools: String {
		let on = Tool.allCases.filter { $0.isOn(store.settings) }.map(\.title)
		return on.isEmpty ? "Radar, enquête et carte des coupures, à activer" : on.joined(separator: ", ")
	}

	private var switches: String {
		guard let state = store.state else { return "Quel serveur a servi, quand et pourquoi" }
		guard let last = state.switched else { return "Aucune bascule entre serveurs" }
		let date = last.start.formatted(.dateTime.day().month(.abbreviated).hour().minute())
		return "\(state.switches) sur 24 h. Dernière : \(last.name), \(date)"
	}

	private func link<Target: View>(
		_ title: String, _ detail: String, _ symbol: String, @ViewBuilder target: @escaping () -> Target
	) -> some View {
		NavigationLink {
			Locked { target() }
		} label: {
			HStack {
				Described(title: title, detail: detail, symbol: symbol)
				Spacer()
				Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.secondary)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}
}

/// Pause des filtres et déblocage d'un site. Absent tant qu'aucun filtre n'est actif.
private struct FilterCard: View {
	@Environment(Store.self) private var store
	@State private var showsRecent = false

	private var pausedUntil: Date? {
		guard let until = store.state?.pausedUntil else { return nil }
		let date = Date(timeIntervalSince1970: TimeInterval(until))
		return date > Date() ? date : nil
	}

	var body: some View {
		if store.settings.hasFilters {
			Card {
				if let pausedUntil {
					HStack {
						Described(
							title: "Filtres en pause", detail: "Jusqu'à \(pausedUntil.formatted(date: .omitted, time: .shortened))",
							symbol: "pause.fill", color: .relay)
						Spacer()
						Button("Reprendre") { Task { await store.pauseFilters(minutes: 0) } }
							.buttonStyle(.glass)
					}
				} else {
					HStack(spacing: 10) {
						Button {
							showsRecent = true
						} label: {
							Label("Site cassé ?", systemImage: "wrench.adjustable.fill").frame(maxWidth: .infinity)
						}
						Menu {
							Button("5 minutes") { pause(5) }
							Button("30 minutes") { pause(30) }
							Button("1 heure") { pause(60) }
						} label: {
							Label("Pause", systemImage: "pause.fill").frame(maxWidth: .infinity)
						}
					}
					.buttonStyle(.glass)
					.lineLimit(1)
					.minimumScaleFactor(0.7)
					if let refused = store.state?.refused, refused > 0 {
						Text("\(refused.formatted()) connexions refusées vers des adresses ou des services bloqués")
							.font(.footnote)
							.foregroundStyle(.secondary)
							.padding(.top, 10)
					}
				}
			}
			.sheet(isPresented: $showsRecent) { Locked { BrokenSiteView() } }
		}
	}

	private func pause(_ minutes: Int) {
		Task { await store.pauseFilters(minutes: minutes) }
	}
}

private struct BrokenSiteView: View {
	@Environment(Store.self) private var store
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		NavigationStack {
			GlassList {
				Section {
					if store.recent.isEmpty {
						Text("Rien n'a été bloqué depuis 10 minutes.").foregroundStyle(.secondary)
					}
					ForEach(store.recent, id: \.name) { block in
						HStack {
							Described(title: block.name, detail: "\(block.source), \(time(block.t))")
							Spacer()
							Menu("Débloquer") {
								Button("Pendant 10 minutes") { allow(block, forever: false) }
								Button("Pour toujours") { allow(block, forever: true) }
							}
							.buttonStyle(.glass)
						}
					}
				} footer: {
					Text("Ouvrir le site ou l'appli qui pose problème, puis revenir ici. Débloquer un domaine à la fois, et recharger la page.")
				}
			}
			.navigationTitle("Bloqué récemment")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .confirmationAction) {
					Button("Terminé") { dismiss() }
				}
			}
			.refreshing(every: 2) { await store.refreshRecent() }
		}
	}

	private func time(_ t: Int) -> String {
		Date(timeIntervalSince1970: TimeInterval(t)).formatted(date: .omitted, time: .shortened)
	}

	private func allow(_ block: RecentBlock, forever: Bool) {
		Task { await store.allow(block.name, forever: forever) }
	}
}

/// Grand bouton de marche et d'arrêt, avec la latence du serveur en service.
private struct PowerButton: View {
	@Environment(Store.self) private var store

	private var latency: Int? {
		guard store.isConnected, store.state?.allDown != true, let ms = store.state?.current?.ms, ms > 0 else { return nil }
		return ms
	}

	private var busy: Bool { store.isBusy || store.isConnecting }

	var body: some View {
		Button {
			Task { await store.toggle(!store.isOn) }
		} label: {
			center
				.frame(width: 218, height: 218)
				.background { Orb(tone: store.tone, busy: busy) }
				.contentShape(Circle())
		}
		.buttonStyle(.plain)
		.disabled(store.isBusy)
		.sensoryFeedback(.impact, trigger: store.isOn)
		.accessibilityLabel(store.isOn ? "Arrêter la protection" : "Activer la protection")
		.accessibilityValue(store.statusText)
	}

	private var center: some View {
		VStack(spacing: 0) {
			if let latency {
				Text("\(latency)")
					.font(.system(size: 66, weight: .bold))
					.monospacedDigit()
					.contentTransition(.numericText())
					.lineLimit(1)
					.minimumScaleFactor(0.5)
				Text("ms").font(.headline)
			} else {
				Image(systemName: "power").font(.system(size: 58, weight: .semibold))
			}
		}
		.frame(maxWidth: 160)
		.foregroundStyle(Palette.shared.theme.number)
		.animation(.snappy, value: latency)
	}
}

/// Les serveurs dans l'ordre : un seul est en service, les autres attendent.
private struct ServerChain: View {
	@Environment(Store.self) private var store

	private var servers: [Server] { store.settings.activeServers }

	var body: some View {
		ViewThatFits(in: .horizontal) {
			row
			ScrollView(.horizontal) { row }
				.scrollIndicators(.hidden)
				.scrollClipDisabled()
		}
	}

	private var row: some View {
		HStack(alignment: .top, spacing: 0) {
			ForEach(Array(servers.enumerated()), id: \.element.id) { index, server in
				link(server, first: index == 0, last: index == servers.count - 1)
			}
		}
	}

	private func link(_ server: Server, first: Bool, last: Bool) -> some View {
		let live = store.state?.servers.first { $0.id == server.id }?.state
		let serving = store.isConnected && live == "current" && store.state?.allDown != true
		let failed = store.isConnected && live == "down"
		let color: Color = serving ? store.tone.color : (failed ? Color.relay : Color.line)
		let elsewhere = store.isConnected && live == "off"
		let label = serving ? "En service" : (failed ? "En panne" : (elsewhere ? "Autre réseau" : "En attente"))
		let line = Color.line
		return VStack(spacing: 6) {
			ZStack {
				HStack(spacing: 0) {
					Rectangle().fill(first ? Color.clear : line)
					Rectangle().fill(last ? Color.clear : line)
				}
				.frame(height: 2)
				FlagBadge(server: server, size: serving ? 54 : 44, ring: color)
					.shadow(color: serving ? color.opacity(0.6) : Color.clear, radius: 10)
			}
			.frame(height: 56)
			Text(server.name)
				.font(.footnote.weight(.semibold))
				.lineLimit(2)
				.multilineTextAlignment(.center)
				.padding(.horizontal, 4)
			Text(label)
				.font(.caption)
				.foregroundStyle(serving || failed ? color : Color.secondary)
		}
		.frame(minWidth: 72, idealWidth: 84, maxWidth: 120)
		.animation(.bouncy, value: serving)
		.accessibilityElement(children: .combine)
	}
}

private struct Tile: View {
	let symbol: String
	let value: String?
	let label: String

	var body: some View {
		VStack(alignment: .leading, spacing: 2) {
			Image(systemName: symbol)
				.font(.subheadline.weight(.semibold))
				.foregroundStyle(Color.flo)
				.frame(height: 20)
			Text(value ?? "–")
				.font(.title2.bold())
				.monospacedDigit()
				.contentTransition(.numericText())
				.lineLimit(1)
				.minimumScaleFactor(0.6)
				.padding(.top, 4)
			Text(label).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(14)
		.plate()
		.animation(.snappy, value: value)
		.accessibilityElement(children: .combine)
	}
}

private struct LatencyCard: View {
	@Environment(Store.self) private var store

	var body: some View {
		Card {
			HStack {
				Text("Latence").font(.headline)
				Spacer()
				Text("30 dernières minutes").font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
			}
			LatencyChart(
				samples: recent, servers: store.settings.servers,
				primary: store.state?.first, notice: notice
			)
			.frame(height: 130)
			.padding(.top, 12)
		}
	}

	/// Le moteur peut garder des mesures plus vieilles que la demi-heure affichée.
	private var recent: [EngineState.Sample] {
		let oldest = Int(Date().timeIntervalSince1970) - 1795
		return (store.state?.samples ?? []).filter { $0.t >= oldest }
	}

	private var notice: String {
		if let reason = store.linkError { return "L'appli ne parvient pas à lire l'état du moteur : \(reason)" }
		if store.isConnected, store.state == nil { return "Lecture de l'état du moteur…" }
		return "La latence s'affichera ici dès les premières requêtes."
	}
}

private struct LatencyChart: View {
	struct Segment: Identifiable {
		let id: Int
		let server: String
		var points: [EngineState.Sample]
	}

	let samples: [EngineState.Sample]
	let servers: [Server]
	let primary: String?
	let notice: String

	private var segments: [Segment] {
		var result: [Segment] = []
		for sample in samples {
			if let last = result.last, last.server == sample.server, let end = last.points.last, sample.t - end.t < 300 {
				result[result.count - 1].points.append(sample)
			} else {
				result.append(Segment(id: result.count, server: sample.server, points: [sample]))
			}
		}
		return result
	}

	private var top: Int {
		max(60, (samples.map(\.ms).max() ?? 0) * 13 / 10)
	}

	var body: some View {
		if samples.isEmpty {
			Text(notice)
				.font(.subheadline)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
		} else {
			chart
		}
	}

	private var chart: some View {
		let now = Date()
		let range = now.addingTimeInterval(-1800)...now
		return Chart {
			ForEach(segments) { segment in
				area(segment)
				marks(segment)
			}
		}
		.chartXScale(domain: range)
		.chartPlotStyle { $0.clipped() }
		.chartYScale(domain: 0...top)
		.chartYAxis {
			AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
				AxisGridLine()
				AxisValueLabel()
			}
		}
		.chartXAxis {
			AxisMarks(values: ticks(range)) { _ in
				AxisValueLabel(format: .dateTime.hour().minute(), anchor: .top)
			}
		}
		.accessibilityLabel("Latence des 30 dernières minutes")
	}

	/// Dizaines de minutes, sauf trop près des bords où l'heure serait coupée.
	private func ticks(_ range: ClosedRange<Date>) -> [Date] {
		let first = (range.lowerBound.timeIntervalSince1970 / 600).rounded(.up) * 600
		return (0...3).map { Date(timeIntervalSince1970: first + Double($0) * 600) }
			.filter { $0 > range.lowerBound.addingTimeInterval(120) && $0 < range.upperBound.addingTimeInterval(-120) }
	}

	private func date(_ point: EngineState.Sample) -> Date {
		Date(timeIntervalSince1970: TimeInterval(point.t))
	}

	private func color(_ segment: Segment) -> Color {
		segment.server == primary ? .flo : .relay
	}

	private func fill(_ segment: Segment) -> LinearGradient {
		LinearGradient(
			colors: [color(segment).opacity(0.42), color(segment).opacity(0)], startPoint: .top, endPoint: .bottom)
	}

	@ChartContentBuilder
	private func area(_ segment: Segment) -> some ChartContent {
		ForEach(segment.points, id: \.t) { point in
			AreaMark(
				x: .value("Heure", date(point)),
				y: .value("Latence", point.ms),
				series: .value("Période", segment.id),
				stacking: .unstacked
			)
			.foregroundStyle(fill(segment))
			.interpolationMethod(.monotone)
		}
	}

	@ChartContentBuilder
	private func marks(_ segment: Segment) -> some ChartContent {
		ForEach(segment.points, id: \.t) { point in
			LineMark(
				x: .value("Heure", date(point)),
				y: .value("Latence", point.ms),
				series: .value("Période", segment.id)
			)
			.foregroundStyle(color(segment))
			.interpolationMethod(.monotone)
			.lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
		}
		if let first = segment.points.first {
			PointMark(
				x: .value("Heure", date(first)),
				y: .value("Latence", first.ms)
			)
			.foregroundStyle(color(segment))
			.symbolSize(segment.server == primary ? 20 : 50)
			.annotation(
				position: .top, alignment: .leading, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
			) {
				if segment.server != primary {
					Text(servers.first { $0.id == segment.server }?.name ?? "Relais")
						.font(.caption2.weight(.semibold))
						.foregroundStyle(color(segment))
				}
			}
		}
	}
}
