import CoreLocation
import CoreTelephony
import SwiftUI

/// Coupure vue pendant un trajet.
struct Cut: Codable, Equatable {
	var t: Int
	var end: Int
	/// down : plus aucun serveur, offline : plus de réseau, relay : relais.
	var kind: String
	var why: String
}

struct Trip: Codable, Identifiable, Equatable {
	struct Point: Codable, Equatable {
		var t: Int
		var lat: Double
		var lon: Double
		var net: String

		var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }

		func distance(to other: Point) -> Double {
			CLLocation(latitude: lat, longitude: lon).distance(from: CLLocation(latitude: other.lat, longitude: other.lon))
		}
	}

	static let file = LocalFile.url("trajets.json")

	var id = UUID().uuidString
	var start: Int
	var end: Int?
	var points: [Point] = []
	var cuts: [Cut] = []

	var last: Int { end ?? points.last?.t ?? start }
	var date: Date { Date(timeIntervalSince1970: TimeInterval(start)) }

	/// Mètres parcourus jusqu'à une heure donnée.
	func distance(until t: Int = .max) -> Double {
		var total = 0.0
		for (a, b) in zip(points, points.dropFirst()) where b.t <= t { total += a.distance(to: b) }
		return total
	}

	/// Position à une heure donnée, entre les deux relevés qui l'encadrent.
	func place(at t: Int) -> Point? {
		guard let after = points.firstIndex(where: { $0.t >= t }) else { return points.last }
		guard after > 0 else { return points.first }
		let a = points[after - 1], b = points[after]
		let share = Double(t - a.t) / Double(max(b.t - a.t, 1))
		return Point(t: t, lat: a.lat + (b.lat - a.lat) * share, lon: a.lon + (b.lon - a.lon) * share, net: a.net)
	}

	/// Reprend les coupures de l'historique qui tombent pendant le trajet.
	mutating func absorb(_ history: [ServingSpan], now: Int) {
		guard let oldest = history.first?.t, oldest <= last else { return }
		let found = history.filter { ["down", "offline", "relay"].contains($0.kind) && $0.t >= start && $0.t <= last }
			.map { Cut(t: $0.t, end: $0.end == 0 ? now : $0.end, kind: $0.kind, why: $0.why) }
		// L'historique s'efface au bout de 30 jours : les coupures déjà notées restent.
		if found.count >= cuts.count { cuts = found }
	}
}

/// Endroit où plusieurs trajets ont été coupés.
struct BlackSpot: Identifiable {
	let id: Int
	var place: Trip.Point
	var trips: Set<String>
	var count: Int

	static func find(_ trips: [Trip], within meters: Double = 700) -> [BlackSpot] {
		var spots: [BlackSpot] = []
		for trip in trips {
			for cut in trip.cuts where cut.kind != "relay" {
				guard let place = trip.place(at: cut.t) else { continue }
				if let index = spots.firstIndex(where: { $0.place.distance(to: place) < meters }) {
					spots[index].trips.insert(trip.id)
					spots[index].count += 1
				} else {
					spots.append(BlackSpot(id: spots.count, place: place, trips: [trip.id], count: 1))
				}
			}
		}
		return spots.filter { $0.trips.count > 1 }.sorted { $0.count > $1.count }
	}
}

/// Relève la position pendant un trajet lancé à la main. iOS réveille l'appli tous les 250 m environ : rien ne tourne entre-temps.
@Observable
final class TripRecorder: NSObject, CLLocationManagerDelegate {
	static let shared = TripRecorder()

	private(set) var trips: [Trip] = LocalFile.read(Trip.file)
	private(set) var current: String?
	private(set) var error: String?

	@ObservationIgnored private let manager = CLLocationManager()
	@ObservationIgnored private let phone = CTTelephonyNetworkInfo()
	@ObservationIgnored private var starting = false
	@ObservationIgnored private var unsaved = 0

	private static let longest = 6 * 3600

	override private init() {
		super.init()
		manager.delegate = self
		manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
		manager.distanceFilter = 250
		manager.activityType = .automotiveNavigation
		manager.pausesLocationUpdatesAutomatically = true
		// Un trajet resté ouvert : iOS a fermé l'appli en route.
		for index in trips.indices where trips[index].end == nil { trips[index].end = trips[index].last }
	}

	func start() {
		guard current == nil else { return }
		error = nil
		starting = true
		switch manager.authorizationStatus {
		case .notDetermined: manager.requestWhenInUseAuthorization()
		case .authorizedAlways, .authorizedWhenInUse: begin()
		default: refuse()
		}
	}

	func stop() {
		starting = false
		guard let id = current else { return }
		manager.stopUpdatingLocation()
		manager.allowsBackgroundLocationUpdates = false
		current = nil
		guard let index = trips.firstIndex(where: { $0.id == id }) else { return }
		trips[index].end = Int(Date().timeIntervalSince1970)
		if trips[index].points.count < 2 { trips.remove(at: index) }
		save()
	}

	func remove(_ id: String) {
		if current == id { stop() }
		trips.removeAll { $0.id == id }
		save()
	}

	func clear() {
		stop()
		trips = []
		save()
	}

	func absorb(_ history: [ServingSpan]) {
		let now = Int(Date().timeIntervalSince1970)
		var next = trips
		for index in next.indices { next[index].absorb(history, now: now) }
		if next != trips {
			trips = next
			save()
		}
	}

	private func begin() {
		starting = false
		let trip = Trip(start: Int(Date().timeIntervalSince1970))
		trips.insert(trip, at: 0)
		trips = Array(trips.prefix(60))
		current = trip.id
		manager.allowsBackgroundLocationUpdates = true
		manager.showsBackgroundLocationIndicator = true
		manager.startUpdatingLocation()
	}

	private func refuse() {
		starting = false
		error = "La localisation est refusée. Elle s'autorise dans Réglages, Confidentialité, Service de localisation, FloDNS."
	}

	private func save() {
		unsaved = 0
		LocalFile.write(trips, to: Trip.file)
	}

	/// Type de réseau mobile en cours : 5G, 4G, 3G ou 2G.
	private var radio: String {
		let all = phone.serviceCurrentRadioAccessTechnology ?? [:]
		guard let name = phone.dataServiceIdentifier.flatMap({ all[$0] }) ?? all.values.first else { return "" }
		if name.contains("NR") { return "5G" }
		if name.contains("LTE") { return "4G" }
		if name.contains("Edge") || name.contains("GPRS") { return "2G" }
		return "3G"
	}

	// MARK: Réponses d'iOS, reçues sur le fil principal

	func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
		guard starting else { return }
		switch manager.authorizationStatus {
		case .notDetermined: break
		case .authorizedAlways, .authorizedWhenInUse: begin()
		default: refuse()
		}
	}

	func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
		guard let id = current, let index = trips.firstIndex(where: { $0.id == id }) else { return }
		let net = radio
		for location in locations where location.horizontalAccuracy >= 0 && location.horizontalAccuracy < 1500 {
			let coordinate = location.coordinate
			trips[index].points.append(
				Trip.Point(t: Int(location.timestamp.timeIntervalSince1970), lat: coordinate.latitude, lon: coordinate.longitude, net: net))
		}
		unsaved += 1
		if unsaved >= 8 { save() }
		if Int(Date().timeIntervalSince1970) - trips[index].start > Self.longest { stop() }
	}

	func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
		if (error as? CLError)?.code == .denied {
			stop()
			refuse()
		}
	}

	/// iOS a constaté un arrêt prolongé : le trajet est fini.
	func locationManagerDidPauseLocationUpdates(_ manager: CLLocationManager) { stop() }
}
