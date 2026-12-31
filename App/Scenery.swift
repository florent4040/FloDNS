import SwiftUI

/// Les décors, chacun en deux morceaux : le paysage, puis l'astre qui sert de bouton.
extension Pen {
	/// relay : 0 en temps normal, 1 pendant un relais. on : 0 protection arrêtée, 1 active.
	struct Mood {
		var relay = 0.0
		var on = 1.0
		var hour = 0
	}

	func scene(_ id: String, _ t: Double, _ m: Mood) {
		switch id {
		case "lune": sea(t, m)
		case "neon": road(t, m)
		case "lucioles": forest(t, m)
		case "lagon": lagoon(t, m)
		case "braise": lava(t, m)
		case "cosmos": space(t, m)
		case "dunes": desert(t, m)
		case "shonen": manga(t, m)
		case "ciel": weather(t, m)
		default: aurora(t, m)
		}
	}

	func orb(_ id: String, _ t: Double, _ m: Mood) {
		let x = Self.x, y = Self.y, r = Self.r
		switch id {
		case "lune": mist(0xC6D4F6, t)
		case "neon": retroSun(t, m)
		case "lucioles":
			disc(x, y, r, Ink(integerLiteral: 0x04120D).a(0.5))
			glow(x, y, r, Ink.mix(0xE6FF7A, 0xFFB054, m.relay), 0.20 * m.on)
		case "lagon": bubble(m)
		case "braise": core(t, m)
		case "cosmos": planet(t, m)
		case "dunes":
			sun(Sun(
				core: 0xFFFBE4, mid: .mix(0xFFE9A0, 0xFFC9D2, m.relay), low: .mix(0xFFC65A, 0xFF9DB0, m.relay),
				edge: .mix(0xF28B1E, 0xD9577A, m.relay), rim: .mix(0xD9660C, 0xB33A62, m.relay), hot: 0xFFF6CF,
				ray: .mix(0xFFD98A, 0xFFB3C4, m.relay), halo: 0xFFF2C4, spot: 0x7A2F0C), t, m.on)
		case "shonen": power(t, m)
		case "ciel": skyOrb(t, m)
		default:
			glow(x, y, r * 1.9, Ink.mix(0x5DFFB4, 0xFFAE5C, m.relay), 0.22 * m.on)
			disc(x, y, r, Ink(integerLiteral: 0x040E1C).a(0.42))
		}
	}

	// MARK: Aurore

	private func aurora(_ t: Double, _ m: Mood) {
		let inks: [Ink] = [.mix(0x5DFFB4, 0xFFAE5C, m.relay), .mix(0x5A8CFF, 0xFF5A86, m.relay), .mix(0xB56BFF, 0xD13A6A, m.relay)]
		sky([(0, 0x040818), (0.3, 0x0A1B38), (0.52, 0x1A4058), (1, 0x071523)])
		stars(80, 380, t, 0.9)
		let base = [372.0, 300, 240], tall = [250.0, 220, 190]
		for j in 0..<3 {
			let n = Double(j), ink = inks[j]
			for x in stride(from: -10.0, to: 400, by: 5) {
				let foot = base[j] + 38 * sin(x * 0.012 + t * 0.75 + n * 2) + 16 * sin(x * 0.031 - t * 1.15 + n)
				let height = tall[j] + 50 * sin(x * 0.019 + t * 0.9 + n * 1.4)
				let fold = 0.24 + 0.46 * (0.5 + 0.5 * sin(x * 0.052 + t * 2.1 + n * 2.6))
				let grain: Double = 0.75 + 0.25 * sin(x * 0.21 + n - t * 1.7)
				let pulse: Double = 0.84 + 0.36 * sin(x * 0.017 - t * 1.5 + n * 2.2)
				let a = (0.12 + 0.95 * m.on) * fold * grain * pulse
				rect(x, foot - height, 5.6, height, Self.down(foot - height, foot, [(0, ink.a(0)), (0.62, ink.a(a * 0.55)), (0.93, ink.a(a)), (1, ink.a(0))]))
			}
		}
		meteor(t, every: 6)
		land(Self.down(320, 470, [(0, Ink(integerLiteral: 0x35617A).full), (0.35, Ink(integerLiteral: 0x17384F).full), (1, Ink(integerLiteral: 0x0B2233).full)]), step: 4) { (x: Double) -> Double in
			let far = 58 * abs(sin(x * 0.0125 + 0.6)) + 22 * abs(sin(x * 0.041 + 1))
			return 404 - far - 7 * sin(x * 0.13)
		}
		land(Self.down(390, 844, [(0, Ink(integerLiteral: 0x0D2536).full), (1, Ink(integerLiteral: 0x050F1A).full)]), step: 4) { (x: Double) -> Double in
			452 - 46 * abs(sin(x * 0.0165 + 2.2)) - 14 * abs(sin(x * 0.063))
		}
		rect(0, 440, 390, 260, Self.down(440, 700, [(0, inks[0].a(0)), (0.3, inks[0].a(0.10 * m.on)), (1, inks[0].a(0))]))
	}

