import AppKit
import SwiftUI

private extension WaveformMode {
    var summary: String {
        switch self {
        case .animated: return "Simulated · No audio capture"
        case .balanced: return "Real audio · Fewer updates"
        case .live: return "Real audio · Full detail"
        }
    }

    var help: String {
        switch self {
        case .animated: return "Animate the bars during playback without capturing audio."
        case .balanced: return "Follow the music with 20 updates per second and smooth motion between them."
        case .live: return "Show each change in the audio levels at up to 60 updates per second."
        }
    }
}

/// An accessory app has no document windows. This is its only key window.
@MainActor
final class SettingsWindow: NSWindowController, NSWindowDelegate {
    enum Page: String, CaseIterable {
        case appearance = "Appearance", behavior = "Behavior", alerts = "Alerts", permissions = "Permissions", privacy = "Privacy"

        var symbol: String {
            switch self {
            case .appearance: return "paintpalette.fill"
            case .behavior: return "cursorarrow.motionlines"
            case .alerts: return "bell.fill"
            case .permissions: return "lock.shield.fill"
            case .privacy: return "hand.raised.fill"
            }
        }
    }

    private let privacy: PrivacyPreferences
    private let settings: RimwaveSettings
    private let status: () -> SettingsStatus
    private let action: (SettingsAction) -> Void
    var onClose: (() -> Void)?

    private let content = SettingsPane()
    private let pageView = SettingsPane()
    private var navigation: [NavButton] = []
    private var toggles: [RimwaveToggle: NSSwitch] = [:]
    private var sliders: [RimwaveSlider: (NSSlider, NSTextField)] = [:]
    private var actions: [NSButton: SettingsAction] = [:]
    private var defaultPage: NSSegmentedControl?
    private var waveformPicker: (control: NSSegmentedControl, note: NSTextField)?
    private var preview: SettingsPreview?
    private var statusUpdates: [(SettingsStatus) -> Void] = []
    private var timer: Timer?
    private(set) var page = Page.appearance
    private let width: CGFloat = 492
    private var y: CGFloat = 0

