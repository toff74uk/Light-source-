import Foundation
import Network

enum BonjourKind: String, CaseIterable {
    case smb, ftp, upnp
    var serviceType: String { "_\(rawValue)._tcp" }
    var title: String {
        switch self {
        case .smb: return "SMB"
        case .ftp: return "FTP"
        case .upnp: return "UPnP"
        }
    }
    var scheme: String { self == .upnp ? "http" : rawValue }
    var defaultPort: Int {
        switch self {
        case .smb: return 445
        case .ftp: return 21
        case .upnp: return 80
        }
    }
}

struct BonjourServer: Equatable {
    let name: String
    let kind: BonjourKind
    let host: String
    let port: Int

    // Only resolved local DNS-SD hosts are accepted; never trust TXT credentials.
    init?(name: String, kind: BonjourKind, host: String, port: Int) {
        let normalized = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard normalized.hasSuffix(".local"), normalized.count > 6,
              (1...65535).contains(port),
              normalized.unicodeScalars.allSatisfy({
                  CharacterSet.alphanumerics.contains($0) || "-.".unicodeScalars.contains($0)
              }) else { return nil }
        self.name = String(name.prefix(120))
        self.kind = kind
        self.host = normalized
        self.port = port
    }

    var rootURL: URL? {
        var parts = URLComponents()
        parts.scheme = kind.scheme
        parts.host = host
        parts.port = port
        parts.path = "/"
        return parts.url
    }

    var identity: String { "\(kind.rawValue)|\(host)|\(port)" }

    /// A user-selected file on the discovered service, never a credential-bearing
    /// URL, external host, directory, or arbitrary protocol.
    func mediaURL(_ text: String) -> URL? {
        guard kind != .upnp,
              let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == kind.scheme,
              parts.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) == host,
              (parts.port ?? kind.defaultPort) == port,
              parts.user == nil, parts.password == nil, parts.fragment == nil, parts.query == nil,
              !parts.path.isEmpty, parts.path != "/", !parts.path.hasSuffix("/"),
              !parts.path.split(separator: "/").contains(".."),
              let url = parts.url else { return nil }
        return url
    }
}

struct BonjourScanResult {
    let servers: [BonjourServer]
    let message: String?
}

/// Network.framework browses only explicitly declared Bonjour service types.
/// NetService resolves the selected advertisements using the system DNS-SD
/// resolver, without sending probes to individual IP addresses.
private final class BonjourScanSession: NSObject, NetServiceDelegate {
    private var browsers: [NWBrowser] = []
    private var services: [String: NetService] = [:]
    private var kinds: [String: BonjourKind] = [:]
    private var found: [String: BonjourServer] = [:]
    private var denied = Set<BonjourKind>()
    private var failed = Set<BonjourKind>()
    private var active = false

