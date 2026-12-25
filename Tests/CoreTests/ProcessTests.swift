import XCTest
@testable import TaskManagerCore

final class ProcessTests: XCTestCase {
    private func makeContext(clientPID: Int32 = 999_999,
                             helperPID: Int32 = 999_998,
                             powerMetricsPID: Int32? = nil) -> ProcessContext {
        ProcessContext(currentUserUID: getuid(), clientPID: clientPID, helperPID: helperPID,
                       powerMetricsPID: powerMetricsPID, logicalCPUs: 8)
    }

    // MARK: Models

    func testProcessStateMapping() {
        XCTAssertEqual(ProcessState(status: 1), .creating)
        XCTAssertEqual(ProcessState(status: 2), .runnable)
        XCTAssertEqual(ProcessState(status: 3), .sleeping)
        XCTAssertEqual(ProcessState(status: 4), .stopped)
        XCTAssertEqual(ProcessState(status: 5), .zombie)
        XCTAssertEqual(ProcessState(status: 99), .unknown)
        XCTAssertLessThan(ProcessState.runnable.sortOrder, ProcessState.sleeping.sortOrder)
        XCTAssertLessThan(ProcessState.sleeping.sortOrder, ProcessState.unknown.sortOrder)
    }

    func testEntrySortValuesAreNonOptional() {
        let missing = ProcessEntry(pid: 7, parentPID: 1, uid: 0, userName: "root", name: "x",
                                   executablePath: nil, state: .sleeping, threadCount: 1, startDate: nil,
                                   cpuCores: nil, memoryFootprint: nil, virtualSize: nil,
                                   userTimeSeconds: 0, systemTimeSeconds: 0, kind: nil,
                                   canTerminate: true, protectionReason: nil)
        XCTAssertEqual(missing.cpuCoresSortValue, -1)
        XCTAssertEqual(missing.memoryFootprintSortValue, 0)
        XCTAssertEqual(missing.startDateSortValue, .distantPast)
        XCTAssertEqual(missing.totalCPUTimeSeconds, 0)

        var busy = missing
        busy.cpuCores = 0.5
        busy.memoryFootprint = 1234
        busy.startDate = Date(timeIntervalSince1970: 100)
        XCTAssertEqual(busy.cpuCoresSortValue, 0.5)
        XCTAssertEqual(busy.memoryFootprintSortValue, 1234)
        XCTAssertEqual(busy.startDateSortValue, Date(timeIntervalSince1970: 100))
    }

    // MARK: Protection policy

