import Testing
@testable import Rimwave

struct TemperatureTests {
    @Test func temperatureUsesLiveValidReadingsOnly() {
        let samples: [Float] = [0, -1, 34.25, 38.75, .infinity, .nan, 255]
        #expect(TemperatureReading.cpuAverage(samples) == TemperatureReading(label: "CPU", celsius: 36.5))
        #expect(TemperatureReading.cpuAverage([Float]()) == nil)
        #expect(TemperatureReading.cpuAverage([Float.nan, 0, -1, 127]) == nil)
    }

    @Test func chipMappingAvoidsGuessingOnUnknownHardware() {
        let sensors = TemperatureReader.cpuSensors(for: "Apple M5")
        #expect(sensors.contains("Tp00"))
        #expect(sensors.contains("Te0R"))
        #expect(TemperatureReader.cpuSensors(for: "Apple M5 Max") == sensors)
        #expect(TemperatureReader.cpuSensors(for: "Apple M50").isEmpty)
        #expect(TemperatureReader.cpuSensors(for: "Unknown").isEmpty)
        for number in 1...5 {
            let keys = TemperatureReader.cpuSensors(for: "Apple M\(number)")
            #expect(keys.count == Set(keys).count)
            #expect(keys.allSatisfy { $0.utf8.count == 4 })
        }
    }
}
