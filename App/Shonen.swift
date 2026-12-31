import SwiftUI

/// Thème manga : trames, traits de vitesse, onomatopées tracées au pinceau, héros original.
/// Une seule couleur, celle de l'énergie : bleue en temps normal, orange pendant un relais, absente à l'arrêt.
extension Pen {
	typealias Dot = (Double, Double)
	private static let black: Ink = 0x15131A, white: Ink = 0xFFFFFF

	private func tones(_ m: Mood) -> (main: Ink, pale: Ink) {
		(.mix(0xA7A49C, .mix(0x1F7DFF, 0xFF5A1C, m.relay), m.on), .mix(0xDEDBD2, .mix(0xA5E6FF, 0xFFD65C, m.relay), m.on))
	}

	private func shape(_ points: [Dot], _ fill: Ink, _ width: Double = 1.6) {
		let path = Self.line(points, closed: true)
		c.fill(path, with: .color(fill.full))
		if width > 0 { stroke(path, Self.black.full, width) }
	}

	private func moved(_ x: Double, _ y: Double) -> Pen {
		var copy = self
		copy.c.translateBy(x: x, y: y)
		return copy
	}

	// MARK: Page

	func manga(_ t: Double, _ m: Mood) {
		let q = tones(m), x = Self.x, y = Self.y
		rect(0, 0, 390, 844, .color(Ink(integerLiteral: 0xFDFBF4).full))
		let top = clipped(Self.line([(-5, -5), (395, -5), (395, 404), (-5, 424)], closed: true))
		top.rect(0, 0, 390, 430, Self.around(x, y, 120, 430, [(0, q.pale.a(0)), (1, q.pale.a(0.95))]))
		var screen = Path()
		for j in 0..<62 {
			for i in 0..<30 {
				let u: Double = Double(i) * 14 + Double(j % 2) * 7 - 6
				let v: Double = Double(j) * 7
				let r: Double = min(4.6, (hypot(u - x, v - y) - 165) / 44)
				if r > 0.35 { screen.addEllipse(in: CGRect(x: u - r, y: v - r, width: 2 * r, height: 2 * r)) }
			}
		}
		top.c.fill(screen, with: .color(q.main.a(0.55)))
		var lines = Path()
		for i in 0..<120 {
			let h = i * 7
			let a: Double = (Double(i) + 0.9 * Self.rnd(h)) / 120 * 2 * Double.pi + t * 0.02
			// Chaque trait fonce vers le héros puis recule, à son rythme.
			let rush: Double = 26 * sin(t * (2.2 + 2.6 * Self.rnd(h + 1)) + Double(i) * 2.4)
			let near: Double = 191 + 130 * pow(Self.rnd(h + 3), 1.4) + rush + 400 * (1 - m.on)
			let w: Double = 0.006 + 0.022 * pow(Self.rnd(h + 5), 2)
			lines.addPath(Self.line([
				(x + cos(a) * near, y + sin(a) * near), (x + cos(a - w) * 620, y + sin(a - w) * 620), (x + cos(a + w) * 620, y + sin(a + w) * 620),
			], closed: true))
		}
		top.c.fill(lines, with: .color(Self.black.full))

		let low = clipped(Self.line([(-5, 434), (395, 414), (395, 850), (-5, 850)], closed: true))
		low.rect(0, 410, 390, 440, .color(Self.black.full))
		for i in 0..<74 {
			let pace: Double = 260 + 520 * Self.rnd(i + 4), long: Double = 60 + 210 * Self.rnd(i + 8)
			let run: Double = Self.rnd(i + 40) * 700 + t * pace * m.on
			let u: Double = 390 - run.truncatingRemainder(dividingBy: 400 + long), v: Double = 418 + Self.rnd(i + 70) * 430
			let h: Double = 0.4 + 1.6 * pow(Self.rnd(i + 90), 3)
			let ink = i % 4 == 0 ? q.main.a(0.95) : Self.white.a(0.30 + 0.65 * Self.rnd(i + 17))
			low.c.fill(Self.line([(u, v), (u + long * 0.12, v - h), (u + long, v - 0.2), (u + long * 0.12, v + h)], closed: true), with: .color(ink))
		}
		stroke(Self.line([(-5, 424), (395, 404)]), Self.black.full, 3)
		stroke(Self.line([(-5, 434), (395, 414)]), Self.black.full, 3)
	}

