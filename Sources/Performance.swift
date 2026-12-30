import AVFoundation
import SwiftUI
import UIKit

/// Contatori e tempi per la misura delle prestazioni. Utilizzabile da qualsiasi coda.
final class PerfLog {
    init() {}

    static let shared = PerfLog()

    private let lock = NSLock()
    private var frames: [String: Int] = [:]
    private var steps: [(name: String, milliseconds: Double)] = []

    static func now() -> Double { CACurrentMediaTime() }

    func tick(_ output: String) {
        lock.withLock { frames[output, default: 0] += 1 }
    }

    func frameCount(_ output: String) -> Int {
        lock.withLock { frames[output] ?? 0 }
    }

    /// Azzera e restituisce i fotogrammi contati per uscita.
    func takeFrames() -> [String: Int] {
        lock.withLock {
            defer { frames = [:] }
            return frames
        }
    }

    @discardableResult
    func measure<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        let start = Self.now()
        defer {
            let elapsed = (Self.now() - start) * 1000
            lock.withLock { steps.append((name, elapsed)) }
        }
        return try work()
    }

    func takeSteps() -> [(name: String, milliseconds: Double)] {
        lock.withLock {
            defer { steps = [] }
            return steps
        }
    }

    /// Uso di CPU dell'app in percentuale di un core (può superare 100).
    static func cpuUsage() -> Double {
        var threads: thread_act_array_t?
        var count = mach_msg_type_number_t(0)
        guard task_threads(mach_task_self_, &threads, &count) == KERN_SUCCESS, let threads else { return 0 }
        defer {
            for index in 0..<Int(count) { mach_port_deallocate(mach_task_self_, threads[index]) }
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: threads)), vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
        }
        var total = 0.0
        for index in 0..<Int(count) {
            var info = thread_basic_info()
            var size = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                    thread_info(threads[index], thread_flavor_t(THREAD_BASIC_INFO), $0, &size)
                }
            }
            if result == KERN_SUCCESS, info.flags & TH_FLAGS_IDLE == 0 {
                total += Double(info.cpu_usage) / Double(TH_USAGE_SCALE) * 100
            }
        }
        return total
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
}
