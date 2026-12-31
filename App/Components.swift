import SwiftUI

/// Couleur générale de l'appli : protégé, attention (relais, panne, action à faire), arrêté.
enum Tone {
	case safe, warning, off

	var color: Color {
		switch self {
		case .safe: .flo
		case .warning: .relay
		case .off: .secondary
		}
	}
}

struct Card<Content: View>: View {
	@ViewBuilder var content: Content

	var body: some View {
		VStack(alignment: .leading, spacing: 0) { content }
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(16)
			.plate()
	}
}

/// Liste translucide posée sur le fond coloré.
struct GlassList<Content: View>: View {
	@ViewBuilder var content: Content

	var body: some View {
		List {
			Group { content }
				.listRowBackground(Color.row)
		}
		.scrollContentBackground(.hidden)
		.background { Backdrop() }
	}
}

struct Badge: View {
	let symbol: String
	var color = Color.flo

	var body: some View {
		Image(systemName: symbol)
			.font(.system(size: 15, weight: .semibold))
			.foregroundStyle(color)
			.frame(width: 34, height: 34)
			.background(color.opacity(0.18), in: Circle())
			.accessibilityHidden(true)
	}
}

struct FlagBadge: View {
	let server: Server
	var size: CGFloat = 40
	var ring = Color.line

	var body: some View {
		ZStack {
			Circle().fill(Color.night)
			Circle().fill(ring.opacity(0.22))
			if let flag = server.flag {
				Text(flag).font(.system(size: size * 0.5))
			} else {
				Image(systemName: "server.rack").font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(.primary)
			}
		}
		.overlay { Circle().strokeBorder(ring, lineWidth: 2) }
		.frame(width: size, height: size)
		.accessibilityHidden(true)
	}
}

/// Demande Face ID ou le code avant d'afficher le contenu, si le verrouillage est activé.
struct Locked<Content: View>: View {
	@Environment(Store.self) private var store
	@ViewBuilder var content: Content

	var body: some View {
		if store.settings.lock && !store.unlocked {
			ContentUnavailableView {
				Label("Verrouillé", systemImage: "lock.fill")
			} description: {
				Text("Face ID ou le code de l'iPhone est demandé.")
			} actions: {
				Button("Déverrouiller") { Task { await store.unlock() } }
					.buttonStyle(.glassProminent)
			}
			.background { Backdrop() }
			.task { await store.unlock() }
		} else {
			content
		}
	}
}

struct LatencyLabel: View {
	let latency: Latency?

	var body: some View {
		switch latency {
		case .testing?: ProgressView().controlSize(.small)
		case .ok(let ms)?: Text("\(ms) ms").foregroundStyle(Color.flo)
		case .failed(let reason)?: Text(reason).foregroundStyle(Color.relay)
		case nil: Text("Non testé").foregroundStyle(.secondary)
		}
	}
}

/// Ligne avec titre et explication, pour les interrupteurs et les liens.
struct Described: View {
	let title: String
	var detail = ""
	var symbol: String?
	var color = Color.flo

	var body: some View {
		HStack(spacing: 12) {
			if let symbol { Badge(symbol: symbol, color: color) }
			VStack(alignment: .leading, spacing: 1) {
				Text(title).foregroundStyle(.primary)
				if !detail.isEmpty {
					Text(detail).font(.footnote).foregroundStyle(.secondary)
				}
			}
		}
	}
}

/// Lignes modifiables d'une liste de textes : domaines, adresses, noms de réseaux.
struct TextRows: View {
	@Binding var items: [String]
	let prompt: String
	var lowercase = true
	@State private var draft = ""

	var body: some View {
		ForEach(items, id: \.self) { item in
			Text(item)
		}
		.onDelete { items.remove(atOffsets: $0) }
		HStack {
			TextField(prompt, text: $draft)
				.textInputAutocapitalization(.never)
				.autocorrectionDisabled()
				.onSubmit(add)
			Button("Ajouter", action: add)
				.disabled(cleaned.isEmpty)
		}
	}

	private var cleaned: String {
		let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
		return lowercase ? text.lowercased() : text
	}

	private func add() {
		guard !cleaned.isEmpty else { return }
		if !items.contains(cleaned) { items.append(cleaned) }
		draft = ""
	}
}

struct TextListView: View {
	let title: String
	let prompt: String
	let help: String
	var lowercase = true
	@Binding var items: [String]

	var body: some View {
		GlassList {
			Section {
				TextRows(items: $items, prompt: prompt, lowercase: lowercase)
			} footer: {
				Text(help)
			}
		}
		.navigationTitle(title)
		.navigationBarTitleDisplayMode(.inline)
	}
}

struct PairListView: View {
	let title: String
	let namePrompt: String
	let valuePrompt: String
	let help: String
	@Binding var items: [Pair]
	@State private var name = ""
	@State private var value = ""

	var body: some View {
		GlassList {
			Section {
				ForEach(items) { item in
					LabeledContent(item.name, value: item.value)
				}
				.onDelete { items.remove(atOffsets: $0) }
			}
			Section {
				TextField(namePrompt, text: $name)
				TextField(valuePrompt, text: $value)
				Button("Ajouter") {
					items.append(Pair(name: name.trimmingCharacters(in: .whitespaces).lowercased(), value: value.trimmingCharacters(in: .whitespaces)))
					name = ""
					value = ""
				}
				.disabled(name.isEmpty || value.isEmpty)
			} footer: {
				Text(help)
			}
			.textInputAutocapitalization(.never)
			.autocorrectionDisabled()
		}
		.navigationTitle(title)
		.navigationBarTitleDisplayMode(.inline)
	}
}

/// Relit des données tant que l'écran est visible, et s'arrête dès que l'appli passe à l'arrière-plan.
private struct Refreshing: ViewModifier {
	let seconds: Double
	let action: @MainActor () async -> Void
	@Environment(\.scenePhase) private var phase

	func body(content: Content) -> some View {
		content.task(id: phase) {
			while !Task.isCancelled, phase == .active {
				await action()
				try? await Task.sleep(for: .seconds(seconds))
			}
		}
	}
}

/// Fond des cartes, aux couleurs du thème. Uni : bien plus léger à dessiner qu'un verre flouté.
private struct Plate: ViewModifier {
	func body(content: Content) -> some View {
		let theme = Palette.shared.theme
		content
			.background(theme.card, in: RoundedRectangle(cornerRadius: theme.radius))
			.overlay { RoundedRectangle(cornerRadius: theme.radius).strokeBorder(theme.edge, lineWidth: theme.line) }
	}
}

extension View {
	func plate() -> some View { modifier(Plate()) }

	func refreshing(every seconds: Double, _ action: @escaping @MainActor () async -> Void) -> some View {
		modifier(Refreshing(seconds: seconds, action: action))
	}
}
