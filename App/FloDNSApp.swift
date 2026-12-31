import SwiftUI

@main
struct FloDNSApp: App {
	@State private var store = Store.shared

	init() { Palette.shared.use(Store.shared.settings) }

	var body: some Scene {
		WindowGroup {
			RootView()
				.environment(store)
				.task { await store.observe() }
		}
		.backgroundTask(.appRefresh(Store.resumeTask)) {
			await Store.shared.ready()
			await Store.shared.scheduleResume()
			await Store.shared.resume()
		}
	}
}

struct RootView: View {
	@Environment(Store.self) private var store
	@Environment(\.scenePhase) private var phase

	var body: some View {
		TabView {
			Tab("État", systemImage: "waveform.path.ecg") { StatusView() }
			Tab("Serveurs", systemImage: "server.rack") { ServersView() }
			Tab("Règles", systemImage: "arrow.triangle.branch") { RulesView() }
			Tab("Filtres", systemImage: "line.3.horizontal.decrease.circle") { Locked { FiltersView() } }
			Tab("Journal", systemImage: "list.bullet") { Locked { JournalView() } }
		}
		.tabBarMinimizeBehavior(.onScrollDown)
		.preferredColorScheme(Palette.shared.theme.light ? .light : .dark)
		.tint(Color.flo)
		.fontDesign(Palette.shared.theme.design)
		.overlay {
			// iOS photographie l'écran pour le sélecteur d'applis.
			if store.settings.hideScreen, phase != .active {
				ZStack {
					Backdrop()
					Image(systemName: "lock.shield.fill").font(.system(size: 64)).foregroundStyle(Color.flo)
				}
			}
		}
		.onChange(of: store.settings) {
			Palette.shared.use(store.settings)
			store.settingsChanged()
		}
		.onChange(of: phase) {
			if phase == .active { Palette.shared.use(store.settings) }
			if phase == .background {
				store.relock()
				store.scheduleResume()
			}
		}
		.task(id: phase) {
			if phase == .active { await store.poll() }
		}
	}
}