    init(settings: RimwaveSettings, privacy: PrivacyPreferences? = nil, status: @escaping () -> SettingsStatus,
         action: @escaping (SettingsAction) -> Void) {
        self.settings = settings
        self.privacy = privacy ?? PrivacyPreferences()
        self.status = status
        self.action = action
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 740, height: 590),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Rimwave Settings"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: window)
        window.delegate = self
        content.drawsBackground = true
        window.contentView = content
        window.center()
        // Retain the original settings window location on upgrade.
        window.setFrameAutosaveName("Rimwave Settings")
        sidebar()
        pageView.frame = CGRect(x: 218, y: 0, width: width, height: 590)
        content.addSubview(pageView)
        select(.appearance)
    }

    required init?(coder: NSCoder) { fatalError("Use init(settings:status:action:)") }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        refresh()
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        preview?.removeFromSuperview()
        onClose?()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        refresh()
        updateTimer()
    }

    func windowDidResignKey(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
    }

    private func updateTimer() {
        timer?.invalidate()
        timer = nil
        guard window?.isKeyWindow == true, page != .appearance, page != .privacy else { return }
        // Read existing monitor snapshots only while their page is in use.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStatus() }
        }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func sidebar() {
        let material = NSVisualEffectView(frame: CGRect(x: 0, y: 0, width: 188, height: 590))
        material.material = .sidebar
        material.blendingMode = .behindWindow
        material.state = .active
        content.addSubview(material)
        let edge = NSBox(frame: CGRect(x: 187, y: 0, width: 1, height: 590))
        edge.boxType = .separator
        content.addSubview(edge)

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.frame = CGRect(x: 14, y: 53, width: 48, height: 48)
        content.addSubview(icon)
        content.label("Rimwave", x: 69, y: 57, width: 110, size: 18, weight: .bold)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        content.label(version.map { "Publik " + $0 } ?? "Settings", x: 69, y: 81,
                      width: 110, size: 11, color: .secondaryLabelColor)

        for (i, page) in Page.allCases.enumerated() {
            let button = NavButton(title: page.rawValue, target: self, action: #selector(navigate(_:)))
            button.identifier = .init("page." + page.rawValue)
            button.frame = CGRect(x: 12, y: 128 + 40 * i, width: 164, height: 36)
            button.isBordered = false
            button.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)
            button.setAccessibilityLabel(page.rawValue)
            content.addSubview(button)
            navigation.append(button)
        }
        let reset = NSButton(title: "Restore Defaults…", target: self, action: #selector(reset))
        reset.frame = CGRect(x: 12, y: 539, width: 164, height: 32)
        reset.font = .systemFont(ofSize: 12)
        reset.isBordered = false
        reset.image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil)
        reset.imagePosition = .imageLeading
        reset.imageHugsTitle = true
        reset.contentTintColor = .secondaryLabelColor
        content.addSubview(reset)
    }

    @objc private func navigate(_ sender: NSButton) {
        guard let index = navigation.firstIndex(where: { $0 === sender }) else { return }
        select(Page.allCases[index])
    }

    func select(_ page: Page) {
        self.page = page
        for (i, item) in navigation.enumerated() {
            item.state = Page.allCases[i] == page ? .on : .off
            item.needsDisplay = true
        }
        pageView.subviews.forEach { $0.removeFromSuperview() }
        statusUpdates.removeAll()
        toggles.removeAll()
        sliders.removeAll()
        actions.removeAll()
        defaultPage = nil
        waveformPicker = nil
        preview = nil
        pageView.label(page.rawValue, x: 0, y: 34, width: 313, size: 23, weight: .bold)
        y = 81
        switch page {
        case .appearance: appearancePage()
        case .behavior: behaviorPage()
        case .alerts: alertsPage()
        case .permissions: permissionsPage()
        case .privacy:
            let pane = NSHostingView(rootView: PrivacyPane(preferences: privacy))
            pane.identifier = .init("privacy.controls")
            pane.frame = CGRect(x: 0, y: y, width: width, height: 590 - y - 16)
            pageView.addSubview(pane)
        }
        refresh()
        updateTimer()
        window?.recalculateKeyViewLoop()
    }

    func refresh() {
        for (key, control) in toggles {
            control.state = settings[key] ? .on : .off
            control.isEnabled = settings.enabled(key)
        }
        defaultPage?.selectedSegment = settings[.vitalsFirst] ? 1 : 0
        if let picker = waveformPicker {
            let mode = settings.waveformMode
            picker.control.selectedSegment = WaveformMode.allCases.firstIndex(of: mode) ?? -1
            picker.control.isEnabled = settings[.waveform]
            picker.control.setAccessibilityHelp(mode.help)
            picker.note.stringValue = mode.summary
            picker.note.textColor = picker.control.isEnabled ? .secondaryLabelColor : .disabledControlTextColor
        }
        refreshCustomization()
        refreshStatus()
    }

    // Sliders send continuously. Avoid checking permission or device state
    // on every drag increment.
    func refreshCustomization() {
        for (key, pair) in sliders {
            let value = settings[key]
            pair.0.doubleValue = value
            pair.1.stringValue = key.formatted(value)
            pair.0.isEnabled = key != .hoverDelay || settings[.hover]
            pair.1.textColor = pair.0.isEnabled ? .secondaryLabelColor : .disabledControlTextColor
        }
        preview?.update(animationSpeed: settings[.animationSpeed], expandedWidth: settings[.expandedWidth],
                        cornerRadius: settings[.cornerRadius], artwork: settings[.activity],
                        waveform: settings[.waveform], reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                        animateTimeline: settings[.animateTimeline])
    }

    private func refreshStatus() {
        let current = status()
        statusUpdates.forEach { $0(current) }
    }

    @objc private func changeSwitch(_ sender: NSSwitch) {
        guard let key = toggles.first(where: { $0.value === sender })?.key else { return }
        settings[key] = sender.state == .on
    }

    @objc private func changeSlider(_ sender: NSSlider) {
        guard let key = sliders.first(where: { $0.value.0 === sender })?.key else { return }
        settings[key] = sender.doubleValue
        sender.doubleValue = settings[key]
    }

    @objc private func changeDefault(_ sender: NSSegmentedControl) {
        settings[.vitalsFirst] = sender.selectedSegment == 1
    }

    @objc private func changeWaveformMode(_ sender: NSSegmentedControl) {
        let modes = WaveformMode.allCases
        guard sender.isEnabled, modes.indices.contains(sender.selectedSegment) else { return }
        settings.waveformMode = modes[sender.selectedSegment]
    }

    @objc private func runAction(_ sender: NSButton) {
        guard let command = actions[sender] else { return }
        action(command)
        refreshStatus()
    }

    @objc private func replay() { preview?.replay() }

    @objc private func reset() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Restore Rimwave’s defaults?"
        alert.informativeText = "This resets the notch, behavior and alert settings. Your privacy choice and macOS permissions stay unchanged."
        alert.addButton(withTitle: "Restore Defaults")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { [weak self] result in
            if result == .alertFirstButtonReturn { self?.settings.restoreDefaults() }
        }
    }
}

