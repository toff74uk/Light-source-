import UIKit

// MARK: - Appearance

final class AppearanceViewController: PageViewController {
    // Keep the names, order and sRGB values in sync with Light Retro.
    static let colours: [(name: String, value: UInt32)] = [
        ("Retro orange", 0xffff6025), ("Light blue", 0xff008cda), ("Pink", 0xffffd9e9), ("Yellow", 0xfffff1a6),
        ("Red", 0xffef5350), ("Rose", 0xffec407a), ("Purple", 0xffab47bc), ("Violet", 0xff7e57c2),
        ("Indigo", 0xff5c6bc0), ("Sky blue", 0xff42a5f5), ("Azure", 0xff29b6f6), ("Cyan", 0xff26c6da),
        ("Teal", 0xff26a69a), ("Green", 0xff66bb6a), ("Lime", 0xff9ccc65), ("Chartreuse", 0xffd4e157),
        ("Lemon", 0xffffee58), ("Gold", 0xffffca28), ("Coral", 0xffff7043), ("Cocoa", 0xff8d6e63),
        ("Slate", 0xff78909c), ("Silver", 0xffb0bec5), ("Pearl", 0xffeeeeee), ("Charcoal", 0xff555555),
        ("Soft rose", 0xfff8bbd0), ("Lavender", 0xffe1bee7), ("Lilac", 0xffd1c4e9), ("Ice blue", 0xffbbdefb),
        ("Ice cyan", 0xffb2ebf2), ("Mint", 0xffb2dfdb), ("Sage", 0xffc8e6c9), ("Peach", 0xffffe0b2)
    ]

    /// Adjustments are relative to the swatch. Preserve the exact colour of
    /// older profiles that only saved the final RGB value.
    private struct Draft {
        var swatch = Theme.blue
        var strength = 100
        var brightness = 100
        var dark = false
        var leftHanded = false

        static func load() -> Draft {
            let p = Prefs.named("appearance")
            let theme = Theme.read()
            var draft = Draft(swatch: UInt32(truncatingIfNeeded: p.long("theme_swatch", Int64(theme.base))),
                              strength: min(100, max(0, p.int("theme_strength", 100))),
                              brightness: min(100, max(30, p.int("theme_brightness", 100))),
                              dark: theme.black, leftHanded: p.bool("left_handed"))
            if draft.theme.base != theme.base {
                draft.swatch = theme.base
                draft.strength = 100
                draft.brightness = 100
            }
            return draft
        }

        var theme: Theme {
            let c = Theme.hsv(swatch)
            let base = Theme.colour(h: c.h, s: c.s * Double(strength) / 100,
                                    v: c.v * Double(brightness) / 100)
            return Theme(base: base, black: dark)
        }

        func save() {
            theme.save()
            let p = Prefs.named("appearance")
            p.putLong("theme_swatch", Int64(swatch))
            p.putInt("theme_strength", strength)
            p.putInt("theme_brightness", brightness)
            p.putBool("left_handed", leftHanded)
        }

        static func luminance(_ rgb: UInt32) -> Double {
            func linear(_ value: UInt32) -> Double {
                let x = Double(value & 255) / 255
                return x < 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb)
        }

        // Compare the weakest pairing, including the darkest selected tile.
        var contrast: (ratio: Double, preferDark: Bool) {
            let t = theme
            let surfaces = [t.base, t.end, t.panel, t.focus, t.active].map(Self.luminance)
            func weakest(_ colour: UInt32) -> Double {
                let foreground = Self.luminance(colour)
                return surfaces.map { (max(foreground, $0) + 0.05) / (min(foreground, $0) + 0.05) }.min() ?? 1
            }
            let white = weakest(0xffffffff)
            let black = weakest(Theme(base: t.base, black: true).text)
            return (dark ? black : white, black > white)
        }
    }

    private var draft = Draft()
    private let scroll = UIScrollView()
    private let colourLabel = Ui.label("Brand colour", 16, .white, lines: 1)
    private let chosenName = Ui.label("", 13, .white, lines: 1)
    private var swatches: [UIButton] = []
    private let strengthLabel = Ui.label("Colour strength", 14, .white, lines: 1)
    private let brightnessLabel = Ui.label("Brightness", 14, .white, lines: 1)
    private let strengthValue = Ui.label("", 14, .white, lines: 1)
    private let brightnessValue = Ui.label("", 14, .white, lines: 1)
    private let strength = UISlider()
    private let brightness = UISlider()
    private let whiteButton = LMButton("White text")
    private let darkButton = LMButton("Dark text")
    private let handedLabel = Ui.label("Left-handed navigation", 14, .white, lines: 1)
    private let handed = UISwitch()
    private let resetButton = LMButton("Reset appearance")
    private let cancelButton = LMButton("Cancel")
    private let saveButton = LMButton("Save")

