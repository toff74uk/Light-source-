import UIKit

enum MediaServers {
    static let changed = Notification.Name("LightMediaServersChanged")
    private static var file: URL { Prefs.directory.appendingPathComponent("media-servers.json") }
    static func all() -> [UPnPServer] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([UPnPServer].self, from: data)) ?? []
    }
    static func save(_ servers: [UPnPServer]) throws {
        try JSONEncoder().encode(servers).write(to: file, options: .atomic)
        NotificationCenter.default.post(name: changed, object: nil)
    }
    static func add(_ server: UPnPServer, replacing old: UPnPServer? = nil) throws {
        var servers = all()
        UPnPServer.connect(server, replacing: old, in: &servers)
        try save(servers)
    }
}

/// Shared compact rows, sized for landscape iPhone and the current Light theme.
class MediaListView: UIView, UITableViewDataSource, UITableViewDelegate {
    struct Row {
        let title: String
        let subtitle: String
        let icon: String
        let action: () -> Void
        var options: (() -> Void)? = nil
    }
    let table = UITableView(frame: .zero, style: .plain)
    let hint = Ui.label("", 13, Ui.muted, lines: 2)
    var buttons: [LMButton] = []
    var rows: [Row] = [] { didSet { table.reloadData() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        table.backgroundColor = .clear
        table.separatorColor = Ui.muted.withAlphaComponent(0.15)
        table.rowHeight = 58
        table.dataSource = self
        table.delegate = self
        table.tableFooterView = UIView()
        table.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(held(_:))))
        addSubview(table)
        addSubview(hint)
    }
    convenience init() { self.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    func toolbar(_ buttons: [LMButton]) {
        self.buttons.forEach { $0.removeFromSuperview() }
        self.buttons = buttons
        buttons.forEach { addSubview($0) }
        setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let width = max(0, (bounds.width - CGFloat(max(0, buttons.count - 1)) * Ui.gap) / CGFloat(max(1, buttons.count)))
        for (index, button) in buttons.enumerated() {
            button.frame = CGRect(x: CGFloat(index) * (width + Ui.gap), y: 0, width: width, height: 44)
        }
        let y: CGFloat = buttons.isEmpty ? 0 : 48
        hint.frame = CGRect(x: 6, y: y, width: max(0, bounds.width - 12), height: 34)
        table.frame = CGRect(x: 0, y: y + 36, width: bounds.width, height: max(0, bounds.height - y - 36))
    }
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "media") ?? UITableViewCell(style: .subtitle, reuseIdentifier: "media")
        let row = rows[indexPath.row]
        cell.backgroundColor = Ui.panel
        cell.textLabel?.text = row.title
        cell.textLabel?.textColor = Ui.text
        cell.textLabel?.font = Ui.font(15)
        cell.detailTextLabel?.text = row.subtitle
        cell.detailTextLabel?.textColor = Ui.muted
        cell.detailTextLabel?.font = Ui.font(11)
        cell.imageView?.image = UIImage(systemName: row.icon)
        cell.imageView?.tintColor = Ui.text
        cell.tintColor = Ui.text
        cell.accessoryType = row.options == nil ? .disclosureIndicator : .detailButton
        let selected = UIView(); selected.backgroundColor = Ui.active; cell.selectedBackgroundView = selected
        cell.accessibilityLabel = row.title + ". " + row.subtitle
        return cell
    }
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        guard rows.indices.contains(indexPath.row) else { return }
        rows[indexPath.row].action()
    }
    func tableView(_ tableView: UITableView, accessoryButtonTappedForRowWith indexPath: IndexPath) {
        guard rows.indices.contains(indexPath.row) else { return }
        rows[indexPath.row].options?()
    }
    @objc private func held(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let index = table.indexPathForRow(at: recognizer.location(in: table)) else { return }
        guard rows.indices.contains(index.row) else { return }
        rows[index.row].options?()
    }
}

