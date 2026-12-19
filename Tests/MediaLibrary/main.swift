import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fatalError(message) }
}
func rejects(_ message: String, _ action: () throws -> Void) {
    do { try action(); fatalError(message) } catch { }
}

let base = URL(string: "http://192.168.1.20:50001/description.xml")!
let device = """
<?xml version="1.0"?><root xmlns="urn:schemas-upnp-org:device-1-0"><URLBase>http://192.168.1.20:50001/</URLBase><device><friendlyName>Music &amp; Films</friendlyName><UDN>uuid:test</UDN><serviceList><service><serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType><controlURL>/wrong</controlURL></service><service><serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType><controlURL>/ctl/ContentDir</controlURL></service></serviceList></device></root>
"""
let server = try UPnPClient.parseServer(Data(device.utf8), descriptionURL: base)
expect(server.name == "Music & Films", "Friendly name/entity decoding")
expect(server.id == "uuid:test", "Stable device identity")
expect(server.controlURL.absoluteString == "http://192.168.1.20:50001/ctl/ContentDir", "ContentDirectory service resolution")
let relative = device.replacingOccurrences(of: "<URLBase>http://192.168.1.20:50001/</URLBase>", with: "").replacingOccurrences(of: "/ctl/ContentDir", with: "ctl/ContentDir")
let relativeServer = try UPnPClient.parseServer(Data(relative.utf8), descriptionURL: base)
expect(relativeServer.controlURL == server.controlURL, "Relative service URL")
let didl = """
<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/"><container id="A&amp;B"><dc:title>Albums</dc:title><upnp:class>object.container.album.musicAlbum</upnp:class></container><item id="song"><dc:title>Track &amp; One</dc:title><upnp:class>object.item.audioItem.musicTrack</upnp:class><upnp:artist>Artist</upnp:artist><res protocolInfo="rtsp-rtp-udp:*:audio/mpeg:*">rtsp://nas/song</res><res protocolInfo="http-get:*:audio/flac:*">/music/track.flac?x=1&amp;y=2</res></item><item id="film"><dc:title>Film</dc:title><upnp:class>object.item.videoItem.movie</upnp:class><res protocolInfo="http-get:*:video/x-matroska:*">http://192.168.1.20/film.mkv</res></item><item id="photo"><dc:title>Photo</dc:title><upnp:class>object.item.imageItem.photo</upnp:class><res protocolInfo="http-get:*:image/jpeg:*">/photo.jpg</res></item></DIDL-Lite>
"""
func soap(_ result: String, returned: Int = 4, total: Int = 10) -> Data {
    Data("<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\"><s:Body><u:BrowseResponse xmlns:u=\"urn:schemas-upnp-org:service:ContentDirectory:1\"><Result>\(result)</Result><NumberReturned>\(returned)</NumberReturned><TotalMatches>\(total)</TotalMatches></u:BrowseResponse></s:Body></s:Envelope>".utf8)
}
let page = try UPnPClient.parsePage(soap(UPnPClient.escape(didl)), base: base)
expect(page.entries.count == 4, "DIDL entries")
expect(page.entries[0].id == "A&B", "Object IDs preserve escaped characters")
expect(page.entries.filter { $0.matches(.music) }.count == 2, "Music excludes video/photo and retains folders")
expect(page.entries.filter { $0.matches(.videos) }.count == 2, "Video excludes audio/photo and retains folders")
expect(page.entries[1].resource?.absoluteString == "http://192.168.1.20:50001/music/track.flac?x=1&y=2", "Playable resource preference and URL decoding")
expect(page.hasMore(start: 0) && !page.hasMore(start: 6), "Pagination uses raw returned count")
let cdata = try UPnPClient.parsePage(soap("<![CDATA[\(didl)]]>", total: 0), base: base)
expect(cdata.entries.count == 4 && cdata.hasMore(start: 0), "CDATA and unknown total")
let empty = try UPnPClient.parsePage(soap("", returned: 0, total: 0), base: base)
expect(!empty.hasMore(start: 200), "Unknown-total pagination terminates")
rejects("Reject malformed XML") { _ = try MediaXML.parse(Data("<root>".utf8)) }
rejects("Reject external entities") { _ = try MediaXML.parse(Data("<!DOCTYPE root [<!ENTITY x SYSTEM 'file:///etc/passwd'>]><root>&x;</root>".utf8)) }
rejects("Reject non-media device") { _ = try UPnPClient.parseServer(Data("<root><device/></root>".utf8), descriptionURL: base) }
expect(UPnPClient.httpURL("file:///etc/passwd") == nil, "Reject local file resources")
expect(UPnPClient.httpURL("http://user:pass@nas/media") == nil, "Reject embedded credentials")
let candidates = try UPnPClient.candidates("192.168.1.20")
expect(candidates.first?.absoluteString == "http://192.168.1.20:50001/desc/device.xml", "Synology manual host shortcut")
expect(candidates.contains(base), "Retain alternate manual descriptor")
let explicit = try UPnPClient.candidates(base.absoluteString)
expect(explicit == [base], "Explicit description URL stays exact")
try DownloadValidation.checkURL(URL(string: "http://nas/film.mkv")!)
rejects("Reject live playlist downloads") { try DownloadValidation.checkURL(URL(string: "https://nas/live.m3u8")!) }
try DownloadValidation.checkResponse(status: 200, mime: "video/mp4", prefix: Data([0, 0, 0, 24]), bytes: 2048)
rejects("Reject server error files") { try DownloadValidation.checkResponse(status: 403, mime: "video/mp4", prefix: Data(), bytes: 50) }
rejects("Reject masquerading playlists") { try DownloadValidation.checkResponse(status: 200, mime: "application/octet-stream", prefix: Data("#EXTM3U\n".utf8), bytes: 100) }
rejects("Reject login pages") { try DownloadValidation.checkResponse(status: 200, mime: "text/html", prefix: Data("<html>Login".utf8), bytes: 100) }
rejects("Reject empty files") { try DownloadValidation.checkResponse(status: 200, mime: "video/mp4", prefix: Data(), bytes: 0) }
print("Media library parser, paging and download validation checks passed.")


