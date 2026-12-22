import AppKit
import Testing
@testable import Rimwave

@MainActor
struct SettingsTests {
    private func withDefaults(_ test: (UserDefaults) throws -> Void) rethrows {
        let domain = "local.island.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        try test(defaults)
    }

    @Test func rememberValuesAndResetOnlyManagedKeys() {
        withDefaults { defaults in
            defaults.set(false, forKey: "airPodsAlerts")
            defaults.set(true, forKey: "requestedHUDKeyAccess")
            let model = RimwaveSettings(defaults: defaults)
            #expect(!model[.airPodsAlerts] && model[.waveform])
            #expect(!model[.hudPercentage] && !model[.vitalsFirst])
            var changes: [RimwaveSettings.Change] = []
            model.onChange = { changes.append($0) }
            model[.waveform] = false
            model[.waveform] = false
            model[.expandedWidth] = 377.1
            model[.hoverDelay] = 0.2951
            model[.animateTimeline] = false
            #expect(changes == [.toggle(.waveform), .slider(.expandedWidth), .slider(.hoverDelay), .toggle(.animateTimeline)])
            let reopened = RimwaveSettings(defaults: defaults)
            #expect(reopened[.expandedWidth] == 377 && reopened[.hoverDelay] == 0.30)
            #expect(!reopened[.waveform] && !reopened[.animateTimeline])
            model.restoreDefaults()
            #expect(changes.last == .reset)
            #expect(RimwaveToggle.allCases.allSatisfy { reopened[$0] == $0.initial })
            #expect(RimwaveSlider.allCases.allSatisfy { reopened[$0] == $0.initial })
            #expect(defaults.bool(forKey: "requestedHUDKeyAccess"))
        }
    }

    @Test func invalidSettingsAndDependentControls() {
        withDefaults { defaults in
            defaults.set("fast", forKey: "animationSpeed")
            let model = RimwaveSettings(defaults: defaults)
            #expect(model[.animationSpeed] == 1)
            model[.cornerRadius] = .infinity
            model[.hoverDelay] = -100
            model[.expandedWidth] = 500
            model[.animationSpeed] = 0.878
            #expect(model[.cornerRadius] == 36 && model[.hoverDelay] == 0)
            #expect(model[.expandedWidth] == 396 && model[.animationSpeed] == 0.90)
            model[.displayHUD] = false
            #expect(model.enabled(.replaceSystemHUDs))
            model[.soundHUD] = false
            #expect(!model.enabled(.replaceSystemHUDs) && !model.enabled(.hudPercentage))
            model[.airPodsAlerts] = false
            #expect(!model.enabled(.earbudLowBattery) && model[.earbudLowBattery])
        }
    }

    @Test func waveformModesPreserveThePreviousSwitchAndPersistIndependently() {
        withDefaults { defaults in
            defaults.set(false, forKey: "waveform")
            let model = RimwaveSettings(defaults: defaults)
            #expect(!model[.waveform] && model.waveformMode == .animated)
            #expect(WaveformMode.allCases.map(\.usesAudio) == [false, true, true])
            var changes = [RimwaveSettings.Change]()
            model.onChange = { changes.append($0) }
            model.waveformMode = .balanced
            model.waveformMode = .balanced
            #expect(changes == [.waveformMode])
            let reopened = RimwaveSettings(defaults: defaults)
            #expect(!reopened[.waveform] && reopened.waveformMode == .balanced)
            model[.waveform] = true
            #expect(reopened.waveformMode == .balanced)
            model.waveformMode = .live
            #expect(reopened.waveformMode == .live)
            model.restoreDefaults()
            #expect(reopened[.waveform] && reopened.waveformMode == .animated)
            #expect(changes.last == .reset)
            defaults.set("invalid", forKey: "waveformMode")
            #expect(model.waveformMode == .animated)
        }
    }

