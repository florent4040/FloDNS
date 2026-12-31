import SwiftUI

/// Couleur en trois nombres, pour les mélanges. S'écrit 0x5DFFB4.
struct Ink: ExpressibleByIntegerLiteral, Equatable {
	let r, g, b: Double

	init(integerLiteral hex: UInt32) {
		r = Double(hex >> 16 & 255) / 255
		g = Double(hex >> 8 & 255) / 255
		b = Double(hex & 255) / 255
	}

	init(r: Double, g: Double, b: Double) { (self.r, self.g, self.b) = (r, g, b) }

	/// Transparence, de 0 à 1.
	func a(_ alpha: Double) -> Color { Color(red: r, green: g, blue: b).opacity(min(1, max(0, alpha))) }
	var full: Color { Color(red: r, green: g, blue: b) }

	static func mix(_ a: Ink, _ b: Ink, _ k: Double) -> Ink {
		Ink(r: a.r + (b.r - a.r) * k, g: a.g + (b.g - a.g) * k, b: a.b + (b.b - a.b) * k)
	}
}

/// Crayon des décors. Tout est dessiné sur une feuille de 390 × 844, agrandie à l'écran.
struct Pen {
	typealias Stop = (Double, Color)

	static let sheet = CGSize(width: 390, height: 844)
	/// Centre et rayon de l'astre.
	static let x = 195.0, y = 232.0, r = 88.0

	var c: GraphicsContext

	static func rnd(_ i: Int) -> Double {
		let v = sin(Double(i) * 127.1 + 311.7) * 43758.5453
		return v - v.rounded(.down)
	}

	private static func gradient(_ stops: [Stop]) -> Gradient {
		Gradient(stops: stops.map { Gradient.Stop(color: $0.1, location: $0.0) })
	}

	static func down(_ from: Double, _ to: Double, _ stops: [Stop]) -> GraphicsContext.Shading {
		.linearGradient(gradient(stops), startPoint: CGPoint(x: 0, y: from), endPoint: CGPoint(x: 0, y: to))
	}

	static func around(_ x: Double, _ y: Double, _ from: Double, _ to: Double, _ stops: [Stop]) -> GraphicsContext.Shading {
		.radialGradient(gradient(stops), center: CGPoint(x: x, y: y), startRadius: from, endRadius: to)
	}

	static func circle(_ x: Double, _ y: Double, _ r: Double) -> Path {
		Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
	}

	static func arc(_ x: Double, _ y: Double, _ r: Double, _ from: Double, _ to: Double) -> Path {
		line(stride(from: 0.0, through: 1.0, by: 1.0 / 64).map { k in
			let a = from + (to - from) * k
			return (x + cos(a) * r, y + sin(a) * r)
		})
	}

	static func line(_ points: [(Double, Double)], closed: Bool = false) -> Path {
		var path = Path()
		path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
		if closed { path.closeSubpath() }
		return path
	}