// Legacy servers and folder shortcuts share one on-device file.
let legacy = """
[{"id":"uuid:test","name":"NAS","descriptionURL":"http://nas/desc","controlURL":"http://nas/ctl","serviceType":"service"}]
"""
var savedServers = try JSONDecoder().decode([UPnPServer].self, from: Data(legacy.utf8))
expect(savedServers[0].saved(for: .music).isEmpty, "3.16 server migration")
let albums = UPnPFolder(type: .music, trail: [.init(id: "m", name: "Music"), .init(id: "A&B", name: "Albums")], isStart: true)
let films = UPnPFolder(type: .videos, trail: [.init(id: "A&B", name: "Films")], isStart: true)
try albums.update(serverID: server.id, in: &savedServers)
try films.update(serverID: server.id, in: &savedServers)
try albums.update(serverID: server.id, in: &savedServers)
let encodedServers = try JSONEncoder().encode(savedServers)
savedServers = try JSONDecoder().decode([UPnPServer].self, from: encodedServers)
expect(savedServers[0].saved(for: .music) == [albums], "Music start survives relaunch without duplicates")
expect(savedServers[0].saved(for: .videos) == [films], "Video start is independent even for the same ID")
UPnPServer.connect(server, in: &savedServers)
expect(savedServers.count == 1 && savedServers[0].descriptionURL == base, "Replace changed DHCP address")
expect(savedServers[0].saved(for: .music).first == albums, "Shortcuts survive a new address")
expect(albums.path(on: savedServers[0]).map { $0.name } == ["Music & Films", "Music", "Albums"], "Back stack follows server rename")
expect(albums.path(on: savedServers[0]).map { $0.id } == ["0", "m", "A&B"], "Preserve opaque IDs")
let second = UPnPServer(id: "uuid:second", name: "NAS 2", descriptionURL: URL(string: "http://second/desc")!,
                        controlURL: URL(string: "http://second/ctl")!, serviceType: server.serviceType)
