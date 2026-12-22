import XCTest
@testable import TaskManagerCore

final class ParserTests: XCTestCase {
    private static let samplesDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Samples")

    private func sampleData(_ name: String) throws -> Data {
        try Data(contentsOf: Self.samplesDirectory.appendingPathComponent(name))
    }

    private func allDocuments(_ name: String) throws -> [Data] {
        var framer = PlistStreamFramer()
        var documents = framer.append(try sampleData(name))
        if let tail = framer.finish() { documents.append(tail) }
        return documents
    }

    // MARK: Framing

    func testFramerSplitsCompleteDocuments() throws {
        var framer = PlistStreamFramer()
        let data = try sampleData("raw.plist")
        var documents = framer.append(data)
        // The capture ends with the second document unterminated, so it is only flushed at EOF.
        XCTAssertEqual(documents.count, 1)
        let tail = try XCTUnwrap(framer.finish())
        documents.append(tail)
        XCTAssertEqual(documents.count, 2)
        XCTAssertNil(framer.finish())
        for document in documents {
            XCTAssertTrue(document.starts(with: Data("<?xml".utf8)))
            XCTAssertFalse(document.contains(0))
        }
    }

    func testFramerHandlesArbitraryChunkBoundaries() throws {
        let data = try sampleData("raw.plist")
        var whole = PlistStreamFramer()
        var expected = whole.append(data)
        expected.append(try XCTUnwrap(whole.finish()))

        var chunked = PlistStreamFramer()
        var received: [Data] = []
        var index = data.startIndex
        let sizes = [1, 7, 64, 4096, 3, 1024]
        var turn = 0
        while index < data.endIndex {
            let size = sizes[turn % sizes.count]
            turn += 1
            let end = data.index(index, offsetBy: size, limitedBy: data.endIndex) ?? data.endIndex
            received.append(contentsOf: chunked.append(data[index..<end]))
            index = end
        }
        received.append(try XCTUnwrap(chunked.finish()))
        XCTAssertEqual(received, expected)
        XCTAssertEqual(received.count, 2)
    }

    func testFramerFlushesTrailingDocumentWithoutNUL() throws {
        var framer = PlistStreamFramer()
        let document = Data("<plist/>".utf8)
        XCTAssertTrue(framer.append(document).isEmpty)
        XCTAssertEqual(framer.finish(), document)
        XCTAssertNil(framer.finish())
    }

    func testFramerDropsWhitespaceOnlyFrames() {
        var framer = PlistStreamFramer()
        XCTAssertTrue(framer.append(Data("\n\0   \0\t\0".utf8)).isEmpty)
        XCTAssertNil(framer.finish())
    }

    func testFramerDropsRunawayBuffer() {
        var framer = PlistStreamFramer(maxDocumentSize: 16)
        XCTAssertTrue(framer.append(Data(repeating: 0x41, count: 32)).isEmpty)
        // After dropping the runaway buffer, a fresh document frames normally.
        XCTAssertEqual(framer.append(Data("ok\0".utf8)), [Data("ok".utf8)])
    }

    // MARK: Parsing