    func start() {
        active = true
        for kind in BonjourKind.allCases {
            let parameters = NWParameters.tcp
            parameters.requiredInterfaceType = .wifi
            let browser = NWBrowser(for: .bonjour(type: kind.serviceType, domain: "local."), using: parameters)
            browser.stateUpdateHandler = { [weak self] state in
                guard let self = self, self.active else { return }
                switch state {
                case .ready:
                    self.denied.remove(kind)
                    self.failed.remove(kind)
                case .waiting(let error), .failed(let error):
                    if case .dns(let code) = error, code == -65570 {
                        self.denied.insert(kind)
                    } else {
                        self.failed.insert(kind)
                    }
                default: break
                }
            }
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                guard let self = self, self.active else { return }
                self.update(results, kind: kind)
            }
            browsers.append(browser)
            browser.start(queue: .main)
        }
    }

    private func update(_ results: Set<NWBrowser.Result>, kind: BonjourKind) {
        var seen = Set<String>()
        for result in results {
            guard case let .service(name, type, domain, _) = result.endpoint,
                  domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) == "local" else { continue }
            let key = "\(kind.rawValue)|\(name)|\(type)|\(domain)"
            seen.insert(key)
            guard services[key] == nil, services.count < 96 else { continue }
            let service = NetService(domain: domain, type: type.hasSuffix(".") ? type : type + ".", name: name)
            services[key] = service
            kinds[key] = kind
            service.delegate = self
            service.schedule(in: .main, forMode: .common)
            service.resolve(withTimeout: 3)
        }
        // Disappearing services should not remain in the current scan.
        for key in Array(services.keys) where kinds[key] == kind && !seen.contains(key) {
            if let service = services.removeValue(forKey: key) {
                service.delegate = nil
                service.stop()
                service.remove(from: .main, forMode: .common)
            }
            kinds.removeValue(forKey: key)
            found.removeValue(forKey: key)
        }
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard active, let key = services.first(where: { $0.value === sender })?.key,
              let kind = kinds[key], let host = sender.hostName,
              let server = BonjourServer(name: sender.name, kind: kind, host: host, port: sender.port) else { return }
        found[key] = server
    }

    func result() -> BonjourScanResult {
        var identities = Set<String>()
        let sorted = found.values.sorted {
            if $0.name == $1.name { return $0.identity < $1.identity }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }.filter { identities.insert($0.identity).inserted }
        let message: String?
        if !denied.isEmpty {
            message = "Allow Light Media in iPhone Settings → Privacy & Security → Local Network, then rescan."
        } else if failed.count == BonjourKind.allCases.count {
            message = "Bonjour is unavailable. Check Wi-Fi and rescan."
        } else { message = nil }
        return BonjourScanResult(servers: sorted, message: message)
    }

    func stop() {
        active = false
        for browser in browsers {
            browser.stateUpdateHandler = nil
            browser.browseResultsChangedHandler = nil
            browser.cancel()
        }
        browsers.removeAll()
        for service in services.values {
            service.delegate = nil
            service.stop()
            service.remove(from: .main, forMode: .common)
        }
        services.removeAll()
        kinds.removeAll()
        found.removeAll()
    }
}

enum BonjourDiscovery {
    @MainActor static func discover() async throws -> BonjourScanResult {
        let session = BonjourScanSession()
        session.start()
        defer { session.stop() }
        try await Task.sleep(nanoseconds: 6_000_000_000)
        try Task.checkCancellation()
        return session.result()
    }
}

struct NetworkScanResult {
    let upnp: [UPnPServer]
    let bonjour: [BonjourServer]
    let message: String
}

enum NetworkDiscovery {
    private static func scanUPnP() async -> ([UPnPServer], String?) {
        do { return (try await UPnPDiscovery.discover(), nil) }
        catch { return ([], error.localizedDescription) }
    }

    @MainActor static func discover() async throws -> NetworkScanResult {
        async let multicast = scanUPnP()
        async let advertised = BonjourDiscovery.discover()
        let (upnp, upnpError) = await multicast
        let result = try await advertised
        try Task.checkCancellation()
        // A verified DLNA server takes precedence over its matching Bonjour
        // advertisement; SMB and FTP remain separate protocols.
        let services = result.servers.filter { candidate in
            candidate.kind != .upnp || !upnp.contains {
                $0.descriptionURL.host?.lowercased() == candidate.host &&
                ($0.descriptionURL.port ?? 80) == candidate.port
            }
        }
        let count = upnp.count + services.count
        var message = count == 0 ? "No servers found. Check Wi-Fi and enable media or file sharing."
            : "\(count) network service\(count == 1 ? "" : "s") found · tap a server."
        if let error = result.message { message = error }
        #if LIGHTMEDIA_MULTICAST
        if count == 0, let error = upnpError, result.message == nil { message = error }
        #else
        if result.message == nil { message += " · UPnP multicast pending Apple approval." }
        #endif
        return NetworkScanResult(upnp: upnp, bonjour: services, message: message)
    }
}