	// MARK: Astre

	func power(_ t: Double, _ m: Mood) {
		let q = tones(m), x = Self.x, y = Self.y, r = Self.r, ink = Self.black
		if m.on > 0.03 {
			flame(t, 111, m.on * 1.25, q.main, 2.4)
			flame(t + 0.4, 109, m.on * 0.78, q.pale, 0)
			flame(t + 0.9, 107, m.on * 0.42, Self.white, 0)
		}
		let columns = [70.0, 96, 300, 322, 60, 286, 330, 110, 276, 308, 82]
		for (i, column) in columns.enumerated() {
			let n = Double(i)
			let k: Double = (Self.rnd(i + 2) + t * (0.10 + 0.12 * Self.rnd(i + 6)) * m.on).truncatingRemainder(dividingBy: 1)
			let size: Double = (2.5 + 5.5 * Self.rnd(i + 12)) * min(1, m.on * 2) * sin(k * Double.pi)
			guard size > 0.1 else { continue }
			let turn: Double = t * (1 + Self.rnd(i)) + n
			let stone = (0..<5).map { j -> Dot in
				let g: Double = turn + Double(j) / 5 * 2 * Double.pi
				let s: Double = size * (0.7 + 0.5 * Self.rnd(i * 5 + j))
				return (column + 7 * sin(n * 2) + cos(g) * s, 350 - k * 250 + sin(g) * s)
			}
			shape(stone, i % 3 == 0 ? Self.white : ink, min(1.3, size * 0.6))
		}

		disc(x, y, 108, Self.white.full)
		stroke(Self.circle(x, y, 108), ink.full, 2)
		let ball = Self.circle(x, y, r), face = clipped(ball)
		c.fill(ball, with: Self.around(x - 8, y - 10, 30, r + 4, [(0, Self.white.full), (0.42, Self.white.full), (0.70, q.pale.full), (1, q.main.full)]))
		var shade = Path()
		for j in 0..<36 {
			for i in 0..<18 {
				let u: Double = x - 90 + Double(i) * 10 + Double(j % 2) * 5
				let v: Double = y - 88 + Double(j) * 5
				let s: Double = min(2.7, (hypot(u - x + 26, v - y + 30) - 82) / 16)
				if s > 0.3 { shade.addEllipse(in: CGRect(x: u - s, y: v - s, width: 2 * s, height: 2 * s)) }
			}
		}
		face.c.fill(shade, with: .color(ink.a(0.80)))
		for i in 0..<9 {
			let n = Double(i), a: Double = t * (1.1 + 0.5 * Self.rnd(i)) * m.on + n * 0.7
			face.stroke(Self.arc(x, y, 60 + 3.2 * n, a, a + 0.5 + 0.8 * Self.rnd(i + 6)), Self.white.full, 1 + 2.4 * Self.rnd(i + 3))
		}
		stroke(ball, ink.full, 3)
		stroke(Self.arc(x, y, r - 11, .pi * 1.10, .pi * 1.33), Self.white.full, 5)
		stroke(Self.arc(x, y, r - 11, .pi * 1.39, .pi * 1.42), Self.white.full, 5)
		moved(44, 316 + 1.5 * sin(t * 1.6) * m.on).hero(t, q.main, m.on)

		for i in 0..<4 {
			// Un éclair naît, vit et s'éteint en fondu, puis un autre part d'ailleurs.
			let life: Double = t * 1.5 + Double(i) * 0.27, h = i * 17 + Int(life) * 53
			guard Self.rnd(h) < 0.75 else { continue }
			var spark = self
			spark.c.opacity = sin(life.truncatingRemainder(dividingBy: 1) * Double.pi) * m.on
			var a: Double = -Double.pi * (1.18 - 1.36 * Self.rnd(h + 1)), far = 112.0
			var bolt: [Dot] = []
			for j in 0..<6 {
				bolt.append((x + cos(a) * far, y + sin(a) * far))
				a += (Self.rnd(h + j + 4) - 0.5) * 0.34
				far += 7 + 7 * Self.rnd(h + j + 11)
			}
			spark.stroke(Self.line(bolt), ink.full, 5)
			spark.stroke(Self.line(bolt), Self.white.full, 2.2)
		}

		// « Don » : l'impact. « Gogogo » : la menace. « Shiin » : le silence.
		let jx = 1.2 * sin(t * 11) * m.on, jy = 1.2 * sin(t * 13 + 1) * m.on, z = 1 + 0.03 * sin(t * 5) * m.on
		let hit = m.on * (1 - m.relay), threat = m.on * m.relay, hush = 1 - m.on
		kana(Self.do_, 341 + jx, 160 + jy, 58 * z, 0.10, q.main, hit)
		kana(Self.n_, 343 - jx, 230 - jy, 60 * z, 0.06, q.main, hit)
		kana(Self.go, 346 - jx, 142 + jy, 38 * z, 0.12, q.main, threat)
		kana(Self.go, 340, 196 + jy, 46 * z, 0.06, q.main, threat)
		kana(Self.go, 344 + jx, 258 + jy, 53 * z, 0, q.main, threat)
		kana(Self.shi, 350, 150, 34, 0.04, 0xD9D6CC, hush)
		kana(Self.bar, 350, 194, 32, 0.04, 0xD9D6CC, hush)
		kana(Self.n_, 350, 238, 34, 0.04, 0xD9D6CC, hush)
	}

