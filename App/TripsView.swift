import MapKit
import SwiftUI

extension Cut {
	var color: Color {
		switch kind {
		case "offline": .gray
		case "relay": .relay
		default: .red
		}
	}

	var symbol: String {
		switch kind {
		case "offline": "antenna.radiowaves.left.and.right.slash"
		case "relay": "arrow.triangle.swap"
		default: "exclamationmark"
		}
	}

	var title: String {
		switch kind {
		case "offline": "Plus aucun réseau"
		case "relay": "Passage sur un autre serveur"
		default: "Aucun serveur ne répond"
		}
	}

	var date: Date { Date(timeIntervalSince1970: TimeInterval(t)) }

	var length: String {
		let seconds = max(0, end - t)
		return seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min"
	}
}

struct TripsView: View {
	@Environment(Store.self) private var store
	@State private var recorder = TripRecorder.shared
	@State private var clearing = false

	var body: some View {
		@Bindable var store = store
		let spots = BlackSpot.find(recorder.trips)
		GlassList {
			Section {
				if let trip = recorder.trips.first(where: { $0.id == recorder.current }) {
					Described(
						title: "Trajet en cours", detail: "\(kilometers(trip.distance())), \(trip.cuts.count) coupures vues", symbol: "location.fill")
					Button("Terminer le trajet") { recorder.stop() }
				} else {
					Button {
						recorder.start()
					} label: {
						Label("Commencer un trajet", systemImage: "location.fill").frame(maxWidth: .infinity)
					}
					.buttonStyle(.glassProminent)
					.listRowSeparator(.hidden)
				}
				if let error = recorder.error { Text(error).foregroundStyle(Color.relay) }
			} footer: {
				Text("L'appli peut être fermée à l'écran pendant le trajet. Il se termine seul après un long arrêt ou 6 heures. Pour le lancer sans y penser : Raccourcis, Automatisation, CarPlay ou Bluetooth de la voiture, action « Commencer un trajet ».")
			}
			if recorder.trips.contains(where: { !$0.cuts.isEmpty }) {
				Section {
					TripMap(trips: recorder.trips, spots: spots, real: store.settings.tripMap)
						.frame(height: 300)
						.listRowInsets(EdgeInsets())
				}
			}
			if !spots.isEmpty {
				Section {
					ForEach(Array(spots.prefix(9).enumerated()), id: \.element.id) { index, spot in
						Described(
							title: "Point noir \(index + 1)", detail: "\(spot.count) coupures sur \(spot.trips.count) trajets", symbol: "\(index + 1).circle.fill",
							color: .red)
					}
				} header: {
					Text("Toujours au même endroit")
				} footer: {
					Text("Une coupure qui revient au même endroit vient du réseau de l'opérateur, pas du serveur DNS.")
				}
			}
			if !recorder.trips.isEmpty {
				Section("Trajets") {
					ForEach(recorder.trips) { trip in
						NavigationLink {
							TripView(trip: trip)
						} label: {
							Described(
								title: trip.date.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()),
								detail: "\(kilometers(trip.distance())), \(trip.cuts.count) coupures", symbol: "car.fill")
						}
					}
					.onDelete { offsets in
						for id in offsets.map({ recorder.trips[$0].id }) { recorder.remove(id) }
					}
				}
			}
			Section {
				Toggle(isOn: $store.settings.tripMap) {
					Described(title: "Fond de carte d'Apple", detail: "Sinon, un simple tracé, sans aucune connexion", symbol: "map")
				}
				if !recorder.trips.isEmpty {
					Button("Effacer tous les trajets", role: .destructive) { clearing = true }
				}
			} footer: {
				Text("Les trajets et les coupures restent sur cet iPhone. Avec le fond de carte, Apple sait quelle zone est affichée, comme dans Plans.")
			}
		}
		.navigationTitle("Carte des coupures")
		.navigationBarTitleDisplayMode(.inline)
		.confirmationDialog("Effacer tous les trajets ?", isPresented: $clearing, titleVisibility: .visible) {
			Button("Tout effacer", role: .destructive) { recorder.clear() }
		}
		.refreshing(every: 15) {
			await store.refreshHistory()
			recorder.absorb(store.history)
		}
	}
}

private func kilometers(_ meters: Double) -> String {
	"\((meters / 1000).formatted(.number.precision(.fractionLength(0...1)))) km"
}

private struct TripView: View {
	let trip: Trip
	@Environment(Store.self) private var store

