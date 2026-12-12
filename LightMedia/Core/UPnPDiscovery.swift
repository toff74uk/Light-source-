import Foundation
import Darwin

/// Standards-based UPnP discovery on the current Wi-Fi network. No host or port sweep.
enum UPnPDiscovery {
    static let searchTarget = "urn:schemas-upnp-org:device:MediaServer:1"
    static let contentTarget = "urn:schemas-upnp-org:service:ContentDirectory:1"
    static let searchTargets = [searchTarget, contentTarget, "ssdp:all"]
    static func ipv4(_ text: String) -> UInt32? {
        var address = in_addr()
        guard text.withCString({ inet_pton(AF_INET, $0, &address) }) == 1 else { return nil }
        return UInt32(bigEndian: address.s_addr)
    }
    static func address(_ value: UInt32) -> String {
        [24, 16, 8, 0].map { String((value >> $0) & 255) }.joined(separator: ".")
    }
    static func privateAddress(_ ip: UInt32) -> Bool {
        ip >> 24 == 10 || ip >> 20 == 0xac1 || ip >> 16 == 0xc0a8 || ip >> 16 == 0xa9fe
    }
    static func isLocalPeer(_ peer: UInt32, ip: UInt32, mask: UInt32) -> Bool {
        guard privateAddress(peer), peer != ip, mask != 0,
              (peer & mask) == (ip & mask) else { return false }
        let network = ip & mask
        return peer != network && peer != (network | ~mask)
    }
    static func location(_ data: Data, sender: UInt32) -> URL? {
        guard data.count <= 8192, let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: .newlines).filter { !$0.isEmpty }
        guard let first = lines.first, first.hasPrefix("HTTP/1.1 200 ") || first.hasPrefix("HTTP/1.0 200 ") else { return nil }
        for line in lines.dropFirst() {
            let fields = line.split(separator: ":", maxSplits: 1)
            guard fields.count == 2, fields[0].trimmingCharacters(in: .whitespaces).lowercased() == "location" else { continue }
            let value = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = UPnPClient.httpURL(value), let host = url.host,
                  privateAddress(sender), url.fragment == nil else { return nil }
            if let advertised = ipv4(host) { return advertised == sender ? url : nil }
            // Some devices advertise a local hostname instead of an IP.
            // Pin the description request to the actual SSDP sender, never arbitrary DNS.
            let normalized = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard normalized.hasSuffix(".local") || !normalized.contains("."),
                  !normalized.contains(":"), !normalized.isEmpty,
                  var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            components.host = address(sender)
            return components.url
        }
        return nil
    }

    static func unique(_ servers: [UPnPServer]) -> [UPnPServer] {
        var ids = Set<String>(), urls = Set<URL>()
        return servers.sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.descriptionURL.absoluteString < $1.descriptionURL.absoluteString : order == .orderedAscending
        }.filter { server in
            guard !ids.contains(server.id), !urls.contains(server.descriptionURL) else { return false }
            ids.insert(server.id); urls.insert(server.descriptionURL); return true
        }
    }

    private static func wifi() throws -> (UInt32, UInt32) {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let head = interfaces else {
            throw LibraryError("Could not read the Wi-Fi network. Connect to Wi-Fi and try again.")
        }
        defer { freeifaddrs(head) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = head
        while let current = pointer {
            let iface = current.pointee
            pointer = iface.ifa_next
            guard String(cString: iface.ifa_name) == "en0",
                  let addr = iface.ifa_addr, let netmask = iface.ifa_netmask,
                  addr.pointee.sa_family == UInt8(AF_INET),
                  (iface.ifa_flags & UInt32(IFF_UP)) != 0 else { continue }
            let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let mask = netmask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            if privateAddress(ip), mask != 0 { return (ip, mask) }
        }
        throw LibraryError("Connect to your home Wi-Fi to find media servers. You can also enter the server address manually.")
    }

    private static func socketAddress(_ ip: UInt32, port: UInt16) -> sockaddr_in {
        var result = sockaddr_in()
        result.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        result.sin_family = sa_family_t(AF_INET)
        result.sin_port = port.bigEndian
        result.sin_addr = in_addr(s_addr: ip.bigEndian)
        return result
    }

    static func searchPacket(target: String) -> Data {
        Data("M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 2\r\nST: \(target)\r\nUSER-AGENT: iOS/15 UPnP/1.1 LightMedia/3.15\r\n\r\n".utf8)
    }

    #if LIGHTMEDIA_MULTICAST
    private static func ssdp(ip: UInt32, mask: UInt32) throws -> [URL] {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw LibraryError("Could not open the local network.") }
        defer { Darwin.close(fd) }
        var local = socketAddress(ip, port: 0)
        let bound = withUnsafePointer(to: &local) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
            throw LibraryError("Could not start Wi-Fi discovery. Check Local Network access.")
        }
        var iface = in_addr(s_addr: ip.bigEndian)
        var ttl: UInt8 = 1
        guard setsockopt(fd, IPPROTO_IP, IP_MULTICAST_IF, &iface, socklen_t(MemoryLayout<in_addr>.size)) == 0,
              setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<UInt8>.size)) == 0 else {
            throw LibraryError("Could not configure Wi-Fi multicast discovery.")
        }
        var locations = Set<URL>()
        func sendSearches() throws {
            var remote = socketAddress(0xeffffffa, port: 1900)
            for target in searchTargets {
                try Task.checkCancellation()
                let data = searchPacket(target: target)
                let sent = data.withUnsafeBytes { bytes in
                    withUnsafePointer(to: &remote) { p in
                        p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            Darwin.sendto(fd, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
                guard sent == data.count else {
                    if errno == EACCES || errno == EPERM {
                        throw LibraryError("Local Network access is blocked. Allow Light Media in iPhone Settings → Privacy & Security → Local Network, then search again.")
                    }
                    throw LibraryError("Could not send a UPnP discovery request. Check Wi-Fi and try again.")
                }
            }
        }
        func receive(seconds: Double) throws {
            let end = DispatchTime.now().uptimeNanoseconds + UInt64(seconds * 1_000_000_000)
            var buffer = [UInt8](repeating: 0, count: 8192)
            while DispatchTime.now().uptimeNanoseconds < end && locations.count < 96 {
                try Task.checkCancellation()
                var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                guard Darwin.poll(&descriptor, 1, 100) > 0, (descriptor.revents & Int16(POLLIN)) != 0 else { continue }
                var sender = sockaddr_in()
                var length = socklen_t(MemoryLayout<sockaddr_in>.size)
                let count = buffer.withUnsafeMutableBytes { bytes in
                    withUnsafeMutablePointer(to: &sender) { p in
                        p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            Darwin.recvfrom(fd, bytes.baseAddress, bytes.count, 0, $0, &length)
                        }
                    }
                }
                let source = UInt32(bigEndian: sender.sin_addr.s_addr)
                if count > 0, isLocalPeer(source, ip: ip, mask: mask),
                   let url = location(Data(buffer.prefix(count)), sender: source) {
                    locations.insert(url)
                }
            }
        }
        // Repeat the standard multicast request to tolerate packet loss and
        // give the first Local Network permission prompt a chance to complete.
        try sendSearches()
        try receive(seconds: 2.5)
        try sendSearches()
        try receive(seconds: 2.5)
        return Array(locations)
    }
    #endif

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static func descriptions(_ urls: [URL]) async -> [UPnPServer] {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.8
        config.timeoutIntervalForResource = 2.2
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        return await withTaskGroup(of: UPnPServer?.self) { group in
            var iterator = urls.makeIterator()
            var found: [UPnPServer] = []
            func add(_ url: URL) {
                group.addTask {
                    guard !Task.isCancelled else { return nil }
                    do {
                        let (data, response) = try await session.data(from: url)
                        guard (response as? HTTPURLResponse)?.statusCode == 200,
                              let server = try? UPnPClient.parseServer(data, descriptionURL: url),
                              server.controlURL.host == url.host else { return nil }
                        return server
                    } catch { return nil }
                }
            }
            for _ in 0..<24 { if let url = iterator.next() { add(url) } }
            while let result = await group.next() {
                if let server = result { found.append(server) }
                if Task.isCancelled { group.cancelAll(); break }
                if let url = iterator.next() { add(url) }
            }
            return found
        }
    }

    static func discover() async throws -> [UPnPServer] {
        #if LIGHTMEDIA_MULTICAST
        let (ip, mask) = try wifi()
        let worker = Task.detached(priority: .userInitiated) { try ssdp(ip: ip, mask: mask) }
        let urls = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
        try Task.checkCancellation()
        let found = await descriptions(urls)
        try Task.checkCancellation()
        return unique(found)
        #else
        throw LibraryError("Automatic UPnP discovery is not enabled in this build. Add a server manually; multicast discovery requires Apple approval.")
        #endif
    }
}
