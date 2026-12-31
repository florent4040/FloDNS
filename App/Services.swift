import SwiftUI

/// Services à bloquer en un geste. Domaines : listes publiques HostlistsRegistry (AdGuard) et v2fly, décembre 2026.
struct Service: Identifiable {
	let id: String
	let name: String
	let symbol: String
	let domains: [String]
	/// Vrai si les adresses de ces noms peuvent être bloquées aussi, sans gêner d'autres sites.
	var learn = false
	/// Réseaux qui n'appartiennent qu'à ce service.
	var nets: [String] = []
	var seeds: [String] = []

	/// Réseaux annoncés par chaque entreprise (liste publique ipverse, décembre 2026).
	private static let byteDance = [
		"71.18.0.0/16", "101.45.0.0/16", "103.136.220.0/23", "103.136.223.0/24", "130.44.212.0/24", "130.44.214.0/23",
		"139.177.225.0/24", "139.177.227.0/24", "139.177.233.0/24", "139.177.235.0/24", "139.177.238.0/24", "139.177.240.0/21",
		"139.177.248.0/24", "147.160.176.0/24", "147.160.182.0/24", "147.160.184.0/24", "147.160.190.0/24", "199.103.24.0/23",
		"202.52.240.0/21", "2605:340::/32", "2404:9dc0::/32",
	]
	static let meta = [
		"31.13.24.0/21", "31.13.64.0/18", "45.64.40.0/22", "57.141.0.0/24", "57.141.2.0/23", "57.141.4.0/23", "57.141.6.0/24",
		"57.141.8.0/24", "57.141.10.0/24", "57.141.12.0/23", "57.141.14.0/24", "57.141.16.0/22", "57.141.20.0/24",
		"57.141.22.0/24", "57.141.24.0/24", "57.144.0.0/14", "66.220.144.0/20", "69.63.176.0/20", "69.171.224.0/19",
		"74.119.76.0/22", "102.132.96.0/20", "103.4.96.0/22", "129.134.0.0/17", "157.240.0.0/17", "157.240.192.0/18",
		"163.70.128.0/17", "163.77.132.0/23", "163.77.136.0/23", "163.77.160.0/20", "173.252.64.0/18", "179.60.192.0/22",
		"185.60.216.0/22", "185.89.216.0/22", "204.15.20.0/22", "2620:0:1c00::/40", "2a03:2880::/32",
	]
	private static let xCorp = [
		"64.63.0.0/18", "103.252.112.0/22", "104.244.42.0/24", "104.244.44.0/22", "188.64.224.0/21", "192.133.76.0/22",
		"199.16.156.0/22", "199.59.148.0/22", "199.96.56.0/23", "202.160.128.0/22", "2400:6680:f000::/36", "2606:1f80:f000::/36",
		"2a04:9d40:f000::/36",
	]
	private static let netflix = [
		"23.246.0.0/18", "37.77.184.0/21", "45.57.0.0/17", "64.120.128.0/17", "66.197.128.0/17", "69.53.224.0/19",
		"108.175.32.0/20", "185.2.220.0/22", "185.9.188.0/22", "192.173.64.0/18", "198.38.96.0/19", "198.45.48.0/20",
		"207.45.72.0/22", "208.75.76.0/22", "2607:fb10::/32", "2620:10c:7000::/44", "2a00:86c0::/32", "2a03:5640:1000::/36",
		"2a03:5640:2000::/35", "2a03:5640:4000::/34", "2a03:5640:8000::/33",
	]
	private static let robloxCorp = [
		"103.140.28.0/23", "128.116.0.0/17", "141.193.3.0/24", "205.201.62.0/24", "2620:2b:e000::/48", "2620:135:6000::/40",
	]
	private static let whatsApp = [
		"g.whatsapp.net", "mmg.whatsapp.net", "web.whatsapp.com", "static.whatsapp.net", "pps.whatsapp.net", "v.whatsapp.net",
	]

	var usesMeta: Bool { ["instagram", "facebook"].contains(id) }

	func engine(strictMeta: Bool) -> EngineConfig.Service {
		let strict = strictMeta && usesMeta
		return EngineConfig.Service(
			name: "Service : \(name)", domains: domains, learn: learn, nets: strict ? Self.meta : nets, seeds: seeds,
			spare: strict ? Self.whatsApp : [])
	}