    private let previewLabel = Ui.label("Library preview", 16, .white, lines: 1)
    private let sample = GradientView()
    private let sampleTitle = Ui.label("Settings", 14, nil, lines: 1)
    private let sampleBrand = BrandView()
    private let sampleMenu = ["Live TV", "Films", "My Music", "Settings"].map { Ui.label($0, 11, nil, lines: 1) }
    private let tilePanels = (0..<4).map { _ in UIView() }
    private let tileNames = ["Appearance", "Profiles", "Customise browsing", "Screensaver"].map { Ui.label($0, 11, nil, lines: 1) }
    private let tileIcons = MediaSetting.allCases.prefix(4).map { option -> UIImageView in
        let icon = UIImageView(image: UIImage(systemName: option.symbol))
        icon.tintColor = UIColor(argb: 0xff56c3ff)
        icon.backgroundColor = UIColor(argb: 0xff191d23)
        icon.layer.cornerRadius = 5
        icon.contentMode = .center
        icon.clipsToBounds = true
        return icon
    }
    private let contrastLabel = Ui.label("", 13, .white, lines: 2)
    private let improve = LMButton("", size: 13)
    private let panel = UIColor(argb: 0xff30363f)
    private let selected = UIColor(argb: 0xff155983)

    override var pageTitle: String { "Appearance" }
    override var showsBack: Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()
        draft = Draft.load()
        // The controls stay legible even when the saved palette has poor contrast.
        backdrop.set([UIColor(argb: 0xff191d23), UIColor(argb: 0xff101419)])
        titleLabel.textColor = .white
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.indicatorStyle = .white
        content.addSubview(scroll)
        colourLabel.font = Ui.font(16, bold: true)
        previewLabel.font = Ui.font(16, bold: true)
        chosenName.textAlignment = .right
        for label in [chosenName, handedLabel, contrastLabel] {
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.78
        }
        for (index, colour) in Self.colours.enumerated() {
            let button = UIButton(type: .custom)
            button.backgroundColor = UIColor(argb: colour.value)
            button.layer.cornerRadius = 7
            button.tag = index
            button.accessibilityLabel = colour.name
            button.setImage(UIImage(systemName: "checkmark.circle.fill"), for: .selected)
            let check: UIColor = Draft.luminance(colour.value) > 0.18 ? .black : .white
            button.tintColor = check
            button.layer.borderColor = check.cgColor
            button.addTarget(self, action: #selector(swatchTapped(_:)), for: .touchUpInside)
            scroll.addSubview(button)
            swatches.append(button)
        }
        strength.minimumValue = 0
        brightness.minimumValue = 30
        strength.accessibilityLabel = "Colour strength"
        brightness.accessibilityLabel = "Brightness"
        for slider in [strength, brightness] {
            slider.maximumValue = 100
            slider.minimumTrackTintColor = UIColor(argb: 0xff56c3ff)
            slider.addTarget(self, action: #selector(sliderMoved(_:)), for: .valueChanged)
        }
        for value in [strengthValue, brightnessValue] {
            value.textAlignment = .right
            value.font = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        }
        handed.accessibilityLabel = handedLabel.text
        handed.accessibilityHint = "Moves the navigation menu to the right."
        handed.onTintColor = UIColor(argb: Theme.blue)
        handed.addTarget(self, action: #selector(handedChanged), for: .valueChanged)
        let controls: [UIView] = [colourLabel, chosenName, strengthLabel, strengthValue, strength,
                                  brightnessLabel, brightnessValue, brightness, whiteButton, darkButton,
                                  handedLabel, handed, resetButton]
        for control in controls { scroll.addSubview(control) }

        for b in [whiteButton, darkButton, resetButton, cancelButton, saveButton, improve] {
            b.layer.cornerRadius = 8
            b.whiteText = true
            b.fillOverride = panel
        }
        saveButton.fillOverride = selected
        saveButton.accessibilityIdentifier = "appearance-save"
        cancelButton.accessibilityIdentifier = "appearance-cancel"
        resetButton.accessibilityIdentifier = "appearance-reset"
        improve.accessibilityIdentifier = "appearance-contrast-fix"
        whiteButton.action = { [weak self] in self?.draft.dark = false; self?.sync() }
        darkButton.action = { [weak self] in self?.draft.dark = true; self?.sync() }
        improve.action = { [weak self] in
            guard let self = self else { return }
            self.draft.dark = self.draft.contrast.preferDark
            self.sync()
        }
        resetButton.action = { [weak self] in self?.draft = Draft(); self?.sync() }
        cancelButton.action = { [weak self] in self?.close() }
        saveButton.action = { [weak self] in self?.draft.save(); self?.close() }

        sample.layer.cornerRadius = 8
        sample.clipsToBounds = true
        sample.isAccessibilityElement = true
        sample.accessibilityLabel = "Library preview"
        sample.accessibilityIdentifier = "appearance-preview"
        sample.addSubview(sampleBrand)
        sample.addSubview(sampleTitle)
        sampleTitle.font = Ui.font(14, bold: true)
        for tile in tilePanels {
            tile.layer.cornerRadius = 3
            sample.addSubview(tile)
        }
        for label in sampleMenu + tileNames {
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.7
            label.layer.cornerRadius = 3
            label.layer.masksToBounds = true
            sample.addSubview(label)
        }
        for icon in tileIcons { sample.addSubview(icon) }
        let fixed: [UIView] = [previewLabel, sample, contrastLabel, improve, cancelButton, saveButton]
        for control in fixed { content.addSubview(control) }
        content.onLayout = { [weak self] pane in self?.layout(pane) }
        sync()
    }

    private func layout(_ pane: Pane) {
        let w = pane.bounds.width
        let bottom = max(0, pane.bounds.height - 44)
        let left = min(410, (w * 0.48).rounded())
        let inner = max(0, left - 8)
        let topHeight = max(0, bottom - 10)
        scroll.frame = CGRect(x: 0, y: 0, width: left, height: topHeight)
        colourLabel.frame = CGRect(x: 0, y: 0, width: 122, height: 26)
        chosenName.frame = CGRect(x: 122, y: 0, width: max(0, inner - 122), height: 26)
        var y: CGFloat = 30
        let columns = min(8, max(4, Int(inner / 44)))
        let cell = inner / CGFloat(columns)
        for (i, button) in swatches.enumerated() {
            button.frame = CGRect(x: CGFloat(i % columns) * cell, y: y + CGFloat(i / columns) * 44,
                                  width: max(0, cell - 4), height: 40)
        }
        y += CGFloat((swatches.count + columns - 1) / columns) * 44 + 8
        for (label, value, slider) in [(strengthLabel, strengthValue, strength), (brightnessLabel, brightnessValue, brightness)] {
            label.frame = CGRect(x: 0, y: y, width: max(0, inner - 60), height: 20)
            value.frame = CGRect(x: inner - 60, y: y, width: 60, height: 20)
            slider.frame = CGRect(x: 4, y: y + 20, width: max(0, inner - 8), height: 36)
            y += 60
        }
        let half = max(0, inner - Ui.gap) / 2
        whiteButton.frame = CGRect(x: 0, y: y, width: half, height: 44)
        darkButton.frame = CGRect(x: half + Ui.gap, y: y, width: half, height: 44)
        y += 50
        handedLabel.frame = CGRect(x: 0, y: y, width: max(0, inner - 60), height: 44)
        handed.frame = CGRect(x: inner - 51, y: y + 6, width: 51, height: 31)
        resetButton.frame = CGRect(x: 0, y: y + 50, width: inner, height: 44)
        scroll.contentSize = CGSize(width: left, height: y + 100)

        let x = left + 12
        let right = max(0, w - x)
        previewLabel.frame = CGRect(x: x, y: 0, width: right, height: 26)
        sample.frame = CGRect(x: x, y: 30, width: right, height: max(0, topHeight - 82))
        layoutPreview()
        let fixWidth = improve.isHidden ? 0 : min(right * 0.53, 160)
        contrastLabel.frame = CGRect(x: x, y: topHeight - 44, width: max(0, right - fixWidth - 6), height: 44)
        improve.frame = CGRect(x: w - fixWidth, y: topHeight - 44, width: fixWidth, height: 44)
        let button = max(0, w - 8) / 2
        cancelButton.frame = CGRect(x: 0, y: bottom, width: button, height: 44)
        saveButton.frame = CGRect(x: button + 8, y: bottom, width: button, height: 44)
    }

    private func layoutPreview() {
        let w = sample.bounds.width, h = sample.bounds.height
        let header = min(48, h * 0.24)
        sampleBrand.frame = CGRect(x: 8, y: 2, width: 56, height: max(0, header - 4))
        sampleTitle.frame = CGRect(x: 66, y: 0, width: max(0, w - 74), height: header)
        let rail = min(90, w * 0.28)
        let tile = max(0, w - rail - 26) / 2
        let navX = draft.leftHanded ? w - rail - 8 : 8
        let tileX: CGFloat = draft.leftHanded ? 8 : rail + 14
        let height = max(0, h - header - 8)
        let stride = (height + 4) / 4
        for (i, label) in sampleMenu.enumerated() {
            label.frame = CGRect(x: navX, y: header + CGFloat(i) * stride, width: rail, height: max(0, stride - 4))
        }
        for (i, label) in tileNames.enumerated() {
            let x = tileX + CGFloat(i % 2) * (tile + 4)
            let y = header + CGFloat(i / 2) * stride * 2
            let tileHeight = max(0, stride * 2 - 4)
            tilePanels[i].frame = CGRect(x: x, y: y, width: tile, height: tileHeight)
            let side = min(36, max(0, tileHeight - 22))
            let top = y + (tileHeight - side - 16) / 2
            tileIcons[i].frame = CGRect(x: x + (tile - side) / 2, y: top, width: side, height: side)
            label.frame = CGRect(x: x + 2, y: top + side + 1, width: max(0, tile - 4), height: 15)
        }
    }

    @objc private func swatchTapped(_ sender: UIButton) {
        draft.swatch = Self.colours[sender.tag].value
        sync()
    }

    @objc private func sliderMoved(_ sender: UISlider) {
        let percent = Int(sender.value.rounded())
        if sender === strength { draft.strength = percent } else { draft.brightness = percent }
        sync()
    }

    @objc private func handedChanged() { draft.leftHanded = handed.isOn; sync() }

    private func sync() {
        let theme = draft.theme
        let name = Self.colours.first { $0.value == draft.swatch }?.name ?? "Custom"
        chosenName.text = name
        for (i, button) in swatches.enumerated() {
            let chosen = Self.colours[i].value == draft.swatch
            button.isSelected = chosen
            button.layer.borderWidth = chosen ? 2 : 0
            button.accessibilityTraits = chosen ? [.button, .selected] : .button
        }
        strength.value = Float(draft.strength)
        brightness.value = Float(draft.brightness)
        strengthValue.text = "\(draft.strength)%"
        brightnessValue.text = "\(draft.brightness)%"
        strength.accessibilityValue = strengthValue.text
        brightness.accessibilityValue = brightnessValue.text
        handed.isOn = draft.leftHanded
        whiteButton.isSelected = !draft.dark
        darkButton.isSelected = draft.dark
        whiteButton.fillOverride = draft.dark ? panel : selected
        darkButton.fillOverride = draft.dark ? selected : panel
        let contrast = draft.contrast
        improve.isHidden = contrast.preferDark == draft.dark
        improve.title = contrast.preferDark ? "Use dark text" : "Use white text"
        contrastLabel.text = contrast.ratio >= 4.5 ? "Good text contrast" : "Low text contrast"
        if improve.isHidden && contrast.ratio < 4.5 {
            contrastLabel.text = draft.dark ? "Try less colour strength or more brightness." : "Try lowering brightness."
        }
        sample.set([UIColor(argb: theme.base), UIColor(argb: theme.end)])
        sample.accessibilityValue = name + (draft.leftHanded ? ", navigation right" : ", navigation left")
        let text = UIColor(argb: theme.text)
        sampleTitle.textColor = text
        for (i, label) in sampleMenu.enumerated() {
            label.textColor = text
            label.backgroundColor = UIColor(argb: i == 3 ? theme.active : theme.panel)
        }
        for (i, label) in tileNames.enumerated() {
            label.textColor = text
            tilePanels[i].backgroundColor = UIColor(argb: i == 0 ? theme.focus : theme.panel)
            tilePanels[i].layer.borderColor = text.cgColor
            tilePanels[i].layer.borderWidth = i == 0 ? 1 : 0
        }
        content.setNeedsLayout()
    }
}

// MARK: - Screensaver settings

final class ScreensaverSettingsViewController: PageViewController {
    static let minuteChoices = [0, 2, 5, 10, 15]
    static let labels = ["Off", "2 minutes", "5 minutes", "10 minutes", "15 minutes"]

    static func minutes() -> Int {
        let m = Prefs.named("appearance").int("idle_minutes", 5)
        return minuteChoices.contains(m) ? m : 5
    }

    static func delay() -> TimeInterval { TimeInterval(minutes() * 60) }

    private let startLabel = Ui.label("Start after", 16, nil, lines: 1)
    private let delayButton = LMButton("")
    private let hint = Ui.label("The logo and local time drift across the screen when menus are idle. Tap to return. Your iPhone’s Auto-Lock setting still applies.", 14, nil, lines: 0)
    private let previewButton = LMButton("Preview screensaver")
    private let scene = ScreensaverScene()

    override var pageTitle: String { "Screensaver" }

    override func viewDidLoad() {
        super.viewDidLoad()
        startLabel.font = Ui.font(16, bold: true)
        hint.textColor = Ui.muted
        hint.adjustsFontSizeToFitWidth = true
        hint.minimumScaleFactor = 0.85
        delayButton.action = { [weak self] in self?.chooseDelay() }
        previewButton.action = { IdleMonitor.shared.showScreensaver() }
        previewButton.accessibilityIdentifier = "screensaver-preview"
        scene.layer.cornerRadius = 10
        scene.clipsToBounds = true
        scene.accessibilityIdentifier = "screensaver-inline-preview"
        let elements: [UIView] = [startLabel, delayButton, hint, previewButton, scene]
        for control in elements { content.addSubview(control) }
        content.onLayout = { [weak self] pane in
            guard let self = self else { return }
            let w = pane.bounds.width, h = pane.bounds.height
            let left = min(385, (w * 0.46).rounded())
            self.startLabel.frame = CGRect(x: 0, y: 4, width: left, height: 24)
            self.delayButton.frame = CGRect(x: 0, y: 34, width: left, height: Ui.row)
            self.hint.frame = CGRect(x: 0, y: 88, width: left, height: max(0, h - 144))
            self.previewButton.frame = CGRect(x: 0, y: max(0, h - Ui.row), width: left, height: Ui.row)
            self.scene.frame = CGRect(x: left + 16, y: 4, width: max(0, w - left - 16), height: max(0, h - 4))
        }
        refresh()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        scene.start()
    }

    override func viewWillDisappear(_ animated: Bool) {
        scene.stop()
        super.viewWillDisappear(animated)
    }

    private func refresh() {
        let index = Self.minuteChoices.firstIndex(of: Self.minutes()) ?? 2
        delayButton.title = Self.labels[index]
        delayButton.accessibilityLabel = "Start after"
        delayButton.accessibilityValue = Self.labels[index]
    }

    private func chooseDelay() {
        let chosen = Self.minuteChoices.firstIndex(of: Self.minutes()) ?? 2
        Ui.choose(self, title: "Start after", items: Self.labels, selected: chosen) { [weak self] index in
            Prefs.named("appearance").putInt("idle_minutes", Self.minuteChoices[index])
            self?.refresh()
            IdleMonitor.shared.reset()
        }
    }
}

// MARK: - Profiles

final class ProfilesViewController: PageViewController {
    private let profiles = Profiles()
    private var board: TileBoardView?

    override var pageTitle: String { return "Profiles" }
    override var pageSubtitle: String { return "Save and load named settings on this iPhone. Save again to keep later changes." }

    override func viewDidLoad() {
        super.viewDidLoad()
        show()
    }

    private func show() {
        board?.removeFromSuperview()
        let created = TileBoardView(heading: "PROFILES")
        created.rail("Save current profile", selected: false) { [weak self] in self?.name(nil, rename: false) }
        created.rail("What is saved?", selected: false) { [weak self] in
            guard let self = self else { return }
            Ui.message(self, title: "Your saved profile",
                       message: "Colours, text choice, screensaver, subtitle choices, menu sections, category and station choices, favourites and watch history.\n\nProfiles belong to the current provider login and stay on this iPhone. The provider login itself is shared. This is a manual snapshot, not an automatic or portable backup.")
        }
        let list = profiles.list()
        for entry in list {
            created.add(Json.str(entry, "name"), glyph: "profile") { [weak self] in self?.options(entry) }
        }
        if list.isEmpty {
            created.add("Save your first profile", glyph: "list") { [weak self] in self?.name(nil, rename: false) }
        }
        content.addSubview(created)
        content.onLayout = { pane in created.frame = pane.bounds }
        content.setNeedsLayout()
        board = created
    }

    private func report(_ error: Error) {
        statusLabel.text = (error as? UserError)?.message ?? "Could not complete this operation."
    }

    private func name(_ saved: [String: Any]?, rename: Bool) {
        Ui.input(self, title: rename ? "Rename profile" : "Save current profile",
                 text: saved.map { Json.str($0, "name") } ?? "", placeholder: "Profile name") { [weak self] title in
            guard let self = self else { return }
            do {
                if rename, let saved = saved { try self.profiles.rename(Json.str(saved, "id"), title) }
                else { try self.profiles.save(title, replace: false) }
                self.show()
                self.statusLabel.text = "Profile saved."
            } catch { self.report(error) }
        }
    }

    private func options(_ entry: [String: Any]) {
        let id = Json.str(entry, "id"), name = Json.str(entry, "name")
        Ui.choose(self, title: name, items: ["Load profile", "Replace with current settings", "Rename", "Delete"], cancel: "Close") { [weak self] n in
            guard let self = self else { return }
            switch n {
            case 0:
                Ui.confirm(self, title: "Load " + name + "?",
                           message: "This replaces your current settings and browsing choices with the saved snapshot. Save your current setup first if you want to keep it.",
                           ok: "Load") { [weak self] in
                    guard let self = self else { return }
                    do {
                        try self.profiles.load(id)
                        Ui.load()
                        self.show()
                        self.statusLabel.text = name + " loaded."
                    } catch { self.report(error) }
                }
            case 1:
                Ui.confirm(self, title: "Replace " + name + "?", message: "Save the current setup over this snapshot?", ok: "Replace") { [weak self] in
                    guard let self = self else { return }
                    do {
                        try self.profiles.save(name, replace: true)
                        self.show()
                        self.statusLabel.text = "Profile updated."
                    } catch { self.report(error) }
                }
            case 2:
                self.name(entry, rename: true)
            default:
                Ui.confirm(self, title: "Delete " + name + "?", message: "Only this saved profile will be removed.", ok: "Delete") { [weak self] in
                    guard let self = self else { return }
                    do { try self.profiles.delete(id); self.show() } catch { self.report(error) }
                }
            }
        }
    }
}

// MARK: - Customise browsing

/// One draft for sections, categories and titles; nothing is applied until Save.
final class CustomiseViewController: PageViewController, UITableViewDataSource, UITableViewDelegate {
    private static let pageSize = 48
    private let store = LocalStore.shared
    private var provider: Provider?

    private var mainOrder = MainSections.order()
    private var hiddenMain = MainSections.hidden()
    private var categoryLists: [Kind: [MediaCategory]] = [:]
    private var hiddenCategories: [Kind: Set<String>] = [:]
    private var catalogues: [Kind: [MediaItem]] = [:]
    private var hiddenItems: [Kind: Set<String>] = [:]
    private var section = "Main sections"
    private var kind: Kind?
    private var category = ""
    private var page = 0
    private var pages = 1
    private var displayed: [MediaCategory] = []
    private var shown: [MediaItem] = []
    private var dirty = false
    private var generation = 0

    private let toolsButton = LMButton("Options")
    private var sectionButtons: [LMButton] = []
    private let headings = ["1  SECTION", "2  CATEGORY", "3  CHANNELS / ITEMS"].map { Ui.label($0, 12, nil, lines: 1) }
    private let categoryTable = UITableView(frame: .zero, style: .plain)
    private let itemTable = UITableView(frame: .zero, style: .plain)
    private let heading = Ui.label("Loading…", 16, nil, lines: 1)
    private var actionButtons: [LMButton] = []
    private let cancelButton = LMButton("Cancel", size: 16)
    private let saveButton = LMButton("Save", size: 16)

    override var pageTitle: String { return "Customise browsing" }
    override var pageSubtitle: String { return "Tap a box to show or hide · Hold a row to reorder" }
    override var showsBack: Bool { return false }

    override func viewDidLoad() {
        super.viewDidLoad()
        if let c = try? store.account() { provider = Provider(c) }
        for k in [Kind.LIVE, Kind.MOVIE, Kind.SERIES] {
            hiddenCategories[k] = store.hidden(k)
            hiddenItems[k] = k == .LIVE ? store.hiddenStations() : store.hiddenTitles(k)
        }
        toolsButton.action = { [weak self] in self?.tools() }
        view.addSubview(toolsButton)
        for title in ["Main sections", "Live TV", "Films", "Series"] {
            let b = LMButton(title, size: 15) { [weak self] in self?.load(title) }
            b.alignLeft()
            b.accessibilityIdentifier = title
            sectionButtons.append(b)
            content.addSubview(b)
        }
        headings.forEach { $0.textColor = Ui.muted; content.addSubview($0) }
        for table in [categoryTable, itemTable] {
            table.dataSource = self
            table.delegate = self
            table.backgroundColor = .clear
            table.separatorStyle = .none
            table.rowHeight = 44
            table.register(PanelCell.self, forCellReuseIdentifier: "row")
            table.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(held(_:))))
            content.addSubview(table)
        }
        content.addSubview(heading)
        let labels = ["Select all", "Deselect all", "‹ Previous", "Next ›"]
        for (n, label) in labels.enumerated() {
            let b = LMButton(label, size: 13) { [weak self] in self?.action(n) }
            actionButtons.append(b)
            content.addSubview(b)
        }
        cancelButton.layer.cornerRadius = 8
        saveButton.layer.cornerRadius = 8
        cancelButton.accessibilityIdentifier = "browsing-cancel"
        saveButton.accessibilityIdentifier = "browsing-save"
        cancelButton.whiteText = true
        saveButton.whiteText = true
        cancelButton.fillOverride = UIColor(argb: 0xff30363f)
        saveButton.fillOverride = UIColor(argb: 0xff155983)
        cancelButton.action = { [weak self] in self?.leave() }
        saveButton.action = { [weak self] in self?.save(exit: true) }
        content.addSubview(cancelButton)
        content.addSubview(saveButton)
        content.onLayout = { [weak self] pane in self?.layout(pane) }
        load("Main sections")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let r = pageRect
        toolsButton.frame = CGRect(x: r.maxX - 90, y: r.minY, width: 90, height: 44)
    }