	// MARK: Néon

	private func road(_ t: Double, _ m: Mood) {
		let horizon = 402.0, dim = 0.25 + 0.75 * m.on
		let pink = Ink.mix(0xFF3F98, 0xFF8A2A, m.relay), cyan: Ink = 0x3DF5FF
		sky([(0, 0x0B0322), (0.22, 0x2A0A52), (0.40, .mix(0x7A1770, 0x8A3A1A, m.relay)), (0.477, pink), (0.478, 0x12032C), (1, 0x070114)])
		stars(60, 260, t, 0.8)
		let ridge = Self.line([
			(0, horizon), (0, 368), (34, 340), (62, 372), (98, 322), (128, 366), (150, 384), (240, 386), (268, 352), (300, 376), (338, 316),
			(366, 358), (390, 342), (390, horizon),
		], closed: true)
		c.fill(ridge, with: .color(Ink(integerLiteral: 0x17042F).full))
		stroke(ridge, cyan.a(0.75 * dim), 1.4)
		rect(0, horizon, 390, 442, Self.down(horizon, 844, [(0, Ink(integerLiteral: 0x2B0A55).full), (0.4, Ink(integerLiteral: 0x14042F).full), (1, Ink(integerLiteral: 0x080118).full)]))
		for i in -14...14 {
			stroke(Self.line([(195 + Double(i) * 12, horizon), (195 + Double(i) * 92, 844)]), pink.a(0.85 * dim), 1.3)
		}
		let roll = (t * 0.55).truncatingRemainder(dividingBy: 1)
		for i in 0..<14 {
			let z = (Double(i) + roll) / 14
			let y = horizon + 442 * z * z
			stroke(Self.line([(0, y), (390, y)]), pink.a(0.85 * dim * min(1, z * 2.2) * dim), 1.3)
		}
		rect(0, horizon - 1, 390, 1.6, .color(.white.opacity(0.9 * dim)))
	}

	private func retroSun(_ t: Double, _ m: Mood) {
		let x = Self.x, y = Self.y, s = 133.0, dim = 0.25 + 0.75 * m.on
		let pink = Ink.mix(0xFF3F98, 0xFF8A2A, m.relay)
		glow(x, y, 230, pink, 0.28 * m.on)
		for i in 0..<40 {
			let a = Double.pi * (1 + Double(i) / 39)
			let long = s * (0.10 + 0.34 * pow(Self.rnd(i + 3), 2)) * (0.85 + 0.15 * sin(t * 1.2 + Double(i)))
			stroke(Self.line([(x + cos(a) * (s + 3), y + sin(a) * (s + 3)), (x + cos(a) * (s + 3 + long), y + sin(a) * (s + 3 + long))]), Ink(integerLiteral: 0xFFB36B).a(0.34 * dim), 1.2)
		}
		// Le bas du soleil se perd dans la brume, devant les montagnes.
		let face = clipped(Self.circle(x, y, s))
		let warm: Ink = 0xFF9A5C, gold: Ink = 0xFFE76A
		var top = y - s
		for i in 0...9 {
			let k = (Double(i) + (t * 0.12).truncatingRemainder(dividingBy: 1) - 1) / 8
			let gap = i == 9 ? y + s : max(y, y + 10 + k * s)
			face.rect(x - s, top, 2 * s, max(0, gap - top), Self.down(y - s, y + s, [(0, gold.a(dim)), (0.45, warm.a(dim)), (0.72, pink.a(dim)), (1, pink.a(0))]))
			top = gap + 1.5 + k * 12
		}
		for line in stride(from: y - s, to: y + s, by: 3) { face.rect(x - s, line, 2 * s, 1, .color(Ink(integerLiteral: 0x3C003C).a(0.10))) }
		stroke(Self.arc(x, y, s - 1, .pi * 1.02, .pi * 1.98), Ink(integerLiteral: 0xFFF3B0).a(0.85 * dim), 2)
		disc(x, y, Self.r + 29, Ink(integerLiteral: 0x14022C).a(0.80))
	}

