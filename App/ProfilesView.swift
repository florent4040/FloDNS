import SwiftUI

/// Profils : chacun a ses serveurs, leur ordre, et ses réglages de bascule et de confidentialité.
struct ProfilesView: View {
	@Environment(Store.self) private var store
	@State private var renaming: String?
	@State private var name = ""

	var body: some View {
		GlassList {
			Section {
				ForEach(store.settings.profiles) { profile in
					row(profile)
						.swipeActions(edge: .leading) {
							Button("Dupliquer", systemImage: "plus.square.on.square") { store.settings.duplicateProfile(profile.id) }
								.tint(Color.flo)
						}
						.swipeActions(edge: .trailing) {
							if store.settings.profiles.count > 1 {
								Button("Supprimer", systemImage: "trash", role: .destructive) { store.settings.deleteProfile(profile.id) }
							}
							Button("Renommer", systemImage: "pencil") { rename(profile) }
						}
				}
				Button("Nouveau profil") { store.settings.duplicateProfile(store.settings.profileID) }
			} footer: {
				Text("Un profil garde ses serveurs, leur ordre, la bascule et la confidentialité. Les règles et les filtres sont communs. Un nouveau profil part d'une copie du profil actif. Balayer une ligne pour dupliquer, renommer ou supprimer.")
			}
		}
		.navigationTitle("Profils")
		.navigationBarTitleDisplayMode(.inline)
		.alert("Nom du profil", isPresented: isRenaming) {
			TextField("Nom", text: $name)
			Button("Enregistrer") {
				if let id = renaming { store.settings.renameProfile(id, to: name) }
				renaming = nil
			}
			Button("Annuler", role: .cancel) { renaming = nil }
		}
	}

	private var isRenaming: Binding<Bool> {
		Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
	}

	private func rename(_ profile: Profile) {
		name = profile.name
		renaming = profile.id
	}

	private func row(_ profile: Profile) -> some View {
		let active = profile.id == store.settings.profileID
		let servers = active ? store.settings.servers : profile.servers
		let names = servers.filter(\.enabled).map(\.name).joined(separator: ", ")
		return Button {
			store.settings.switchProfile(to: profile.id)
		} label: {
			HStack {
				Described(
					title: profile.name, detail: names.isEmpty ? "Aucun serveur actif" : names,
					symbol: active ? "checkmark" : "person.crop.rectangle.stack")
				Spacer(minLength: 0)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityAddTraits(active ? .isSelected : [])
	}
}

/// Choix rapide du profil. Absent avec un seul profil.
struct ProfileMenu: View {
	@Environment(Store.self) private var store

	var body: some View {
		if store.settings.profiles.count > 1 {
			HStack {
				Described(title: "Profil", symbol: "person.crop.rectangle.stack")
				Spacer()
				Menu(store.settings.profileName) {
					ForEach(store.settings.profiles) { profile in
						Button(profile.name) { store.settings.switchProfile(to: profile.id) }
					}
				}
			}
		}
	}
}