	private func flame(_ t: Double, _ base: Double, _ z: Double, _ fill: Ink, _ width: Double) {
		func at(_ a: Double, _ r: Double) -> CGPoint { CGPoint(x: Self.x + cos(a) * r, y: Self.y + sin(a) * r) }
		let count = 26, step: Double = 2 * Double.pi / 26
		var path = Path()
		path.move(to: at(0.12, base))
		for i in 1...count {
			let n = Double(i), a: Double = n * step + 0.12, mid: Double = a - step / 2
			let up: Double = max(0, -sin(mid))
			let tall: Double = 7 + 15 * Self.rnd(i % count + 3) + 27 * up * (0.25 + 0.75 * Self.rnd(i % count + 9))
			let beat: Double = 0.72 + 0.28 * sin(t * (7 + 4 * Self.rnd(i)) + n * 2.1)
			let l: Double = z * tall * beat
			let q = at(mid, base + l * 0.55)
			let sway: Double = 5 * sin(t * 5 + n * 0.8) + l * 0.18
			path.addQuadCurve(to: CGPoint(x: q.x + sway, y: q.y - l * 0.62), control: at(a - step, base + l * 0.35))
			path.addQuadCurve(to: at(a, base), control: at(a, base + l * 0.35))
		}
		path.closeSubpath()
		c.fill(path, with: .color(fill.full))
		if width > 0 { stroke(path, Self.black.full, width) }
	}

	/// Anneau d'un seul coup de pinceau, d'épaisseur inégale.
	func swipe(_ k: Double, _ top: Double, _ color: Color) {
		func edge(_ i: Int, _ way: Double) -> Dot {
			let q: Double = Double(i) / 72 * k, a: Double = top + q * 2 * Double.pi
			let wave: Double = way > 0 ? 2.6 * sin(q * 9 + 1) : 1.8 * sin(q * 7 + 2)
			let grain: Double = 1.6 * Self.rnd(i + (way > 0 ? 3 : 90))
			let w: Double = (3 + wave + grain) * min(1, (k - q) * 14 + 0.12)
			return (Self.x + cos(a) * (100 + way * w), Self.y + sin(a) * (100 + way * w))
		}
		let path = Self.line((0...72).map { edge($0, 1) } + (0...72).reversed().map { edge($0, -1) }, closed: true)
		c.fill(path, with: .color(color))
		stroke(path, Self.black.full, 1.6)
	}

	// MARK: Héros