	static let all: [Service] = [
		Service(id: "tiktok", name: "TikTok", symbol: "music.note", domains: [
			"tiktok.com", "tiktokv.com", "tiktokv.eu", "tiktokcdn.com", "tiktokcdn-eu.com", "tiktokcdn-us.com", "tiktokrow-cdn.com",
			"ttlivecdn.com", "byteoversea.com", "ibyteimg.com", "ttwstatic.com", "musical.ly", "muscdn.com", "ibytedtos.com",
			"bytedapm.com", "isnssdk.com", "sgsnssdk.com", "bytefcdn-oversea.com", "tik-tokapi.com", "tiktok-minis.com",
			"tiktok-row.net", "tiktokd.net", "tiktokd.org", "tiktokeu-cdn.com", "tiktokglobalshopv.com", "tiktokshop.com",
			"tiktokstaticb.com", "tiktokv.us", "tiktokvapp.com", "tiktokw.eu", "tiktokw.us", "ttcdn-us.com", "ttoverseaus.net",
			"tiktokcdn.com.akamaized.net", "tiktokcdn.com.edgesuite.net", "tiktokv.com.edgekey.net", "tiktokv.com.edgesuite.net",
			"p16-tiktok*.akamaized.net", "bytedance.map.fastly.net"],
			learn: true, nets: byteDance,
			seeds: ["www.tiktok.com", "vm.tiktok.com", "v16-webapp-prime.tiktok.com", "p16-sign-sg.tiktokcdn.com"]),
		Service(id: "instagram", name: "Instagram", symbol: "camera.fill", domains: [
			"instagram.com", "cdninstagram.com", "ig.me", "igcdn.com", "igsonar.com", "igtv.com", "instagram.*.fbcdn.net"],
			learn: true,
			seeds: [
				"www.instagram.com", "i.instagram.com", "graph.instagram.com", "gateway.instagram.com", "edge-chat.instagram.com",
				"static.cdninstagram.com", "scontent.cdninstagram.com"]),
		Service(id: "facebook", name: "Facebook et Messenger", symbol: "person.2.fill", domains: [
			"facebook.com", "facebook.net", "fbcdn.net", "fbsbx.com", "fb.com", "fb.me", "messenger.com", "m.me"],
			learn: true, seeds: ["www.facebook.com", "graph.facebook.com", "static.xx.fbcdn.net", "scontent.xx.fbcdn.net", "www.messenger.com"]),
		Service(id: "youtube", name: "YouTube", symbol: "play.rectangle.fill", domains: [
			"youtube.com", "youtube.fr", "youtu.be", "googlevideo.com", "ytimg.com", "youtube-nocookie.com", "youtubekids.com",
			"youtubei.googleapis.com", "youtube.googleapis.com", "youtube-ui.l.google.com", "wide-youtube.l.google.com"]),
		Service(id: "snapchat", name: "Snapchat", symbol: "message.fill", domains: [
			"snapchat.com", "sc-cdn.net", "snap-dev.net", "snapkit.co", "snapads.com", "sc-gw.com"]),
		Service(id: "x", name: "X (Twitter)", symbol: "at", domains: ["x.com", "twitter.com", "twimg.com", "t.co", "twttr.com"], nets: xCorp),
		Service(id: "reddit", name: "Reddit", symbol: "bubble.left.and.bubble.right.fill", domains: [
			"reddit.com", "redd.it", "redditstatic.com", "redditmedia.com"]),
		Service(id: "discord", name: "Discord", symbol: "headphones", domains: [
			"discord.com", "discord.gg", "discord.media", "discordapp.com", "discordapp.net", "discordcdn.com"]),
		Service(id: "twitch", name: "Twitch", symbol: "video.fill", domains: [
			"twitch.tv", "ttvnw.net", "jtvnw.net", "twitchcdn.net", "twitchsvc.net", "ext-twitch.tv"]),
		Service(id: "pinterest", name: "Pinterest", symbol: "pin.fill", domains: ["pinterest.com", "pinterest.fr", "pinimg.com", "pin.it"]),
		Service(id: "roblox", name: "Roblox", symbol: "gamecontroller.fill", domains: ["roblox.com", "rbxcdn.com", "rbx.com", "rbxinfra.com"], nets: robloxCorp),
		Service(id: "netflix", name: "Netflix", symbol: "tv.fill", domains: [
			"netflix.com", "netflix.net", "nflxvideo.net", "nflximg.net", "nflximg.com", "nflxext.com", "nflxso.net"], nets: netflix),
		Service(id: "disney", name: "Disney+", symbol: "sparkles.tv.fill", domains: [
			"disneyplus.com", "disney-plus.net", "bamgrid.com", "media.dssott.com"]),
		Service(id: "prime", name: "Prime Video", symbol: "play.tv.fill", domains: [
			"primevideo.com", "amazonvideo.com", "aiv-delivery.net", "atv-ps.amazon.com", "atv-ps-eu.amazon.com", "atv-ext-eu.amazon.com"]),
		Service(id: "chatgpt", name: "ChatGPT", symbol: "ellipsis.bubble.fill", domains: [
			"chatgpt.com", "openai.com", "oaistatic.com", "oaiusercontent.com"]),
	]

	static func engine(_ ids: [String], strictMeta: Bool) -> [EngineConfig.Service] {
		all.filter { ids.contains($0.id) }.map { $0.engine(strictMeta: strictMeta) }
	}
}

struct ServiceRows: View {
	@Binding var selected: [String]

	var body: some View {
		ForEach(Service.all) { service in
			Toggle(isOn: chosen(service.id)) {
				Described(title: service.name, symbol: service.symbol, color: selected.contains(service.id) ? .relay : .flo)
			}
		}
	}

	private func chosen(_ id: String) -> Binding<Bool> {
		Binding(
			get: { selected.contains(id) },
			set: { on in
				selected.removeAll { $0 == id }
				if on { selected.append(id) }
			})
	}
}

struct ServicesView: View {
	@Environment(Store.self) private var store

	private var usesMeta: Bool {
		let ids = store.settings.services + store.settings.schedules.flatMap { $0.services ?? [] }
		return Service.all.contains { $0.usesMeta && ids.contains($0.id) }
	}

	var body: some View {
		@Bindable var store = store
		GlassList {
			if usesMeta {
				Section {
					Toggle(isOn: $store.settings.strictMeta) {
						Described(title: "Bloquer tout le réseau de Meta", detail: "Si Instagram ou Facebook passe encore", symbol: "network.slash", color: .relay)
					}
				} footer: {
					Text("Facebook, Messenger et Threads seront coupés aussi. Les messages WhatsApp restent autorisés, mais ses appels peuvent échouer.")
				}
			}
			Section {
				ServiceRows(selected: $store.settings.services)
			} footer: {
				Text("Bloqués en permanence. Pour bloquer à certaines heures seulement, passer par Horaires. TikTok, Instagram, Facebook, X, Netflix et Roblox sont bloqués par leurs noms et leurs adresses, les autres par leurs noms.")
			}
		}
		.navigationTitle("Services bloqués")
		.navigationBarTitleDisplayMode(.inline)
	}
}