	// MARK: Clair de lune

	private func sea(_ t: Double, _ m: Mood) {
		let horizon = 404.0, dim = 0.18 + 0.82 * m.on
		let light = Ink.mix(0xFFF3CF, 0xFFB08A, m.relay), night: Ink = 0x0B1534
		sky([(0, 0x070C24), (0.25, 0x131F4A), (0.478, 0x36508A), (0.479, 0x16264F), (1, 0x060A1C)])
		stars(70, 300, t, 0.8)
		for i in 0..<4 {
			let y = [92.0, 150, 318, 352][i], w = [90.0, 70, 120, 100][i]
			let x = (Self.rnd(i) * 560 + t * Double(10 + i * 4)).truncatingRemainder(dividingBy: 390 + 2 * w) - w
			let fog = Ink(integerLiteral: 0xBECEF6).a([0.10, 0.09, 0.16, 0.13][i])
			oval(x, y, w, w * 0.085, fog)
			oval(x - w * 0.35, y - w * 0.05, w * 0.42, w * 0.08, fog)
			oval(x + w * 0.28, y - w * 0.07, w * 0.36, w * 0.09, fog)
		}
		for i in 0..<120 {
			let n = Double(i), k = Self.rnd(i + 3)
			let y = horizon + 4 + k * k * 430
			let w = (5 + 34 * k) * (0.5 + 0.5 * sin(t * 2.6 + n * 1.7))
			let x = 195 + (Self.rnd(i + 40) - 0.5) * 2 * (16 + 80 * k) + sin(t * 1.4 + n) * 5
			let shine = (0.68 - 0.4 * k) * dim * (0.5 + 0.5 * sin(t * 2.3 + n * 2.3))
			rect(x - w / 2, y, w, 1 + 1.8 * k, .color(light.a(shine)))
		}
		for j in 0..<4 {
			let n = Double(j)
			let pace = t * (1.1 + n * 0.15) + n * 2
			land(.color(Ink(integerLiteral: 0x060C22).a(0.20 + 0.05 * n))) { (x: Double) -> Double in
				let swell: Double = 7 * sin(x * 0.022 + pace)
				let chop: Double = 3 * sin(x * 0.05 - t * 1.5)
				return 470 + n * 92 + swell + chop
			}
		}
		c.fill(Self.line([(0, horizon + 1), (0, 392), (26, 386), (52, 390), (84, 398), (110, horizon + 1)], closed: true), with: .color(night.full))
		let beam = cos(t * 1.1), end = 47.5 + 330 * beam, lamp: Ink = 0xFFE9B0
		c.fill(
			Self.line([(47.5, 366), (end, 340), (end, 384)], closed: true),
			with: .linearGradient(
				Gradient(colors: [lamp.a(0.50 * dim * abs(beam)), lamp.a(0)]), startPoint: CGPoint(x: 47.5, y: 0), endPoint: CGPoint(x: end, y: 0)))
		rect(45, 368, 5, 24, .color(night.full))
		disc(47.5, 367, 3, lamp.a(0.95 * dim))
	}

	/// Teintes de la lune : « Clair de lune », ou la nuit du thème « Ciel ». Rien pour les autres.
	static func moon(_ id: String, _ m: Mood) -> Moon? {
		if id == "ciel", m.hour == 3 {
			return Moon(
				lit: 0xFFFFFF, mid: 0xDFE5F4, limb: 0x9AA5C6, sea: 0x7C87A8, dark: 0x48527A, hot: 0xFFFFFF, halo: 0xDCE6FF, ring: 0xA9B8EE, night: 0x0A1030,
				mist: 0xB9C8F2)
		}
		guard id == "lune" else { return nil }
		return Moon(
			lit: 0xFFFDF4, mid: .mix(0xEFE2C0, 0xF0A37C, m.relay), limb: .mix(0xB9A67E, 0x8D4434, m.relay), sea: .mix(0x8F8878, 0x8A4A3C, m.relay),
			dark: .mix(0x5C5850, 0x4D2020, m.relay), hot: .mix(0xFFFEF6, 0xFFE0C8, m.relay), halo: .mix(0xFFF0C8, 0xFFA27C, m.relay),
			ring: .mix(0xD8A878, 0xD0604A, m.relay), night: 0x0B1230, mist: 0xC6D4F6)
	}

