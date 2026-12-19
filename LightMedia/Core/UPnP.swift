import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(FoundationXML)
import FoundationXML
#endif

struct LibraryError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct UPnPServer: Codable, Equatable {
    let id: String
    var name: String
    let descriptionURL: URL
    let controlURL: URL
    let serviceType: String

    // Optional so existing saved servers decode without a migration. Shortcuts
    // share the server's atomic write and disappear when it is removed.
    var folders: [UPnPFolder]? = nil

    static func connect(_ candidate: UPnPServer, replacing old: UPnPServer? = nil,
                        in servers: inout [UPnPServer]) {
        var updated = candidate
        // Reuse paths for a known UDN after an address change, never for a
        // different device which happens to inherit the previous IP address.
        updated.folders = servers.first { $0.id == candidate.id }?.folders
        servers.removeAll {
            $0.id == candidate.id || $0.id == old?.id || $0.descriptionURL == candidate.descriptionURL
        }
        servers.append(updated)
    }

    func saved(for type: LibraryMediaType) -> [UPnPFolder] {
        (folders ?? []).filter { $0.type == type }
    }
}

enum LibraryMediaType: String, Codable { case music, videos }

/// An opaque ContentDirectory object ID opens a folder directly. Ancestors
/// support Back without repeating each network request on launch.
struct UPnPFolder: Codable, Equatable {
    struct Step: Codable, Equatable {
        let id: String
        let name: String
    }
    let type: LibraryMediaType
    let trail: [Step] // below the root, so server renames show up everywhere
    var isStart = false
    var id: String { trail.last?.id ?? "0" }

    func path(on server: UPnPServer) -> [Step] {
        [Step(id: "0", name: server.name)] + trail
    }

    func update(serverID: String, in servers: inout [UPnPServer], remove: Bool = false) throws {
        guard let index = servers.firstIndex(where: { $0.id == serverID }) else {
            throw LibraryError("Save the server before adding this folder.")
        }
        guard trail.count <= 128, trail.allSatisfy({ !$0.id.isEmpty && $0.id.utf8.count <= 8192 }) else {
            throw LibraryError("This folder path is too long or missing an identifier.")
        }
        if isStart && !remove {
            for i in servers.indices {
                guard var folders = servers[i].folders else { continue }
                for j in folders.indices where folders[j].type == type { folders[j].isStart = false }
                servers[i].folders = folders
            }
        }
        var saved = servers[index].folders ?? []
        saved.removeAll { $0.type == type && $0.id == id }
        if !remove { saved.insert(self, at: 0) }
        servers[index].folders = saved.isEmpty ? nil : saved
    }
}

struct UPnPStream {
    let url: URL
    let mime: String
    let converted: Bool?
    let label: String

    init?(_ node: MediaXML.Node, mediaClass: String, base: URL) {
        let text = node.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let info = (node.attributes["protocolInfo"] ?? "").lowercased()
            .split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        guard !text.isEmpty, info.count >= 3, info[0] == "http-get",
              let url = UPnPClient.httpURL(text, relativeTo: base) else { return nil }
        let mime = String(info[2])
        guard !mime.hasPrefix("image/"), !mime.hasPrefix("text/"),
              !["application/x-subrip", "application/ttml+xml"].contains(mime),
              !(mediaClass.contains("audioItem") && mime.hasPrefix("video/")),
              !(mediaClass.contains("videoItem") && mime.hasPrefix("audio/")) else { return nil }
        self.url = url
        self.mime = mime
        let flags = info.count == 4 ? info[3].split(separator: ";") : []
        if flags.contains("dlna.org_ci=1") { converted = true }
        else if flags.contains("dlna.org_ci=0") { converted = false }
        else { converted = nil }
        var parts: [String] = []
        if let converted = converted { parts.append(converted ? "Converted" : "Original") }
        if let format = mime.split(separator: "/").last, mime != "application/octet-stream", format != "*" {
            parts.append(String(format.prefix(22)).uppercased())
        } else if !url.pathExtension.isEmpty {
            parts.append(String(url.pathExtension.prefix(12)).uppercased())
        }
        if let bits = Int(node.attributes["bitsPerSample"] ?? ""), (1...64).contains(bits) {
            parts.append("\(bits)-bit")
        }
        if let hz = Int(node.attributes["sampleFrequency"] ?? ""), hz > 0 {
            parts.append(String(format: "%g kHz", Double(hz) / 1000))
        }
        if let size = node.attributes["resolution"], size.count <= 16 { parts.append(size) }
        label = parts.isEmpty ? "NAS stream" : parts.joined(separator: " · ")
    }
}