private extension SettingsWindow {
    func appearancePage() {
        let replayButton = NSButton(title: "Replay", target: self, action: #selector(replay))
        replayButton.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        replayButton.imagePosition = .imageLeading
        replayButton.bezelStyle = .rounded
        replayButton.frame = CGRect(x: width - 96, y: 34, width: 99, height: 31)
        replayButton.setAccessibilityLabel("Replay notch animation")
        pageView.addSubview(replayButton)

        let demo = SettingsPreview(frame: CGRect(x: 0, y: y, width: width, height: 156))
        demo.wantsLayer = true
        demo.layer?.cornerRadius = 14
        demo.layer?.cornerCurve = .continuous
        demo.layer?.masksToBounds = true
        pageView.addSubview(demo)
        preview = demo
        y += 174
        let shape = group("Notch", rows: 3)
        slider(shape, 0, "Expanded width", .expandedWidth)
        slider(shape, 1, "Corner radius", .cornerRadius)
        toggle(shape, 2, "Show artwork when closed", .activity)
        let motion = group("Motion", rows: 2)
        slider(motion, 0, "Animation speed", .animationSpeed)
        toggle(motion, 1, "Animate music progress", .animateTimeline)
        let note = pageView.label("", x: 1, y: y - 8, width: width, size: 11, color: .secondaryLabelColor)
        statusUpdates.append { [weak self] status in
            note.stringValue = status.reduceMotion ? "Reduce Motion is on in macOS. Animation previews are paused." : ""
            replayButton.isEnabled = !status.reduceMotion
            self?.sliders[.animationSpeed]?.0.isEnabled = !status.reduceMotion
            self?.toggles[.animateTimeline]?.isEnabled = !status.reduceMotion
        }
    }

    func behaviorPage() {
        let opening = group("Opening the notch", rows: 4, rowHeight: 44)
        toggle(opening, 0, "Expand on hover", .hover)
        slider(opening, 1, "Hover delay", .hoverDelay)
        rowTitle(opening, 2, "Open to")
        let choice = NSSegmentedControl(labels: ["Music", "Vitals"], trackingMode: .selectOne,
                                        target: self, action: #selector(changeDefault(_:)))
        choice.identifier = .init(RimwaveToggle.vitalsFirst.rawValue)
        choice.frame = CGRect(x: width - 169, y: opening.mid(2) - 14, width: 154, height: 28)
        choice.setAccessibilityLabel("Default page")
        choice.setWidth(73, forSegment: 0)
        choice.setWidth(73, forSegment: 1)
        opening.addSubview(choice)
        defaultPage = choice
        toggle(opening, 3, "Haptic feedback", .haptics)

        let playback = group("Music", rows: 3, rowHeight: 50)
        toggle(playback, 0, "Show waveform", .waveform)
        let modes = NSSegmentedControl(labels: WaveformMode.allCases.map(\.title), trackingMode: .selectOne,
                                       target: self, action: #selector(changeWaveformMode(_:)))
        modes.identifier = .init("waveformMode")
        modes.frame = CGRect(x: width - 279, y: playback.mid(1) - 14, width: 264, height: 28)
        modes.setAccessibilityLabel("Waveform mode")
        for (index, mode) in WaveformMode.allCases.enumerated() {
            modes.setWidth(85, forSegment: index)
            modes.setToolTip(mode.help, forSegment: index)
        }
        let labelWidth = modes.frame.minX - 24
        playback.label("Waveform mode", x: 16, y: playback.mid(1) - 17, width: labelWidth)
        let note = playback.label("", x: 16, y: playback.mid(1) + 2, width: labelWidth, size: 11.5)
        playback.addSubview(modes)
        waveformPicker = (modes, note)

        let info = rowTitle(playback, 2, "Now Playing", note: "")
        let refresh = command("Refresh", .refresh, in: playback, row: 2)
        statusUpdates.append { status in
            info?.stringValue = status.playback
            refresh.isEnabled = !status.paused
        }
        let test = group("Preview", rows: 1, rowHeight: 49)
        let player = command("Music", .player, in: test, row: 0, span: 85, trailing: 110)
        let vitals = command("Vitals", .vitals, in: test, row: 0, span: 85)
        let label = test.label("Open the notch", x: 16, y: test.mid(0) - 8.5, width: 258)
        statusUpdates.append { status in
            label.stringValue = status.paused ? "Another notch app is running" : "Open the notch"
            player.title = status.videoActive ? "Video" : "Music"
            player.isEnabled = !status.paused
            vitals.isEnabled = !status.paused
        }
    }

    func alertsPage() {
        let keys = group("Volume and brightness", rows: 4, rowHeight: 41)
        toggle(keys, 0, "Volume HUD", .soundHUD)
        toggle(keys, 1, "Brightness HUD", .displayHUD)
        toggle(keys, 2, "Show percentage", .hudPercentage)
        toggle(keys, 3, "Replace macOS indicators", .replaceSystemHUDs)
        let devices = group("Device alerts", rows: 3, rowHeight: 41)
        toggle(devices, 0, "Mac battery", .batteryAlerts)
        toggle(devices, 1, "AirPods and Galaxy Buds", .airPodsAlerts)
        toggle(devices, 2, "Low earbud battery (20% and 5%)", .earbudLowBattery)
        let readings = group("Connected devices", rows: 2, rowHeight: 47)
        let battery = readings.label("", x: 16, y: 15, width: width - 125)
        let pods = readings.label("", x: 16, y: 54, width: width - 125)
        let detail = readings.label("", x: 16, y: 72, width: width - 125, size: 11.5, color: .secondaryLabelColor)
        let showBattery = command("Show", .battery, in: readings, row: 0, span: 76)
        let showEarbuds = command("Show", .earbuds, in: readings, row: 1, span: 76)
        showBattery.setAccessibilityLabel("Show battery in notch")
        showEarbuds.setAccessibilityLabel("Show earbuds in notch")
        statusUpdates.append { [weak self] status in
            battery.stringValue = status.battery ?? "Battery unavailable"
            let enabled = self?.settings[.airPodsAlerts] == true
            pods.stringValue = status.earbuds?.name ?? (enabled ? "No supported earbuds connected" : "Earbud alerts are off")
            pods.frame.origin.y = status.earbuds == nil ? 62 : 53
            detail.stringValue = status.earbuds?.detail ?? ""
            detail.toolTip = status.earbuds?.detail
            showBattery.isEnabled = status.battery != nil && !status.paused
            showEarbuds.isEnabled = status.earbuds != nil && !status.paused
        }
    }

    func permissionsPage() {
        let action = pageView.button("Show in Finder", target: self, selector: #selector(runAction(_:)),
                                     frame: CGRect(x: width - 126, y: 34, width: 130, height: 31))
        action.toolTip = "Reveal the installed Rimwave Publik.app for adding to System Settings"
        actions[action] = .reveal

        let bluetooth = permission("Bluetooth", symbol: "earbuds", color: .systemBlue,
                                   help: "Read battery, charging and in-ear information from connected earbuds.",
                                   settings: .bluetoothSettings)
        let allow = command("Allow…", .authorizeBluetooth, in: bluetooth.box, row: 0,
                            span: 78, trailing: 139, centerY: 97)
        let hud = permission("Device control", symbol: "keyboard.fill", color: .systemIndigo,
                             help: "Handle only volume, mute and brightness keys to replace the macOS indicators.",
                             settings: .deviceSettings)
        let audio = permission("System audio", symbol: "waveform", color: .systemPink,
                               help: "Only Balanced and Live use system audio. Rimwave never saves audio.",
                               settings: .audioSettings)
        audio.value.identifier = .init("systemAudioStatus")
        let hint = pageView.label("If access stops after an update, use Show in Finder to re-add the current app in macOS settings.",
                                  x: 2, y: y + 1, width: width - 4, size: 12, color: .secondaryLabelColor)
        hint.maximumNumberOfLines = 2
        hint.lineBreakMode = .byWordWrapping
        hint.frame.size.height = 40
        statusUpdates.append { [weak self] status in
            guard let self else { return }
            allow.isHidden = status.bluetooth || !self.settings[.airPodsAlerts] || status.paused
            bluetooth.show(status.bluetooth ? "Allowed" : "Needs access", active: status.bluetooth)
            if status.paused {
                hud.show("Paused")
                audio.show("Paused")
                return
            }
            switch status.hud {
            case .active: hud.show("Active", active: true)
            case .off: hud.show("Off")
            case .needsPermission: hud.show("Needs access")
            case .unavailable: hud.show("Unavailable")
            }
            if !self.settings[.waveform] { audio.show("Off") }
            else if !self.settings.waveformMode.usesAudio { audio.show("Not needed") }
            else if status.reduceMotion { audio.show("Reduce Motion") }
            else {
                switch status.audio {
                case .off, .waiting: audio.show("Waiting for playback")
                case .running: audio.show(status.receivingAudio ? "Receiving audio" : "No signal",
                                          active: status.receivingAudio)
                case .unsupported: audio.show("Requires macOS 14.2")
                case .unavailable: audio.show("Check access")
                }
            }
        }
    }

    @MainActor struct AccessRow {
        let box: SettingsPane
        let value: NSTextField

        func show(_ text: String, active: Bool = false) {
            value.stringValue = text
            value.textColor = active ? Self.activeColor : .secondaryLabelColor
        }

        private static let activeColor = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? .systemGreen : NSColor(srgbRed: 0.04, green: 0.46, blue: 0.27, alpha: 1)
        }
    }

    func permission(_ title: String, symbol: String, color: NSColor, help: String,
                    settings: SettingsAction) -> AccessRow {
        let box = SettingsPane(frame: CGRect(x: 0, y: y, width: width, height: 124))
        box.grouped = true
        pageView.addSubview(box)
        y += 138
        let image = NSImageView(frame: CGRect(x: 14, y: 16, width: 25, height: 22))
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .semibold))
        image.contentTintColor = color
        box.addSubview(image)
        box.label(title, x: 48, y: 18, width: 222, size: 14, weight: .semibold)
        let value = box.label("", x: 246, y: 19, width: width - 264, size: 12, weight: .medium)
        value.alignment = .right
        let note = box.label(help, x: 17, y: 45, width: width - 34, size: 12, color: .secondaryLabelColor)
        note.maximumNumberOfLines = 2
        note.lineBreakMode = .byWordWrapping
        note.frame.size.height = 33
        let button = command("Open Settings", settings, in: box, row: 0, span: 119, centerY: 97)
        button.setAccessibilityLabel("Open \(title) privacy settings")
        return AccessRow(box: box, value: value)
    }