	// MARK: Lucioles

	private func forest(_ t: Double, _ m: Mood) {
		let light = Ink.mix(0xE6FF7A, 0xFFB054, m.relay)
		sky([(0, 0x061413), (0.2, 0x10312C), (0.42, 0x2F6452), (0.56, 0x1B4536), (1, 0x040D0A)])
		glow(Self.x, Self.y + 40, 280, .mix(0xA9E8B8, 0xFFC98A, m.relay), 0.10 + 0.24 * m.on)
		pines(372, 150, 40, 0x3B705C, 4)
		let mist: Ink = 0xC4EBCD
		rect(0, 300, 390, 90, Self.down(300, 390, [(0, mist.a(0)), (0.7, mist.a(0.22)), (1, mist.a(0))]))
		pines(412, 190, 58, 0x1D4A3B, 31)
		rect(0, 360, 390, 90, Self.down(360, 450, [(0, mist.a(0)), (0.7, mist.a(0.14)), (1, mist.a(0))]))
		pines(500, 250, 96, 0x0A231B, 77)
		for i in 0..<34 {
			let n = Double(i)
			let x = 195 + 190 * sin(t * (0.05 + 0.05 * Self.rnd(i)) + n * 2.1) * (0.4 + 0.6 * Self.rnd(i + 9))
			let y = 120 + Self.rnd(i + 30) * 420 + 26 * sin(t * (0.3 + 0.3 * Self.rnd(i + 5)) + n)
			let blink = pow(0.5 + 0.5 * sin(t * (0.9 + Self.rnd(i)) + n * 1.9), 2) * (0.12 + 0.88 * m.on)
			let r = 1.3 + 1.5 * Self.rnd(i + 60)
			glow(x, y, r * 9, light, 0.42 * blink)
			disc(x, y, r, Ink(integerLiteral: 0xFDFFE0).a(0.25 + 0.75 * blink))
		}
	}

	private func pines(_ base: Double, _ height: Double, _ width: Double, _ ink: Ink, _ seed: Int) {
		for i in -1..<Int(390 / width * 1.6 + 1) {
			let x = Double(i) * width * 0.62 + Self.rnd(i + seed) * width * 0.5
			let high = height * (0.62 + 0.55 * Self.rnd(i + seed + 20))
			let top = base + 8 * sin(x * 0.03 + Double(seed)) - high
			var right = [(x, top)], left: [(Double, Double)] = []
			for k in 1...5 {
				let y = top + high * Double(k) / 5, half = width * 0.1 * Double(k)
				right += [(x + half, y), (x + half * 0.55, y - 1.5)]
				left += [(x - half * 0.55, y - 1.5), (x - half, y)].reversed()
			}
			c.fill(Self.line(right + left.reversed(), closed: true), with: .color(ink.full))
		}
		land(.color(ink.full)) { (x: Double) -> Double in base - 14 + 9 * sin(x * 0.03 + Double(seed)) }
	}

	// MARK: Braise

	private func fire(_ m: Mood) -> (Ink, Ink, Ink) {
		(.mix(0xFFD36B, 0xFFB0CF, m.relay), .mix(0xFF7A1F, 0xFF3D7F, m.relay), .mix(0xC22A08, 0x9A0F4C, m.relay))
	}