    private func layout(_ pane: Pane) {
        let w = pane.bounds.width, footerTop = pane.bounds.height - 44
        let first = (w * 0.23).rounded(), second = (w * 0.27).rounded()
        let x2 = first, x3 = first + second
        headings[0].frame = CGRect(x: 0, y: 0, width: first - 12, height: 22)
        headings[1].frame = CGRect(x: x2, y: 0, width: second - 12, height: 22)
        headings[2].frame = CGRect(x: x3, y: 0, width: w - x3, height: 22)
        let pitch = min(48, max(1, (footerTop - 28) / CGFloat(max(1, sectionButtons.count))))
        for (n, b) in sectionButtons.enumerated() {
            b.frame = CGRect(x: 0, y: 24 + CGFloat(n) * pitch, width: first - 12, height: max(1, pitch - 4))
        }
        let listHeight = max(0, footerTop - 6 - 24)
        categoryTable.frame = CGRect(x: x2, y: 24, width: second - 12, height: listHeight)
        heading.frame = CGRect(x: x3, y: 22, width: w - x3, height: 24)
        itemTable.frame = CGRect(x: x3, y: 48, width: w - x3, height: max(0, listHeight - 24 - 40))
        let each = (w - x3 - 3 * 4) / 4
        for (n, b) in actionButtons.enumerated() {
            b.frame = CGRect(x: x3 + CGFloat(n) * (each + 4), y: itemTable.frame.maxY + 4, width: each, height: 34)
        }
        let half = (w - 6) / 2
        cancelButton.frame = CGRect(x: 0, y: footerTop, width: half, height: 44)
        saveButton.frame = CGRect(x: half + 6, y: footerTop, width: half, height: 44)
    }