	/// De dos, sur un rocher en lévitation. Origine : ses pieds.
	private func hero(_ t: Double, _ main: Ink, _ on: Double) {
		let ink = Self.black, white = Self.white
		let rock: [Dot] = [(-46, 2), (-30, -1), (-8, 1), (14, -2), (34, 1), (42, 6), (33, 16), (20, 24), (10, 37), (-3, 30), (-18, 42), (-28, 26), (-40, 18)]
		shape(rock, white, 0)
		var grain = Path()
		for j in 0..<11 {
			for i in 0..<22 {
				let u: Double = -46 + Double(i) * 4.4 + Double(j % 2) * 2.2
				let v: Double = 4 + Double(j) * 3.9
				let r: Double = 0.35 + 1.9 * (v / 42) * (1 - (u + 46) / 150)
				grain.addEllipse(in: CGRect(x: u - r, y: v - r, width: 2 * r, height: 2 * r))
			}
		}
		clipped(Self.line(rock, closed: true)).c.fill(grain, with: .color(ink.full))
		stroke(Self.line(rock, closed: true), ink.full, 2.2)
		stroke(Self.line([(-12, 3), (-8, 12), (-13, 20)]), ink.full, 1.2)
		stroke(Self.line([(18, 1), (15, 9), (20, 16)]), ink.full, 1.2)

		func ribbon(_ x: Double, _ y: Double, _ long: Double, _ rise: Double, _ w0: Double, _ w1: Double, _ phase: Double, _ swing: Double) -> [Dot] {
			func side(_ i: Int, _ way: Double) -> Dot {
				let s: Double = Double(i) / 12
				let wind: Double = sin(s * 4.6 - t * (7 * on + 0.4) + phase) * swing * s * (0.35 + 0.65 * on)
				let fall: Double = long * 0.5 * s * (1 - on) - rise * s * on
				let w: Double = (w0 + (w1 - w0) * s) / 2
				return (x - long * s * (0.55 + 0.45 * on), y + fall + wind + way * w)
			}
			return (0...12).map { side($0, -1) } + (0...12).reversed().map { side($0, 1) }
		}
		shape(ribbon(5, -40, 27, -13, 10, 21, 1.2, 6), ink)
		shape(ribbon(9, -40, 20, -20, 8, 15, 2.4, 5), ink)
		shape(ribbon(-3, -71, 50, 16, 8, 4, 0, 8), main)
		shape(ribbon(-3, -69, 38, 4, 7, 3, 1.6, 7), main)
		shape([(-6, -46), (8, -46), (12, -24), (17, -3), (18, 1), (7, 1), (6, -5), (4, -24), (1, -31), (-4, -21), (-10, -4), (-11, 1), (-22, 1), (-20, -3), (-13, -24)], ink)
		shape([(-10, -70), (10, -71), (11, -58), (9, -43), (-7, -43), (-9, -57)], ink)
		shape([(-9, -70), (-16, -60), (-21, -47), (-16, -44), (-11, -54), (-5, -61)], ink)
		shape([(-21, -48), (-15, -47), (-15, -41), (-20, -40), (-23, -44)], white, 1.4)
		shape([(8, -71), (19, -67), (29, -76), (33, -72), (21, -59), (9, -59)], ink)
		shape([(28, -77), (31, -84), (33, -78), (37, -81), (36, -75), (33, -71), (29, -73)], white, 1.4)
		shape([(-6, -84), (7, -84), (8, -76), (4, -71), (-3, -71), (-7, -76)], white)
		let w = 1.2 * sin(t * 8) * on
		shape([
			(8, -77), (10, -84), (8, -90), (11, -95), (3, -94), (2, -99), (-5, -95), (-13, -99 - w), (-12, -93), (-21, -93 - w), (-15, -88), (-22, -83 + w),
			(-12, -83), (-16, -77 + w), (-8, -79), (-6, -75), (-2, -80), (2, -76), (5, -80),
		], ink, 1)
		shape([(-8, -75), (9, -75), (10, -68), (4, -66), (-9, -67)], main)
		let gleam: [[Dot]] = [
			[(8, -60), (7, -46)], [(9, -40), (13, -24), (15, -7)], [(-3, -62), (-2, -49)], [(-9, -22), (-15, -6)], [(12, -66), (20, -63), (28, -71)], [(5, -90), (6, -85)],
		]
		for line in gleam { stroke(Self.line(line), white.full, 1.3) }
	}