struct UPnPEntry {
    let id: String
    let title: String
    let isFolder: Bool
    let mediaClass: String
    let streams: [UPnPStream]
    var resource: URL? { streams.first?.url }
    var mimeType: String { streams.first?.mime ?? "" }
    let artwork: String
    let artist: String

    func matches(_ type: LibraryMediaType, query: String = "") -> Bool {
        guard query.isEmpty || title.localizedCaseInsensitiveContains(query) ||
            artist.localizedCaseInsensitiveContains(query) else { return false }
        if isFolder { return true }
        return type == .music ? mediaClass.contains("audioItem") || mimeType.hasPrefix("audio/")
            : mediaClass.contains("videoItem") || mimeType.hasPrefix("video/")
    }
}

struct UPnPPage {
    let entries: [UPnPEntry]
    let returned: Int
    let total: Int

    func hasMore(start: Int) -> Bool {
        // Some servers report an unknown total as zero. Fetch until an empty page.
        return returned > 0 && start >= 0 && start <= Int.max - returned &&
            (total == 0 || start + returned < total)
    }

    func freshEntries(after existing: [UPnPEntry]) -> [UPnPEntry] {
        var seen = Set(existing.map { $0.id })
        return entries.filter { seen.insert($0.id).inserted }
    }
}

/// Small bounded XML tree. No external entities, DTDs or network resolution.
final class MediaXML: NSObject, XMLParserDelegate {
    final class Node {
        let name: String
        let attributes: [String: String]
        var text = ""
        var children: [Node] = []
        init(_ name: String, _ attributes: [String: String] = [:]) {
            self.name = name.split(separator: ":").last.map(String.init) ?? name
            self.attributes = attributes
        }
        func child(_ name: String) -> Node? { children.first { $0.name == name } }
        func value(_ name: String) -> String { child(name)?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        func descendants(_ name: String) -> [Node] {
            children.flatMap { ($0.name == name ? [$0] : []) + $0.descendants(name) }
        }
    }
    private let root = Node("root")
    private var stack: [Node] = []
    private var count = 0
    static func parse(_ data: Data) throws -> Node {
        guard data.count <= 8 * 1024 * 1024 else { throw LibraryError("The media folder is too large to read.") }
        let text = String(data: data, encoding: .utf8) ?? ""
        guard !text.localizedCaseInsensitiveContains("<!DOCTYPE"), !text.localizedCaseInsensitiveContains("<!ENTITY") else {
            throw LibraryError("The server returned unsupported XML.")
        }
        let delegate = MediaXML()
        delegate.stack = [delegate.root]
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), parser.parserError == nil, delegate.stack.count == 1,
              delegate.root.children.count == 1 else {
            throw LibraryError("The server did not return a valid UPnP media response.")
        }
        return delegate.root
    }
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        count += 1
        guard stack.count < 64, count < 100_000 else { parser.abortParsing(); return }
        let node = Node(elementName, attributeDict)
        stack.last?.children.append(node)
        stack.append(node)
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.text += string }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        stack.last?.text += String(data: CDATABlock, encoding: .utf8) ?? ""
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if stack.count > 1 { stack.removeLast() }
    }
}