    // MARK: loading

    private func load(_ title: String) {
        page = 0
        section = title
        kind = title == "Live TV" ? .LIVE : title == "Films" ? .MOVIE : title == "Series" ? .SERIES : nil
        for b in sectionButtons { b.isSelected = b.accessibilityIdentifier == title }
        generation += 1
        let ticket = generation
        guard let requested = kind else {
            displayed = []
            shown = []
            heading.text = "Main sections"
            statusLabel.text = "Tap to show or hide a menu heading · Hold to reorder"
            categoryTable.reloadData()
            itemTable.reloadData()
            updateActions()
            return
        }
        statusLabel.text = "Tap a category to see its titles · Tap a box to show or hide · Hold to reorder"
        if categoryLists[requested] != nil && catalogues[requested] != nil {
            refreshCategories()
            showItems()
            return
        }
        heading.text = "Loading…"
        displayed = []
        shown = []
        categoryTable.reloadData()
        itemTable.reloadData()
        let source = provider
        Task { [weak self] in
            do {
                let cats: [MediaCategory]
                let items: [MediaItem]
                if let source = source {
                    cats = try await source.categories(requested)
                    items = try await source.catalogue(requested, "")
                } else {
                    cats = Demo.categories()
                    items = Demo.catalogue(requested)
                }
                guard let self = self, ticket == self.generation else { return }
                self.categoryLists[requested] = self.store.ordered(requested, cats)
                self.catalogues[requested] = self.store.orderedItems(requested, items)
                self.refreshCategories()
                self.showItems()
            } catch {
                guard let self = self, ticket == self.generation else { return }
                self.heading.text = "Could not load"
                self.statusLabel.text = safeError(error)
            }
        }
    }