	var body: some View {
		GlassList {
			Section {
				TripMap(trips: [trip], spots: [], real: store.settings.tripMap)
					.frame(height: 340)
					.listRowInsets(EdgeInsets())
			}
			Section {
				if trip.cuts.isEmpty {
					Text(store.settings.logLevel == .none ? "Le niveau de journal « Aucun » n'enregistre pas les coupures." : "Aucune coupure pendant ce trajet.")
						.foregroundStyle(.secondary)
				}
				ForEach(trip.cuts, id: \.t) { cut in
					HStack {
						Described(title: cut.title, detail: detail(cut), symbol: cut.symbol, color: cut.color)
						Spacer(minLength: 8)
						VStack(alignment: .trailing) {
							Text(cut.date.formatted(date: .omitted, time: .shortened)).font(.subheadline)
							Text(cut.length).font(.footnote).foregroundStyle(.secondary)
						}
						.monospacedDigit()
					}
				}
			} header: {
				Text("Coupures")
			}
		}
		.navigationTitle(trip.date.formatted(.dateTime.day().month(.wide)))
		.navigationBarTitleDisplayMode(.inline)
	}

	private func detail(_ cut: Cut) -> String {
		var parts = ["Au km \((trip.distance(until: cut.t) / 1000).formatted(.number.precision(.fractionLength(0...1))))"]
		if let net = trip.place(at: cut.t)?.net, !net.isEmpty { parts.append(net) }
		if !cut.why.isEmpty { parts.append(cut.why) }
		return parts.joined(separator: ", ")
	}
}

private struct TripMap: View {
	private struct Pin: Identifiable {
		let id: String
		let cut: Cut
		let place: Trip.Point
	}

	let trips: [Trip]
	let spots: [BlackSpot]
	let real: Bool

	private var pins: [Pin] {
		trips.flatMap { trip in
			trip.cuts.compactMap { cut in trip.place(at: cut.t).map { Pin(id: "\(trip.id) \(cut.t)", cut: cut, place: $0) } }
		}
	}

	var body: some View {
		if real { map } else { sketch }
	}

	private var map: some View {
		Map {
			ForEach(trips) { trip in
				MapPolyline(coordinates: trip.points.map(\.coordinate)).stroke(Color.flo, lineWidth: 4)
			}
			ForEach(pins) { pin in
				Annotation(pin.cut.title, coordinate: pin.place.coordinate) {
					Circle().fill(pin.cut.color).frame(width: 14, height: 14).overlay { Circle().strokeBorder(.white, lineWidth: 2) }
				}
				.annotationTitles(.hidden)
			}
			ForEach(Array(spots.prefix(9).enumerated()), id: \.element.id) { index, spot in
				Annotation("Point noir \(index + 1)", coordinate: spot.place.coordinate) {
					Image(systemName: "\(index + 1).circle.fill").font(.title).foregroundStyle(.white, .red)
				}
				.annotationTitles(.hidden)
			}
		}
		.mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
	}

	/// Le même dessin sans carte : nord en haut, échelle respectée.
	private var sketch: some View {
		let points = trips.flatMap(\.points)
		let lats = points.map(\.lat), lons = points.map(\.lon)
		let south = lats.min() ?? 0, north = lats.max() ?? 0, west = lons.min() ?? 0, east = lons.max() ?? 0
		let squeeze = cos((south + north) / 2 * .pi / 180)
		let accent = Color.flo
		return Canvas { context, size in
			let wide = max((east - west) * squeeze, 0.0001), tall = max(north - south, 0.0001)
			let scale = min((size.width - 40) / wide, (size.height - 40) / tall)
			let left = (size.width - wide * scale) / 2, top = (size.height - tall * scale) / 2
			func spot(_ p: Trip.Point) -> CGPoint {
				CGPoint(x: left + (p.lon - west) * squeeze * scale, y: top + (north - p.lat) * scale)
			}
			for trip in trips where trip.points.count > 1 {
				var path = Path()
				path.addLines(trip.points.map { spot($0) })
				context.stroke(path, with: .color(accent), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
			}
			for pin in pins {
				let center = spot(pin.place)
				context.fill(Path(ellipseIn: CGRect(x: center.x - 7, y: center.y - 7, width: 14, height: 14)), with: .color(pin.cut.color))
			}
			for (index, item) in spots.prefix(9).enumerated() {
				context.draw(Text("\(index + 1)").font(.headline.bold()).foregroundStyle(.red), at: CGPoint(x: spot(item.place).x + 16, y: spot(item.place).y - 12))
			}
		}
		.accessibilityLabel("Tracé des trajets et des coupures")
	}
}