    func group(_ title: String, rows: Int, rowHeight: CGFloat = 47) -> SettingsPane {
        pageView.label(title, x: 1, y: y, width: width, size: 13, weight: .semibold)
        y += 24
        let box = SettingsPane(frame: CGRect(x: 0, y: y, width: width, height: CGFloat(rows) * rowHeight))
        box.grouped = true
        box.rowHeight = rowHeight
        pageView.addSubview(box)
        y += box.frame.height + 18
        return box
    }

    @discardableResult
    func rowTitle(_ box: SettingsPane, _ row: Int, _ title: String, note: String? = nil) -> NSTextField? {
        let center = box.mid(row)
        box.label(title, x: 16, y: center - (note == nil ? 8.5 : 17), width: width - 100)
        guard let note else { return nil }
        return box.label(note, x: 16, y: center + 2, width: width - 115, size: 11.5, color: .secondaryLabelColor)
    }

    func toggle(_ box: SettingsPane, _ row: Int, _ title: String, _ key: RimwaveToggle, note: String? = nil) {
        rowTitle(box, row, title, note: note)
        let control = NSSwitch()
        control.sizeToFit()
        control.frame.origin = CGPoint(x: width - 16 - control.frame.width, y: box.mid(row) - control.frame.height / 2)
        control.identifier = .init(key.rawValue)
        control.setAccessibilityLabel(title)
        control.target = self
        control.action = #selector(changeSwitch(_:))
        box.addSubview(control)
        toggles[key] = control
    }

