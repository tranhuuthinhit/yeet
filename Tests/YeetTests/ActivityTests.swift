import XCTest
@testable import Yeet

/// The Activity sampler: sees our own process, and turns Mach time into real nanoseconds.
final class ActivityTests: XCTestCase {
    func testSamplerSeesOwnProcessAndMeasuresCPU() {
        let me = getpid()
        guard let before = ProcessSampler.sample().first(where: { $0.pid == me }) else {
            return XCTFail("own process not listed")
        }
        XCTAssertGreaterThan(before.memory, 0)

        // Burn ~300 ms of CPU on this thread.
        let start = Date()
        var x: UInt64 = 1
        while Date().timeIntervalSince(start) < 0.3 { x = x &* 6364136223846793005 &+ 1 }
        XCTAssertNotEqual(x, 0)

        guard let after = ProcessSampler.sample().first(where: { $0.pid == me }) else {
            return XCTFail("own process not listed")
        }
        let usedMs = Double(after.cpuNs - before.cpuNs) / 1_000_000
        XCTAssertGreaterThan(usedMs, 150, "CPU time \(usedMs) ms is too low (time base?)")
        XCTAssertLessThan(usedMs, 2_000, "CPU time \(usedMs) ms is too high (time base?)")
    }

    func testMachineWideCountersWork() {
        XCTAssertNotNil(ProcessSampler.cpuTicks())
        let m = ProcessSampler.memory()
        XCTAssertGreaterThan(m.total, 0)
        XCTAssertGreaterThan(m.used, 0)
    }
}
