import CoreBluetooth
import Foundation
import IOBluetooth

/// One listening session on an already connected pair. The buds push status
/// messages on Samsung's management service. Never use the factory serial
/// service, write commands, or disconnect the device's underlying audio link.
@MainActor
final class GalaxyBudsLink: NSObject, IOBluetoothRFCOMMChannelDelegate {
    private static let service = IOBluetoothSDPUUID(data: Data([
        0x2e, 0x73, 0xa4, 0xad, 0x33, 0x2d, 0x41, 0xfc,
        0x90, 0xe2, 0x16, 0xbe, 0xf0, 0x65, 0x23, 0xf2
    ]))

    private let address: String
    private let onData: (Data) -> Void
    private let onClose: () -> Void
    private var device: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    private var stopped = false

    init(address: String, onData: @escaping (Data) -> Void, onClose: @escaping () -> Void) {
        self.address = address.replacingOccurrences(of: "-", with: ":")
        self.onData = onData
        self.onClose = onClose
    }

    func start() {
        guard !stopped, device == nil else { return }
        guard CBManager.authorization == .allowedAlways,
              let device = IOBluetoothDevice(addressString: address),
              isAvailable(device) else { return finish() }
        self.device = device

        if let record = device.getServiceRecord(for: Self.service) {
            open(record, on: device)
        } else if device.performSDPQuery(self, uuids: [Self.service]) != kIOReturnSuccess {
            finish()
        }
    }

    @objc nonisolated func sdpQueryComplete(_ device: IOBluetoothDevice, status: IOReturn) {
        let source = ObjectIdentifier(device)
        DispatchQueue.main.async { [weak self] in
            guard let self, let device = self.device,
                  ObjectIdentifier(device) == source, self.channel == nil else { return }
            guard status == kIOReturnSuccess,
                  let record = device.getServiceRecord(for: Self.service) else { return self.finish() }
            self.open(record, on: device)
        }
    }

    private func isAvailable(_ device: IOBluetoothDevice) -> Bool {
        device.isPaired() && (device.isConnected() || EarbudsAudio.isActiveOutput(address))
    }

    private func open(_ record: IOBluetoothSDPServiceRecord, on device: IOBluetoothDevice) {
        var id: BluetoothRFCOMMChannelID = 0
        guard record.getRFCOMMChannelID(&id) == kIOReturnSuccess, (1...30).contains(id),
              CBManager.authorization == .allowedAlways,
              isAvailable(device) else { return finish() }
        var opened: IOBluetoothRFCOMMChannel?
        let result = device.openRFCOMMChannelAsync(&opened, withChannelID: id, delegate: self)
        guard result == kIOReturnSuccess, let opened else { return finish() }
        channel = opened
    }

    nonisolated func rfcommChannelOpenComplete(_ channel: IOBluetoothRFCOMMChannel!, status: IOReturn) {
        guard status != kIOReturnSuccess else { return }
        rfcommChannelClosed(channel)
    }

    nonisolated func rfcommChannelData(_ channel: IOBluetoothRFCOMMChannel!,
                                      data pointer: UnsafeMutableRawPointer!, length: Int) {
        guard let channel, let pointer, length > 0 else { return }
        // The pointer is valid only for this callback. Queue all events, even
        // synchronous ones, so the returned channel is installed before use.
        let source = ObjectIdentifier(channel)
        let bytes = Data(bytes: pointer, count: length)
        DispatchQueue.main.async { [weak self] in
            guard let self, let channel = self.channel, ObjectIdentifier(channel) == source else { return }
            self.onData(bytes)
        }
    }

    nonisolated func rfcommChannelClosed(_ channel: IOBluetoothRFCOMMChannel!) {
        guard let channel else { return }
        let source = ObjectIdentifier(channel)
        DispatchQueue.main.async { [weak self] in
            guard let self, let channel = self.channel, ObjectIdentifier(channel) == source else { return }
            self.finish()
        }
    }

    private func finish() {
        guard !stopped else { return }
        stop()
        onClose()
    }

    func stop() {
        stopped = true
        device = nil
        close(channel)
        channel = nil
    }

    deinit { close(channel) }

    private nonisolated func close(_ channel: IOBluetoothRFCOMMChannel?) {
        guard let channel, channel.delegate() as AnyObject? === self else { return }
        _ = channel.setDelegate(nil)
        _ = channel.close()
    }
}