	private func lava(_ t: Double, _ m: Mood) {
		let (hot, warm, deep) = fire(m), dim = 0.14 + 0.86 * m.on
		sky([(0, 0x120403), (0.3, 0x2A0A06), (0.5, .mix(0x5A1508, 0x4A0C26, m.relay)), (1, 0x0D0302)])
		let rocks: [Ink] = [0x3D0F08, 0x240805, 0x150503]
		for j in 0..<3 {
			let n = Double(j)
			land(.color(rocks[j].full), step: 5) { (x: Double) -> Double in
				let peak: Double = 42 * abs(sin(x * (0.012 + 0.004 * n) + n * 1.9))
				let rough: Double = 12 * abs(sin(x * 0.05 + n))
				return 388 + n * 24 - peak - rough
			}
		}
		for i in 0..<9 {
			let n = Double(i)
			var x = 20 + n * 44 + 14 * Self.rnd(i), y = 430 + 18 * Self.rnd(i + 4)
			var points = [(x, y)]
			for k in 0..<9 {
				x += (Self.rnd(i * 9 + k) - 0.5) * 46
				y += 26 + 22 * Self.rnd(i * 7 + k + 3)
				points.append((x, y))
			}
			let crack = Self.line(points), a = (0.35 + 0.4 * pow(sin(t * 0.9 + n * 1.3), 2)) * dim
			stroke(crack, deep.a(a * 0.8), 7)
			stroke(crack, warm.a(a), 2.6)
			stroke(crack, hot.a(a), 0.9)
		}
		for i in 0..<54 {
			let n = Double(i), speed = (0.05 + 0.09 * Self.rnd(i + 2)) * (0.15 + 0.85 * m.on)
			let k = (Self.rnd(i) + t * speed).truncatingRemainder(dividingBy: 1)
			let x = Self.rnd(i + 50) * 390 + 22 * sin(t * 0.8 + n + k * 7), y = 560 - k * 600
			let a = sin(k * .pi) * dim, r = 0.8 + 1.9 * Self.rnd(i + 8)
			glow(x, y, r * 6, warm, 0.34 * a)
			disc(x, y, r, hot.a(a))
		}
	}

	private func core(_ t: Double, _ m: Mood) {
		let (hot, warm, deep) = fire(m), dim = 0.14 + 0.86 * m.on
		let x = Self.x, y = Self.y, r = Self.r * (1 + 0.03 * sin(t * 1.4))
		glow(x, y, 300, warm, 0.42 * m.on)
		let ball = Self.circle(x, y, r)
		c.fill(ball, with: Self.around(x, y, 4, r, [
			(0, Ink.mix(0x5A3A34, 0xFFF2C4, dim).full), (0.45, Ink.mix(0x4A2620, hot, dim).full), (0.82, Ink.mix(0x3A1712, warm, dim).full),
			(1, Ink.mix(0x2A0E0A, deep, dim).full),
		]))
		let face = clipped(ball)
		for i in 0..<26 {
			let n = Double(i), a = t * 0.05 * (i % 2 == 1 ? 1 : -1) + n * 2.4
			let q = Self.r * (0.52 + 0.46 * Self.rnd(i + 5).squareRoot())
			face.glow(x + q * cos(a), y + q * sin(a), 6 + 15 * Self.rnd(i + 12), i % 3 == 0 ? hot : deep, 0.5 * (0.5 + 0.5 * sin(t * 0.8 + n)))
		}
	}

	// MARK: Cosmos

	private func space(_ t: Double, _ m: Mood) {
		rect(0, 0, 390, 844, .color(.black))
		stars(110, 844, t * 1.6, 0.9)
		for i in 0..<90 {
			let k = Self.rnd(i + 7), spread = (Self.rnd(i + 99) - 0.5) * 74 * (1 - abs(k - 0.5))
			let ink = Ink(r: 0.67 + 0.23 * Self.rnd(i), g: 0.75 + 0.12 * Self.rnd(i + 1), b: 1)
			disc(k * 430 - 20, 470 - k * 330 + spread, 0.5 + Self.rnd(i + 2) * 0.9, ink.a(0.10 + 0.18 * Self.rnd(i + 4)))
		}
		for i in 0..<46 {
			let z = Self.rnd(i + 300), x = 390 - (Self.rnd(i + 640) * 400 + t * (5 + 26 * z * z)).truncatingRemainder(dividingBy: 400)
			disc(x, Self.rnd(i + 820) * 844, 0.5 + 1.1 * z, Ink(integerLiteral: 0xDBE8FF).a(0.35 + 0.6 * z))
		}
		meteor(t, every: 5)
	}