    func testParsesFullSample() throws {
        let documents = try allDocuments("raw.plist")
        XCTAssertEqual(documents.count, 2)

        let sample = try PowerSampleParser.parse(documents[0])
        XCTAssertEqual(sample.elapsed, 1.011626208, accuracy: 0.0001)
        XCTAssertEqual(sample.cpuPower ?? 0, 1.85642, accuracy: 0.00001)
        XCTAssertEqual(sample.gpuPower ?? 0, 0.378598, accuracy: 0.00001)
        XCTAssertEqual(sample.anePower ?? 0, 0.0, accuracy: 0.00001)
        XCTAssertEqual(sample.combinedPower ?? 0, 2.23502, accuracy: 0.00001)
        XCTAssertEqual(sample.hwModel, "MacBookPro17,1")
        XCTAssertEqual(sample.osVersion, "26C62")
        XCTAssertEqual(sample.thermal, .nominal)

        XCTAssertEqual(sample.clusters.map(\.name), ["E-Cluster", "P-Cluster"])
        let efficiency = try XCTUnwrap(sample.clusters.first)
        XCTAssertEqual(efficiency.cores.count, 4)
        XCTAssertEqual(efficiency.cores.map(\.id), [0, 1, 2, 3])
        XCTAssertEqual(efficiency.frequencyMHz, 1_386.54, accuracy: 0.01)
        XCTAssertEqual(efficiency.cores[0].frequencyMHz, 1_452.37, accuracy: 0.01)
        XCTAssertEqual(efficiency.usage, 1 - 0.39913, accuracy: 0.00001)
        XCTAssertEqual(efficiency.cores[0].usage, 1 - 0.638258, accuracy: 0.00001)
        XCTAssertEqual(efficiency.residency.count, 5)
        XCTAssertEqual(efficiency.residency.first?.frequency, 600)
        XCTAssertEqual(efficiency.residency.last?.frequency, 2064)
        XCTAssertEqual(efficiency.residency.reduce(0) { $0 + $1.ratio }, 1, accuracy: 0.001)
        XCTAssertEqual(efficiency.maxFrequencyMHz, 2064)
        XCTAssertEqual(efficiency.minFrequencyMHz, 600)

        let performance = try XCTUnwrap(sample.clusters.last)
        XCTAssertEqual(performance.cores.map(\.id), [4, 5, 6, 7])
        XCTAssertEqual(performance.frequencyMHz, 3_136.94, accuracy: 0.01)
        XCTAssertEqual(performance.cores[0].frequencyMHz, 3_204.07, accuracy: 0.01)
        XCTAssertEqual(performance.residency.count, 15)
        XCTAssertEqual(performance.residency.last?.frequency, 3204)

        let gpu = try XCTUnwrap(sample.gpu)
        XCTAssertEqual(gpu.frequencyMHz, 712.107, accuracy: 0.001)
        XCTAssertEqual(gpu.activeRatio, 1 - 0.547859, accuracy: 0.00001)
        XCTAssertEqual(gpu.residency.count, 6)
        XCTAssertEqual(gpu.residency.first?.frequency, 396)
        XCTAssertEqual(gpu.residency.last?.frequency, 1278)
        XCTAssertEqual(gpu.residency.map(\.frequency), gpu.residency.map(\.frequency).sorted())

        let disk = try XCTUnwrap(sample.disk)
        XCTAssertEqual(disk.readBytesPerSecond, 12_980_900, accuracy: 1)
        XCTAssertEqual(disk.writeBytesPerSecond, 113_370, accuracy: 1)
        XCTAssertEqual(disk.readOpsPerSecond, 490.3, accuracy: 0.001)
        XCTAssertEqual(disk.writeOpsPerSecond, 4.94254, accuracy: 0.001)

        let network = try XCTUnwrap(sample.network)
        XCTAssertEqual(network.bytesInPerSecond, 40396.3, accuracy: 0.01)
        XCTAssertEqual(network.bytesOutPerSecond, 20972.2, accuracy: 0.01)
        XCTAssertEqual(network.packetsInPerSecond, 57.3334, accuracy: 0.001)
        XCTAssertEqual(network.packetsOutPerSecond, 55.3564, accuracy: 0.001)

        XCTAssertEqual(sample.battery?.percentCharge, 74)

        XCTAssertEqual(sample.cpuUsage ?? 0, 0.278382875, accuracy: 0.0001)
        XCTAssertEqual(sample.averageCPUFrequencyMHz ?? 0, 2_325.83, accuracy: 0.01)
    }

    func testSecondSampleDiffers() throws {
        let documents = try allDocuments("raw.plist")
        let second = try PowerSampleParser.parse(documents[1])
        XCTAssertEqual(second.elapsed, 1.025105583, accuracy: 0.0001)
        XCTAssertEqual(second.cpuPower ?? 0, 1.56179, accuracy: 0.00001)
        XCTAssertEqual(second.gpu?.frequencyMHz ?? 0, 710.488, accuracy: 0.001)
        XCTAssertEqual(second.clusters.first?.idleRatio ?? 0, 0.626634, accuracy: 0.000001)
        XCTAssertEqual(second.clusters.first?.residency.count, 5)
        XCTAssertEqual(second.disk?.writeBytesPerSecond, 0)
        XCTAssertEqual(second.network?.bytesInPerSecond ?? 0, 5624.79, accuracy: 0.01)
    }

    func testParsesSampleWithoutProcessorSection() throws {
        let documents = try allDocuments("raw2.plist")
        XCTAssertEqual(documents.count, 2)
        let sample = try PowerSampleParser.parse(documents[0])
        XCTAssertNil(sample.cpuPower)
        XCTAssertNil(sample.gpuPower)
        XCTAssertNil(sample.anePower)
        XCTAssertNil(sample.combinedPower)
        XCTAssertNil(sample.gpu)
        XCTAssertNil(sample.disk)
        XCTAssertNil(sample.network)
        XCTAssertTrue(sample.clusters.isEmpty)
        XCTAssertNil(sample.cpuUsage)
        XCTAssertNil(sample.averageCPUFrequencyMHz)
        XCTAssertNotNil(sample.battery)
        XCTAssertNotNil(sample.thermal)
    }

