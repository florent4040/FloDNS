import Network
import NetworkExtension
import UserNotifications

private let output: flo_output = { data, length in
	guard let data else { return }
	let packet = Data(bytes: data, count: Int(length))
	let family = data.pointee >> 4 == 6 ? AF_INET6 : AF_INET
	PacketTunnelProvider.current?.packetFlow.writePackets([packet], withProtocols: [NSNumber(value: family)])
}

private let wall: flo_wall = { routes in
	PacketTunnelProvider.current?.apply(Data(String(cString: routes).utf8))
}

/// Adresses à refuser : adresse et masque en IPv4, adresse et longueur en IPv6.
private struct Routes: Decodable {
	var v4: [[String]] = []
	var v6: [[String]] = []
}

private let notice: flo_notice = { title, body in
	let content = UNMutableNotificationContent()
	content.title = String(cString: title)
	content.body = String(cString: body)
	UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "incident", content: content, trigger: nil))
}

final class PacketTunnelProvider: NEPacketTunnelProvider {
	static weak var current: PacketTunnelProvider?

	private let monitor = NWPathMonitor()
	private var interface = "none"
	private var route = ""
	private var full = false

	override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
		guard
			let proto = protocolConfiguration as? NETunnelProviderProtocol,
			let text = proto.providerConfiguration?["config"] as? String,
			var config = EngineConfig.decode(text)
		else {
			completionHandler(Self.failure("Configuration absente. Ouvrir FloDNS et réactiver la protection."))
			return
		}
		config.localize(folder: "moteur")
		guard let json = try? JSONEncoder().encode(config) else {
			completionHandler(Self.failure("Configuration illisible."))
			return
		}
		if let message = Engine.start(String(decoding: json, as: UTF8.self)) {
			completionHandler(Self.failure(message))
			return
		}

		FloNotice(notice)

		full = config.full
		let routes = try? JSONDecoder().decode(Routes.self, from: Engine.command(Data(#"{"cmd":"routes"}"#.utf8)))
		Self.current = self
		setTunnelNetworkSettings(network(routes ?? Routes())) { [weak self] error in
			if error == nil {
				FloWall(wall)
				self?.readPackets()
				self?.watchNetwork()
			}
			completionHandler(error)
		}
	}

	/// Sans coupe-circuit, seuls le serveur DNS local et les adresses à refuser passent par le tunnel.
	private func network(_ routes: Routes) -> NEPacketTunnelNetworkSettings {
		let ipv4 = NEIPv4Settings(addresses: ["198.18.0.1"], subnetMasks: ["255.255.255.255"])
		var routes4 = [NEIPv4Route(destinationAddress: "198.18.0.2", subnetMask: "255.255.255.255")]
		for route in routes.v4 { routes4.append(NEIPv4Route(destinationAddress: route[0], subnetMask: route[1])) }
		ipv4.includedRoutes = full ? [NEIPv4Route.default()] : routes4
		let dns = NEDNSSettings(servers: ["198.18.0.2"])
		dns.matchDomains = [""]
		dns.allowFailover = false
		let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
		settings.ipv4Settings = ipv4
		if full || !routes.v6.isEmpty {
			let ipv6 = NEIPv6Settings(addresses: ["fd00:f10::1"], networkPrefixLengths: [128])
			var routes6: [NEIPv6Route] = []
			for route in routes.v6 {
				routes6.append(NEIPv6Route(destinationAddress: route[0], networkPrefixLength: NSNumber(value: Int(route[1]) ?? 128)))
			}
			ipv6.includedRoutes = full ? [NEIPv6Route.default()] : routes6
			settings.ipv6Settings = ipv6
		}
		settings.dnsSettings = dns
		settings.mtu = NSNumber(value: 4200)
		return settings
	}

	fileprivate func apply(_ json: Data) {
		guard !full, let routes = try? JSONDecoder().decode(Routes.self, from: json) else { return }
		setTunnelNetworkSettings(network(routes)) { _ in }
	}

	override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
		monitor.cancel()
		FloStop()
		completionHandler()
	}

	override func wake() {
		reportNetwork(moved: true)
	}

	private func readPackets() {
		packetFlow.readPackets { [weak self] packets, _ in
			for packet in packets where !packet.isEmpty {
				packet.withUnsafeBytes { buffer in
					if let base = buffer.bindMemory(to: UInt8.self).baseAddress {
						FloPacket(base, Int32(packet.count), output)
					}
				}
			}
			self?.readPackets()
		}
	}

	private func watchNetwork() {
		monitor.pathUpdateHandler = { [weak self] path in
			guard let self else { return }
			if path.status != .satisfied {
				self.interface = "none"
			} else if path.usesInterfaceType(.wifi) {
				self.interface = "wifi"
			} else if path.usesInterfaceType(.cellular) {
				self.interface = "cellular"
			} else {
				self.interface = "other"
			}
			// iOS signale aussi des détails sans importance : les connexions ne sont rouvertes que si la route change.
			let names = path.availableInterfaces.map(\.name).filter { !$0.hasPrefix("utun") }
			let route = "\(path.status) \(names) \(path.gateways)"
			let moved = route != self.route
			self.route = route
			self.reportNetwork(moved: moved)
		}
		monitor.start(queue: DispatchQueue(label: "flodns.network"))
	}

	private func reportNetwork(moved: Bool) {
		let interface = self.interface
		guard interface == "wifi" else {
			Self.send(interface: interface, ssid: "", moved: moved)
			return
		}
		NEHotspotNetwork.fetchCurrent { network in
			Self.send(interface: interface, ssid: network?.ssid ?? "", moved: moved)
		}
	}

	private struct Report: Encodable {
		var cmd = "network"
		var iface: String
		var ssid: String
		var moved: Bool
	}

	private static func send(interface: String, ssid: String, moved: Bool) {
		let command = Report(iface: interface, ssid: ssid, moved: moved)
		if let json = try? JSONEncoder().encode(command) {
			_ = Engine.command(json)
		}
	}

	private static func failure(_ message: String) -> NSError {
		NSError(domain: "FloDNS", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
	}
}