    @Test(.disabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
                    "The native Settings window needs an interactive Mac session. Run locally before tagging."))
    func nativeControlsSynchronizeAndReleaseOnClose() throws {
        try withDefaults { defaults in
            _ = NSApplication.shared
            let model = RimwaveSettings(defaults: defaults)
            var status = SettingsStatus()
            var actions = [SettingsAction]()
            weak var released: SettingsWindow?
            try autoreleasepool {
                let controller = SettingsWindow(settings: model, status: { status }, action: { actions.append($0) })
                model.onChange = { [weak controller] _ in controller?.refresh() }
                released = controller
                let window = try #require(controller.window)
                let content = try #require(window.contentView)
                @MainActor func descendants(_ view: NSView) -> [NSView] {
                    [view] + view.subviews.flatMap { descendants($0) }
                }
                @MainActor func control<T: NSControl>(_ type: T.Type, _ key: String) throws -> T {
                    try #require(descendants(content).first { $0.identifier?.rawValue == key } as? T)
                }
                let radius = try control(NSSlider.self, "cornerRadius")
                radius.doubleValue = 27
                _ = radius.sendAction(radius.action, to: radius.target)
                #expect(model[.cornerRadius] == 27)
                model[.cornerRadius] = 40
                #expect(radius.doubleValue == 40)
                let behavior = try control(NSButton.self, "page.Behavior")
                _ = behavior.sendAction(behavior.action, to: behavior.target)
                #expect(controller.page == .behavior)
                let hover = try control(NSSwitch.self, "hover")
                hover.state = .off
                _ = hover.sendAction(hover.action, to: hover.target)
                let delay = try control(NSSlider.self, "hoverDelay")
                #expect(!delay.isEnabled && !model[.hover])
                let page = try control(NSSegmentedControl.self, "vitalsFirst")
                page.selectedSegment = 1
                _ = page.sendAction(page.action, to: page.target)
                #expect(model[.vitalsFirst])
                let waveform = try control(NSSwitch.self, "waveform")
                let mode = try control(NSSegmentedControl.self, "waveformMode")
                #expect(mode.selectedSegment == 0 && mode.isEnabled)
                #expect((0..<mode.segmentCount).map { mode.label(forSegment: $0) } == ["Animated", "Balanced", "Live"])
                mode.selectedSegment = 1
                _ = mode.sendAction(mode.action, to: mode.target)
                #expect(model.waveformMode == .balanced)
                waveform.state = .off
                _ = waveform.sendAction(waveform.action, to: waveform.target)
                #expect(!mode.isEnabled && model.waveformMode == .balanced)
                model[.waveform] = true
                model.waveformMode = .live
                #expect(mode.isEnabled && mode.selectedSegment == 2)
                controller.select(.alerts)
                model[.airPodsAlerts] = false
                let lowBattery = try control(NSSwitch.self, "earbudLowBattery")
                #expect(!lowBattery.isEnabled)
                model[.airPodsAlerts] = true
                #expect(lowBattery.isEnabled && lowBattery.state == .on)
                controller.select(.permissions)
                let audio = try control(NSTextField.self, "systemAudioStatus")
                status.audio = .running
                status.receivingAudio = true
                model.waveformMode = .animated
                #expect(audio.stringValue == "Not needed")
                model.waveformMode = .balanced
                #expect(audio.stringValue == "Receiving audio")
                model[.waveform] = false
                #expect(audio.stringValue == "Off")
                let allow = try #require(descendants(content).compactMap { $0 as? NSButton }.first { $0.title == "Allow…" })
                #expect(!allow.isHidden)
                _ = allow.sendAction(allow.action, to: allow.target)
                #expect(actions == [.authorizeBluetooth])
                status.bluetooth = true
                controller.refresh()
                #expect(allow.isHidden)
                controller.select(.privacy)
                #expect(controller.page == .privacy)
                let pane = try #require(descendants(content).first { $0.identifier?.rawValue == "privacy.controls" })
                #expect(pane.frame.width == 492 && pane.frame.height > 450)
                controller.select(.appearance)
                #expect(pane.superview == nil)
                window.close()
            }
            #expect(released == nil)
        }
    }
}
