import CoreAudio
import Foundation

struct AudioSource: Equatable, Sendable {
    let bundle: String
    let pid: pid_t?

    struct Output {
        let object: AudioObjectID
        let bundle: String
        let pid: pid_t
    }

    /// Browser web apps advertise a different bundle from the service that
    /// actually sends sound to Core Audio. Prefer a narrow match when possible.
    func select(_ outputs: [Output]) -> [AudioObjectID] {
        let exact = outputs.filter { $0.bundle == bundle || ($0.pid == pid && $0.pid > 0) }
        if !exact.isEmpty { return exact.map(\.object).sorted() }
        let roots = ["com.google.Chrome", "com.google.Chrome.beta", "com.microsoft.edgemac",
                     "com.brave.Browser", "com.spotify.client", "org.mozilla.firefox",
                     "company.thebrowser.Browser", "com.vivaldi.Vivaldi"]
        guard let root = roots.first(where: { bundle == $0 || bundle.hasPrefix($0 + ".app.") }) else {
            return []
        }
        return outputs.filter {
            $0.bundle == root || $0.bundle == root + ".helper" || $0.bundle.hasPrefix(root + ".helper.")
        }.map(\.object).sorted()
    }
}

@available(macOS 14.2, *)
enum AudioHardwareInfo {
    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: inout T) -> Bool {
        var property = address(selector)
        var bytes = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &property, 0, nil, &bytes, $0) == noErr
        }
    }

    static func outputDevice() -> AudioObjectID {
        var id: AudioObjectID = 0
        _ = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, &id)
        return id
    }

    static func outputs() -> [AudioSource.Output] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var property = address(kAudioHardwarePropertyProcessObjectList)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &bytes) == noErr, bytes > 0 else { return [] }
        let stride = MemoryLayout<AudioObjectID>.stride
        var objects = [AudioObjectID](repeating: 0, count: Int(bytes) / stride)
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &bytes, &objects) == noErr else { return [] }
        return objects.prefix(Int(bytes) / stride).compactMap { id in
            var active: UInt32 = 0
            var pid: pid_t = 0
            guard read(id, kAudioProcessPropertyIsRunningOutput, &active), active != 0,
                  read(id, kAudioProcessPropertyPID, &pid), pid > 0, pid != getpid() else { return nil }
            var bundle: Unmanaged<CFString>?
            _ = read(id, kAudioProcessPropertyBundleID, &bundle)
            let name = bundle?.takeRetainedValue() as String? ?? ""
            return AudioSource.Output(object: id, bundle: name, pid: pid)
        }
    }
}