	private func planet(_ t: Double, _ m: Mood) {
		let x = Self.x, y = Self.y, r = Self.r, dim = 0.15 + 0.85 * m.on
		let pale = Ink.mix(0x9FD8FF, 0xFFD9A0, m.relay), deep = Ink.mix(0x2F6FD8, 0xD8702A, m.relay)
		let face = clipped(Self.circle(x, y, r - 6))
		let top = Ink.mix(0x20242E, .mix(0x16407E, 0x7A3A18, m.relay), dim), low = Ink.mix(0x0C0E14, .mix(0x0A2350, 0x3F1A0C, m.relay), dim)
		face.rect(x - r, y - r, 2 * r, 2 * r, Self.down(y - r, y + r, [(0, top.full), (1, low.full)]))
		for i in 0..<9 {
			let n = Double(i), base = y - r + n * 20 + 3 * sin(n * 2.2), way = i % 2 == 1 ? 1.0 : -1.0
			var band: [(Double, Double)] = []
			for u in stride(from: -r, through: r, by: 8) { band.append((x + u, base + 3 * sin(u * 0.05 + t * 1.3 * way + n))) }
			for u in stride(from: r, through: -r, by: -8) { band.append((x + u, base + 12 + 4 * sin(u * 0.04 + t * 1.1 + n * 1.4))) }
			face.c.fill(Self.line(band, closed: true), with: .color((i % 2 == 1 ? pale : deep).a((0.16 + 0.13 * Self.rnd(i)) * dim)))
		}
		face.rect(x - r, y - r, 2 * r, 2 * r, Self.around(x - 34, y - 38, 20, r * 1.65, [(0, .white.opacity(0.10)), (0.42, .black.opacity(0.10)), (1, .black.opacity(0.88))]))
		stroke(Self.arc(x, y, r - 6, .pi * 0.92, .pi * 1.72), pale.a(0.75 * dim), 1.6)
	}

	// MARK: Lagon

	private func lagoon(_ t: Double, _ m: Mood) {
		let light = Ink.mix(0x7CF5EA, 0xFFD49A, m.relay), dim = 0.25 + 0.75 * m.on, foam: Ink = 0xEAFFFC
		sky([(0, .mix(0x1A5A68, 0x12808D, dim)), (0.22, .mix(0x12485A, 0x0B6A87, dim)), (0.55, 0x07405F), (1, 0x021A2E)])
		for i in 0..<7 {
			let n = Double(i), x = -30 + n * 74 + 26 * sin(t * 0.22 + n * 1.7), w = 22 + 22 * Self.rnd(i)
			let a = (0.10 + 0.10 * pow(sin(t * 0.5 + n * 2), 2)) * dim
			let ray = Self.line([(x, -5), (x + w, -5), (x + w * 2.6 + 70, 560), (x + 70 - w, 560)], closed: true)
			c.fill(ray, with: Self.down(0, 560, [(0, light.a(a * 1.7)), (1, light.a(0))]))
		}
		for j in 0..<4 {
			let n = Double(j)
			let ripple = stride(from: -5.0, through: 396, by: 6).map { (x: Double) -> (Double, Double) in
				let long: Double = 5 * sin(x * 0.035 + t * 0.9 + n * 1.6)
				let short: Double = 4 * sin(x * 0.08 - t * 0.7 + n)
				return (x, 10 + n * 15 + long + short)
			}
			stroke(Self.line(ripple), foam.a(0.38 * dim), 1.5)
		}
		reef(470, Ink(integerLiteral: 0x063E56).a(0.85), 0.8)
		for (x, height, phase) in [(16.0, 118.0, 0.0), (34, 82, 1), (52, 56, 2.2), (352, 100, 1.4), (372, 136, 0.4), (334, 60, 3)] {
			let sway = { (q: Double) in (x + q * q * 18 * sin(t * 0.8 + phase + q * 2.4), 500 - height * q) }
			for k in 0..<12 {
				stroke(Self.line([sway(Double(k) / 12), sway(Double(k + 1) / 12)]), Ink(integerLiteral: 0x06485A).full, 7 * (1 - Double(k) / 12) + 1.5)
			}
		}
		reef(530, Ink(integerLiteral: 0x04304A).full, 2.1)
		for i in 0..<9 {
			let n = Double(i)
			let x = (Self.rnd(i) * 90 + n * 13 + t * 17).truncatingRemainder(dividingBy: 520) - 70
			let ink: Ink = i % 4 == 0 ? 0xFFC061 : 0xBFF7F0
			fish(x, 94 + 26 * Self.rnd(i + 6) + 5 * sin(t + n), 0.62 + 0.3 * Self.rnd(i + 3), ink.a(i % 4 == 0 ? 0.95 : 0.72), t)
		}
		for i in 0..<20 {
			let k = (Self.rnd(i) + t * (0.03 + 0.05 * Self.rnd(i + 4))).truncatingRemainder(dividingBy: 1)
			let x = 30 + Self.rnd(i + 20) * 330 + 10 * sin(t * 1.2 + Double(i) * 2), y = 520 - k * 540, r = 1.6 + 4.6 * Self.rnd(i + 11)
			let born = min(1, k * 12) * dim
			stroke(Self.circle(x, y, r), foam.a(0.55 * born), 1)
			disc(x - r * 0.35, y - r * 0.35, r * 0.22, .white.opacity(0.5 * born))
		}
	}