final class MediaServersViewController: PageViewController {
    override var pageTitle: String { "Folder setup" }
    override var pageSubtitle: String { "Add a network server, then open Folders in My Music or My Videos to choose where to start." }
    private let list = MediaListView()
    private var connection: Task<Void, Never>?
    private var discovery: Task<Void, Never>?
    private var busy = false
    private var searching = false
    private var hasSearched = false
    private var discovered: [UPnPServer] = []
    private var advertised: [BonjourServer] = []
    private var searchMessage = ""
    override func viewDidLoad() {
        super.viewDidLoad()
        content.addSubview(list)
        content.onLayout = { [weak self] pane in self?.list.frame = pane.bounds }
        list.toolbar([
            LMButton("Search network") { [weak self] in self?.searchNetwork() },
            LMButton("＋ Add manually") { [weak self] in self?.addServer() }
        ])
        reload()
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !hasSearched { searchNetwork() }
    }
    deinit { connection?.cancel(); discovery?.cancel() }
    private func reload() {
        let servers = MediaServers.all()
        if busy { list.hint.text = "Connecting to your media server…" }
        else if searching { list.hint.text = "Searching Wi-Fi for media and file servers…" }
        else if !searchMessage.isEmpty { list.hint.text = searchMessage }
        else { list.hint.text = "Search your network or enter a server address manually." }
        list.buttons.first?.isEnabled = !busy && !searching
        list.buttons.last?.isEnabled = !busy
        list.rows = servers.map { server in
            MediaListView.Row(title: server.name, subtitle: "Saved · " + (server.descriptionURL.host ?? "UPnP media server"), icon: "externaldrive.connected.to.line.below", action: { [weak self] in
                guard let self = self, !self.busy else { return }
                self.options(server)
            })
        }
        list.rows += discovered.filter { candidate in
            !servers.contains { ($0.id == candidate.id || $0.descriptionURL == candidate.descriptionURL) && $0.descriptionURL == candidate.descriptionURL && $0.controlURL == candidate.controlURL }
        }.map { server in
            let saved = servers.first { $0.id == server.id || $0.descriptionURL == server.descriptionURL }
            return MediaListView.Row(title: saved?.name ?? server.name,
                subtitle: (saved == nil ? "Found · tap to add · " : "New address · tap to reconnect · ") + (server.descriptionURL.host ?? "UPnP"),
                icon: "wifi", action: { [weak self] in self?.saveDiscovered(server) })
        }
        list.rows += advertised.map { candidate in
            MediaListView.Row(title: candidate.name,
                subtitle: candidate.kind.title + " · Bonjour · " + candidate.host,
                icon: "wifi", action: { [weak self] in self?.selectAdvertisement(candidate) })
        }
    }
    private func selectAdvertisement(_ candidate: BonjourServer) {
        guard !busy, let url = candidate.rootURL else { return }
        if candidate.kind == .upnp {
            if searching { stopSearch() }
            connect(url.absoluteString, replacing: nil)
        } else {
            let detail = candidate.kind == .smb
                ? "Open My Music or My Videos to play a known guest-accessible file URL. For password-protected shares, use the iPhone Files app for now."
                : "Open My Music or My Videos to play a known anonymous FTP file URL. FTP is unencrypted; do not enter passwords."
            Ui.message(self, title: candidate.name, message: url.absoluteString + "\n\n" + detail)
        }
    }
    private func stopSearch() {
        discovery?.cancel(); discovery = nil; searching = false
    }
    private func searchNetwork() {
        guard !busy, !searching else { return }
        hasSearched = true; searching = true; discovered = []; advertised = []; searchMessage = ""; reload()
        discovery = Task { [weak self] in
            do {
                let results = try await NetworkDiscovery.discover()
                try Task.checkCancellation()
                guard let self = self else { return }
                self.discovered = results.upnp
                self.advertised = results.bonjour
                self.searchMessage = results.message
                self.searching = false; self.reload()
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled, let self = self else { return }
                self.searching = false
                self.searchMessage = error.localizedDescription
                self.reload()
            }
        }
    }
    private func saveDiscovered(_ candidate: UPnPServer) {
        guard !busy else { return }
        var server = candidate
        if let old = MediaServers.all().first(where: { $0.id == candidate.id || $0.descriptionURL == candidate.descriptionURL }) {
            server.name = old.name
        }
        do {
            try MediaServers.add(server)
            reload()
            Ui.toast("Connected · " + server.name)
        } catch { Ui.message(self, title: "Server not added", message: "Could not save the connection. Please try again.") }
    }
    private func addServer(_ current: UPnPServer? = nil) {
        guard !busy else { return }
        if searching { stopSearch(); searchMessage = "Search stopped. Tap Search network to try again."; reload() }
        let alert = UIAlertController(title: current == nil ? "Add server (UPnP)" : "Reconnect server", message: "Enter your NAS address, e.g. 192.168.1.20, or its UPnP description URL including the media port. Media Server/DLNA must be enabled on the NAS.", preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "192.168.1.20 or http://nas:port/description.xml"
            field.text = current?.descriptionURL.absoluteString
            field.keyboardType = .URL
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Connect", style: .default) { [weak self, weak alert] _ in
            self?.connect(alert?.textFields?.first?.text ?? "", replacing: current)
        })
        present(alert, animated: true)
    }
    private func connect(_ address: String, replacing old: UPnPServer?) {
        busy = true; reload()
        connection = Task { [weak self] in
            do {
                var server = try await UPnPClient.connect(address)
                try Task.checkCancellation()
                guard let self = self else { return }
                if let old = old { server.name = old.name }
                try MediaServers.add(server, replacing: old)
                self.busy = false; self.reload()
                Ui.toast("Connected · " + server.name)
            } catch is CancellationError { return }
            catch {
                guard let self = self else { return }
                self.busy = false; self.reload()
                Ui.message(self, title: "Server not added", message: (error as? LibraryError)?.message ?? "Could not save this connection. Please try again.")
            }
        }
    }
    private func options(_ server: UPnPServer) {
        Ui.choose(self, title: server.name, items: ["Rename", "Reconnect / change address", "Remove server"]) { [weak self] selected in
            guard let self = self else { return }
            switch selected {
            case 0:
                Ui.input(self, title: "Server name", text: server.name) { [weak self] name in
                    let name = name.trimmed
                    guard !name.isEmpty else { return }
                    var servers = MediaServers.all()
                    guard let index = servers.firstIndex(where: { $0.id == server.id }) else { return }
                    servers[index].name = String(name.prefix(80))
                    do { try MediaServers.save(servers); self?.reload() } catch { Ui.toast("Could not save the name") }
                }
            case 1: self.addServer(server)
            default:
                Ui.confirm(self, title: "Remove \(server.name)?", message: "This removes the connection and its folder shortcuts. Your NAS files and downloads stay on their devices.", ok: "Remove") { [weak self] in
                    do { try MediaServers.save(MediaServers.all().filter { $0.id != server.id }); self?.reload() }
                    catch { Ui.toast("Could not remove the connection") }
                }
            }
        }
    }
}

