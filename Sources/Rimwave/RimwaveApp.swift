import AppKit

final class RimwavePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@main
@MainActor
final class RimwaveApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var panel: RimwavePanel?
    private var island: RimwaveView?
    private var statusItem: NSStatusItem?
    private var mouseMonitor: Any?
    private var clickMonitor: Any?
    private var currentNotch: NotchGeometry?
    private let settings = RimwaveSettings()
    private var settingsWindow: SettingsWindow?
    private let menu = NSMenu(title: "Rimwave Publik")
    private let playback = NowPlaying()
    private let capture = WaveformCapture()
    private let volume = VolumeMonitor()
    private let brightness = BrightnessMonitor()
    private let hudKeys = HUDKeys()
    private let battery = BatteryMonitor()
    private let earbuds = EarbudsMonitor()
    private let batteryStatus = NSMenuItem()
    private let earbudsStatus = NSMenuItem()
    private let lastEarbudWarning = NSMenuItem()
    private var menuMark: NSImage?
    private var hasUnreadWarning = false
    private let earbudsAccess = NSMenuItem()
    private let hudKeyStatus = NSMenuItem()
    private let access = PublikWindow()
    private var ready = false
    private var blockedBy: String?
    private var yieldingToOtherApp = false
    private var appObservation: NSKeyValueObservation?
    private let overlapNotice = NSMenuItem(title: "Another notch app is running", action: nil, keyEquivalent: "")
    private var audioSource: AudioSource?
    private let waveformStatus = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let waveformMenu = NSMenu(title: "Waveform")
    private let waveformChoice = NSMenuItem()
    private var currentItem: MediaItem?
    private let status = NSMenuItem(title: "Connecting to Now Playing…", action: nil, keyEquivalent: "")

    static func main() {
        let app = NSApplication.shared
        let delegate = RimwaveApp()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            await access.authorize()
            ready = true
            startRimwave()
        }
    }

    private func startRimwave() {
        settings.onChange = { [weak self] change in self?.settingsChanged(change) }
        battery.onChange = { [weak self] state in self?.island?.battery = state }
        battery.onAlert = { [weak self] alert in
            guard let self, self.settings[.batteryAlerts] else { return }
            self.island?.showNotice(HUD.Notice(alert))
        }
        earbuds.onConnection = { [weak self] device, connected in
            self?.island?.showNotice(HUD.Notice(device, connected: connected))
        }
        earbuds.onChange = { [weak self] device in
            if let device { self?.island?.refreshEarbuds(device) }
        }
        earbuds.onLowBattery = { [weak self] device, warning in
            self?.showEarbudWarning(device, warning)
        }
        volume.onChange = { [weak self] level, muted in
            self?.island?.showHUD(.sound, level: level, muted: muted)
        }
        hudKeys.adjust = { [weak self] kind, adjustment in
            guard let self, self.panel?.isVisible == true, !self.yieldingToOtherApp else { return false }
            switch kind {
            case .sound: return self.volume.adjust(adjustment)
            case .display:
                guard let level = self.brightness.adjust(adjustment) else { return false }
                self.island?.showHUD(.display, level: level)
                return true
            }
        }
        setupMenu()
        if CommandLine.arguments.contains("--settings") {
            DispatchQueue.main.async { [weak self] in self?.showSettings() }
        }
        // Accessory apps can miss the normal launch/termination notifications.
        // Stop the waveform as well as hiding the panel if Alcove takes over.
        appObservation = NSWorkspace.shared.observe(\.runningApplications, options: []) { [weak self] _, _ in
            DispatchQueue.main.async { self?.resolveOverlap() }
        }
        resolveOverlap()
        playback.onChange = { [weak self] item in
            guard let self else { return }
            self.currentItem = item
            self.island?.receive(item)
            // Refresh and wake drop the tap. An unchanged track can take
            // the compact player's fast path without a visibility callback.
            if self.audioSource == nil, self.island?.wantsAudio == true {
                self.updateWaveform()
            }
            self.status.title = item.map { ($0.isVideo ? "Video" : $0.sourceName) + ($0.playing ? " · Playing" : " · Paused") }
                ?? "Nothing Playing"
        }
        playback.onError = { [weak self] message in self?.status.title = message }
        playback.start()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refreshPlayback),
            name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(suspend),
            name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refreshMotion),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
            [weak self] _ in self?.island?.outsideClick()
        }
    }

    private func trackMouse(_ enabled: Bool) {
        guard enabled else {
            if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
            mouseMonitor = nil
            return
        }
        guard mouseMonitor == nil else { return }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) {
            [weak self] _ in
            guard let self, let panel = self.panel else { return }
            if !panel.ignoresMouseEvents || panel.frame.contains(NSEvent.mouseLocation) {
                self.island?.updatePointer()
            }
        }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        positionRimwave()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appObservation = nil
        battery.stop()
        earbuds.stop()
        hudKeys.stop()
        volume.stop()
        brightness.stop()
        capture.stop()
        playback.stop()
        island?.stop()
        trackMouse(false)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if ready { showSettings() } else { access.bringForward() }
        return false
    }

    @objc private func refreshMotion() {
        island?.refreshAccessibility()
        settingsWindow?.refresh()
    }
    @objc private func refreshPlayback() {
        stopCapture()
        updateHUDKeys()
        updateDeviceMonitors()
        status.title = "Connecting to Now Playing…"
        playback.start()
    }

    @objc private func suspend() {
        hudKeys.stop()
        battery.stop()
        earbuds.stop()
        island?.collapse()
        stopCapture()
    }

    private func stopCapture() {
        audioSource = nil
        let meter = LevelMeter()
        island?.meter = meter
        capture.follow(nil, meter: meter)
    }

    private func updateWaveform() {
        var source: AudioSource?
        if island?.wantsAudio == true, let item = currentItem {
            source = AudioSource(bundle: item.bundleID, pid: item.processID)
        }
        guard audioSource != source else { return }
        audioSource = source
        // A callback from a previous track's app cannot feed the new player.
        let meter = LevelMeter()
        island?.meter = meter
        capture.follow(source, meter: meter)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        syncMenu()
        batteryStatus.isHidden = battery.current == nil
        if let state = battery.current {
            let label = state.charging ? "Charging" : state.pluggedIn ? "Plugged In" : "Battery"
            batteryStatus.title = "\(label) · \(state.percent)%" + (state.lowPowerMode ? " · Low Power" : "")
        }
        let podsEnabled = settings[.airPodsAlerts]
        lastEarbudWarning.isHidden = !earbuds.lowBatteryEnabled || lastEarbudWarning.title.isEmpty
        earbudsStatus.isHidden = !podsEnabled || earbuds.current == nil
        if let device = earbuds.current {
            earbudsStatus.title = "\(device.name) · \(device.detail)"
        }
        earbudsAccess.isHidden = !podsEnabled || earbuds.hasBatteryAccess || yieldingToOtherApp
        hudKeyStatus.isHidden = false
        switch hudKeys.status {
        case .needsPermission: hudKeyStatus.title = "Allow HUD Key Access…"
        case .unavailable: hudKeyStatus.title = "Retry HUD Key Access"
        case .off, .active: hudKeyStatus.isHidden = true
        }
        waveformStatus.isHidden = audioSource == nil
        switch capture.status {
        case .off, .waiting: waveformStatus.title = "Waiting for player audio"
        case .running:
            waveformStatus.title = island?.meter.levels() == .zero
                ? "No signal · Check audio access" : "Receiving player audio"
        case .unsupported: waveformStatus.title = "Audio analysis requires macOS 14.2"
        case .unavailable: waveformStatus.title = "Check System Audio Recording access"
        }
    }

    // Keep a single in-memory receipt even if the notch is rebuilt or the
    // warning times out while the menu bar is hidden by fullscreen video.
    private func showEarbudWarning(_ device: EarbudsState, _ warning: EarbudBatteryWarning) {
        let notice = HUD.Notice(lowBatteryOf: device, warning: warning)
        let time = Date().formatted(date: .omitted, time: .shortened)
        let source = warning.side == .combined ? " · macOS" : ""
        lastEarbudWarning.title = "Last earbud warning · \(time) · \(notice.detail)\(source)"
        lastEarbudWarning.isHidden = false
        hasUnreadWarning = true
        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Rimwave Publik")
            button.contentTintColor = warning.isCritical ? .systemRed : .systemOrange
            button.toolTip = lastEarbudWarning.title
        }
        island?.showNotice(notice)
    }

    func menuDidClose(_ menu: NSMenu) {
        if menu === self.menu { clearWarningBadge() }
    }

    private func clearWarningBadge() {
        guard hasUnreadWarning else { return }
        hasUnreadWarning = false
        statusItem?.button?.image = menuMark
        statusItem?.button?.contentTintColor = nil
        statusItem?.button?.toolTip = yieldingToOtherApp ? overlapNotice.title : "Rimwave Publik"
    }
    @objc private func spaceChanged() {
        panel?.orderFrontRegardless()
        island?.updatePointer()
    }

    private func resolveOverlap() {
        let blocker = NotchOwner.blocker(in: NSWorkspace.shared.runningApplications
            .filter { !$0.isTerminated }.compactMap(\.bundleIdentifier))
        guard blocker != blockedBy || (blocker == nil && island == nil) else { return }
        blockedBy = blocker
        yieldingToOtherApp = blocker != nil
        if let blocker { overlapNotice.title = "Rimwave Publik paused while \(blocker) is running" }
        overlapNotice.isHidden = !yieldingToOtherApp
        statusItem?.button?.toolTip = yieldingToOtherApp ? overlapNotice.title : "Rimwave Publik"
        if yieldingToOtherApp {
            earbuds.stop()
            battery.stop()
            hudKeys.stop()
            volume.stop()
            brightness.stop()
            stopCapture()
            island?.stop()
            trackMouse(false)
            panel?.orderOut(nil)
            island = nil
            panel = nil
            currentNotch = nil
        } else {
            positionRimwave()
        }
    }

    private func positionRimwave() {
        guard ready, !yieldingToOtherApp else { return }
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? screens.first else { return }
        let notch = NotchGeometry.measure(screen)
        if notch == currentNotch { return }
        currentNotch = notch
        island?.stop()
        panel?.orderOut(nil)
        let size = Layout.panelSize(for: notch)
        let frame = NSRect(x: notch.centerX - size.width / 2, y: notch.topY - size.height,
                           width: size.width, height: size.height)
        let window = RimwavePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        window.title = "Rimwave Publik"
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.isMovable = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.ignoresMouseEvents = true
        window.acceptsMouseMovedEvents = true
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let view = RimwaveView(notch: notch)
        view.readHUD = { [weak self] kind in
            switch kind {
            case .sound: return self?.volume.current
            case .display: return self?.brightness.current.map { ($0, false) }
            }
        }
        view.onCommand = { [weak self] in self?.playback.send($0) }
        if let island { view.meter = island.meter }
        view.receive(currentItem)
        view.onWaveformVisibilityChange = { [weak self] in self?.updateWaveform() }
        view.onMouseTrackingChange = { [weak self] enabled in self?.trackMouse(enabled) }
        trackMouse(true)
        view.optionsMenu = menu
        window.contentView = view
        window.setFrame(frame, display: false)
        self.panel = window
        island = view
        applySettings()
        window.orderFrontRegardless()
        view.start()
    }

    private func setupMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let mark = NSImage(named: "RimwaveMenuTemplate")
            ?? NSImage(systemSymbolName: "water.waves", accessibilityDescription: "Rimwave Publik")
        mark?.isTemplate = true
        menuMark = mark
        item.button?.image = mark
        item.button?.setAccessibilityLabel("Rimwave Publik")
        item.button?.toolTip = "Rimwave Publik"
        statusItem = item
        menu.autoenablesItems = false
        menu.delegate = self
        func add(_ name: String, _ action: Selector, _ preference: RimwaveToggle? = nil) {
            let entry = menu.addItem(withTitle: name, action: action, keyEquivalent: "")
            entry.target = self
            if let preference {
                entry.representedObject = preference
                entry.state = settings[preference] ? .on : .off
            }
        }
        status.isEnabled = false
        overlapNotice.isEnabled = false
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(overlapNotice)
        menu.addItem(status)
        add("Show Now Playing", #selector(preview))
        add("Show System Vitals", #selector(previewVitals))
        add("Refresh Now Playing", #selector(refreshPlayback))
        menu.addItem(.separator())
        batteryStatus.target = self
        batteryStatus.action = #selector(showBattery)
        menu.addItem(batteryStatus)
        earbudsStatus.target = self
        earbudsStatus.action = #selector(showEarbuds)
        menu.addItem(earbudsStatus)
        lastEarbudWarning.isHidden = true
        lastEarbudWarning.isEnabled = false
        menu.addItem(lastEarbudWarning)
        add("Open Vitals First", #selector(toggle(_:)), .vitalsFirst)
        add("Battery Alerts", #selector(toggle(_:)), .batteryAlerts)
        add("AirPods & Galaxy Buds Alerts", #selector(toggle(_:)), .airPodsAlerts)
        earbudsAccess.title = "Allow Bluetooth for Earbuds…"
        earbudsAccess.target = self
        earbudsAccess.action = #selector(requestEarbudsAccess)
        menu.addItem(earbudsAccess)
        menu.addItem(.separator())
        add("Volume HUD", #selector(toggle(_:)), .soundHUD)
        add("Brightness HUD", #selector(toggle(_:)), .displayHUD)
        add("Replace System HUDs", #selector(toggle(_:)), .replaceSystemHUDs)
        hudKeyStatus.target = self
        hudKeyStatus.action = #selector(requestHUDKeyAccess)
        menu.addItem(hudKeyStatus)
        add("Show HUD Percentage", #selector(toggle(_:)), .hudPercentage)
        menu.addItem(.separator())
        waveformMenu.autoenablesItems = false
        for mode in WaveformMode.allCases {
            let entry = waveformMenu.addItem(withTitle: mode.title, action: #selector(selectWaveform(_:)), keyEquivalent: "")
            entry.representedObject = mode
            entry.target = self
        }
        waveformMenu.addItem(.separator())
        waveformMenu.addItem(withTitle: "Off", action: #selector(selectWaveform(_:)), keyEquivalent: "").target = self
        waveformChoice.submenu = waveformMenu
        menu.addItem(waveformChoice)
        syncMenu()
        waveformStatus.isEnabled = false
        menu.addItem(waveformStatus)
        add("Show Artwork When Closed", #selector(toggle(_:)), .activity)
        add("Expand on Hover", #selector(toggle(_:)), .hover)
        add("Haptic Feedback", #selector(toggle(_:)), .haptics)
        menu.addItem(.separator())
        add("Quit Rimwave Publik", #selector(quit))
        item.menu = menu
        // Standard keyboard equivalents while the accessory window has focus.
        let main = NSMenu()
        let appMenu = NSMenu(title: "Rimwave Publik")
        let parent = NSMenuItem()
        parent.submenu = appMenu
        main.addItem(parent)
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Rimwave Publik", action: #selector(quit), keyEquivalent: "q").target = self
        NSApp.mainMenu = main
    }

    private func applySettings() {
        guard let island else { return }
        if settings[.soundHUD] { volume.start() } else { volume.stop() }
        if settings[.displayHUD] { brightness.start() } else { brightness.stop() }
        updateHUDKeys()
        updateDeviceMonitors()
        island.openVitalsFirst = settings[.vitalsFirst]
        island.showPercentage = settings[.hudPercentage]
        applyCustomization()
        island.animateTimeline = settings[.animateTimeline]
        island.waveformEnabled = settings[.waveform]
        island.waveformMode = settings.waveformMode
        island.hoverEnabled = settings[.hover]
        island.haptics = settings[.haptics]
        if island.showActivity != settings[.activity] { island.showActivity.toggle() }
        updateWaveform()
    }

    private func updateDeviceMonitors() {
        guard let island, !yieldingToOtherApp else { return }
        battery.start()
        island.battery = battery.current
        earbuds.lowBatteryEnabled = settings[.airPodsAlerts] && settings[.earbudLowBattery]
        if !earbuds.lowBatteryEnabled {
            lastEarbudWarning.title = ""
            clearWarningBadge()
        }
        if settings[.airPodsAlerts] { earbuds.start() } else { earbuds.stop() }
    }

    @objc private func previewVitals() {
        island?.preview(vitals: true)
    }

    @objc private func requestEarbudsAccess() {
        earbuds.requestBatteryAccess()
    }

    @objc private func showEarbuds() {
        if let device = earbuds.current { island?.showNotice(HUD.Notice(device, connected: true)) }
        earbuds.refreshCharge()
    }

    @objc private func showBattery() {
        guard let state = battery.current else { return }
        let label = state.charging ? "Charging" : state.pluggedIn ? "Plugged In" : state.lowPowerMode ? "Low Power" : "Battery"
        let symbol = state.charging ? "bolt.fill" : state.pluggedIn ? "powerplug.fill" : "laptopcomputer"
        island?.showNotice(HUD.Notice(BatteryAlert(title: label, symbol: symbol, state: state)))
    }

    private func updateHUDKeys() {
        guard island != nil, !yieldingToOtherApp, settings[.replaceSystemHUDs],
              settings[.soundHUD] || settings[.displayHUD] else {
            hudKeys.stop()
            return
        }
        let prompt = !UserDefaults.standard.bool(forKey: "requestedHUDKeyAccess")
        hudKeys.start(prompt: prompt)
        if prompt { UserDefaults.standard.set(true, forKey: "requestedHUDKeyAccess") }
    }

    @objc private func requestHUDKeyAccess() {
        updateHUDKeys()
        if hudKeys.status == .needsPermission,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggle(_ item: NSMenuItem) {
        guard let key = item.representedObject as? RimwaveToggle else { return }
        settings[key].toggle()
    }

    @objc private func selectWaveform(_ item: NSMenuItem) {
        if let mode = item.representedObject as? WaveformMode {
            settings.waveformMode = mode
            settings[.waveform] = true
        } else {
            settings[.waveform] = false
        }
    }

    private func applyCustomization() {
        island?.setCustomization(animationSpeed: settings[.animationSpeed], hoverDelay: settings[.hoverDelay],
                                 expandedWidth: settings[.expandedWidth], cornerRadius: settings[.cornerRadius])
    }

    private func settingsChanged(_ change: RimwaveSettings.Change) {
        if case .slider = change {
            applyCustomization()
            settingsWindow?.refreshCustomization()
            return
        }
        syncMenu()
        applySettings()
        if change == .toggle(.displayHUD) { _ = island?.showCurrent(.display) }
        if change == .toggle(.soundHUD) || change == .toggle(.hudPercentage) { _ = island?.showCurrent(.sound) }
        settingsWindow?.refresh()
    }

    private func syncMenu() {
        let mode: WaveformMode? = settings[.waveform] ? settings.waveformMode : nil
        waveformChoice.title = "Waveform · " + (mode?.title ?? "Off")
        for entry in waveformMenu.items where !entry.isSeparatorItem {
            entry.state = (entry.representedObject as? WaveformMode) == mode ? .on : .off
        }
        for item in menu.items {
            guard let key = item.representedObject as? RimwaveToggle else { continue }
            item.state = settings[key] ? .on : .off
            item.isEnabled = settings.enabled(key)
        }
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let controller = SettingsWindow(settings: settings, status: { [weak self] in
                self?.settingsStatus() ?? SettingsStatus()
            }, action: { [weak self] in self?.handleSettingsAction($0) })
            controller.onClose = { [weak self] in self?.settingsWindow = nil }
            settingsWindow = controller
        }
        settingsWindow?.present()
    }

    private func settingsStatus() -> SettingsStatus {
        let power = battery.current.map {
            "Mac battery · \($0.percent)%" + ($0.charging ? " · Charging" : $0.pluggedIn ? " · Plugged in" : "")
        }
        return SettingsStatus(paused: yieldingToOtherApp, videoActive: currentItem?.isVideo == true,
                              reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                              bluetooth: earbuds.hasBatteryAccess, hud: hudKeys.status, audio: capture.status,
                              receivingAudio: island.map { $0.meter.levels() != .zero } ?? false,
                              battery: power, earbuds: earbuds.current, playback: status.title)
    }

    private func handleSettingsAction(_ action: SettingsAction) {
        func openPrivacy(_ pane: String) {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) {
                NSWorkspace.shared.open(url)
            }
        }
        switch action {
        case .player: preview()
        case .vitals: previewVitals()
        case .battery: showBattery()
        case .earbuds: showEarbuds()
        case .refresh: refreshPlayback()
        case .authorizeBluetooth: requestEarbudsAccess()
        case .bluetoothSettings: openPrivacy("Bluetooth")
        case .deviceSettings:
            updateHUDKeys()
            openPrivacy("Accessibility")
        case .audioSettings: openPrivacy("ScreenCapture")
        case .reveal: NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        }
    }

    @objc private func preview() { island?.preview() }
    @objc private func quit() { NSApp.terminate(nil) }
}
