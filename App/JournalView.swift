import SwiftUI
import UniformTypeIdentifiers

/// Export du journal, écrit au moment du partage seulement.
struct LogFile: Transferable {
	enum Format: String, CaseIterable, Identifiable {
		case txt, csv, json

		var id: String { rawValue }
		var label: String {
			switch self {
			case .txt: "Texte"
			case .csv: "Tableur (CSV)"
			case .json: "JSON"
			}
		}
	}

	struct Entry: Codable {
		var date: Date
		var status: String
		var title: String
		var detail: String
	}

	static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("export")

	let format: Format
	let entries: [Entry]

	static var transferRepresentation: some TransferRepresentation {
		FileRepresentation(exportedContentType: .data) { file in SentTransferredFile(try file.write()) }
	}

	private func write() throws -> URL {
		try? FileManager.default.removeItem(at: Self.folder)
		try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
		let url = Self.folder.appendingPathComponent("journal-flodns.\(format.rawValue)")
		try content().write(to: url, options: .completeFileProtection)
		return url
	}

	private func content() throws -> Data {
		switch format {
		case .txt:
			return Data(entries.map { fields($0).joined(separator: "\t") }.joined(separator: "\n").utf8)
		case .csv:
			let lines = [["date", "état", "titre", "détail"]] + entries.map { fields($0) }
			return Data(lines.map { $0.map(Self.quoted).joined(separator: ";") }.joined(separator: "\r\n").utf8)
		case .json:
			let encoder = JSONEncoder()
			encoder.dateEncodingStrategy = .iso8601
			encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
			return try encoder.encode(entries)
		}
	}

	private func fields(_ entry: Entry) -> [String] {
		[entry.date.formatted(.iso8601), entry.status, entry.title, entry.detail]
	}

	private static func quoted(_ text: String) -> String {
		"\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
	}
}

struct JournalView: View {
	private enum Content: String, CaseIterable {
		case all = "Tout"
		case queries = "Requêtes"
		case events = "Événements"
	}

	private enum Status: String, CaseIterable {
		case all = "Toutes"
		case blocked = "Bloquées"
		case error = "Échouées"
		case cache = "En mémoire"
		case ok = "Résolues"

		var code: String? {
			switch self {
			case .all: nil
			case .blocked: "blocked"
			case .error: "error"
			case .cache: "cache"
			case .ok: "ok"
			}
		}
	}

	private enum Period: Int, CaseIterable {
		case all = 0, quarter = 15, hour = 60, day = 1440

		var label: String {
			switch self {
			case .all: "Tout"
			case .quarter: "15 dernières minutes"
			case .hour: "Dernière heure"
			case .day: "24 dernières heures"
			}
		}
	}

	private struct Row: Identifiable {
		let id: String
		let title: String
		let detail: String
		let status: String
		let color: Color
		let symbol: String
		let date: Date
	}

	@Environment(Store.self) private var store
	@State private var content = Content.all
	@State private var status = Status.all
	@State private var period = Period.all
	@State private var search = ""
	@State private var clearing = false

	private var filtered: Bool { !search.isEmpty || status != .all || period != .all }