	private func reef(_ base: Double, _ color: Color, _ phase: Double) {
		land(.color(color)) { x in base - 34 * abs(sin(x * 0.011 + phase)) - 10 * sin(x * 0.04 + phase * 2) }
	}

	private func fish(_ x: Double, _ y: Double, _ z: Double, _ color: Color, _ t: Double) {
		let flap = 1.2 * sin(t * 6 + x * 0.05)
		var body = Path()
		body.move(to: CGPoint(x: x + 14 * z, y: y))
		body.addQuadCurve(to: CGPoint(x: x - 10 * z, y: y), control: CGPoint(x: x + 2 * z, y: y - 8 * z))
		body.addQuadCurve(to: CGPoint(x: x + 14 * z, y: y), control: CGPoint(x: x + 2 * z, y: y + 8 * z))
		c.fill(body, with: .color(color))
		c.fill(Self.line([(x - 8 * z, y), (x - 17 * z, y - 6 * z + flap), (x - 17 * z, y + 6 * z + flap)], closed: true), with: .color(color))
	}

	private func bubble(_ m: Mood) {
		let x = Self.x, y = Self.y, r = Self.r, light = Ink.mix(0x7CF5EA, 0xFFD49A, m.relay)
		c.fill(Self.circle(x, y, r), with: Self.around(x, y, 20, r, [
			(0, Ink(integerLiteral: 0x022A3C).a(0.42)), (0.78, Ink(integerLiteral: 0x033448).a(0.40)), (1, light.a(0.34)),
		]))
		stroke(Self.arc(x, y, r - 13, .pi * 1.12, .pi * 1.36), .white.opacity(0.75), 4)
		stroke(Self.arc(x, y, r - 13, .pi * 1.42, .pi * 1.45), .white.opacity(0.75), 4)
	}

	// MARK: Dunes

	private func desert(_ t: Double, _ m: Mood) {
		let d = m.on
		sky([(0, .mix(0xD9D4CF, 0xA9D3E6, d)), (0.2, .mix(0xDDD6CF, 0xE6E4D6, d)), (0.42, .mix(0xE0D3C6, 0xFFD9AD, d)), (1, 0xF3B27C)])
		birds(t, Ink(integerLiteral: 0x462418).a(0.75))
		dune(392, 20, 0.013, 0.4, 0xF6C795, 0xEFAB74, 0xBE6846)
		dune(430, 30, 0.0105, 2.4, 0xF0AD74, 0xE08D55, 0xA04C32)
		dune(500, 34, 0.0125, 4.4, 0xE79A61, 0xCF7440, 0x8C3C26)
		dune(640, 36, 0.0095, 1.2, 0xDD8850, 0xB95D33, 0x78301E)
		for i in 0..<70 {
			let x = (Self.rnd(i) * 430 + t * (50 + 60 * Self.rnd(i + 2))).truncatingRemainder(dividingBy: 430)
			let y = 396 + Self.rnd(i + 9) * 300 + 5 * sin(t * 1.6 + Double(i))
			rect(x - 20, y, 8 + 12 * Self.rnd(i + 5), 1, .color(Ink(integerLiteral: 0xFFF0D6).a(0.5 * sin(x / 430 * .pi))))
		}
	}

	private func dune(_ base: Double, _ high: Double, _ f: Double, _ p: Double, _ top: Ink, _ low: Ink, _ shade: Ink) {
		let crest = { (x: Double) -> Double in
			let long: Double = high * sin(x * f + p)
			let short: Double = high * 0.35 * sin(x * f * 2.3 + p * 1.7)
			return base - long - short
		}
		land(Self.down(base - high * 1.4, base + 190, [(0, top.full), (1, low.full)]), step: 5, crest)
		// Versant à l'ombre, plus large là où la crête descend.
		let xs = Array(stride(from: 0.0, through: 395, by: 5))
		let under = xs.reversed().map { x -> (Double, Double) in
			let slope = (crest(x + 14) - crest(x)) / 14
			return (x, crest(x) + 4 + 40 * min(1, max(0, slope * 5)))
		}
		c.fill(Self.line(xs.map { ($0, crest($0)) } + under, closed: true), with: .color(shade.a(0.22)))
	}