UPnPServer.connect(second, in: &savedServers)
let startAtRoot = UPnPFolder(type: .music, trail: [], isStart: true)
try startAtRoot.update(serverID: second.id, in: &savedServers)
expect(savedServers[0].saved(for: .music).first?.isStart == false, "Retain previous shortcut when changing start folder")
expect(savedServers[0].saved(for: .videos) == [films], "Do not reset video start folder")
expect(savedServers[1].saved(for: .music) == [startAtRoot] && startAtRoot.id == "0", "Start at another server root")
try startAtRoot.update(serverID: second.id, in: &savedServers, remove: true)
expect(savedServers[1].folders == nil, "Remove shortcut without removing the server")
rejects("Missing servers cannot be restored by an old shortcut") {
    try startAtRoot.update(serverID: "removed", in: &savedServers)
}
let newDevice = UPnPServer(id: "uuid:replacement", name: "Other", descriptionURL: base,
                           controlURL: server.controlURL, serviceType: server.serviceType)
UPnPServer.connect(newDevice, in: &savedServers)
expect(savedServers.last?.folders == nil, "An unrelated device at the same address gets no old shortcuts")
print("Saved folders, independent start locations and reconnection checks passed.")

let versions = """
<DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">
<item id="artist-track"><dc:title>Title</dc:title><upnp:class>object.item.audioItem.musicTrack</upnp:class>
<upnp:artist>Example Artist</upnp:artist>
<res protocolInfo="http-get:*:image/jpeg:*">/cover.jpg</res>
<res protocolInfo="http-get:*:audio/mpeg:DLNA.ORG_CI=1">/small.mp3</res>
<res protocolInfo="http-get:*:audio/aac:*">/unknown.aac</res>
<res protocolInfo="http-get:*:audio/flac:*"></res>
<res protocolInfo="http-get:*:audio/flac:DLNA.ORG_CI=0">http://user:pass@nas/file</res>
<res protocolInfo="HTTP-GET:*:AUDIO/FLAC:DLNA.ORG_PN=FLAC;DLNA.ORG_CI=0" bitsPerSample="24" sampleFrequency="96000">/master.flac</res>
<res protocolInfo="http-get:*:audio/flac:*">/master.flac</res>
</item>
<item id="artist-track"><dc:title>Duplicate</dc:title></item>
<item id="next"><dc:title>Next</dc:title><upnp:class>object.item.audioItem</upnp:class><res protocolInfo="http-get:*:audio/mpeg:DLNA.ORG_CI=1">/next.mp3</res></item>
</DIDL-Lite>
"""
let variantPage = try UPnPClient.parsePage(soap(UPnPClient.escape(versions), returned: 3), base: base)
let cleanEntries = variantPage.freshEntries(after: [])
expect(cleanEntries.map { $0.id } == ["artist-track", "next"], "Deduplicate a single page in server order")
expect(variantPage.freshEntries(after: cleanEntries).isEmpty, "Detect a repeated server page")
let variant = cleanEntries[0]
expect(variant.streams.map { $0.url.lastPathComponent } == ["master.flac", "unknown.aac", "small.mp3"],
       "Original before alternatives, reject covers, empty and credential-bearing resources")
expect(variant.streams.first?.label == "Original · FLAC · 24-bit · 96 kHz", "Display advertised format and sample rate")
expect(cleanEntries[1].resource?.lastPathComponent == "next.mp3", "Serve a conversion when that is the only stream")
expect(cleanEntries.filter { $0.matches(.music, query: "EXAMPLE") }.map { $0.id } == ["artist-track"], "Artist search")
expect(!variant.matches(.videos, query: "Title"), "Search respects the selected media type")
expect(!variantPage.hasMore(start: Int.max), "Do not overflow malformed paging numbers")
print("Original resource selection, fallback versions and queue filtering checks passed.")