    func testParsesSampleWithOnlyProcessorPower() throws {
        let documents = try allDocuments("raw3.plist")
        XCTAssertEqual(documents.count, 1)
        let sample = try PowerSampleParser.parse(documents[0])
        XCTAssertEqual(sample.cpuPower ?? 0, 1.83726, accuracy: 0.00001)
        XCTAssertEqual(sample.gpuPower ?? 0, 0.393699, accuracy: 0.00001)
        XCTAssertEqual(sample.combinedPower ?? 0, 2.23096, accuracy: 0.00001)
        XCTAssertNil(sample.gpu)
        XCTAssertNotNil(sample.clusters)
    }

    func testRejectsGarbage() {
        XCTAssertThrowsError(try PowerSampleParser.parse(Data("not a plist".utf8))) { error in
            XCTAssertEqual(error as? PowerSampleParserError, .notAPlist)
        }
        XCTAssertThrowsError(try PowerSampleParser.parse(Data("<plist><array/></plist>".utf8))) { error in
            XCTAssertEqual(error as? PowerSampleParserError, .notAPlist)
        }
    }

    func testThermalPressureMapping() {
        XCTAssertEqual(ThermalPressure(raw: "Nominal"), .nominal)
        XCTAssertEqual(ThermalPressure(raw: "Moderate"), .moderate)
        XCTAssertEqual(ThermalPressure(raw: "Heavy"), .heavy)
        XCTAssertEqual(ThermalPressure(raw: "Trapping"), .trapping)
        XCTAssertEqual(ThermalPressure(raw: "Sleeping"), .sleeping)
        XCTAssertEqual(ThermalPressure(raw: "Something New"), .unknown)
    }

    // MARK: Memory

    func testMemoryReaderReportsConsistentSnapshot() throws {
        let memory = try XCTUnwrap(MemoryReader.read())
        XCTAssertGreaterThan(memory.total, 1_000_000_000)
        XCTAssertLessThanOrEqual(memory.used, memory.total)
        XCTAssertEqual(memory.used, memory.app &+ memory.wired &+ memory.compressed)
        XCTAssertLessThanOrEqual(memory.swapUsed, memory.swapTotal)
        XCTAssertGreaterThan(memory.usageRatio, 0)
        XCTAssertLessThanOrEqual(memory.usageRatio, 1)
        XCTAssertNotEqual(memory.pressure, .unknown)
    }

    func testMachineInfo() {
        let info = MemoryReader.machineInfo()
        XCTAssertFalse(info.model.isEmpty)
        XCTAssertGreaterThan(info.logicalCPUs, 0)
        XCTAssertGreaterThan(info.totalMemory, 0)
        XCTAssertGreaterThan(info.pageSize, 0)
        XCTAssertFalse(info.osVersion.isEmpty)
    }

    // MARK: Metrics history

    private func snapshot(sequence: UInt64, date: Date, cpu: Double?, memoryUsed: UInt64? = nil) throws -> PerformanceSnapshot {
        let documents = try allDocuments("raw.plist")
        var power = try PowerSampleParser.parse(documents[0])
        if let cpu { power.cpuPower = cpu } else { power.cpuPower = nil }
        var memory: MemorySample?
        if let memoryUsed {
            memory = MemorySample(total: 16_000_000_000, app: memoryUsed, wired: 1_000_000_000, compressed: 0,
                                  cached: 2_000_000_000, free: 3_000_000_000, swapTotal: 0, swapUsed: 0, pressure: .normal)
        }
        return PerformanceSnapshot(sequence: sequence, date: date, power: power, memory: memory, interval: 1)
    }

    func testMetricPointProjectsSnapshot() throws {
        let now = Date()
        let snapshot = try snapshot(sequence: 1, date: now, cpu: 2.5, memoryUsed: 5_000_000_000)
        let point = MetricPoint(snapshot: snapshot)
        XCTAssertEqual(point.sequence, 1)
        XCTAssertEqual(point.cpuPower, 2.5)
        XCTAssertEqual(point.cpuUsage ?? 0, 0.27838, accuracy: 0.001)
        XCTAssertEqual(point.memoryUsed, 6_000_000_000)
        XCTAssertEqual(point.memoryRatio ?? 0, 6_000_000_000 / 16_000_000_000, accuracy: 0.0001)
        XCTAssertEqual(point.diskRead, 12_980_900)
        XCTAssertEqual(point.netIn, 40396.3)
        XCTAssertEqual(point.batteryPercent, 74)
    }