	// MARK: Onomatopées

	/// Un trait de pinceau : ses points, et son épaisseur à chacun. Lettres dessinées dans un carré de 100.
	private typealias Brush = ([Dot], [Double])
	private static let do_: [Brush] = [([(40, 4), (41, 50), (38, 98)], [20, 15, 11]), ([(45, 36), (66, 46), (86, 62)], [7, 13, 18]), ([(62, 6), (73, 25)], [5, 13]), ([(82, 0), (93, 19)], [5, 13])]
	private static let n_: [Brush] = [([(12, 16), (42, 36)], [7, 19]), ([(14, 94), (46, 84), (72, 58), (92, 20)], [20, 18, 13, 4])]
	private static let go: [Brush] = [([(14, 30), (50, 29), (80, 28)], [11, 14, 17]), ([(79, 26), (78, 56), (75, 86)], [17, 15, 13]), ([(8, 86), (50, 85), (92, 83)], [11, 15, 18]), ([(70, -4), (79, 13)], [5, 12]), ([(89, -8), (98, 9)], [5, 12])]
	private static let shi: [Brush] = [([(16, 8), (40, 22)], [5, 13]), ([(8, 36), (32, 50)], [5, 13]), ([(14, 94), (48, 84), (74, 58), (92, 22)], [13, 12, 8, 3])]
	private static let bar: [Brush] = [([(52, 4), (50, 50), (53, 96)], [11, 8, 11])]

	private static func outline(_ brush: Brush) -> Path {
		let (p, w) = brush
		func side(_ i: Int, _ way: Double) -> Dot {
			let a = p[max(0, i - 1)], b = p[min(p.count - 1, i + 1)]
			let dx: Double = b.0 - a.0, dy: Double = b.1 - a.1
			let half: Double = way * w[i] / 2 / max(0.001, hypot(dx, dy))
			return (p[i].0 - dy * half, p[i].1 + dx * half)
		}
		return line(p.indices.map { side($0, 1) } + p.indices.reversed().map { side($0, -1) }, closed: true)
	}

	private func kana(_ letter: [Brush], _ x: Double, _ y: Double, _ size: Double, _ tilt: Double, _ shadow: Ink, _ alpha: Double) {
		guard alpha > 0.02 else { return }
		var pen = moved(x, y)
		pen.c.opacity = alpha
		pen.c.rotate(by: .radians(tilt))
		pen.c.scaleBy(x: size / 100, y: size / 100)
		pen.c.translateBy(x: -50, y: -50)
		let paths = letter.map(Self.outline)
		for path in paths { pen.moved(3, 3).stroke(path, Self.white.full, 17) }
		for path in paths {
			let below = pen.moved(7, 7)
			below.c.fill(path, with: .color(shadow.full))
			below.stroke(path, shadow.full, 5)
		}
		for path in paths { pen.c.fill(path, with: .color(Self.black.full)) }
	}
}

/// Case blanche derrière un texte posé sur le décor, pour le seul thème manga.
struct Panel: ViewModifier {
	var tilted = false

	func body(content: Content) -> some View {
		let theme = Palette.shared.theme
		if theme.ring == .brush {
			content
				.padding(10)
				.frame(maxWidth: .infinity)
				.background {
					if tilted {
						Canvas { context, size in
							let w = size.width, h = size.height
							let box = Pen.line([(7, 7), (w - 6, 2), (w - 12, h - 12), (2, h - 7)], closed: true)
							var below = context
							below.translateBy(x: 5, y: 5)
							below.fill(box, with: .color(theme.edge))
							context.fill(box, with: .color(theme.card))
							context.stroke(box, with: .color(theme.edge), lineWidth: 2.6)
						}
					} else {
						Rectangle().fill(theme.card)
					}
				}
				.overlay { if !tilted { Rectangle().strokeBorder(theme.edge, lineWidth: theme.line) } }
		} else {
			content
		}
	}
}
