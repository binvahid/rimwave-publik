import Foundation
import Testing
@testable import Rimwave

@MainActor
struct GalaxyBudsSessionTests {
    // Valid SM-R510 frames. The left bud reports 9%, then goes missing.
    private let low = Data([0xfd, 11, 0, 0x60, 1, 9, 53, 1, 0, 0x11, 255, 0, 0x4a, 0x25, 0xdd])
    private let rightOnly = Data([0xfd, 11, 0, 0x60, 1, 0, 53, 0, 0, 1, 255, 0, 0xb4, 0xe7, 0xdd])

    private final class Link: BudsTransport {
        let data: (Data) -> Void
        let closed: () -> Void
        var stopped = false
        init(_ data: @escaping (Data) -> Void, _ closed: @escaping () -> Void) {
            self.data = data
            self.closed = closed
        }
        func start() {}
        func stop() { stopped = true }
    }

    @MainActor
    private final class Harness {
        var links: [Link] = []
        var timers: [(TimeInterval, DispatchWorkItem)] = []
        func makeSession() -> GalaxyBudsSession {
            GalaxyBudsSession(schedule: { self.timers.append(($0, $1)) }) { _, data, closed in
                let link = Link(data, closed)
                self.links.append(link)
                return link
            }
        }
    }

    @Test func deliversLowReadingBeforePeerDisappearsInSameRead() throws {
        let harness = Harness()
        let session = harness.makeSession()
        var left: [Int?] = []
        var alerts = EarbudsAlerts()
        var warnings: [HUD.Notice] = []
        var device = EarbudsState(name: "Buds2 Pro", symbol: EarbudsState.buds2Pro, charge: nil)
        session.onUpdate = { id, status in
            left.append(status?.left)
            device.status = status
            if let warning = alerts.lowBattery(device, id: id) {
                warnings.append(.init(lowBatteryOf: device, warning: warning))
            }
        }
        session.follow("pair")
        let link = try #require(harness.links.first)
        let timer = try #require(harness.timers.first?.1)
        link.data(low.prefix(3))
        #expect(!timer.isCancelled)
        link.data(low.dropFirst(3) + low + rightOnly)
        #expect(left == [9, nil])
        #expect(warnings.map(\.detail) == ["Left bud low · 9%"])
        #expect(session.status?.right == 53 && timer.isCancelled)
        #expect(!link.stopped)
    }

    @Test func refusesRemainderOfOldReadAfterChangingPairs() throws {
        let harness = Harness()
        let session = harness.makeSession()
        var sources: [String] = []
        session.onUpdate = { [weak session] address, _ in
            sources.append(address)
            if address == "one" { session?.follow("two") }
        }
        session.follow("one")
        let first = try #require(harness.links.first)
        first.data(low + rightOnly)
        first.closed()
        #expect(first.stopped && sources == ["one"])
        #expect(session.address == "two" && session.status == nil)
        let second = try #require(harness.links.last)
        second.data(rightOnly)
        #expect(sources == ["one", "two"])
    }

    @Test func junkAndIncompleteFramesCannotDisableBoundedStartupRetries() throws {
        let harness = Harness()
        let session = harness.makeSession()
        session.follow("pair")
        for attempt in 0...2 {
            let link = try #require(harness.links.last)
            let deadline = try #require(harness.timers.last)
            #expect(deadline.0 == 8 && !link.stopped)
            link.data(Data([0, 1, 2]) + low.prefix(7))
            deadline.1.perform()
            #expect(link.stopped && session.status == nil)
            link.data(low)
            #expect(session.status == nil)
            if attempt < 2 {
                let retry = try #require(harness.timers.last)
                #expect(retry.0 == (attempt == 0 ? 2 : 8))
                retry.1.perform()
            }
        }
        #expect(harness.links.count == 3 && harness.timers.count == 5)
    }
}