enum UPnPClient {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.httpCookieStorage = nil
        return URLSession(configuration: config)
    }()

    static func httpURL(_ text: String, relativeTo base: URL? = nil) -> URL? {
        guard let url = URL(string: text, relativeTo: base)?.absoluteURL,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }

    static func candidates(_ input: String) throws -> [URL] {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let url = httpURL(value.contains("://") ? value : "http://" + value) else {
            throw LibraryError("Enter your NAS address, including its media port, or a full UPnP description URL.")
        }
        if url.path != "" && url.path != "/" { return [url] }
        var urls = [url.appendingPathComponent("description.xml"), url.appendingPathComponent("rootDesc.xml"), url]
        if (url.port == nil || url.port == 50001), url.scheme == "http",
           var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            // Compatibility shortcuts only for a host the user explicitly enters.
            parts.port = 50001
            parts.path = "/description.xml"
            if let legacy = parts.url, !urls.contains(legacy) { urls.insert(legacy, at: 0) }
            parts.path = "/desc/device.xml"
            if let synology = parts.url { urls.insert(synology, at: 0) }
        }
        return urls
    }

    static func connect(_ input: String) async throws -> UPnPServer {
        for url in try candidates(input) {
            try Task.checkCancellation()
            do {
                let (data, response) = try await session.data(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
                return try parseServer(data, descriptionURL: response.url ?? url)
            } catch is CancellationError { throw CancellationError() }
            catch { continue }
        }
        throw LibraryError("Could not connect to a UPnP media server. Check the address and port, enable Media Server/DLNA on your NAS, and allow Light Media in iPhone Settings → Privacy & Security → Local Network. Use the same Wi-Fi as your NAS.")
    }

    static func parseServer(_ data: Data, descriptionURL: URL) throws -> UPnPServer {
        let root = try MediaXML.parse(data)
        let baseText = root.descendants("URLBase").first?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let base = baseText.isEmpty ? descriptionURL : httpURL(baseText) ?? descriptionURL
        guard let service = root.descendants("service").first(where: {
            $0.value("serviceType").hasPrefix("urn:schemas-upnp-org:service:ContentDirectory:")
        }), let control = httpURL(service.value("controlURL"), relativeTo: base), !service.value("controlURL").isEmpty else {
            throw LibraryError("This address is not a UPnP media server. Use its device description URL.")
        }
        let device = root.descendants("device").first
        let name = device?.value("friendlyName") ?? ""
        let udn = device?.value("UDN") ?? ""
        return UPnPServer(id: udn.isEmpty ? descriptionURL.absoluteString : udn,
                          name: name.isEmpty ? descriptionURL.host ?? "Media server" : name,
                          descriptionURL: descriptionURL, controlURL: control, serviceType: service.value("serviceType"))
    }

    static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    static func browse(_ server: UPnPServer, folder: String, start: Int = 0) async throws -> UPnPPage {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
        <s:Body><u:Browse xmlns:u="\(escape(server.serviceType))"><ObjectID>\(escape(folder))</ObjectID><BrowseFlag>BrowseDirectChildren</BrowseFlag><Filter>*</Filter><StartingIndex>\(max(0, start))</StartingIndex><RequestedCount>200</RequestedCount><SortCriteria></SortCriteria></u:Browse></s:Body></s:Envelope>
        """
        var request = URLRequest(url: server.controlURL)
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(server.serviceType)#Browse\"", forHTTPHeaderField: "SOAPAction")
        request.httpBody = Data(xml.utf8)
        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw LibraryError("The server could not open this folder. Try refreshing or reconnecting it in Settings.")
            }
            return try parsePage(data, base: server.descriptionURL)
        } catch let error as LibraryError { throw error }
        catch is CancellationError { throw CancellationError() }
        catch { throw LibraryError("The media server is unavailable. Check your Wi-Fi connection, then tap Refresh.") }
    }

    static func parsePage(_ data: Data, base: URL) throws -> UPnPPage {
        let root = try MediaXML.parse(data)
        guard let response = root.descendants("BrowseResponse").first,
              let result = response.child("Result") else { throw LibraryError("The server returned an invalid folder listing.") }
        let didl = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = didl.isEmpty ? result : try MediaXML.parse(Data(didl.utf8))
        let nodes = parsed.descendants("DIDL-Lite").first?.children ?? []
        var entries: [UPnPEntry] = []
        for node in nodes where node.name == "container" || node.name == "item" {
            guard let id = node.attributes["id"], !id.isEmpty else { continue }
            let mediaClass = node.value("class")
            // DLNA.ORG_CI indicates whether the NAS converted a resource.
            // Prefer explicit originals, then unmarked resources, then conversions.
            let resources = node.children.filter { $0.name == "res" }.compactMap {
                UPnPStream($0, mediaClass: mediaClass, base: base)
            }
            var seen = Set<URL>()
            let streams = [false, nil, true].flatMap { flag in
                resources.filter { $0.converted == flag && seen.insert($0.url).inserted }
            }
            let title = node.value("title")
            let art = httpURL(node.value("albumArtURI"), relativeTo: base)
            entries.append(UPnPEntry(id: id, title: title.isEmpty ? "Untitled" : title,
                isFolder: node.name == "container", mediaClass: mediaClass, streams: streams,
                artwork: node.value("albumArtURI").isEmpty ? "" : art?.absoluteString ?? "",
                artist: node.value("artist")))
        }
        return UPnPPage(entries: entries, returned: max(0, Int(response.value("NumberReturned")) ?? nodes.count),
                        total: max(0, Int(response.value("TotalMatches")) ?? 0))
    }
}