    func slider(_ box: SettingsPane, _ row: Int, _ title: String, _ key: RimwaveSlider) {
        let center = box.mid(row)
        box.label(title, x: 16, y: center - 8.5, width: 170)
        let control = NSSlider(value: settings[key], minValue: key.bounds.lowerBound,
                               maxValue: key.bounds.upperBound, target: self, action: #selector(changeSlider(_:)))
        control.frame = CGRect(x: 187, y: center - 13, width: 222, height: 26)
        control.identifier = .init(key.rawValue)
        control.setAccessibilityLabel(title)
        control.isContinuous = true
        box.addSubview(control)
        let value = box.label("", x: width - 77, y: center - 8, width: 60, size: 12, color: .secondaryLabelColor)
        value.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        value.alignment = .right
        sliders[key] = (control, value)
    }

    @discardableResult
    func command(_ title: String, _ action: SettingsAction, in box: SettingsPane, row: Int,
                 span: CGFloat = 92, trailing: CGFloat = 13, centerY: CGFloat? = nil) -> NSButton {
        let button = box.button(title, target: self, selector: #selector(runAction(_:)),
                                frame: CGRect(x: width - trailing - span, y: (centerY ?? box.mid(row)) - 15,
                                              width: span, height: 30))
        actions[button] = action
        return button
    }
}

private final class SettingsPane: NSView {
    override var isFlipped: Bool { true }
    var drawsBackground = false
    var rowHeight: CGFloat = 0
    var grouped = false
    func mid(_ row: Int) -> CGFloat { rowHeight * (CGFloat(row) + 0.5) }

