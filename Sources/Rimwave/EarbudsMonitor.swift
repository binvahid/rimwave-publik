import AppKit
import CoreAudio
import CoreBluetooth
import IOBluetooth
import IOKit.ps

struct EarbudsState: Equatable, Sendable {
    let name: String
    let symbol: String
    let charge: String?
    var address: String?
    var status: GalaxyBudsStatus?
    var levels = EarbudsLevels()

    static let buds2Pro = "galaxybuds2pro"
    var isGalaxy: Bool { symbol == Self.buds2Pro }
    var detail: String {
        guard let status else { return charge ?? "Connected" }
        var items = status.readings.map {
            "\($0.label) \($0.value)%\($0.charging ? " ⚡︎" : "")"
        }
        if items.isEmpty, let charge { items.append(charge) }
        if let wear = status.wearText { items.append(wear) }
        return items.isEmpty ? "Connected" : items.joined(separator: "  ")
    }

    /// Match the model as well as the display name, which can be customized.
    /// Product IDs are considered only for paired Apple hardware.
    static func symbol(name: String, model: String, vendor: Int?, product: Int?) -> String? {
        if vendor == 0x004c || vendor == 0x05ac {
            switch product {
            case 0x200a, 0x201f, 0x202d: return "airpodsmax"
            case 0x200e, 0x2014, 0x2024, 0x2027: return "airpodspro"
            case 0x2002, 0x200f, 0x2013, 0x2019, 0x201b: return "airpods"
            default: break
            }
        }
        for field in [model, name] {
            let normalized = field.lowercased().filter { $0.isLetter || $0.isNumber }
            if normalized.contains("buds2pro") || normalized.contains("smr510") { return buds2Pro }
        }
        let text = (model + " " + name).lowercased().filter(\.isLetter)
        guard text.contains("airpods") else { return nil }
        if text.contains("airpodsmax") { return "airpodsmax" }
        return text.contains("airpodspro") ? "airpodspro" : "airpods"
    }
}

extension GalaxyBudsStatus {
    struct Reading: Equatable {
        let label: String
        let value: Int
        let charging: Bool
    }

    var readings: [Reading] {
        [("L", left, leftCharging), ("R", right, rightCharging), ("Case", caseLevel, caseCharging)]
            .compactMap { label, value, charging in
                guard let value, (1...100).contains(value) else { return nil }
                return Reading(label: label, value: value, charging: charging == true)
            }
    }

    var wearText: String? {
        switch (leftInEar, rightInEar) {
        case (true, true): return "In both ears"
        case (true, _): return "Left in ear"
        case (_, true): return "Right in ear"
        case (false, false): return "Out of ears"
        default: return nil
        }
    }
}

/// A device can remain connected when the user switches back to the speakers.
/// Compare the full set of available outputs rather than just the default one.
struct EarbudsSnapshot: Equatable, Sendable {
    var devices: [String: EarbudsState] = [:]
    var preferred: String?
    var current: EarbudsState? { preferred.flatMap { devices[$0] } }
    var galaxyAddress: String? {
        if let current, current.isGalaxy { return current.address }
        return devices.values.first { $0.isGalaxy && $0.address != nil }?.address
    }

    func connection(since old: EarbudsSnapshot?) -> (EarbudsState, Bool)? {
        guard let old else { return nil }
        if let preferred, old.devices[preferred] == nil, let current { return (current, true) }
        if let new = devices.first(where: { old.devices[$0.key] == nil }) { return (new.value, true) }
        if let removed = old.devices.first(where: { devices[$0.key] == nil }) { return (removed.value, false) }
        return nil
    }
}

@MainActor
final class EarbudsMonitor: NSObject, CBCentralManagerDelegate {
    var onChange: ((EarbudsState?) -> Void)?
    var onConnection: ((EarbudsState, Bool) -> Void)?
    var onLowBattery: ((EarbudsState, EarbudBatteryWarning) -> Void)?
    var lowBatteryEnabled = true {
        didSet {
            guard lowBatteryEnabled != oldValue else { return }
            if lowBatteryEnabled { sample(after: 0) }
            else { alerts.clearWarnings() }
        }
    }
    var current: EarbudsState? { snapshot?.current }
    var hasBatteryAccess: Bool { CBManager.authorization == .allowedAlways }

