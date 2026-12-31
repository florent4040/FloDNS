import SwiftUI

struct Theme: Identifiable, Equatable {
	/// Forme de l'anneau autour du bouton.
	enum Ring { case arc, double, ticks, dots, orbit, brush }

	let id: String
	let name: String
	let detail: String
	var light = false
	let accent: Color
	let relay: Color
	let ground: Color
	/// Cartes et lignes de liste.
	let card: Color
	let edge: Color
	/// Latence et symbole, posés sur l'astre.
	let number: Color
	let ring: Ring
	let radius: CGFloat
	var design = Font.Design.default
	/// Trait des cartes, et voile clair ou sombre sur les pages autres que État.
	var line: CGFloat = 1
	var veil: Double?
	/// 0 aube, 1 jour, 2 crépuscule, 3 nuit. Thème Ciel seulement.
	var hour = 0

	private static func rgb(_ ink: Ink, _ alpha: Double = 1) -> Color { ink.a(alpha) }

	private static let fixed: [Theme] = [
		Theme(
			id: "aurore", name: "Aurore", detail: "Lumières du nord", accent: rgb(0x7DFFC8), relay: rgb(0xFFB86B), ground: rgb(0x071523),
			card: rgb(0x0A1A2C, 0.66), edge: rgb(0xBEF0FF, 0.20), number: .white, ring: .arc, radius: 30, design: .rounded),
		Theme(
			id: "lune", name: "Clair de lune", detail: "La mer, la nuit", accent: rgb(0xFFE9B0), relay: rgb(0xFF9D7A), ground: rgb(0x060A1C),
			card: rgb(0x0E1834, 0.70), edge: rgb(0xD6E2FF, 0.20), number: rgb(0x1A2240), ring: .double, radius: 22, design: .serif),
		Theme(
			id: "neon", name: "Néon", detail: "Route rétro", accent: rgb(0x3DF5FF), relay: rgb(0xFFD447), ground: rgb(0x070114),
			card: rgb(0x1A0634, 0.78), edge: rgb(0xFF5CBE, 0.42), number: rgb(0xFFF4FB), ring: .ticks, radius: 10, design: .monospaced),
		Theme(
			id: "lucioles", name: "Lucioles", detail: "Forêt dans la brume", accent: rgb(0xD8FF6A), relay: rgb(0xFFAB52), ground: rgb(0x040D0A),
			card: rgb(0x0A1E16, 0.70), edge: rgb(0xD8FFA0, 0.18), number: rgb(0xF8FFE6), ring: .dots, radius: 26, design: .rounded),
		Theme(
			id: "lagon", name: "Lagon", detail: "Sous la surface", accent: rgb(0x5FF5DF), relay: rgb(0xFFC061), ground: rgb(0x021A2E),
			card: rgb(0x042C3E, 0.68), edge: rgb(0xB4FFF6, 0.24), number: rgb(0xF0FFFD), ring: .arc, radius: 30, design: .rounded),
		Theme(
			id: "braise", name: "Braise", detail: "Cœur en fusion", accent: rgb(0xFFB14A), relay: rgb(0xFF6F9C), ground: rgb(0x0D0302),
			card: rgb(0x280C08, 0.76), edge: rgb(0xFFAA64, 0.24), number: rgb(0x2B0A02), ring: .arc, radius: 18),
		Theme(
			id: "cosmos", name: "Cosmos", detail: "Noir pur, le plus économe", accent: rgb(0x8FD0FF), relay: rgb(0xFFB866), ground: .black,
			card: rgb(0x161820, 0.80), edge: rgb(0xFFFFFF, 0.14), number: .white, ring: .orbit, radius: 28),
		Theme(
			id: "dunes", name: "Dunes", detail: "Clair, lisible au soleil", light: true, accent: rgb(0xA8380F), relay: rgb(0x8A2560), ground: rgb(0xF3B27C),
			card: rgb(0xFFF8EE, 0.76), edge: rgb(0xFFFFFF, 0.75), number: rgb(0x3A1D12), ring: .double, radius: 22, design: .serif),
		Theme(
			id: "shonen", name: "Shōnen", detail: "Page de manga", light: true, accent: rgb(0x0B57D0), relay: rgb(0xC23200), ground: rgb(0xFDFBF4),
			card: .white, edge: rgb(0x15131A), number: rgb(0x15131A), ring: .brush, radius: 5, line: 2, veil: 0.84),
	]