    private func refreshCategories() {
        guard let kind = kind else { return }
        displayed = [MediaCategory(id: "", name: "All categories")] + (categoryLists[kind] ?? []).filter { !$0.id.isEmpty }
        if !displayed.contains(where: { $0.id == category }) { category = "" }
        categoryTable.reloadData()
    }

    private func showItems() {
        guard let kind = kind else { return }
        let name = displayed.first { $0.id == category && !category.isEmpty }?.name ?? "All titles"
        let filtered = (catalogues[kind] ?? []).filter { category.isEmpty || category == $0.category }
        pages = max(1, (filtered.count + CustomiseViewController.pageSize - 1) / CustomiseViewController.pageSize)
        page = max(0, min(page, pages - 1))
        let start = page * CustomiseViewController.pageSize
        shown = Array(filtered[min(start, filtered.count)..<min(start + CustomiseViewController.pageSize, filtered.count)])
        heading.text = "\(name) · \(page + 1) / \(pages)"
        itemTable.reloadData()
        updateActions()
    }

    private func updateActions() {
        actionButtons[0].title = kind == nil ? "Show all" : "Select all"
        actionButtons[1].title = kind == nil ? "Hide all" : "Deselect all"
        actionButtons[2].isEnabled = kind != nil && page > 0
        actionButtons[3].isEnabled = kind != nil && page < pages - 1
    }