let wifiIP = UPnPDiscovery.ipv4("192.168.1.20")!
expect(UPnPDiscovery.isLocalPeer(UPnPDiscovery.ipv4("192.168.1.21")!, ip: wifiIP, mask: 0xffffff00), "Same Wi-Fi subnet")
expect(UPnPDiscovery.isLocalPeer(UPnPDiscovery.ipv4("192.168.2.21")!, ip: wifiIP, mask: 0xffff0000), "Respect actual subnet, not a hard-coded /24")
expect(!UPnPDiscovery.isLocalPeer(wifiIP, ip: wifiIP, mask: 0xffffff00), "Exclude own address")
expect(!UPnPDiscovery.isLocalPeer(0xc0a801ff, ip: wifiIP, mask: 0xffffff00), "Exclude broadcast")
expect(!UPnPDiscovery.isLocalPeer(UPnPDiscovery.ipv4("8.8.8.8")!, ip: wifiIP, mask: 0xffffff00), "Reject public network")
for target in UPnPDiscovery.searchTargets {
    let packet = String(decoding: UPnPDiscovery.searchPacket(target: target), as: UTF8.self)
    expect(packet.contains("HOST: 239.255.255.250:1900\r\n"), "Standard multicast destination")
    expect(packet.contains("MX: 2\r\n") && packet.contains("ST: " + target + "\r\n") && packet.hasSuffix("\r\n\r\n"), "SSDP search headers")
}
func ssdpResponse(_ url: String) -> Data { Data("HTTP/1.1 200 OK\r\nLoCaTiOn: \(url)\r\nST: urn:schemas-upnp-org:device:MediaServer:1\r\n\r\n".utf8) }
expect(UPnPDiscovery.location(ssdpResponse(base.absoluteString), sender: wifiIP) == base, "Case-insensitive SSDP location")
expect(UPnPDiscovery.location(ssdpResponse("http://8.8.8.8/description.xml"), sender: wifiIP) == nil, "Reject unrelated host")
expect(UPnPDiscovery.location(ssdpResponse("http://user:pass@192.168.1.20/description.xml"), sender: wifiIP) == nil, "Reject credentials in discovered locations")
expect(UPnPDiscovery.location(ssdpResponse("http://nas.local:50001/desc/device.xml"), sender: wifiIP)?.host == "192.168.1.20", "Pin local hostname to SSDP sender")
expect(UPnPDiscovery.location(ssdpResponse("http://example.com/description.xml"), sender: wifiIP) == nil, "Reject external DNS names")
expect(UPnPDiscovery.unique([server, relativeServer]).count == 1, "Deduplicate media server identity")
print("UPnP discovery parser, subnet bounds and deduplication checks passed.")

let smbBonjour = BonjourServer(name: "Media share", kind: .smb, host: "NAS.local.", port: 445)!
expect(smbBonjour.host == "nas.local", "Normalize Bonjour hostname")
expect(smbBonjour.mediaURL("smb://nas.local/Movies/Film%20One.mkv") != nil, "Guest file URL")
expect(smbBonjour.mediaURL("smb://user:pass@nas.local/Movies/Film.mkv") == nil, "Reject URL credentials")
expect(smbBonjour.mediaURL("smb://other.local/Movies/Film.mkv") == nil, "Reject other host")
expect(smbBonjour.mediaURL("smb://nas.local:446/Movies/Film.mkv") == nil, "Reject different port")
expect(smbBonjour.mediaURL("smb://nas.local/Movies/") == nil, "Reject directory")
expect(smbBonjour.mediaURL("smb://nas.local/Movies/../Film.mkv") == nil, "Reject path traversal")
expect(BonjourServer(name: "External", kind: .ftp, host: "example.com", port: 21) == nil, "Only local DNS-SD hosts")
expect(BonjourKind.allCases.map(\.serviceType) == ["_smb._tcp", "_ftp._tcp", "_upnp._tcp"], "Explicit Bonjour types")
print("Bonjour service and direct-file URL checks passed.")