	private static func sky(_ hour: Int) -> Theme {
		func make(_ light: Bool, _ accent: Ink, _ relay: Ink, _ ground: Ink, _ card: Color, _ edge: Color, _ number: Ink) -> Theme {
			Theme(
				id: "ciel", name: "Ciel", detail: "Suit l'heure du jour", light: light, accent: accent.full, relay: relay.full, ground: ground.full,
				card: card, edge: edge, number: number.full, ring: .arc, radius: 26, hour: hour)
		}
		switch hour {
		case 0: return make(false, 0xFFE3B8, 0xFFD0DC, 0x2F2C50, rgb(0x3A2852, 0.76), rgb(0xFFE2D2, 0.30), 0x3B2442)
		case 1: return make(true, 0x00518F, 0x8F3D00, 0x2F7A5C, rgb(0xFFFFFF, 0.80), rgb(0xFFFFFF, 0.85), 0x06283F)
		case 2: return make(false, 0xFFD27A, 0xFFB3D9, 0x241539, rgb(0x30163E, 0.78), rgb(0xFFBEA0, 0.30), 0x40163C)
		default: return make(false, 0xA9C8FF, 0xFFBF7A, 0x081226, rgb(0x0E1A36, 0.76), rgb(0xBED0FF, 0.20), 0x1A2546)
		}
	}

	/// Moment de la journée, d'après la date et l'heure seulement : lever et coucher calculés pour une latitude de 46°.
	static func hour(at date: Date, in calendar: Calendar = .current) -> Int {
		let day = Double(calendar.ordinality(of: .day, in: .year, for: date) ?? 1)
		let tilt = 0.409 * sin(2 * .pi * (day - 81) / 365)
		let half = acos(max(-1, min(1, -tan(46 * .pi / 180) * tan(tilt)))) * 12 / .pi
		let noon = 12.8 + calendar.timeZone.daylightSavingTimeOffset(for: date) / 3600
		let parts = calendar.dateComponents([.hour, .minute], from: date)
		let now = Double(parts.hour ?? 12) + Double(parts.minute ?? 0) / 60
		if now < noon - half - 0.8 || now > noon + half + 0.8 { return 3 }
		if now < noon - half + 1 { return 0 }
		return now > noon + half - 1 ? 2 : 1
	}

	static func all(at date: Date = Date()) -> [Theme] { fixed + [sky(hour(at: date))] }
	static func find(_ id: String, at date: Date = Date()) -> Theme {
		id == "ciel" ? sky(hour(at: date)) : fixed.first { $0.id == id } ?? fixed[0]
	}
}

/// Thème en cours. Observé : en changer redessine les écrans sans perdre sa place.
@Observable
final class Palette {
	static let shared = Palette()
	private(set) var theme = Theme.find("aurore")

	func use(_ settings: AppSettings) {
		let next = Theme.find(settings.theme)
		if next != theme { theme = next }
	}
}

/// Horloge commune au décor et au bouton. Elle avance sans fin ; arrêtée, plus rien n'est redessiné.
@MainActor @Observable
final class Stage {
	static let shared = Stage()

	private(set) var moving = false
	@ObservationIgnored private var base = 6.0
	@ObservationIgnored private var start = Date()
	@ObservationIgnored private var turn = 0

	/// Joue jusqu'à l'annulation de la tâche, puis reprend là où l'image s'était arrêtée.
	func play(_ animated: Bool, still: Bool) async {
		pause()
		guard animated, !still, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
		turn += 1
		let mine = turn
		start = Date()
		moving = true
		while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
		if turn == mine { pause() }
	}

	private func pause() {
		guard moving else { return }
		base = time(at: Date())
		moving = false
	}

	func time(at date: Date) -> Double {
		moving ? base + max(0, date.timeIntervalSince(start)) : base
	}
}

extension Color {
	static var flo: Color { Palette.shared.theme.accent }
	static var relay: Color { Palette.shared.theme.relay }
	static var night: Color { Palette.shared.theme.ground }
	static var row: Color { Palette.shared.theme.card }
	static var line: Color { .primary.opacity(0.18) }
}