    private var snapshot: EarbudsSnapshot?
    private var alerts = EarbudsAlerts()
    private var manager: CBCentralManager?
    private var observations: Observations?
    private var pending: DispatchWorkItem?
    private var scheduledAt: TimeInterval?
    private var failedSamples = 0
    private var generation = 0
    private let queue = DispatchQueue(label: "local.island.earbuds", qos: .utility)
    private let galaxy = GalaxyBudsSession()

    /// Keep registration, callback lifetime and removal together. Both Core
    /// Audio listeners use the same block instance and queue for removal.
    private final class Observations {
        private let block: AudioObjectPropertyListenerBlock
        private var listeners: [AudioObjectPropertyAddress] = []
        private weak var owner: EarbudsMonitor?

        init(_ monitor: EarbudsMonitor) {
            owner = monitor
            block = { [weak monitor] _, _ in
                MainActor.assumeIsolated { monitor?.sample(after: 0.28) }
            }
            for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
                var property = EarbudsAudio.address(selector)
                if AudioObjectAddPropertyListenerBlock(EarbudsAudio.system, &property, .main, block) == noErr {
                    listeners.append(property)
                }
            }
            // The accessory power service posts this on charge changes.
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                Unmanaged.passUnretained(self).toOpaque(), { _, context, _, _, _ in
                    guard let context else { return }
                    let source = Unmanaged<Observations>.fromOpaque(context).takeUnretainedValue()
                    MainActor.assumeIsolated {
                        guard let owner = source.owner, let device = owner.current,
                              device.isGalaxy || owner.hasBatteryAccess else { return }
                        owner.sample(after: 0.25)
                    }
                }, "com.apple.system.accpowersources.timeremaining" as CFString, nil, .coalesce)
        }

        deinit {
            for var property in listeners {
                AudioObjectRemovePropertyListenerBlock(EarbudsAudio.system, &property, .main, block)
            }
            CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                                    Unmanaged.passUnretained(self).toOpaque())
        }
    }

    func start() {
        guard observations == nil else { return }
        observations = Observations(self)
        galaxy.onUpdate = { [weak self] address, status in
            guard let self, let id = self.snapshot?.devices.first(where: {
                $0.value.isGalaxy && $0.value.address == address
            })?.key, var device = self.snapshot?.devices[id], device.status != status else { return }
            device.status = status
            self.snapshot?.devices[id] = device
            self.onChange?(device)
            self.checkCharge(device, id: id, systemSample: false)
            // Reconcile a change of ear or a closed status channel with
            // a current macOS value, without delaying an earlier check.
            if self.lowBatteryEnabled { self.sample(after: 0.5) }
        }
        sample(after: 0)
    }

    func stop() {
        observations = nil
        manager = nil
        pending?.cancel()
        pending = nil
        scheduledAt = nil
        failedSamples = 0
        generation &+= 1
        snapshot = nil
        alerts.suspend()
        galaxy.follow(nil)
    }

    /// Called only by an explicit user action. Do not scan or connect to devices.
    func requestBatteryAccess() {
        if CBManager.authorization == .notDetermined {
            guard manager == nil else { return }
            manager = CBCentralManager(delegate: self, queue: .main,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: false])
        } else if !hasBatteryAccess {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
                NSWorkspace.shared.open(url)
            }
        } else {
            refreshCharge()
        }
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            guard manager === central, CBManager.authorization != .notDetermined else { return }
            manager = nil
            refreshCharge()
        }
    }

    func refreshCharge() {
        if hasBatteryAccess { galaxy.retryIfNeeded() }
        sample(after: 0)
    }

    private func checkCharge(_ device: EarbudsState, id: String, systemSample: Bool = true) {
        let reportAt = device.address == galaxy.address ? galaxy.lastReportAt : nil
        if lowBatteryEnabled, let warning = alerts.lowBattery(device, id: id, reportAt: reportAt, systemSample: systemSample) {
            onLowBattery?(device, warning)
        }
    }

    private func sample(after delay: TimeInterval) {
        guard observations != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let deadline = now + max(0, delay)
        if let scheduledAt, scheduledAt > now, scheduledAt <= deadline { return }
        scheduledAt = deadline
        pending?.cancel()
        generation &+= 1
        let request = generation
        let work = DispatchWorkItem { [weak self] in
            let audio = EarbudsAudio.snapshot()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == request else { return }
                self.scheduledAt = nil
                self.pending = nil
                guard let audio else {
                    self.failedSamples += 1
                    if self.failedSamples <= 2 { self.sample(after: 1.5) }
                    else if self.needsChargeCheck { self.sample(after: 30) }
                    return
                }
                self.failedSamples = 0
                var next = audio
                // Core Audio reports routes, not the Samsung telemetry. Keep
                // the live reading across volume, power and output changes.
                if let address = next.galaxyAddress, address == self.galaxy.address,
                   let id = next.devices.first(where: { $0.value.address == address })?.key {
                    next.devices[id]?.status = self.galaxy.status
                }
                let now = ProcessInfo.processInfo.systemUptime
                let event = self.alerts.connection(next, now: now)
                let changed = self.snapshot == nil || self.current != next.current
                let newGalaxy = next.devices.contains { uid, device in
                    device.isGalaxy && self.snapshot?.devices[uid] == nil &&
                    (device.charge == nil || (device.address == nil && self.hasBatteryAccess))
                }
                self.snapshot = next
                if changed { self.onChange?(next.current) }
                self.galaxy.follow(next.galaxyAddress)
                if let (device, connected) = event {
                    self.onConnection?(device, connected)
                }
                for (id, device) in next.devices {
                    self.checkCharge(device, id: id)
                }
                // The system may publish the address or charge after the route.
                // One delayed lookup also covers a pair connected at startup.
                var delay = self.alerts.nextConfirmation.map { $0 - now }
                if newGalaxy || (event?.1 == true && event?.0.charge == nil && self.hasBatteryAccess) {
                    delay = min(delay ?? 1.5, 1.5)
                }
                // Power-source notifications can be coalesced or missed.
                // Read local system state only while monitoring a connected pair.
                if self.needsChargeCheck { delay = min(delay ?? 30, 30) }
                if let delay { self.sample(after: delay) }
            }
        }
        pending = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private var needsChargeCheck: Bool {
        lowBatteryEnabled && snapshot?.devices.isEmpty == false
    }
}