    func testHistoryPrunesOldPointsAndRejectsOutOfOrder() throws {
        let now = Date()
        var history = MetricsHistory(maxDuration: 60)
        for index in 0..<10 {
            let date = now.addingTimeInterval(Double(index - 9) * 10)
            history.append(MetricPoint(snapshot: try snapshot(sequence: UInt64(index + 1), date: date, cpu: 1)))
        }
        XCTAssertEqual(history.points.count, 7) // t=-60 ... t=0
        XCTAssertEqual(history.points.first?.sequence, 4)
        XCTAssertEqual(history.points.last?.sequence, 10)

        history.append(MetricPoint(snapshot: try snapshot(sequence: 10, date: now, cpu: 9)))
        history.append(MetricPoint(snapshot: try snapshot(sequence: 5, date: now, cpu: 9)))
        XCTAssertEqual(history.points.count, 7)
        XCTAssertEqual(history.points.last?.cpuPower, 1)
    }

    func testHistoryVisibleWindowAndDownsampling() throws {
        let now = Date()
        var history = MetricsHistory(maxDuration: 900)
        for index in 0..<600 {
            let date = now.addingTimeInterval(Double(index) - 599)
            // The step sits inside a downsample bucket so averaging is observable.
            let cpu = index < 297 ? 1.0 : 3.0
            history.append(MetricPoint(snapshot: try snapshot(sequence: UInt64(index + 1), date: date, cpu: cpu)))
        }
        let minute = history.visible(now: now, window: 60)
        XCTAssertEqual(minute.count, 61)
        XCTAssertTrue(minute.allSatisfy { $0.cpuPower == 3.0 })

        let downsampled = history.visible(now: now, window: 900, maxPoints: 100)
        XCTAssertLessThanOrEqual(downsampled.count, 101)
        XCTAssertGreaterThan(downsampled.count, 90)
        // Averaging smooths the step: first bucket is 1.0, last is 3.0, and at least one bucket is in between.
        XCTAssertEqual(downsampled.first?.cpuPower ?? 0, 1.0, accuracy: 0.05)
        XCTAssertEqual(downsampled.last?.cpuPower ?? 0, 3.0, accuracy: 0.05)
        XCTAssertTrue(downsampled.contains { ($0.cpuPower ?? 0) > 1.05 && ($0.cpuPower ?? 0) < 2.95 })
        XCTAssertEqual(downsampled.count, 100)
        // Sequences stay strictly increasing after averaging.
        XCTAssertEqual(downsampled.map(\.sequence), downsampled.map(\.sequence).sorted())
    }

    func testMemoryOnlyPointCarriesNoPowerData() {
        let memory = MemorySample(total: 100, app: 40, wired: 10, compressed: 5, cached: 20, free: 25,
                                  swapTotal: 10, swapUsed: 2, pressure: .normal)
        let point = MetricPoint(sequence: 7, date: Date(), memory: memory)
        XCTAssertEqual(point.memoryUsed, 55)
        XCTAssertNil(point.cpuPower)
        XCTAssertNil(point.cpuUsage)
        XCTAssertNil(point.diskRead)
    }

    // MARK: XPC coding

    func testSnapshotRoundTripsThroughXPCCoding() throws {
        var snapshot = try snapshot(sequence: 42, date: Date(), cpu: 1.75, memoryUsed: 4_000_000_000)
        snapshot.temperatureC = 48.6
        snapshot.fanRPM = 1234
        let data = try XCTUnwrap(XPCCoding.encode(snapshot))
        let decoded = try XCTUnwrap(XPCCoding.decode(data))
        XCTAssertEqual(decoded, snapshot)
        XCTAssertEqual(decoded.power.clusters.count, 2)
        XCTAssertEqual(decoded.memory?.app, 4_000_000_000)
        XCTAssertEqual(decoded.temperatureC, 48.6)
        XCTAssertEqual(decoded.fanRPM, 1234)
    }

    func testXPCDecodeRejectsCorruptData() {
        XCTAssertNil(XPCCoding.decode(Data([0xFF, 0x00, 0x12])))
    }

    func testHelperErrorCodesAreStable() {
        XCTAssertEqual(HelperError.invalidInterval.rawValue, 1)
        XCTAssertEqual(HelperError.failedToLaunch.rawValue, 3)
        XCTAssertEqual(HelperConstants.machServiceName, "com.m1.TaskManager.helper")
        XCTAssertEqual(HelperConstants.daemonPlistName, "com.m1.TaskManager.helper.plist")
    }

    func testSampleRates() {
        XCTAssertEqual(SampleRate.fast.rawValue, 500)
        XCTAssertEqual(SampleRate.normal.interval, 1)
        XCTAssertEqual(SampleRate.low.rawValue, 5000)
        XCTAssertEqual(SampleRate.allCases.count, 4)
    }
}