    func testProtectionPolicy() {
        let context = makeContext(clientPID: 500, helperPID: 501, powerMetricsPID: 502)
        let uid = getuid()

        XCTAssertEqual(ProcessSampler.protectionReason(pid: 0, uid: uid, flags: nil, path: nil, context: context), .systemProcess)
        XCTAssertEqual(ProcessSampler.protectionReason(pid: 1, uid: uid, flags: nil, path: nil, context: context), .systemProcess)
        XCTAssertEqual(ProcessSampler.protectionReason(pid: 500, uid: uid, flags: nil, path: nil, context: context), .taskManagerComponent)
        XCTAssertEqual(ProcessSampler.protectionReason(pid: 501, uid: uid, flags: nil, path: nil, context: context), .taskManagerComponent)
        XCTAssertEqual(ProcessSampler.protectionReason(pid: 502, uid: uid, flags: nil, path: nil, context: context), .taskManagerComponent)
        XCTAssertEqual(ProcessSampler.protectionReason(pid: 600, uid: uid, flags: nil, path: "/usr/bin/powermetrics", context: context), .taskManagerComponent)
        XCTAssertEqual(ProcessSampler.protectionReason(pid: 600, uid: uid &+ 1, flags: nil, path: nil, context: context), .notCurrentUser)
        // CS_RESTRICT marks SIP-protected system binaries; system-location services are refused.
        XCTAssertEqual(ProcessSampler.protectionReason(pid: 600, uid: uid, flags: 0x800, path: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", context: context), .systemProcess)
        XCTAssertEqual(ProcessSampler.protectionReason(pid: 600, uid: uid, flags: 0x800, path: nil, context: context), .systemProcess)
        // An ordinary user process, including user-launched platform binaries, stays terminable.
        XCTAssertNil(ProcessSampler.protectionReason(pid: 600, uid: uid, flags: 0x0400_0200, path: "/usr/bin/python3", context: context))
        XCTAssertNil(ProcessSampler.protectionReason(pid: 600, uid: uid, flags: 0x26011b11, path: "/bin/sleep", context: context))
        XCTAssertNil(ProcessSampler.protectionReason(pid: 600, uid: uid, flags: nil, path: "/Applications/Foo.app/Contents/MacOS/Foo", context: context))
    }

    // MARK: Sampling

    func testSamplerSnapshotIncludesSelfAndMeasuresCPU() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", "while :; do :; done"]
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        try child.run()
        defer {
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
        }

        var sampler = ProcessSampler()
        let context = makeContext()
        let first = sampler.snapshot(context: context)
        XCTAssertFalse(first.entries.isEmpty)
        XCTAssertEqual(first.logicalCPUs, 8)
        // The first snapshot has no baseline, so CPU usage is unknown everywhere.
        XCTAssertTrue(first.entries.allSatisfy { $0.cpuCores == nil })

        Thread.sleep(forTimeInterval: 0.35)
        let second = sampler.snapshot(context: context)

        // The pid list is sorted ascending and unique.
        let pids = second.entries.map(\.pid)
        XCTAssertEqual(pids, pids.sorted())
        XCTAssertEqual(Set(pids).count, pids.count)

        let selfEntry = try XCTUnwrap(second.entries.first { $0.pid == getpid() })
        XCTAssertEqual(selfEntry.uid, getuid())
        XCTAssertNotNil(selfEntry.startDate)
        XCTAssertNotNil(selfEntry.memoryFootprint)
        XCTAssertGreaterThan(selfEntry.memoryFootprint ?? 0, 0)
        XCTAssertGreaterThan(selfEntry.threadCount, 0)
        XCTAssertFalse(selfEntry.userName.isEmpty)
        XCTAssertTrue(selfEntry.canTerminate)
        XCTAssertNil(selfEntry.protectionReason)

        let childEntry = try XCTUnwrap(second.entries.first { $0.pid == child.processIdentifier })
        XCTAssertGreaterThanOrEqual(childEntry.cpuCores ?? 0, 0.4)
        XCTAssertNotNil(childEntry.executablePath)
        XCTAssertTrue(childEntry.canTerminate)
    }

    func testSnapshotContextMarksTaskManagerComponents() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        try child.run()
        defer {
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
        }

        var sampler = ProcessSampler()
        let context = makeContext(clientPID: getpid(), helperPID: getppid(), powerMetricsPID: child.processIdentifier)
        let snapshot = sampler.snapshot(context: context)

        let selfEntry = try XCTUnwrap(snapshot.entries.first { $0.pid == getpid() })
        XCTAssertEqual(selfEntry.kind, .taskManager)
        XCTAssertFalse(selfEntry.canTerminate)
        XCTAssertEqual(selfEntry.protectionReason, .taskManagerComponent)

        let powerMetricsEntry = try XCTUnwrap(snapshot.entries.first { $0.pid == child.processIdentifier })
        XCTAssertEqual(powerMetricsEntry.kind, .powermetrics)
        XCTAssertFalse(powerMetricsEntry.canTerminate)
        XCTAssertEqual(powerMetricsEntry.protectionReason, .taskManagerComponent)
    }

    func testDetailsReturnsArgumentsForSelf() throws {
        let details = try XCTUnwrap(ProcessSampler.details(pid: getpid()))
        XCTAssertEqual(details.pid, getpid())
        XCTAssertFalse(details.arguments.isEmpty)
        XCTAssertTrue(details.arguments[0].contains("xctest") || details.arguments[0].contains("CoreTests"))
        XCTAssertNil(ProcessSampler.details(pid: 0))
        XCTAssertNil(ProcessSampler.details(pid: 999_999))
    }

