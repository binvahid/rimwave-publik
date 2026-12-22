import Foundation
import OSLog

@MainActor
protocol BudsTransport: AnyObject {
    func start()
    func stop()
}

extension GalaxyBudsLink: BudsTransport {}

/// Only an existing, authorized Bluetooth audio route can supply an address.
/// An occupied control channel must not start a permanent retry loop.
@MainActor
final class GalaxyBudsSession {
    typealias Open = @MainActor (String, @escaping (Data) -> Void, @escaping () -> Void) -> BudsTransport

    typealias Schedule = @MainActor (TimeInterval, DispatchWorkItem) -> Void

    private let log = Logger(subsystem: "app.rimwave.publik", category: "GalaxyBuds")
    private let open: Open
    private var link: BudsTransport?
    private var decoder = GalaxyBudsDecoder()
    private let schedule: Schedule
    // Each attempt has either a first-status deadline or a pending retry.
    private var pending: DispatchWorkItem?
    private var failures = 0
    private var generation = 0
    private(set) var address: String?
    private(set) var status: GalaxyBudsStatus?
    private(set) var lastReportAt: TimeInterval?
    var onUpdate: ((String, GalaxyBudsStatus?) -> Void)?

    convenience init(open: @escaping Open = { GalaxyBudsLink(address: $0, onData: $1, onClose: $2) }) {
        self.init(schedule: { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }, open: open)
    }

    init(schedule: @escaping Schedule, open: @escaping Open) {
        self.schedule = schedule
        self.open = open
    }

    func follow(_ next: String?) {
        guard next != address else { return }
        generation &+= 1
        pending?.cancel()
        pending = nil
        link?.stop()
        link = nil
        status = nil
        lastReportAt = nil
        address = next
        failures = 0
        if let next { connect(next) }
    }

    func retryIfNeeded() {
        guard let address, link == nil else { return }
        pending?.cancel()
        pending = nil
        failures = 0
        connect(address)
    }

    private func connect(_ address: String) {
        generation &+= 1
        let token = generation
        decoder = GalaxyBudsDecoder()
        let channel = open(address, { [weak self] data in
            guard let self, token == self.generation else { return }
            // A final low reading and a missing bud can share a single read.
            for latest in self.decoder.append(data) {
                // An earlier update can synchronously switch the active pair.
                guard token == self.generation else { return }
                self.lastReportAt = ProcessInfo.processInfo.systemUptime
                guard latest != self.status else { continue }
                self.pending?.cancel()
                self.pending = nil
                self.failures = 0
                self.status = latest
                self.log.debug("Status received. Earbuds \(latest.left != nil, privacy: .public)/\(latest.right != nil, privacy: .public), case \(latest.caseLevel != nil, privacy: .public), wear \(latest.wearText != nil, privacy: .public)")
                self.onUpdate?(address, latest)
            }
        }, { [weak self] in
            guard let self, token == self.generation else { return }
            self.closed(address)
        })
        guard token == generation else { channel.stop(); return }
        link = channel
        // Only a decoded status completes startup. Unrelated packets and
        // partial frames must not keep an unusable connection alive forever.
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, token == self.generation, self.status == nil else { return }
            self.closed(address)
        }
        pending = deadline
        schedule(8, deadline)
        channel.start()
    }

    private func closed(_ address: String) {
        generation &+= 1
        let token = generation
        pending?.cancel()
        pending = nil
        link?.stop()
        link = nil
        lastReportAt = nil
        if status != nil {
            status = nil
            onUpdate?(address, nil)
        }
        log.debug("Samsung status channel unavailable")
        guard token == generation, failures < 2 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == token else { return }
            self.pending = nil
            self.connect(address)
        }
        pending = work
        failures += 1
        schedule(failures == 1 ? 2 : 8, work)
    }
}
