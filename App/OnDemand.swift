import NetworkExtension

extension Rule {
	private func fill(_ rule: NEOnDemandRule) -> NEOnDemandRule {
		switch interface {
		case .any: rule.interfaceTypeMatch = .any
		case .wifi: rule.interfaceTypeMatch = .wiFi
		case .cellular: rule.interfaceTypeMatch = .cellular
		}
		if interface != .cellular, !ssids.isEmpty { rule.ssidMatch = ssids }
		if !searchDomains.isEmpty { rule.dnsSearchDomainMatch = searchDomains }
		if !dnsServers.isEmpty { rule.dnsServerAddressMatch = dnsServers }
		if let url = URL(string: probeURL), url.host != nil { rule.probeURL = url }
		return rule
	}

	/// Dans le tunnel, les domaines exclus sont gérés par le moteur.
	var tunnelRule: NEOnDemandRule {
		fill(action == .skip ? NEOnDemandRuleDisconnect() : NEOnDemandRuleConnect())
	}

	var nativeRule: NEOnDemandRule {
		guard action == .except, !excluded.isEmpty else { return tunnelRule }
		let rule = NEOnDemandRuleEvaluateConnection()
		rule.connectionRules = [NEEvaluateConnectionRule(matchDomains: excluded, andAction: .neverConnect)]
		return fill(rule)
	}
}

extension AppSettings {
	private var fallbackRule: NEOnDemandRule {
		let rule: NEOnDemandRule = applyByDefault ? NEOnDemandRuleConnect() : NEOnDemandRuleDisconnect()
		rule.interfaceTypeMatch = .any
		return rule
	}

	var tunnelRules: [NEOnDemandRule] { rules.map(\.tunnelRule) + [fallbackRule] }
	var nativeRules: [NEOnDemandRule] { rules.map(\.nativeRule) + [fallbackRule] }

	/// Met le DNS natif en sommeil sans perdre son activation dans Réglages.
	static var pausedRules: [NEOnDemandRule] {
		let rule = NEOnDemandRuleDisconnect()
		rule.interfaceTypeMatch = .any
		return [rule]
	}
}

extension Server {
	var nativeSettings: NEDNSSettings? {
		if proto.usesURL {
			let settings = NEDNSOverHTTPSSettings(servers: usableIPs)
			settings.serverURL = URL(string: url)
			return settings
		}
		if proto == .dot {
			let settings = NEDNSOverTLSSettings(servers: usableIPs)
			settings.serverName = host
			return settings
		}
		return nil
	}
}