    func testUIDLookup() {
        XCTAssertEqual(ProcessSampler.uid(ofPID: getpid()), getuid())
        XCTAssertNil(ProcessSampler.uid(ofPID: 999_999))
        XCTAssertNotNil(ProcessSampler.consoleUserUID())
    }

    // MARK: Termination

    func testTerminateRejectsProtectedTargets() {
        let context = makeContext(clientPID: getpid(), helperPID: getppid())
        let system = ProcessSampler.terminate(pid: 1, context: context)
        XCTAssertEqual(system.outcome, .invalidPID)
        XCTAssertEqual(system.reason, .systemProcess)

        let selfResult = ProcessSampler.terminate(pid: getpid(), context: context)
        XCTAssertEqual(selfResult.outcome, .notPermitted)
        XCTAssertEqual(selfResult.reason, .taskManagerComponent)
    }

    func testTerminateReportsMissingProcess() {
        let result = ProcessSampler.terminate(pid: 999_999, context: makeContext())
        XCTAssertEqual(result.outcome, .notFound)
    }

    func testTerminateEndsOrdinaryProcess() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        try child.run()
        let pid = child.processIdentifier
        defer {
            if child.isRunning {
                kill(pid, SIGKILL)
            }
            child.waitUntilExit()
        }

        let result = ProcessSampler.terminate(pid: pid, context: makeContext())
        XCTAssertTrue(result.outcome == .terminated || result.outcome == .killed, "unexpected outcome \(result.outcome)")
        XCTAssertNil(result.reason)
        XCTAssertFalse(child.isRunning)
    }

    func testTerminateEscalatesToSIGKILL() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", "trap '' TERM; while :; do :; done"]
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        try child.run()
        let pid = child.processIdentifier
        defer {
            if child.isRunning {
                kill(pid, SIGKILL)
            }
            child.waitUntilExit()
        }
        // Give the shell a moment to install the SIGTERM trap before signaling it.
        Thread.sleep(forTimeInterval: 0.15)

        let result = ProcessSampler.terminate(pid: pid, context: makeContext(),
                                              termTimeout: 0.2, killTimeout: 0.8)
        XCTAssertEqual(result.outcome, .killed)
        XCTAssertNil(result.reason)
        XCTAssertFalse(child.isRunning)
    }

    // MARK: XPC coding

    func testProcessTypesRoundTripThroughXPCCoding() throws {
        let entry = ProcessEntry(
            pid: 4242, parentPID: 1, uid: 501, userName: "m1", name: "Demo",
            executablePath: "/Applications/Demo.app/Contents/MacOS/Demo", state: .runnable,
            threadCount: 7, startDate: Date(timeIntervalSince1970: 1_700_000_000),
            cpuCores: 0.75, memoryFootprint: 12_345_678, virtualSize: 98_765_432,
            userTimeSeconds: 12.5, systemTimeSeconds: 1.25, kind: nil,
            canTerminate: true, protectionReason: nil
        )
        let snapshot = ProcessSnapshot(date: Date(timeIntervalSince1970: 1_700_000_100),
                                       entries: [entry], logicalCPUs: 10)
        let snapshotData = try XCTUnwrap(XPCCoding.encode(snapshot))
        XCTAssertEqual(XPCCoding.decodeProcessSnapshot(snapshotData), snapshot)
        XCTAssertNil(XPCCoding.decodeProcessSnapshot(Data([0xFF, 0x00])))

        let details = ProcessDetails(pid: 4242, arguments: ["Demo", "--flag", "value"])
        let detailsData = try XCTUnwrap(XPCCoding.encode(details))
        XCTAssertEqual(XPCCoding.decodeProcessDetails(detailsData), details)

        let response = ProcessTerminationResponse(outcome: .notPermitted, reason: .notCurrentUser, message: "nope")
        let responseData = try XCTUnwrap(XPCCoding.encode(response))
        XCTAssertEqual(XPCCoding.decodeTerminationResponse(responseData), response)
    }

    func testProtocolCapabilityConstants() {
        XCTAssertEqual(HelperConstants.protocolVersion, 2)
        XCTAssertNotEqual(HelperConstants.helperVersion, "0.2.1")
    }
}