	func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ shading: GraphicsContext.Shading) {
		c.fill(Path(CGRect(x: x, y: y, width: w, height: h)), with: shading)
	}

	func disc(_ x: Double, _ y: Double, _ r: Double, _ color: Color) { c.fill(Self.circle(x, y, r), with: .color(color)) }

	func oval(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: Color) {
		c.fill(Path(ellipseIn: CGRect(x: x - w, y: y - h, width: 2 * w, height: 2 * h)), with: .color(color))
	}

	func stroke(_ path: Path, _ color: Color, _ width: Double) {
		c.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
	}

	func sky(_ stops: [(Double, Ink)]) { rect(0, 0, 390, 844, Self.down(0, 844, stops.map { ($0.0, $0.1.full) })) }

	func glow(_ x: Double, _ y: Double, _ r: Double, _ ink: Ink, _ alpha: Double) {
		guard alpha > 0.004 else { return }
		rect(x - r, y - r, 2 * r, 2 * r, Self.around(x, y, 0, r, [(0, ink.a(alpha)), (1, ink.a(0))]))
	}

	func land(_ shading: GraphicsContext.Shading, step: Double = 6, _ height: (Double) -> Double) {
		var points = [(0.0, 844.0)]
		for x in stride(from: 0.0, through: 396, by: step) { points.append((x, height(x))) }
		points.append((396, 844))
		c.fill(Self.line(points, closed: true), with: shading)
	}

	func stars(_ count: Int, _ bottom: Double, _ t: Double, _ alpha: Double) {
		for i in 0..<count {
			let twinkle = 0.25 * sin(t * (0.6 + Self.rnd(i) * 1.4) + Double(i))
			let light = alpha * (0.35 + 0.5 * Self.rnd(i + 70) + twinkle)
			disc(Self.rnd(i) * 390, Self.rnd(i + 500) * bottom, 0.4 + Self.rnd(i + 900) * 1.1, .white.opacity(min(1, max(0, light))))
		}
	}

	func clipped(_ path: Path) -> Pen {
		var copy = self
		copy.c.clip(to: path)
		return copy
	}

	// MARK: Soleil

	struct Sun {
		var core, mid, low, edge, rim, hot, ray, halo, spot: Ink
		var force = 1.0
	}

	/// Couronne, protubérances, bord assombri, granulation qui tourne avec la sphère, taches.
	func sun(_ q: Sun, _ t: Double, _ k: Double) {
		let x = Self.x, y = Self.y, r = Self.r
		glow(x, y, r * 2.7, q.halo, (0.16 + 0.40 * k) * q.force)
		glow(x, y, r * 1.55, q.halo, (0.14 + 0.5 * k) * q.force)
		for i in 0..<72 {
			let n = Double(i)
			let a = n / 72 * 2 * .pi + t * 0.012
			let reach = 0.16 + 0.62 * pow(Self.rnd(i + 3), 2) + 0.07 * sin(t * 0.9 + n * 1.7)
			let length = r * reach * (0.35 + 0.65 * k)
			let w = 0.014 + 0.022 * Self.rnd(i + 90)
			let ray = Self.line([
				(x + cos(a - w) * r, y + sin(a - w) * r), (x + cos(a) * (r + length), y + sin(a) * (r + length)),
				(x + cos(a + w) * r, y + sin(a + w) * r),
			], closed: true)
			c.fill(ray, with: Self.around(x, y, r, r + length + 2, [(0, q.ray.a(0.80 * k * q.force)), (1, q.ray.a(0))]))
		}
		for i in 0..<7 {
			let n = Double(i)
			let a = n * 0.93 + 0.4 + t * 0.01
			let half = 0.10 + 0.09 * Self.rnd(i + 4)
			let high = r + 2 * r * (0.09 + 0.12 * Self.rnd(i + 8)) * (0.8 + 0.2 * sin(t * 0.6 + n * 2)) * k
			var loop = Path()
			loop.move(to: CGPoint(x: x + cos(a - half) * r, y: y + sin(a - half) * r))
			loop.addQuadCurve(
				to: CGPoint(x: x + cos(a + half) * r, y: y + sin(a + half) * r), control: CGPoint(x: x + cos(a) * high, y: y + sin(a) * high))
			stroke(loop, q.edge.a(0.30 * k * q.force), 3.4)
			stroke(loop, q.hot.a(0.55 * k * q.force), 1.8)
			stroke(loop, q.hot.a(0.80 * k * q.force), 0.8)
		}
		let ball = Self.circle(x, y, r)
		c.fill(ball, with: Self.around(x, y, 0, r, [
			(0, Ink.mix(0xD8D3CC, q.core, k).full), (0.46, Ink.mix(0xC9C2B8, q.mid, k).full), (0.80, Ink.mix(0xAEA598, q.low, k).full),
			(0.95, Ink.mix(0x8F867A, q.edge, k).full), (1, Ink.mix(0x7D746A, q.rim, k).full),
		]))
		let face = clipped(ball)
		for i in 0..<460 {
			let n = Double(i)
			let up = 2 * (n + 0.5) / 460 - 1
			let flat = (1 - up * up).squareRoot()
			let turn = (n * 2.39996 + t * 0.12).truncatingRemainder(dividingBy: 2 * .pi) - .pi
			let edge = cos(turn)
			guard edge > 0 else { continue }
			let px = flat * sin(turn)
			let far = (px * px + up * up).squareRoot()
			let size = r * (0.026 + 0.030 * Self.rnd(i + 11))
			let light = (i % 2 == 1 ? 0.42 : 0.26) * (0.25 + 0.75 * far) * (0.7 + 0.3 * sin(t * 0.8 + n)) * min(1, edge * 5)
			face.oval(x + px * r, y + up * r, size * max(0.18, edge), size * max(0.25, flat), (i % 2 == 1 ? q.hot : q.edge).a(light))
		}
		for i in 0..<9 {
			let n = Double(i)
			let thread = (0..<10).map { j -> (Double, Double) in
				let m = Double(j)
				let start: Double = 0.5 * Self.rnd(i + 21) - 1.2
				let turn: Double = start + m * 0.12 + 0.03 * sin(t * 0.4 + n)
				let wave: Double = 0.07 * sin(m * 1.3 + n * 2 + t * 0.3)
				let up: Double = n * 0.24 - 0.95 + wave
				return (x + r * cos(up) * sin(turn), y + r * sin(up))
			}
			face.stroke(Self.line(thread), q.hot.a(0.30), 1.1)
		}
		let spots: [(Double, Double, Double)] = [
			(-0.92, -0.52, 0.080), (-0.78, -0.42, 0.042), (0.82, 0.56, 0.090), (0.98, 0.66, 0.046), (0.62, -0.78, 0.050), (-0.70, 0.72, 0.055),
		]
		for (turn, up, size) in spots {
			let shifted: Double = turn + t * 0.12 + Double.pi
			let lon: Double = shifted.truncatingRemainder(dividingBy: 2 * Double.pi) - Double.pi
			let e = cos(lon)
			guard e > 0 else { continue }
			let u = x + r * cos(up) * sin(lon), v = y + r * sin(up)
			face.oval(u, v, size * r * e, size * r * 0.9, Ink.mix(0x8F867A, q.edge, k).a(0.55))
			face.oval(u, v, size * r * 0.5 * e, size * r * 0.46, Ink.mix(0x5E564D, q.spot, k).a(0.82))
		}
		face.rect(x - r, y - r, 2 * r, 2 * r, Self.around(x, y, 0, r * 0.62, [(0, q.core.a(0.72 * k)), (0.6, q.core.a(0.42 * k)), (1, q.core.a(0))]))
	}

	// MARK: Lune

	struct Moon {
		var lit, mid, limb, sea, dark, hot, halo, ring, night, mist: Ink
	}

	/// Mers de la face visible : centre, demi-axes, inclinaison. L'unité est le rayon.
	private static let seas: [(Double, Double, Double, Double, Double)] = [
		(-0.27, -0.52, 0.31, 0.28, 0), (0.27, -0.46, 0.19, 0.17, 0), (0.47, -0.14, 0.23, 0.17, 0.35), (0.83, -0.29, 0.065, 0.115, 0.1),
		(0.77, 0.14, 0.11, 0.20, -0.1), (0.55, 0.27, 0.10, 0.095, 0), (-0.76, -0.20, 0.17, 0.40, 0.22), (-0.52, -0.08, 0.20, 0.17, 0),
		(-0.61, 0.41, 0.095, 0.115, 0), (-0.27, 0.36, 0.21, 0.13, 0.2), (-0.42, 0.17, 0.14, 0.11, 0), (0.05, -0.22, 0.085, 0.065, 0),
		(0.63, 0.02, 0.11, 0.13, 0), (-0.47, -0.33, 0.17, 0.13, 0.5), (0.36, -0.31, 0.12, 0.12, 0.4), (-0.62, 0.16, 0.13, 0.15, 0.5),
		(-0.36, -0.80, 0.13, 0.035, -0.36), (-0.14, -0.86, 0.14, 0.032, -0.12), (0.10, -0.86, 0.14, 0.030, 0.12), (0.30, -0.81, 0.10, 0.032, 0.34),
	]
	/// Cratères à rayons, Tycho en tête : centre, taille, nombre de rayons, portée.
	private static let rayed: [(Double, Double, Double, Int, Double)] = [
		(-0.13, 0.69, 0.036, 16, 0.95), (-0.34, -0.17, 0.034, 12, 0.34), (-0.62, -0.14, 0.020, 10, 0.22), (-0.67, -0.40, 0.020, 8, 0.18),
		(0.71, -0.28, 0.016, 7, 0.17), (0.62, 0.52, 0.018, 8, 0.28), (0.85, 0.15, 0.024, 6, 0.14),
	]
	private static let great: [(Double, Double, Double)] = [
		(-0.10, 0.52, 0.050), (0.02, 0.80, 0.052), (-0.33, 0.74, 0.046), (0.03, 0.16, 0.046), (0.02, 0.25, 0.036), (0.04, 0.34, 0.032), (0.38, 0.22, 0.040),
		(0.36, 0.30, 0.034), (-0.42, 0.60, 0.030), (0.24, 0.60, 0.040), (0.16, -0.76, 0.030), (0.34, -0.72, 0.032), (-0.12, -0.54, 0.026), (0.40, 0.68, 0.036),
	]

	/// Tache au bord irrégulier, en coordonnées de la lune.
	private func patch(_ u: Double, _ v: Double, _ a: Double, _ b: Double, _ turn: Double, _ seed: Double, _ rough: Double, _ color: Color, points: Int = 16) {
		let ct = cos(turn), st = sin(turn)
		let outline = (0..<points).map { j -> (Double, Double) in
			let g: Double = Double(j) / Double(points) * 2 * Double.pi
			var wave: Double = sin(g * 2 + seed * 1.7) * 0.45
			wave += sin(g * 3 + seed * 2.9) * 0.35
			wave += sin(g * 5 + seed * 4.1) * 0.28
			wave += sin(g * 9 + seed * 5.3) * 0.20
			let z: Double = 1 + rough * wave
			let p: Double = cos(g) * a * z
			let q: Double = sin(g) * b * z
			return (Self.x + Self.r * (u + p * ct - q * st), Self.y + Self.r * (v + p * st + q * ct))
		}
		c.fill(Self.line(outline, closed: true), with: .color(color))
	}

	/// Lune immobile : mers, rayons, cratères, relief éclairé par la gauche. Longue à dessiner, donc jamais animée.
	func moon(_ q: Moon, _ k: Double) {
		let x = Self.x, y = Self.y, r = Self.r
		glow(x, y, r * 3.1, q.halo, 0.30 * k)
		glow(x, y, r * 1.75, q.halo, 0.08 + 0.42 * k)
		rect(x - r * 1.8, y - r * 1.8, r * 3.6, r * 3.6, Self.around(x, y, r, r * 1.72, [
			(0, q.halo.a(0)), (0.62, q.halo.a(0)), (0.80, q.ring.a(0.07 * k)), (1, q.ring.a(0)),
		]))
		let lit = Ink.mix(0x9AA0B6, q.lit, k), mid = Ink.mix(0x7B8199, q.mid, k), limb = Ink.mix(0x565C76, q.limb, k)
		let sea = Ink.mix(0x4B516C, q.sea, k), dark = Ink.mix(0x30354C, q.dark, k)
		let ball = Self.circle(x, y, r), face = clipped(ball)
		c.fill(ball, with: Self.around(x - r * 0.22, y - r * 0.26, 0, r * 1.32, [
			(0, lit.full), (0.52, Ink.mix(lit, mid, 0.45).full), (0.82, mid.full), (1, limb.full),
		]))
		for i in 0..<240 {
			let n = Double(i), far = ((n + 0.5) / 240).squareRoot() * 0.985, g = n * 2.39996
			let size = 0.03 + 0.05 * Self.rnd(i + 5), flat = (1 - far * far).squareRoot()
			let ink = (i % 2 == 1 ? lit : limb).a(0.05 + 0.07 * Self.rnd(i + 9))
			face.patch(cos(g) * far, sin(g) * far, size * flat + 0.006, size, g, n, 0.4, ink)
		}
		for (i, (u, v, a, b, turn)) in Self.seas.enumerated() {
			let n = Double(i)
			for j in 0..<6 {
				let z = 1.24 - 0.11 * Double(j)
				face.patch(u, v, a * z, b * z, turn, n + Double(j) * 0.22, 0.34, sea.a(0.125), points: 36)
			}
			for j in 0..<5 {
				let g = Self.rnd(i * 7 + j) * 2 * .pi, m = Self.rnd(i * 5 + j + 40) * 0.6
				face.patch(u + cos(g) * a * m, v + sin(g) * b * m, a * 0.42, b * 0.36, turn, n + Double(j), 0.6, (j % 2 == 1 ? dark : mid).a(0.085), points: 24)
			}
		}
		for (i, (u, v, size, count, reach)) in Self.rayed.enumerated() {
			let cx = x + u * r, cy = y + v * r
			face.glow(cx, cy, r * (size * 2.2 + reach * 0.22), q.hot, 0.50 * k + 0.08)
			for j in 0..<count {
				let g: Double = (Double(j) + 0.7 * Self.rnd(i * 20 + j)) / Double(count) * 2 * Double.pi
				let long: Double = r * reach * (0.35 + 0.65 * Self.rnd(i * 30 + j + 3))
				let wide: Double = 0.025 + 0.025 * Self.rnd(i * 9 + j)
				let foot: Double = r * size * 0.5
				let ray = Self.line([
					(cx + sin(g) * foot, cy - cos(g) * foot), (cx + cos(g - wide) * long, cy + sin(g - wide) * long),
					(cx + cos(g + wide) * long, cy + sin(g + wide) * long), (cx - sin(g) * foot, cy + cos(g) * foot),
				], closed: true)
				face.c.fill(ray, with: Self.around(cx, cy, 0, long, [(0, q.hot.a(0.42 * k + 0.05)), (0.5, q.hot.a(0.20 * k + 0.03)), (1, q.hot.a(0))]))
			}
		}
		/// Paroi éclairée, paroi à l'ombre, fond.
		func pit(_ u: Double, _ v: Double, _ s: Double, _ f: Double) {
			let e: Double = max(0.22, max(0, 1 - u * u - v * v).squareRoot())
			let g = atan2(v, u), o = s * 0.30, seed = s * 90
			face.patch(u + o * 0.8, v + o * 0.9, s * e * 1.08, s * 1.08, g, seed, 0.05, q.hot.a((0.55 * k + 0.10) * f))
			face.patch(u, v, s * e, s, g, seed, 0.05, dark.a(0.50 * f))
			face.patch(u + o * 0.75, v + o * 0.85, s * e * 0.74, s * 0.74, g, seed, 0.05, mid.a(0.78 * f))
		}
		for i in 0..<300 {
			let far = Self.rnd(i + 200).squareRoot() * 0.97, g = Self.rnd(i + 600) * 2 * .pi
			let u = cos(g) * far, v = sin(g) * far, s = 0.008 + 0.046 * pow(Self.rnd(i + 1000), 4)
			let wet = Self.seas.contains { sea -> Bool in
				let p: Double = (u - sea.0) / sea.2
				let w: Double = (v - sea.1) / sea.3
				return p * p + w * w < 1.1
			}
			if wet, i % 6 != 0 || s > 0.018 { continue }
			pit(u, v, s, 0.35 + 0.40 * min(1, s * 30))
		}
		for (u, v, s) in Self.great { pit(u, v, s, 0.72) }
		for (u, v, s, _, _) in Self.rayed { pit(u, v, s * 0.8, 0.9) }
		face.patch(-0.09, -0.72, 0.050, 0.030, 0.05, 2, 0.05, dark.a(0.55))
		face.rect(x - r, y - r, 2 * r, 2 * r, Self.around(x - r * 0.34, y - r * 0.30, r * 0.78, r * 1.46, [
			(0, q.night.a(0)), (0.55, q.night.a(0.16)), (1, q.night.a(0.66)),
		]))
		face.rect(x - r, y - r, 2 * r, 2 * r, Self.around(x, y, 0, r * 0.62, [(0, q.lit.a(0.50 * k)), (0.6, q.lit.a(0.30 * k)), (1, q.lit.a(0))]))
		stroke(Self.arc(x, y, r - 0.5, .pi * 0.80, .pi * 1.70), q.hot.a(0.55 * k + 0.10), 1)
	}

	/// Brume qui passe devant la lune.
	func mist(_ ink: Ink, _ t: Double) {
		let r = Self.r, face = clipped(Self.circle(Self.x, Self.y, r))
		for i in 0..<2 {
			let n = Double(i), y = Self.y + r * (i == 0 ? 0.60 : -0.58)
			let x = Self.x + (t * (3 + n * 1.6) + n * 190).truncatingRemainder(dividingBy: 420) - 210
			for j in 0..<5 {
				let m = Double(j)
				face.oval(x - m * 4, y + m, r * (1 - 0.15 * m), r * (0.12 - 0.02 * m), ink.a(0.045))
			}
		}
	}

	// MARK: Passages

	func meteor(_ t: Double, every: Double) {
		let z = t.truncatingRemainder(dividingBy: every) / 0.9
		guard z < 1 else { return }
		let f = Int(t / every), x = 40 + Self.rnd(f) * 220 + z * 120, y = 40 + Self.rnd(f + 9) * 70 + z * 46
		for i in 0..<14 {
			let n = Double(i)
			disc(x - n * 3.4, y - n * 1.3, 1.5 * (1 - n / 16), .white.opacity((1 - n / 14) * 0.85 * sin(z * .pi)))
		}
	}

	func birds(_ t: Double, _ color: Color) {
		for i in 0..<5 {
			let n = Double(i), x = (60 + n * 19 + t * 20).truncatingRemainder(dividingBy: 460) - 30
			let y: Double = 96 + Double(i % 3) * 13 + n * 3 + 3 * sin(t * 0.9 + n)
			let wing = 4 * sin(t * 5 + n * 1.3)
			var bird = Path()
			bird.move(to: CGPoint(x: x - 8, y: y - 3 - wing))
			bird.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x - 3, y: y - 3))
			bird.addQuadCurve(to: CGPoint(x: x + 8, y: y - 3 - wing), control: CGPoint(x: x + 3, y: y - 3))
			stroke(bird, color, 1.5)
		}
	}
}