enum EarbudsAudio {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    // Some macOS versions return duplicate paired records, both with a false
    // isConnected flag even while the Buds are the active audio output. Only
    // trust the complete hardware address in a live Bluetooth output UID.
    static func outputID(_ uid: String) -> String {
        let suffix = ":output"
        let id = uid.lowercased()
        let hardware = id.hasSuffix(suffix) ? String(id.dropLast(suffix.count)) : id
        let hex = hardware.filter { $0 != "-" && $0 != ":" }
        return hex.count == 12 && hex.allSatisfy(\.isHexDigit) ? hex : uid
    }

    static func matchesOutput(uid: String, address: String) -> Bool {
        let expected = address.lowercased().filter { $0 != "-" && $0 != ":" }
        return expected.count == 12 && expected.allSatisfy(\.isHexDigit) && outputID(uid) == expected
    }

    static func isActiveOutput(_ address: String) -> Bool {
        guard let id = number(system, kAudioHardwarePropertyDefaultOutputDevice),
              let transport = number(id, kAudioDevicePropertyTransportType),
              transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE,
              number(id, kAudioDevicePropertyDeviceIsAlive) == 1,
              let uid = string(id, kAudioDevicePropertyDeviceUID) else { return false }
        return matchesOutput(uid: uid, address: address)
    }