/// Décor, astre et anneau. Les changements d'état se fondent d'une couleur à l'autre, même image figée.
struct Decor: View, Animatable {
	/// still : la lune, à part, pour ne pas la redessiner à chaque image.
	enum Part { case scene, still, orb, all }

	let theme: Theme
	let part: Part
	var relay = 0.0
	var on = 1.0
	var ring = 1.0
	var time = 6.0
	/// Décalage de l'anneau pendant la connexion, en radians.
	var spin = 0.0

	var animatableData: AnimatablePair<AnimatablePair<Double, Double>, Double> {
		get { AnimatablePair(AnimatablePair(relay, on), ring) }
		set {
			relay = newValue.first.first
			on = newValue.first.second
			ring = newValue.second
		}
	}

	var body: some View {
		Canvas { context, size in
			var pen = Pen(c: context)
			let mood = Pen.Mood(relay: relay, on: on, hour: theme.hour)
			if part == .orb || part == .still {
				// L'anneau, de rayon 106, touche le bord du bouton. L'astre rayonne au-delà.
				pen.c.translateBy(x: size.width / 2, y: size.height / 2)
				pen.c.translateBy(x: -Pen.x, y: -Pen.y)
			} else {
				let scale = max(size.width / Pen.sheet.width, part == .all ? 0 : size.height / Pen.sheet.height)
				pen.c.translateBy(x: (size.width - Pen.sheet.width * scale) / 2, y: 0)
				pen.c.scaleBy(x: scale, y: scale)
				pen.scene(theme.id, time, mood)
			}
			if part == .still || part == .all, let look = Pen.moon(theme.id, mood) { pen.moon(look, on) }
			if part == .orb || part == .all {
				pen.orb(theme.id, time, mood)
				circle(pen)
			}
		}
		.accessibilityHidden(true)
	}

	private func circle(_ pen: Pen) {
		let x = Pen.x, y = Pen.y, top = -Double.pi / 2 + spin, whole = 2 * Double.pi
		let base: Color = theme.light ? .black : .white
		let faint = base.opacity(0.20)
		let live = on < 0.5 ? base.opacity(0.5) : Color.lerp(theme.accent, theme.relay, relay)
		switch theme.ring {
		case .arc:
			pen.stroke(Pen.arc(x, y, 101, 0, whole), faint, 9)
			if ring > 0.01 { pen.stroke(Pen.arc(x, y, 101, top, top + whole * ring), live, 9) }
		case .double:
			pen.stroke(Pen.arc(x, y, 93, 0, whole), base.opacity(0.30), 2)
			if ring > 0.01 { pen.stroke(Pen.arc(x, y, 103, top, top + whole * ring), live, 5) }
		case .ticks:
			for i in 0..<60 {
				let k = Double(i) / 60, a = top + k * whole, out = i % 5 == 0 ? 111.0 : 106
				pen.stroke(Pen.line([(x + cos(a) * 97, y + sin(a) * 97), (x + cos(a) * out, y + sin(a) * out)]), k < ring ? live : faint, 3.4)
			}
		case .dots:
			for i in 0..<36 {
				let k = Double(i) / 36, a = top + k * whole, lit = k < ring
				pen.disc(x + cos(a) * 101, y + sin(a) * 101, lit ? 3.4 + 1.1 * sin(time * 1.6 - Double(i) * 0.35) : 2.2, lit ? live : faint)
			}
		case .brush:
			let paint = on < 0.5 ? Ink(integerLiteral: 0xA7A49C) : Ink.mix(0x1F7DFF, 0xFF5A1C, relay)
			if ring > 0.02 { pen.swipe(ring, top, paint.full) }
		case .orbit:
			let a = top + time * 0.25
			pen.stroke(Pen.arc(x, y, 101, 0, whole), faint, 2)
			guard ring > 0.02 else { return }
			pen.stroke(Pen.arc(x, y, 101, a, a + whole * ring * 0.72), live, 5)
			let end = a + whole * (ring * 0.72 + 0.07)
			pen.disc(x + cos(end) * 101, y + sin(end) * 101, 5.5, .white)
		}
	}
}