	var body: some View {
		@Bindable var store = store
		let rows = self.rows
		NavigationStack {
			List {
				Picker("Contenu du journal", selection: $content) {
					ForEach(Content.allCases, id: \.self) { Text($0.rawValue).tag($0) }
				}
				.pickerStyle(.segmented)
				.listRowBackground(Color.clear)
				.listRowSeparator(.hidden)
				if filtered {
					HStack {
						Text("\(rows.count.formatted()) résultats").foregroundStyle(.secondary)
						Spacer()
						Button("Retirer les filtres") {
							search = ""
							status = .all
							period = .all
						}
					}
					.font(.footnote)
					.listRowBackground(Color.clear)
				}
				ForEach(rows) { row in
					line(row)
				}
			}
			.listStyle(.plain)
			.scrollContentBackground(.hidden)
			.background { Backdrop() }
			.overlay { if rows.isEmpty { empty } }
			.searchable(
				text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Domaine, serveur, filtre, état")
			.textInputAutocapitalization(.never)
			.autocorrectionDisabled()
			.navigationTitle("Journal")
			.toolbar {
				ToolbarItem(placement: .topBarLeading) {
					Menu {
						Picker("Niveau du journal", selection: $store.settings.logLevel) {
							ForEach(LogLevel.allCases) { Text($0.label).tag($0) }
						}
						.pickerStyle(.menu)
						Picker("Requêtes affichées", selection: $status) {
							ForEach(Status.allCases, id: \.self) { Text($0.rawValue).tag($0) }
						}
						.pickerStyle(.menu)
						Picker("Période", selection: $period) {
							ForEach(Period.allCases, id: \.self) { Text($0.label).tag($0) }
						}
						.pickerStyle(.menu)
					} label: {
						Label("Niveau et filtres", systemImage: "line.3.horizontal.decrease")
					}
				}
				ToolbarItemGroup(placement: .topBarTrailing) {
					Menu {
						ForEach(LogFile.Format.allCases) { format in
							ShareLink(item: LogFile(format: format, entries: entries(rows)), preview: SharePreview("Journal FloDNS")) {
								Text(format.label)
							}
						}
					} label: {
						Label("Exporter", systemImage: "square.and.arrow.up")
					}
					.disabled(rows.isEmpty)
					Button("Effacer", systemImage: "trash") { clearing = true }
						.disabled(!store.isConnected)
				}
			}
			.confirmationDialog("Effacer tout le journal ?", isPresented: $clearing, titleVisibility: .visible) {
				Button("Tout effacer", role: .destructive) { Task { await store.clearLog() } }
			}
			.refreshing(every: 2) { await store.refreshLog() }
		}
	}

	private func line(_ row: Row) -> some View {
		HStack(spacing: 12) {
			Badge(symbol: row.symbol, color: row.color)
			VStack(alignment: .leading, spacing: 1) {
				Text(row.title)
				if !row.detail.isEmpty {
					Text(row.detail).font(.footnote).foregroundStyle(.secondary)
				}
			}
			Spacer(minLength: 8)
			VStack(alignment: .trailing, spacing: 1) {
				Text(row.status).font(.subheadline.weight(.medium)).foregroundStyle(row.color)
				Text(time(row.date)).font(.footnote).foregroundStyle(.secondary)
			}
			.monospacedDigit()
		}
		.textSelection(.enabled)
		.listRowBackground(Color.clear)
	}

	private var empty: some View {
		ContentUnavailableView {
			Label("Rien à afficher", systemImage: "list.bullet")
		} description: {
			Text(emptyReason)
		}
	}

	private var emptyReason: String {
		if store.settings.mode == .native { return "Le journal fonctionne avec le mode Relais automatique." }
		if let reason = store.linkError { return "Le moteur ne répond pas à l'appli : \(reason)" }
		if !store.isConnected { return "Le journal se lit quand la protection est active." }
		if content == .queries, search.isEmpty {
			if store.settings.logLevel.rawValue < LogLevel.normal.rawValue {
				return "Le niveau « \(store.settings.logLevel.label) » n'enregistre pas les requêtes. Il se change en haut à gauche."
			}
			if store.settings.logLevel == .normal {
				return "Le niveau Normal n'enregistre que les requêtes bloquées ou échouées. Pour toutes les voir, choisir Détaillé en haut à gauche."
			}
		}
		return filtered ? "Aucun résultat avec ces filtres." : "Les prochaines entrées apparaîtront ici."
	}

	private var rows: [Row] {
		let all: [Row]
		switch content {
		case .events: all = eventRows
		case .queries: all = queryRows
		case .all: all = status == .all ? (eventRows + queryRows).sorted { $0.date > $1.date } : queryRows
		}
		let words = search.split(separator: " ")
		let oldest = period == .all ? Date.distantPast : Date().addingTimeInterval(-Double(period.rawValue) * 60)
		guard filtered else { return all }
		return all.filter { row in
			row.date >= oldest && words.allSatisfy { word in
				row.title.localizedCaseInsensitiveContains(word) || row.detail.localizedCaseInsensitiveContains(word)
					|| row.status.localizedCaseInsensitiveContains(word)
			}
		}
	}

	private var eventRows: [Row] {
		let events = (store.log.events + store.log.details).sorted { $0.t < $1.t }
		return events.enumerated().reversed().map { index, event in
			Row(
				id: "e\(index)", title: event.title, detail: event.detail, status: event.kind,
				color: color(event.kind), symbol: symbol(event.kind), date: Date(timeIntervalSince1970: TimeInterval(event.t)))
		}
	}

	private var queryRows: [Row] {
		let queries = store.log.queries.filter { status.code == nil || $0.status == status.code }
		return queries.enumerated().reversed().map { index, query in
			Row(
				id: "q\(index)", title: query.name, detail: "\(query.source), \(query.type)", status: label(query),
				color: color(query.status), symbol: symbol(query.status), date: Date(timeIntervalSince1970: TimeInterval(query.t)))
		}
	}

	private func label(_ query: EngineLog.Query) -> String {
		switch query.status {
		case "blocked": "Bloquée"
		case "cache": "Mémoire"
		case "error": "Échec"
		default: "\(query.ms) ms"
		}
	}

	private func color(_ kind: String) -> Color {
		switch kind {
		case "Panne", "Relais", "Erreur", "blocked", "error": .relay
		case "Détail": .secondary
		case "Réseau": Palette.shared.theme.light ? .indigo : Color(red: 0.55, green: 0.66, blue: 1)
		default: .flo
		}
	}

	private func symbol(_ kind: String) -> String {
		switch kind {
		case "Panne", "Erreur", "error": "exclamationmark"
		case "Relais", "Protocole": "arrow.triangle.swap"
		case "Rétabli": "checkmark"
		case "Réseau": "antenna.radiowaves.left.and.right"
		case "blocked": "hand.raised.fill"
		case "cache": "bolt.fill"
		case "Filtres": "line.3.horizontal.decrease"
		case "Mise à jour": "arrow.down"
		case "Détail": "ladybug.fill"
		default: "arrow.up.right"
		}
	}

	private func time(_ date: Date) -> String {
		Calendar.current.isDateInToday(date)
			? date.formatted(date: .omitted, time: .standard)
			: date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
	}

	private func entries(_ rows: [Row]) -> [LogFile.Entry] {
		rows.map { LogFile.Entry(date: $0.date, status: $0.status, title: $0.title, detail: $0.detail) }
	}
}