final class UPnPBrowserView: MediaListView {
    private weak var host: UIViewController?
    private let type: LibraryMediaType
    private let onPlay: (MediaItem) -> Void
    var onPlayQueue: (([MediaItem], MediaItem) -> Void)?
    private let onSettings: () -> Void
    private var server: UPnPServer?
    private var path: [UPnPFolder.Step] = []
    private var opened = false
    private var loadFailed = false
    private var entries: [UPnPEntry] = []
    private var offset = 0
    private var more = false
    private var query = ""
    private var loading = false
    private var ticket = 0
    private var task: Task<Void, Never>?
    private var discovery: Task<Void, Never>?
    private var searching = false
    private var hasSearched = false
    private var discovered: [UPnPServer] = []
    private var advertised: [BonjourServer] = []
    private var searchMessage = ""
    init(host: UIViewController, type: LibraryMediaType, onSettings: @escaping () -> Void, onPlay: @escaping (MediaItem) -> Void) {
        self.host = host; self.type = type; self.onPlay = onPlay; self.onSettings = onSettings
        super.init(frame: .zero)
        toolbar([
            LMButton("‹ Back") { [weak self] in self?.back() },
            LMButton("Refresh") { [weak self] in self?.refresh() },
            LMButton("Search") { [weak self] in self?.search() },
            LMButton("＋ Server") { [weak self] in self?.folderMenu() }
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(serversChanged), name: MediaServers.changed, object: nil)
        showServers()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Request local network access only when the user actually opens the library.
        if window == nil {
            if searching { hasSearched = false }
            stopDiscovery()
        } else if !opened {
            opened = true
            if let start = shortcuts().first(where: { $0.folder.isStart }) {
                openServer(start.server, folder: start.folder)
            } else { showServers() }
        } else if server == nil && !hasSearched && MediaServers.all().isEmpty {
            searchNetwork()
        }
    }
    deinit {
        task?.cancel(); discovery?.cancel()
        NotificationCenter.default.removeObserver(self)
    }
    @objc private func serversChanged() {
        guard let current = server else { renderServers(); return }
        guard let updated = MediaServers.all().first(where: { $0.id == current.id }) else {
            showServers()
            return
        }
        server = updated
        if !path.isEmpty { path[0] = .init(id: "0", name: updated.name) }
        if updated.controlURL != current.controlURL || updated.serviceType != current.serviceType ||
            updated.descriptionURL != current.descriptionURL { refresh() }
        else if !loading && !loadFailed { render() }
    }
    private func showServers() {
        task?.cancel(); ticket += 1; loading = false; server = nil; path = []; entries = []; query = ""
        renderServers()
        if window != nil && !hasSearched && MediaServers.all().isEmpty { searchNetwork() }
    }
    private func stopDiscovery() {
        discovery?.cancel(); discovery = nil; searching = false
    }
    private func searchNetwork() {
        guard server == nil, !searching else { return }
        hasSearched = true; searching = true; discovered = []; advertised = []; searchMessage = ""
        renderServers()
        discovery = Task { [weak self] in
            do {
                let results = try await NetworkDiscovery.discover()
                try Task.checkCancellation()
                guard let self = self, self.server == nil else { return }
                self.discovered = results.upnp
                self.advertised = results.bonjour
                self.searchMessage = results.message
                self.searching = false
                self.discovery = nil
                self.renderServers()
            } catch {
                guard !Task.isCancelled, let self = self, self.server == nil else { return }
                self.searching = false
                self.discovery = nil
                self.searchMessage = error.localizedDescription
                self.renderServers()
            }
        }
    }
    private func renderServers() {
        guard server == nil else { return }
        buttons.first?.isEnabled = false
        buttons[1].title = searching ? "Searching…" : "Find servers"
        buttons[1].isEnabled = !searching
        buttons[2].isEnabled = false
        buttons[3].title = "＋ Server"
        let saved = MediaServers.all()
        func matches(_ a: UPnPServer, _ b: UPnPServer) -> Bool {
            a.id == b.id || a.descriptionURL == b.descriptionURL
        }
        if searching { hint.text = "Searching Wi-Fi for media and file servers…" }
        else if !searchMessage.isEmpty { hint.text = searchMessage }
        else { hint.text = saved.isEmpty ? "Choose a server or tap Find servers. Use ＋ Server to add manually." :
                "Open a server, then choose Folders to save a shortcut or set a start folder." }
        rows = shortcuts(in: saved).map { shortcut in
            let folder = shortcut.folder
            let server = shortcut.server
            let path = folder.path(on: server)
            let detail = path.dropLast().map { $0.name }.joined(separator: " › ")
            return Row(title: path.last?.name ?? server.name,
                       subtitle: (folder.isStart ? "Start folder" : "Saved folder") + (detail.isEmpty ? "" : " · " + detail),
                       icon: folder.isStart ? "house.fill" : "folder.fill",
                       action: { [weak self] in self?.openServer(server, folder: folder) },
                       options: { [weak self] in self?.folderOptions(folder, server: server) })
        }
        rows += saved.map { old in
            let found = discovered.first { matches(old, $0) }
            var selected = found ?? old
            selected.name = old.name
            let destination = selected
            return Row(title: old.name,
                       subtitle: found == nil ? "Saved · " + (old.descriptionURL.host ?? "UPnP") : "Found on Wi-Fi · " + (destination.descriptionURL.host ?? "UPnP"),
                       icon: found == nil ? "externaldrive" : "wifi",
                       action: { [weak self] in self?.openServer(destination) })
        }
        rows += discovered.filter { candidate in
            !saved.contains { matches($0, candidate) }
        }.map { candidate in
            Row(title: candidate.name, subtitle: "Found on Wi-Fi · tap to open · " + (candidate.descriptionURL.host ?? "UPnP"),
                icon: "wifi", action: { [weak self] in self?.openServer(candidate) })
        }
        rows += advertised.map { candidate in
            Row(title: candidate.name, subtitle: candidate.kind.title + " · Bonjour · " + candidate.host,
                icon: "wifi", action: { [weak self] in self?.openAdvertisement(candidate) })
        }
    }
    private func openAdvertisement(_ candidate: BonjourServer) {
        guard let host = host, let url = candidate.rootURL, !searching else { return }
        if candidate.kind == .upnp {
            searching = true
            searchMessage = ""
            renderServers()
            discovery = Task { [weak self] in
                do {
                    let selected = try await UPnPClient.connect(url.absoluteString)
                    try Task.checkCancellation()
                    guard let self = self, self.server == nil else { return }
                    self.searching = false
                    self.openServer(selected)
                } catch {
                    guard !Task.isCancelled, let self = self else { return }
                    self.searching = false
                    self.searchMessage = "Found UPnP advertisement, but could not resolve its media description. Try ＋ Server with the exact description URL."
                    self.renderServers()
                }
            }
            return
        }
        // Guest/anonymous file playback via the existing VLCKit player. Do not
        // accept credentials in URLs (media URLs may be stored in local history).
        let help = candidate.kind == .smb
            ? "Enter the full guest-accessible file URL, including the share and filename. Password-protected browsing is not supported yet."
            : "Enter the full anonymous FTP file URL. FTP is unencrypted; never enter a password."
        Ui.input(host, title: candidate.kind.title + " · " + candidate.name, text: url.absoluteString,
                 placeholder: help, ok: "Play file") { [weak self, weak host] input in
            guard let self = self, let host = host else { return }
            guard let file = candidate.mediaURL(input) else {
                Ui.message(host, title: "Invalid file URL", message: help)
                return
            }
            let item = MediaItem(kind: self.type == .music ? .AUDIO : .MOVIE,
                id: "network:\(file.absoluteString)", name: file.lastPathComponent,
                category: candidate.name, image: "", plot: "", ext: file.pathExtension,
                seriesId: "", sourceURL: file.absoluteString)
            self.onPlay(item)
        }
    }
    private func openServer(_ candidate: UPnPServer, folder: UPnPFolder? = nil) {
        if searching { hasSearched = false }
        stopDiscovery()
        var selected = candidate
        if folder != nil, let fresh = discovered.first(where: { $0.id == candidate.id }) {
            selected = fresh
            selected.name = candidate.name
        }
        // Persist only a server the user selects; reuse its stable UPnP ID and
        // preferred name when discovery finds a changed DHCP address.
        server = nil
        if !MediaServers.all().contains(selected) {
            do { try MediaServers.add(selected) }
            catch { Ui.toast("Could not save this server; you can still browse it.") }
        }
        server = MediaServers.all().first { $0.id == selected.id } ?? selected
        path = (folder ?? UPnPFolder(type: type, trail: [])).path(on: selected)
        query = ""
        refresh()
    }

    private func shortcuts(in servers: [UPnPServer] = MediaServers.all()) -> [(server: UPnPServer, folder: UPnPFolder)] {
        servers.flatMap { server in server.saved(for: type).map { (server, $0) } }
    }

    private var libraryName: String { type == .music ? "My Music" : "My Videos" }

    private func folderMenu() {
        guard let server = server else { onSettings(); return }
        let current = UPnPFolder(type: type, trail: Array(path.dropFirst()))
        let saved = server.saved(for: type).first { $0.id == current.id }
        folderOptions(saved ?? current, server: server, browsing: true)
    }

    private func folderOptions(_ folder: UPnPFolder, server: UPnPServer, browsing: Bool = false) {
        guard let host = host else { return }
        let saved = server.saved(for: type).contains { $0.id == folder.id }
        var options: [(String, () -> Void)] = []
        if !browsing {
            options.append(("Open folder", { [weak self] in self?.openServer(server, folder: folder) }))
        }
        if saved || (!loading && !loadFailed) {
            if !saved {
                options.append(("Save this folder", { [weak self] in self?.save(folder, on: server) }))
            }
            let label = folder.isStart ? "Clear start folder" : "Set as start folder for " + libraryName
            options.append((label, { [weak self] in
                var updated = folder
                updated.isStart.toggle()
                self?.save(updated, on: server)
            }))
            if saved {
                options.append(("Remove shortcut", { [weak self] in self?.save(folder, on: server, remove: true) }))
            }
        }
        if browsing {
            options.append(("All servers", { [weak self] in self?.showServers() }))
            for shortcut in shortcuts() where shortcut.server.id != server.id || shortcut.folder.id != folder.id {
                let names = shortcut.folder.path(on: shortcut.server).map { $0.name }
                options.append(((shortcut.folder.isStart ? "★ " : "") + names.joined(separator: " › "), { [weak self] in
                    self?.openServer(shortcut.server, folder: shortcut.folder)
                }))
            }
        }
        Ui.choose(host, title: folder.trail.last?.name ?? server.name, items: options.map { $0.0 }) {
            options[$0].1()
        }
    }

    private func save(_ folder: UPnPFolder, on server: UPnPServer, remove: Bool = false) {
        do {
            var servers = MediaServers.all()
            try folder.update(serverID: server.id, in: &servers, remove: remove)
            try MediaServers.save(servers)
            if remove { Ui.toast("Folder shortcut removed") }
            else if folder.isStart { Ui.toast(libraryName + " will open here") }
            else if server.saved(for: type).contains(where: { $0.id == folder.id && $0.isStart }) {
                Ui.toast("Start folder cleared · shortcut kept")
            }
            else { Ui.toast("Folder saved to " + libraryName) }
        } catch {
            Ui.toast((error as? LibraryError)?.message ?? "Could not save folder changes.")
        }
    }
    private func back() {
        if path.count <= 1 { showServers() }
        else { path.removeLast(); query = ""; refresh() }
    }
    private func refresh() {
        guard server != nil else { searchNetwork(); return }
        buttons[1].title = "Refresh"
        buttons[1].isEnabled = true
        buttons[2].isEnabled = true
        buttons[3].title = "Folders"
        table.setContentOffset(.zero, animated: false)
        task?.cancel(); ticket += 1; loading = false; entries = []; offset = 0; more = false
        fetch()
    }
    private func fetch() {
        guard !loading, let server = server, let folder = path.last else { return }
        loading = true; loadFailed = false
        buttons.first?.isEnabled = true
        hint.text = "Loading " + folder.name + "…"
        render()
        let current = ticket, start = offset
        task = Task { [weak self] in
            do {
                let page = try await UPnPClient.browse(server, folder: folder.id, start: start)
                try Task.checkCancellation()
                guard let self = self, self.ticket == current else { return }
                let new = page.freshEntries(after: self.entries)
                self.entries.append(contentsOf: new)
                self.more = page.hasMore(start: start) && !new.isEmpty
                if self.more { self.offset = start + page.returned }
                self.loading = false
                self.render()
            } catch is CancellationError { return }
            catch {
                guard let self = self, self.ticket == current else { return }
                self.loading = false; self.loadFailed = true
                self.hint.text = (error as? LibraryError)?.message ?? "Could not open this folder. Tap Refresh to retry."
                self.render()
            }
        }
    }
    private func search() {
        guard let host = host, server != nil else { return }
        Ui.input(host, title: "Search loaded titles and artists", text: query, placeholder: "Leave blank to show everything", ok: "Search") { [weak self] text in
            self?.query = text.trimmed
            self?.table.setContentOffset(.zero, animated: false)
            self?.render()
        }
    }
    private func item(_ entry: UPnPEntry, stream: UPnPStream? = nil) -> MediaItem? {
        guard !entry.isFolder, let server = server, let resource = stream?.url ?? entry.resource else { return nil }
        return MediaItem(kind: type == .music ? .AUDIO : .MOVIE, id: "upnp:\(server.id):\(entry.id)", name: entry.title,
            category: server.name, image: entry.artwork, plot: entry.artist, ext: resource.pathExtension, seriesId: "", sourceURL: resource.absoluteString)
    }

    private var visibleEntries: [UPnPEntry] { entries.filter { $0.matches(type, query: query) } }

    private func subtitle(_ entry: UPnPEntry) -> String {
        if entry.isFolder { return "Folder" }
        guard let stream = entry.streams.first else { return "No playable stream" }
        var parts = entry.artist.isEmpty ? [] : [entry.artist]
        parts.append(stream.label)
        if entry.streams.count > 1 { parts.append("\(entry.streams.count) versions") }
        return parts.joined(separator: " · ")
    }

    private func render() {
        guard server != nil else { return }
        if !loading && !loadFailed {
            let location = path.map { $0.name }.joined(separator: " › ")
            let help = type == .music ? "Hold a track for queue or downloads" : "Hold a file for options"
            hint.text = location + " · " + (query.isEmpty ? help : "Search · " + query)
        }
        rows = visibleEntries.map { entry in
            Row(title: entry.title, subtitle: subtitle(entry),
                icon: entry.isFolder ? "folder" : type == .music ? "music.note" : "film", action: { [weak self] in
                    guard let self = self else { return }
                    if entry.isFolder { self.path.append(.init(id: entry.id, name: entry.title)); self.query = ""; self.refresh() }
                    else if let item = self.item(entry) { self.onPlay(item) }
                    else { Ui.toast("This item has no playable HTTP media resource") }
                }, options: entry.isFolder ? nil : { [weak self] in self?.fileOptions(entry) })
        }
        if loadFailed {
            rows.append(Row(title: "Try again", subtitle: path.last?.name ?? libraryName, icon: "arrow.clockwise",
                            action: { [weak self] in self?.fetch() }))
            rows.append(Row(title: "All servers", subtitle: "Browse another folder or reconnect your NAS.", icon: "externaldrive",
                            action: { [weak self] in self?.showServers() }))
        } else if more && !loading {
            rows.append(Row(title: "Load more…", subtitle: "More items in this folder", icon: "ellipsis", action: { [weak self] in self?.fetch() }))
        } else if rows.isEmpty && !loading {
            rows.append(Row(title: query.isEmpty ? "No \(type == .music ? "music" : "videos") in this folder" : "No matching items", subtitle: "Go back to choose another folder, or refresh to try again.", icon: "folder", action: {}))
        }
    }
    private func fileOptions(_ entry: UPnPEntry) {
        guard let host = host, let primary = item(entry) else { return }
        let offline = DownloadManager.shared.localURL(primary) != nil
        var options: [(String, () -> Void)] = []
        if offline {
            options.append(("Play offline", { [weak self] in self?.onPlay(primary) }))
        } else {
            for stream in entry.streams {
                guard let version = item(entry, stream: stream) else { continue }
                options.append(("Play · " + stream.label, { [weak self] in self?.onPlay(version) }))
            }
        }
        if type == .music, let playQueue = onPlayQueue {
            let tracks = visibleEntries.compactMap { item($0) }
            options.insert(("Play from here", { playQueue(tracks, primary) }), at: 1)
        }
        if !offline {
            options.append(("Download to iPhone", { [weak host] in
                guard let host = host else { return }
                do { try DownloadManager.shared.enqueue(primary, provider: nil); Ui.toast("Added to Downloads") }
                catch { Ui.message(host, title: "Download", message: error.localizedDescription) }
            }))
        }
        Ui.choose(host, title: entry.title, items: options.map { $0.0 }) { options[$0].1() }
    }
}

final class DownloadsView: MediaListView {
    private weak var host: UIViewController?
    private let onPlay: (MediaItem) -> Void
    init(host: UIViewController, onPlay: @escaping (MediaItem) -> Void) {
        self.host = host; self.onPlay = onPlay
        super.init(frame: .zero)
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: DownloadManager.changed, object: nil)
        reload()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    deinit { NotificationCenter.default.removeObserver(self) }
    @objc private func reload() {
        let records = DownloadManager.shared.records
        hint.text = records.isEmpty ? "Download films, episodes and NAS files from their details or hold menu." : "Saved on this iPhone · tap for play, pause, retry or remove."
        rows = records.map { record in
            Row(title: record.item?.name ?? "Download", subtitle: record.label,
                icon: record.state == "complete" ? "checkmark.circle" : record.state == "paused" ? "pause.circle" : record.state == "failed" ? "exclamationmark.circle" : "arrow.down.circle",
                action: { [weak self] in self?.options(record.id) })
        }
    }
    private func options(_ id: String) {
        guard let host = host, let record = DownloadManager.shared.records.first(where: { $0.id == id }) else { return }
        var choices = [String]()
        switch record.state {
        case "complete": choices.append("Play offline")
        case "downloading": choices.append("Pause download")
        case "paused": choices.append("Resume download")
        default: choices.append("Retry download")
        }
        choices.append(record.state == "complete" ? "Delete download" : "Cancel and remove")
        Ui.choose(host, title: record.item?.name ?? "Download", items: choices) { [weak self] choice in
            guard let self = self else { return }
            if choice == 1 {
                Ui.confirm(host, title: choices[1] + "?", message: "This removes only the copy on this iPhone.", ok: "Remove") {
                    if PlaybackSession.shared.item?.downloadID == id { PlaybackSession.shared.stop() }
                    do { try DownloadManager.shared.remove(id) } catch { Ui.toast("Could not remove the download. Try again.") }
                }
            } else if record.state == "complete", let item = DownloadManager.shared.playable(record) { self.onPlay(item) }
            else if record.state == "downloading" { DownloadManager.shared.pause(id) }
            else { do { try DownloadManager.shared.resume(id) } catch { Ui.message(host, title: "Download", message: error.localizedDescription) } }
        }
    }
}