    private func action(_ n: Int) {
        if let kind = kind {
            var hidden = hiddenItems[kind] ?? []
            switch n {
            case 0: shown.forEach { hidden.remove($0.id) }; dirty = true
            case 1: shown.forEach { hidden.insert($0.id) }; dirty = true
            case 2: if page > 0 { page -= 1 }
            default: if page < pages - 1 { page += 1 }
            }
            hiddenItems[kind] = hidden
            showItems()
            if n >= 2 { itemTable.setContentOffset(.zero, animated: false) }
        } else if n == 0 {
            hiddenMain.removeAll(); dirty = true; itemTable.reloadData()
        } else if n == 1 {
            hiddenMain = Set(MainSections.ids.filter { $0 != "Settings" }); dirty = true; itemTable.reloadData()
        }
    }

    // MARK: tables

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if tableView === categoryTable { return kind == nil ? 1 : displayed.count }
        return kind == nil ? mainOrder.count : shown.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
        guard let row = cell as? PanelCell else { return cell }
        let n = indexPath.row
        row.bottomGap = 4
        row.onCheckTap = nil
        if tableView === categoryTable {
            guard let kind = kind else {
                row.title.text = "Main menu headings"
                row.showsCheck = false
                row.activated = true
                return row
            }
            let c = displayed[n]
            row.title.text = c.name
            row.activated = c.id == category
            row.showsCheck = !c.id.isEmpty
            row.check.checked = c.id.isEmpty || !(hiddenCategories[kind]?.contains(c.id) ?? false)
            if !c.id.isEmpty {
                row.onCheckTap = { [weak self] in self?.toggleCategory(c) }
            }
            return row
        }
        row.activated = false
        row.showsCheck = true
        if let kind = kind {
            row.title.text = shown[n].name
            row.check.checked = !(hiddenItems[kind]?.contains(shown[n].id) ?? false)
        } else {
            row.title.text = MainSections.title(mainOrder[n])
            row.check.checked = !hiddenMain.contains(mainOrder[n])
        }
        return row
    }

    private func toggleCategory(_ c: MediaCategory) {
        guard let kind = kind else { return }
        var hidden = hiddenCategories[kind] ?? []
        if hidden.contains(c.id) { hidden.remove(c.id) } else { hidden.insert(c.id) }
        hiddenCategories[kind] = hidden
        dirty = true
        categoryTable.reloadData()
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let n = indexPath.row
        if tableView === categoryTable {
            guard kind != nil, n < displayed.count else { return }
            if category != displayed[n].id { page = 0 }
            category = displayed[n].id
            categoryTable.reloadData()
            showItems()
            return
        }
        if let kind = kind {
            guard n < shown.count else { return }
            var hidden = hiddenItems[kind] ?? []
            if hidden.contains(shown[n].id) { hidden.remove(shown[n].id) } else { hidden.insert(shown[n].id) }
            hiddenItems[kind] = hidden
        } else {
            let id = mainOrder[n]
            if id == "Settings" {
                Ui.toast("Settings always stays in the menu.")
                return
            }
            if hiddenMain.contains(id) { hiddenMain.remove(id) } else { hiddenMain.insert(id) }
        }
        dirty = true
        tableView.reloadRows(at: [indexPath], with: .none)
    }

    @objc private func held(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let table = g.view as? UITableView,
              let path = table.indexPathForRow(at: g.location(in: table)) else { return }
        let n = path.row
        if table === categoryTable {
            guard let kind = kind, n < displayed.count, !displayed[n].id.isEmpty else { return }
            let c = displayed[n]
            reorder(c.name) { [weak self] delta in self?.moveCategory(kind, c, delta) }
        } else if kind != nil {
            guard n < shown.count else { return }
            reorder(shown[n].name) { [weak self] delta in self?.moveItem(n, delta) }
        } else {
            reorder(MainSections.title(mainOrder[n])) { [weak self] delta in self?.moveItem(n, delta) }
        }
    }

    private func reorder(_ title: String, _ move: @escaping (Int) -> Void) {
        Ui.choose(self, title: title, items: ["Move up", "Move down", "Move to top"]) { n in
            move(n == 0 ? -1 : n == 1 ? 1 : -10_000)
        }
    }

    private func moveCategory(_ kind: Kind, _ c: MediaCategory, _ delta: Int) {
        guard var list = categoryLists[kind], let from = list.firstIndex(of: c) else { return }
        let firstReal = list.first?.id.isEmpty == true ? 1 : 0
        let to = max(firstReal, min(list.count - 1, from + delta))
        list.remove(at: from)
        list.insert(c, at: to)
        categoryLists[kind] = list
        dirty = true
        category = c.id
        refreshCategories()
        showItems()
    }

    private func moveItem(_ at: Int, _ delta: Int) {
        if let kind = kind {
            guard var all = catalogues[kind], at < shown.count else { return }
            let to = max(0, min(shown.count - 1, at + delta))
            let item = shown[at], target = shown[to]
            guard let from = all.firstIndex(of: item), let dest = all.firstIndex(of: target) else { return }
            all.remove(at: from)
            all.insert(item, at: dest)
            catalogues[kind] = all
            dirty = true
            showItems()
        } else {
            let to = max(0, min(mainOrder.count - 1, at + delta))
            let id = mainOrder.remove(at: at)
            mainOrder.insert(id, at: to)
            dirty = true
            itemTable.reloadData()
        }
    }

    // MARK: tools, saving and leaving

    private func tools() {
        Ui.choose(self, title: "Browsing tools", items: ["Manage channel duplicates", "Restore all categories"], cancel: "Close") { [weak self] n in
            guard let self = self else { return }
            if n == 1 {
                Ui.confirm(self, title: "Show all categories again?", ok: "Restore") { [weak self] in
                    guard let self = self else { return }
                    for k in [Kind.LIVE, Kind.MOVIE, Kind.SERIES] { self.hiddenCategories[k] = [] }
                    self.dirty = true
                    self.categoryTable.reloadData()
                    Ui.toast("All categories restored. Save to apply.")
                }
            } else if self.kind == .LIVE {
                self.duplicates()
            } else {
                Ui.message(self, title: "Channel duplicates", message: "Select Live TV first.")
            }
        }
    }

    private func duplicates() {
        var order: [String] = []
        var groups: [String: [MediaItem]] = [:]
        for i in shown {
            var key = i.name.lowercased().replacingOccurrences(of: "\\b(hd|sd|fhd|uhd|4k)\\b", with: "", options: .regularExpression)
            key = key.replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(i)
        }
        let matches = order.compactMap { groups[$0] }.filter { $0.count > 1 }
        if matches.isEmpty {
            Ui.message(self, title: "No matching names found",
                       message: "Only channels in the shown category were checked. You can still select channels individually.")
            return
        }
        let labels = matches.map { "\($0[0].name) · \($0.count) versions" }
        Ui.choose(self, title: "Choose a group to review", items: labels) { [weak self] n in
            guard let self = self else { return }
            let group = matches[n]
            Ui.choose(self, title: "Keep which version?", items: group.map { $0.name + " · " + $0.id }) { [weak self] index in
                guard let self = self else { return }
                var hidden = self.hiddenItems[.LIVE] ?? []
                group.forEach { hidden.insert($0.id) }
                hidden.remove(group[index].id)
                self.hiddenItems[.LIVE] = hidden
                self.dirty = true
                self.showItems()
            }
        }
    }

    private func save(exit: Bool) {
        for (k, list) in categoryLists {
            store.setHidden(k, hiddenCategories[k] ?? [])
            store.order(k, list)
        }
        for k in [Kind.LIVE, Kind.MOVIE, Kind.SERIES] where categoryLists[k] == nil {
            store.setHidden(k, hiddenCategories[k] ?? [])
        }
        for (k, items) in catalogues { store.saveBrowsingItems(k, items, hiddenItems[k] ?? []) }
        MainSections.save(order: mainOrder, hidden: hiddenMain)
        dirty = false
        Prefs.flushAll()
        if exit { close() }
    }

    private func leave() {
        if !dirty { close(); return }
        Ui.ask(self, title: "Save browsing changes?", yes: "Save", no: "Discard changes", cancel: "Keep editing",
               onYes: { [weak self] in self?.save(exit: true) }, onNo: { [weak self] in self?.close() })
    }
}