extension Color {
	static func lerp(_ a: Color, _ b: Color, _ k: Double) -> Color { k < 0.01 ? a : k > 0.99 ? b : a.mix(with: b, by: k) }
}

extension Tone {
	var relay: Double { self == .warning ? 1 : 0 }
	var on: Double { self == .off ? 0 : 1 }
}

struct Backdrop: View {
	var tone = Tone.safe
	/// Vrai sur l'écran État : le décor peut bouger, et rien ne le voile.
	var live = false

	var body: some View {
		let theme = Palette.shared.theme, stage = Stage.shared
		TimelineView(.animation(minimumInterval: 1 / 60, paused: !live || !stage.moving)) { context in
			Decor(theme: theme, part: .scene, relay: tone.relay, on: tone.on, time: live ? stage.time(at: context.date) : 6)
		}
		.overlay { if !live { theme.light ? Color.white.opacity(theme.veil ?? 0.36) : Color.black.opacity(theme.veil ?? 0.46) } }
		.background(theme.ground)
		.animation(.easeInOut(duration: 0.9), value: tone)
		.ignoresSafeArea()
	}
}

/// Astre et anneau derrière la latence. Déborde du bouton pour laisser passer la lumière.
struct Orb: View {
	let tone: Tone
	let busy: Bool
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		let theme = Palette.shared.theme, stage = Stage.shared
		TimelineView(.animation(minimumInterval: 1 / 60, paused: !stage.moving && (!busy || reduceMotion))) { context in
			let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
			Decor(
				theme: theme, part: .orb, relay: tone.relay, on: tone.on, ring: busy ? 0.28 : tone.on, time: stage.time(at: context.date),
				spin: busy && !reduceMotion ? turn * 2 * .pi : 0)
		}
		.background { Decor(theme: theme, part: .still, relay: tone.relay, on: tone.on) }
		.frame(width: 620, height: 620)
		.animation(.easeInOut(duration: 0.9), value: tone)
		.animation(.smooth(duration: 0.6), value: busy)
		.allowsHitTesting(false)
	}
}

struct AppearanceView: View {
	@Environment(Store.self) private var store
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.scenePhase) private var phase

	var body: some View {
		@Bindable var store = store
		ScrollView {
			LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
				ForEach(Theme.all()) { theme in
					Button {
						store.settings.theme = theme.id
					} label: {
						preview(theme, chosen: store.settings.theme == theme.id)
					}
					.buttonStyle(.plain)
					.accessibilityAddTraits(store.settings.theme == theme.id ? .isSelected : [])
				}
			}
			Card {
				Toggle("Animer le décor", isOn: $store.settings.animated).font(.headline)
				Text("En boucle, tant que l'écran État est ouvert. Toujours coupé en mode économie d'énergie et avec « Réduire les animations ».")
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
			.padding(.top, 8)
		}
		.contentMargins(16, for: .scrollContent)
		.background { Backdrop(live: true) }
		.task(id: "\(store.settings.theme) \(store.settings.animated) \(phase == .active)") {
			if phase == .active { await Stage.shared.play(store.settings.animated, still: reduceMotion) }
		}
		.navigationTitle("Apparence")
		.navigationBarTitleDisplayMode(.inline)
		.sensoryFeedback(.selection, trigger: store.settings.theme)
	}

	private func preview(_ theme: Theme, chosen: Bool) -> some View {
		Decor(theme: theme, part: .all)
			.frame(height: 210)
			.overlay(alignment: .bottomLeading) {
				VStack(alignment: .leading, spacing: 1) {
					Text(theme.name).font(.system(.headline, design: theme.design))
					Text(theme.detail).font(.system(.caption, design: theme.design)).opacity(0.8).lineLimit(1).minimumScaleFactor(0.7)
				}
				.foregroundStyle(theme.light ? .black : .white)
				.padding(.horizontal, 12)
				.padding(.vertical, 8)
				.frame(maxWidth: .infinity, alignment: .leading)
				.background(theme.card)
			}
			.clipShape(.rect(cornerRadius: 24))
			.overlay {
				RoundedRectangle(cornerRadius: 24).strokeBorder(chosen ? theme.accent : theme.edge, lineWidth: chosen ? 4 : 1)
			}
	}
}