    static func snapshot() -> EarbudsSnapshot? {
        var property = address(kAudioHardwarePropertyDevices)
        var bytes: UInt32 = 0
        let stride = MemoryLayout<AudioDeviceID>.stride
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &bytes) == noErr else { return nil }
        if bytes == 0 { return EarbudsSnapshot() }
        var ids = [AudioDeviceID](repeating: 0, count: Int(bytes) / stride)
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &bytes, &ids) == noErr else { return nil }
        let active = number(system, kAudioHardwarePropertyDefaultOutputDevice)
        var result = EarbudsSnapshot()
        var paired: [IOBluetoothDevice] = []
        var connected: [IOBluetoothDevice]?
        for id in ids.prefix(Int(bytes) / stride) {
            let transport = number(id, kAudioDevicePropertyTransportType)
            guard transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE,
                  number(id, kAudioDevicePropertyDeviceIsAlive) == 1 else { continue }
            var streams = address(kAudioDevicePropertyStreams)
            streams.mScope = kAudioObjectPropertyScopeOutput
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &size) == noErr, size > 0,
                  let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else { continue }
            if connected == nil, CBManager.authorization == .allowedAlways {
                paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
                connected = paired.filter { $0.isConnected() }
            }
            let device = connected?.first { value($0, "outputAudioDeviceID") == Int(id) }
                ?? connected?.first { device in
                    guard let address = device.addressString, !address.isEmpty else { return false }
                    return AccessoryBattery.matches(uid: uid, address: address)
                }
                ?? uniqueDevice(named: name, in: connected)
            let model = string(id, kAudioObjectPropertyModelName) ?? ""
            guard let symbol = EarbudsState.symbol(name: name, model: model,
                    vendor: value(device, "vendorID"), product: value(device, "productID")) else { continue }
            let galaxy = symbol == EarbudsState.buds2Pro
            let levels: EarbudsLevels
            if galaxy, let level = AccessoryBattery.read(name: name, uid: device?.addressString ?? uid) {
                levels = EarbudsLevels(single: level)
            } else {
                levels = EarbudsLevels(left: value(device, "batteryPercentLeft"),
                    right: value(device, "batteryPercentRight"), single: value(device, "batteryPercentSingle"),
                    combined: value(device, "batteryPercentCombined"))
            }
            var samsungAddress: String?
            if galaxy {
                if id == active {
                    samsungAddress = paired.compactMap(\.addressString).first { matchesOutput(uid: uid, address: $0) }
                }
                samsungAddress = samsungAddress ?? device?.addressString
            }
            let key = outputID(uid)
            result.devices[key] = EarbudsState(name: name, symbol: symbol, charge: levels.text,
                                              address: samsungAddress, levels: levels)
            if result.preferred == nil || id == active { result.preferred = key }
        }
        return result
    }

    private static func uniqueDevice(named name: String, in devices: [IOBluetoothDevice]?) -> IOBluetoothDevice? {
        guard !name.isEmpty, let matches = devices?.filter({ $0.name == name }), matches.count == 1 else { return nil }
        return matches.first
    }

    // IOBluetooth's optional numeric battery getters vary with macOS and model.
    private static func value(_ device: IOBluetoothDevice?, _ key: String) -> Int? {
        guard let device, device.responds(to: NSSelectorFromString(key)) else { return nil }
        return (device.value(forKey: key) as? NSNumber)?.intValue
    }

    private static func number(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var property = address(selector)
        var value: UInt32 = 0, bytes = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &bytes, &value) == noErr else { return nil }
        return value
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var property = address(selector)
        var value: Unmanaged<CFString>?
        var bytes = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &bytes, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

/// The single percentage macOS publishes for headsets (also in pmset -g accps).
/// Resolve this private IOKit entry point only if present. Never launch a helper
/// process, or attribute another accessory's battery to the current output.
enum AccessoryBattery {
    private typealias CopySources = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?
    private static let accessories: Int32 = 4  // kIOPSSourceForAccessories

    static func read(name: String, uid: String) -> Int? {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOPSCopyPowerSourcesByType"),
              let snapshot = unsafeBitCast(symbol, to: CopySources.self)(accessories)?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        let matches = sources.compactMap { source -> Int? in
            guard let info = IOPSGetPowerSourceDescription(snapshot, source)?
                .takeUnretainedValue() as? [String: Any] else { return nil }
            return level(info, name: name, uid: uid)
        }
        return matches.count == 1 ? matches.first : nil
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func matches(uid: String, address: String) -> Bool {
        let hex = normalized(address)
        return hex.count == 12 && hex.allSatisfy(\.isHexDigit) && normalized(uid).contains(hex)
    }

    static func level(_ info: [String: Any], name: String, uid: String) -> Int? {
        guard info[kIOPSIsPresentKey] as? Bool != false,
              let capacity = info[kIOPSCurrentCapacityKey] as? Int,
              let maximum = info[kIOPSMaxCapacityKey] as? Int, maximum > 0,
              capacity > 0, capacity <= maximum else { return nil }
        if let address = (info["Bluetooth Address"] ?? info["BluetoothAddress"]) as? String,
           normalized(address).count == 12 {
            guard matches(uid: uid, address: address) else { return nil }
        } else {
            guard let label = info[kIOPSNameKey] as? String, !name.isEmpty,
                  normalized(label) == normalized(name) else { return nil }
        }
        return Int((Double(capacity) / Double(maximum) * 100).rounded())
    }
}