    @discardableResult
    func label(_ title: String, x: CGFloat, y: CGFloat, width: CGFloat, size: CGFloat = 13,
               weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.frame = CGRect(x: x, y: y, width: width, height: ceil(size * 1.4))
        addSubview(label)
        return label
    }

    func button(_ title: String, target: AnyObject, selector: Selector, frame: CGRect) -> NSButton {
        let button = NSButton(title: title, target: target, action: selector)
        button.bezelStyle = .rounded
        button.frame = frame
        addSubview(button)
        return button
    }

    override func draw(_ dirtyRect: NSRect) {
        if drawsBackground {
            NSColor.windowBackgroundColor.setFill()
            dirtyRect.fill()
        }
        guard grouped else { return }
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        NSColor.controlBackgroundColor.withAlphaComponent(0.68).setFill()
        outline.fill()
        NSColor.separatorColor.withAlphaComponent(0.20).setStroke()
        outline.lineWidth = 0.7
        outline.stroke()
        guard rowHeight > 0 else { return }
        NSColor.separatorColor.withAlphaComponent(0.22).setFill()
        for y in stride(from: rowHeight, to: bounds.height, by: rowHeight) {
            NSRect(x: 16, y: y, width: bounds.width - 32, height: 0.5).fill()
        }
    }
}

private final class NavButton: NSButton {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let selected = state == .on
        let color: NSColor = selected ? .white : .labelColor
        if selected || isHighlighted {
            (selected ? NSColor.controlAccentColor : NSColor.selectedContentBackgroundColor.withAlphaComponent(0.12)).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
        }
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            .applying(.init(paletteColors: [color]))
        if let icon = image?.withSymbolConfiguration(config) {
            icon.draw(in: CGRect(x: 21 - icon.size.width / 2, y: bounds.midY - icon.size.height / 2,
                                 width: icon.size.width, height: icon.size.height),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: selected ? .semibold : .medium), .foregroundColor: color
        ]
        let height = title.size(withAttributes: style).height
        title.draw(at: CGPoint(x: 39, y: bounds.midY - height / 2), withAttributes: style)
    }
}