	// MARK: Ciel

	private func weather(_ t: Double, _ m: Mood) {
		let skies: [[Ink]] = [[0x3B4A86, 0xC98FA6, 0xFFC59A, 0xF2A47E], [0x3F9BE6, 0x7CC3F2, 0xCFEAF6, 0xBFE3EA], [0x2B2560, 0x8A3F7C, 0xF0705C, 0xFFB45E], [0x050A20, 0x0C1A40, 0x1D3564, 0x16294F]]
		let hills: [[Ink]] = [[0x76557C, 0x5E4A74, 0x2F2C50], [0x8FC3A4, 0x5AA07C, 0x2F7A5C], [0x6A3160, 0x4A2752, 0x241539], [0x1C3258, 0x11213F, 0x081226]]
		let clouds: [Ink] = [0xFFE0D4, 0xFFFFFF, 0xFFB7A0, 0x7C90C4]
		let h = m.hour, a = skies[h], cloud = clouds[h].a(h == 3 ? 0.22 : 0.62)
		sky([(0, a[0]), (0.22, a[1]), (0.44, a[2]), (1, a[3])])
		if h != 1 { stars(80, 330, t, [0.25, 0, 0.35, 1][h]) }
		if h == 3 { glow(Self.x, Self.y, 270, 0xEEF2FF, 0.16 + 0.36 * m.on) }
		for i in 0..<6 {
			let x = (Self.rnd(i + 2) * 520 + t * (14 + 12 * Self.rnd(i))).truncatingRemainder(dividingBy: 520) - 64
			let y = [84.0, 128, 310, 340, 372, 60][i], z = [0.7, 0.5, 1, 0.8, 1.15, 0.42][i]
			var puff = Path()
			for (p, q, r) in [(0.0, 0.0, 26.0), (26, 6, 20), (-26, 7, 19), (12, -13, 20), (-12, -9, 17)] { puff.addPath(Self.circle(x + p * z, y + q * z, r * z)) }
			c.fill(puff, with: .color(cloud))
		}
		let base = [362.0, 414, 486], high = [14.0, 26, 30], wave = [0.014, 0.011, 0.0135], phase = [0.5, 2.6, 4.6]
		for j in 0..<3 {
			land(.color(hills[h][j].full)) { x in base[j] - high[j] * sin(x * wave[j] + phase[j]) - 6 * sin(x * 0.05 + Double(j)) }
		}
		if h == 3 { meteor(t, every: 6) } else { birds(t, hills[h][2].a(0.8)) }
		rect(0, 540, 390, 304, .color(hills[h][2].a(0.55)))
	}

	private func skyOrb(_ t: Double, _ m: Mood) {
		if m.hour < 3 { glow(Self.x, Self.y, 270, ([0xFFF0CF, 0xFFFDF0, 0xFFDF9A] as [Ink])[m.hour], 0.16 + 0.36 * m.on) }
		switch m.hour {
		case 0:
			sun(Sun(core: 0xFFF6E2, mid: 0xFFDCA6, low: 0xFFB27A, edge: 0xEC7A5C, rim: 0xC95A56, hot: 0xFFF3D6, ray: 0xFFD0A6, halo: 0xFFD9B0, spot: 0x7C2F38, force: 0.9), t, m.on)
		case 1:
			sun(Sun(core: 0xFFFEF2, mid: 0xFFF3B0, low: 0xFFDC5C, edge: 0xFFB01F, rim: 0xF08C0A, hot: 0xFFFFFF, ray: 0xFFF6C8, halo: 0xFFFBE0, spot: 0xA85A10), t, m.on)
		case 2:
			sun(Sun(core: 0xFFF0C0, mid: 0xFFCF70, low: 0xFF9A3E, edge: 0xEF5A2A, rim: 0xB93426, hot: 0xFFE9A8, ray: 0xFFB067, halo: 0xFFC27A, spot: 0x6A1A1C), t, m.on)
		default: mist(0xB9C8F2, t)
		}
	}
}
