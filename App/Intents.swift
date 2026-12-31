import AppIntents

private struct Problem: Error, CustomLocalizedStringResourceConvertible {
	let message: String
	var localizedStringResource: LocalizedStringResource { "\(message)" }
}

@MainActor
private func setProtection(_ on: Bool) async throws {
	let store = Store.shared
	await store.ready()
	await store.toggle(on)
	if let message = store.error { throw Problem(message: message) }
}

@MainActor
private func setPause(minutes: Int) async throws {
	let store = Store.shared
	await store.ready()
	guard await store.pauseFilters(minutes: minutes) else {
		throw Problem(message: "FloDNS n'est pas actif en ce moment.")
	}
}

struct StartIntent: AppIntent {
	static let title: LocalizedStringResource = "Activer la protection"
	static let description = IntentDescription("Active FloDNS avec les réglages enregistrés.")

	@MainActor
	func perform() async throws -> some IntentResult & ProvidesDialog {
		try await setProtection(true)
		return .result(dialog: "FloDNS est activé.")
	}
}

struct ResumeIntentAfterVPN: AppIntent {
	static let title: LocalizedStringResource = "Reprendre après un autre VPN"
	static let description = IntentDescription("Réactive FloDNS si un autre VPN l'avait remplacé et qu'il est coupé. Sinon, ne fait rien.")

	@MainActor
	func perform() async throws -> some IntentResult {
		let store = Store.shared
		await store.ready()
		await store.resume()
		if let message = store.error { throw Problem(message: message) }
		return .result()
	}
}

struct StopIntent: AppIntent {
	static let title: LocalizedStringResource = "Arrêter la protection"
	static let description = IntentDescription("Arrête FloDNS. L'iPhone reprend le DNS du réseau.")

	@MainActor
	func perform() async throws -> some IntentResult & ProvidesDialog {
		try await setProtection(false)
		return .result(dialog: "FloDNS est arrêté.")
	}
}

enum PauseDuration: String, AppEnum {
	case five, thirty, sixty

	static let typeDisplayRepresentation: TypeDisplayRepresentation = "Durée"
	static let caseDisplayRepresentations: [PauseDuration: DisplayRepresentation] = [
		.five: "5 minutes",
		.thirty: "30 minutes",
		.sixty: "1 heure",
	]

	var minutes: Int {
		switch self {
		case .five: 5
		case .thirty: 30
		case .sixty: 60
		}
	}
}

struct PauseIntent: AppIntent {
	static let title: LocalizedStringResource = "Mettre les filtres en pause"
	static let description = IntentDescription("Le DNS reste chiffré, seuls les blocages sont levés.")

	static var parameterSummary: some ParameterSummary {
		Summary("Mettre les filtres en pause pendant \(\.$duration)")
	}

	@Parameter(title: "Durée", default: .five)
	var duration: PauseDuration

	@MainActor
	func perform() async throws -> some IntentResult & ProvidesDialog {
		try await setPause(minutes: duration.minutes)
		return .result(dialog: "Les filtres sont en pause.")
	}
}

struct ResumeIntent: AppIntent {
	static let title: LocalizedStringResource = "Réactiver les filtres"
	static let description = IntentDescription("Met fin à la pause des filtres.")

	@MainActor
	func perform() async throws -> some IntentResult & ProvidesDialog {
		try await setPause(minutes: 0)
		return .result(dialog: "Les filtres sont réactivés.")
	}
}

struct StatusIntent: AppIntent {
	static let title: LocalizedStringResource = "Obtenir l'état"
	static let description = IntentDescription("Donne l'état de la protection et le serveur en service.")

	@MainActor
	func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
		let store = Store.shared
		await store.ready()
		await store.refresh()
		let text = "\(store.statusText). \(store.statusDetail)"
		return .result(value: text, dialog: "\(text)")
	}
}

struct WipeIntent: AppIntent {
	static let title: LocalizedStringResource = "Effacer les traces"
	static let description = IntentDescription("Efface le journal, l'historique des bascules et les statistiques.")

	@MainActor
	func perform() async throws -> some IntentResult & ProvidesDialog {
		let store = Store.shared
		await store.ready()
		guard store.isConnected else { throw Problem(message: "FloDNS n'est pas actif en ce moment.") }
		await store.wipe()
		return .result(dialog: "Les traces sont effacées.")
	}
}

struct StartTripIntent: AppIntent {
	static let title: LocalizedStringResource = "Commencer un trajet"
	static let description = IntentDescription("Note la position pendant le trajet, pour la carte des coupures. Pratique à la connexion de CarPlay.")
	static let openAppWhenRun = true

	@MainActor
	func perform() async throws -> some IntentResult {
		guard Store.shared.settings.trips else { throw Problem(message: "Activer d'abord la carte des coupures dans Outils.") }
		TripRecorder.shared.start()
		return .result()
	}
}

struct StopTripIntent: AppIntent {
	static let title: LocalizedStringResource = "Terminer le trajet"
	static let description = IntentDescription("Arrête la localisation de la carte des coupures.")

	@MainActor
	func perform() async throws -> some IntentResult {
		TripRecorder.shared.stop()
		return .result()
	}
}

struct ProfileNames: DynamicOptionsProvider {
	func results() async throws -> [String] {
		await MainActor.run { Store.shared.settings.profiles.map(\.name) }
	}
}

struct ProfileIntent: AppIntent {
	static let title: LocalizedStringResource = "Changer de profil"
	static let description = IntentDescription("Passe FloDNS sur un autre profil de serveurs.")

	@Parameter(title: "Profil", optionsProvider: ProfileNames())
	var name: String

	@MainActor
	func perform() async throws -> some IntentResult & ProvidesDialog {
		let store = Store.shared
		await store.ready()
		guard let profile = store.settings.profiles.first(where: { $0.name == name }) else {
			throw Problem(message: "Aucun profil nommé « \(name) ».")
		}
		await store.use(profile)
		if let message = store.error { throw Problem(message: message) }
		return .result(dialog: "Profil \(profile.name) activé.")
	}
}

struct FloShortcuts: AppShortcutsProvider {
	static var appShortcuts: [AppShortcut] {
		AppShortcut(
			intent: StartIntent(), phrases: ["Activer \(.applicationName)", "Activer la protection \(.applicationName)"],
			shortTitle: "Activer", systemImageName: "power")
		AppShortcut(
			intent: StopIntent(), phrases: ["Arrêter \(.applicationName)", "Désactiver \(.applicationName)"],
			shortTitle: "Arrêter", systemImageName: "poweroff")
		AppShortcut(
			intent: PauseIntent(), phrases: ["Mettre les filtres \(.applicationName) en pause", "Pause des filtres \(.applicationName)"],
			shortTitle: "Pause des filtres", systemImageName: "pause.circle")
		AppShortcut(
			intent: ResumeIntent(), phrases: ["Réactiver les filtres \(.applicationName)"],
			shortTitle: "Réactiver les filtres", systemImageName: "play.circle")
		AppShortcut(
			intent: WipeIntent(), phrases: ["Effacer les traces de \(.applicationName)"],
			shortTitle: "Effacer les traces", systemImageName: "eraser")
		AppShortcut(
			intent: StatusIntent(), phrases: ["État de \(.applicationName)"],
			shortTitle: "État", systemImageName: "waveform.path.ecg")
	}
}
