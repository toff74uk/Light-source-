import UIKit

/// The first row and the last two destinations have the same positions
/// as Light Retro. The three central tools are specific to each app.
enum MediaSetting: String, CaseIterable {
    case appearance = "Appearance"
    case profiles = "Profiles"
    case browsing = "Customise browsing"
    case screensaver = "Screensaver"
    case folders = "Folder setup"
    case playback = "Playback"
    case account = "Account"
    case history = "Watch history"
    case updates = "Updates"
    case about = "About"

    var symbol: String {
        switch self {
        case .appearance: return "paintpalette"
        case .profiles: return "person.2"
        case .browsing: return "square.grid.3x3"
        case .screensaver: return "moon.stars"
        case .folders: return "folder"
        case .playback: return "play.rectangle"
        case .account: return "person.crop.circle"
        case .history: return "clock.arrow.circlepath"
        case .updates: return "arrow.down.circle"
        case .about: return "info.circle"
        }
    }
}

final class SettingsBoard: UIView {
    private let done = LMButton("✓   Save & Exit")
    private let scroll = UIScrollView()
    private let tiles = MediaSetting.allCases.map { SettingsButton($0) }
    var onSelect: ((MediaSetting) -> Void)?
    var onExit: (() -> Void)?

    init(selection: MediaSetting, allowExit: Bool) {
        super.init(frame: .zero)
        addSubview(scroll)
        for (i, tile) in tiles.enumerated() {
            tile.tag = i
            tile.isSelected = tile.setting == selection
            tile.addTarget(self, action: #selector(chose(_:)), for: .touchUpInside)
            scroll.addSubview(tile)
        }
        done.layer.cornerRadius = 8
        done.fillOverride = Ui.active
        done.accessibilityIdentifier = "save-exit"
        done.accessibilityLabel = "Save & Exit"
        done.action = { [weak self] in self?.onExit?() }
        done.isHidden = !allowExit
        addSubview(done)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func chose(_ sender: SettingsButton) {
        tiles.forEach { $0.isSelected = $0 === sender }
        onSelect?(sender.setting)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let gap: CGFloat = 8
        let width = bounds.width
        let cols = width < 500 ? 3 : 5
        let footer: CGFloat = done.isHidden ? 0 : 52
        let height = max(0, bounds.height - footer)
        scroll.frame = CGRect(x: 0, y: 0, width: width, height: height)
        let rows = (tiles.count + cols - 1) / cols
        let w = max(0, (width - CGFloat(cols - 1) * gap) / CGFloat(cols))
        let h = max(88, min(120, (height - CGFloat(rows - 1) * gap) / CGFloat(rows)))
        for (i, tile) in tiles.enumerated() {
            tile.frame = CGRect(x: CGFloat(i % cols) * (w + gap), y: CGFloat(i / cols) * (h + gap), width: w, height: h)
        }
        scroll.contentSize = CGSize(width: width, height: CGFloat(rows) * (h + gap) - gap)
        done.frame = CGRect(x: 0, y: height + gap, width: width, height: 44)
    }
}

private final class SettingsButton: UIControl {
    let setting: MediaSetting
    private let glyph = UIImageView()
    private let title = Ui.label("", 12, nil, lines: 2)
    init(_ setting: MediaSetting) {
        self.setting = setting
        super.init(frame: .zero)
        layer.cornerRadius = 8
        layer.borderColor = Ui.text.cgColor
        glyph.contentMode = .center
        glyph.image = UIImage(systemName: setting.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .regular))
        glyph.tintColor = UIColor(argb: 0xff56c3ff)
        glyph.backgroundColor = UIColor(argb: 0xff191d23)
        glyph.layer.cornerRadius = 8
        glyph.clipsToBounds = true
        title.text = setting.rawValue
        title.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.8
        title.textAlignment = .center
        addSubview(glyph)
        addSubview(title)
        isAccessibilityElement = true
        accessibilityLabel = setting.rawValue
        accessibilityIdentifier = "settings-" + setting.rawValue
        if setting == .folders { accessibilityHint = "Network servers and saved folders" }
        style()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override var isHighlighted: Bool { didSet { style() } }
    override var isSelected: Bool { didSet { style() } }
    private func style() {
        backgroundColor = isSelected || isHighlighted ? Ui.active : Ui.panel
        layer.borderWidth = isSelected || isHighlighted ? 1.5 : 0
        accessibilityTraits = isSelected ? [.button, .selected] : .button
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let top = max(4, (bounds.height - 80) / 2)
        glyph.frame = CGRect(x: bounds.midX - 21.5, y: top, width: 43, height: 43)
        title.frame = CGRect(x: 4, y: glyph.frame.maxY + 6, width: max(0, bounds.width - 8), height: 31)
    }
}

enum PlayerPreferences {
    static let steps = [5, 10, 15, 30, 60]
    static var skip: Int {
        get {
            let value = Prefs.named("appearance").int("double_tap_seconds", 10)
            return steps.contains(value) ? value : 10
        }
        set {
            if steps.contains(newValue) { Prefs.named("appearance").putInt("double_tap_seconds", newValue) }
        }
    }
    static var handsLeft: Bool { Prefs.named("appearance").bool("left_handed") }
}
