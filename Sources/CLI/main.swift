import Foundation
import TaskManagerCore

// Developer probe: parses a powermetrics plist stream from a file or stdin and prints a compact summary.
// Usage: tmprobe <file> [--json]   |   powermetrics ... | tmprobe

var arguments = Array(CommandLine.arguments.dropFirst())
let jsonOutput = arguments.contains("--json")
arguments.removeAll { $0 == "--json" }

let input: FileHandle
if let path = arguments.first {
    guard let handle = FileHandle(forReadingAtPath: path) else {
        FileHandle.standardError.write(Data("tmprobe: cannot open \(path)\n".utf8))
        exit(2)
    }
    input = handle
} else {
    input = FileHandle.standardInput
}

var framer = PlistStreamFramer()
var count = 0
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
encoder.dateEncodingStrategy = .iso8601

func emit(_ document: Data) {
    do {
        let sample = try PowerSampleParser.parse(document)
        count += 1
        if jsonOutput {
            let data = try encoder.encode(sample)
            print(String(decoding: data, as: UTF8.self))
        } else {
            printSummary(sample, index: count)
        }
    } catch {
        FileHandle.standardError.write(Data("tmprobe: sample \(count + 1) failed: \(error)\n".utf8))
    }
}

func printSummary(_ s: PowerSample, index: Int) {
    func f(_ v: Double?, _ digits: Int = 2) -> String {
        guard let v else { return "—" }
        return String(format: "%.\(digits)f", v)
    }
    let cpu = s.clusters.flatMap(\.cores)
    let avgMHz = s.averageCPUFrequencyMHz ?? 0
    var line = "#\(index) Δ\(f(s.elapsed))s  CPU \(f(s.cpuPower))W (avg \(Int(avgMHz)) MHz)  GPU \(f(s.gpuPower))W  ANE \(f(s.anePower))W  合计 \(f(s.combinedPower))W"
    if let usage = s.cpuUsage { line += "  占用 \(Int(usage * 100))%" }
    if let g = s.gpu { line += "  GPU活跃 \(Int(g.activeRatio * 100))% @ \(Int(g.frequencyMHz)) MHz" }
    print(line)
    for cluster in s.clusters {
        print("   \(cluster.name): \(cluster.cores.count) 核, 占用 \(Int(cluster.usage * 100))%, 均频 \(Int(cluster.frequencyMHz)) MHz, 频率档 \(cluster.minFrequencyMHz)–\(cluster.maxFrequencyMHz)")
    }
    if let d = s.disk {
        print("   磁盘 读 \(String(format: "%.1f", d.readBytesPerSecond / 1_048_576)) MiB/s 写 \(String(format: "%.1f", d.writeBytesPerSecond / 1_048_576)) MiB/s")
    }
    if let n = s.network {
        print("   网络 ↓ \(String(format: "%.1f", n.bytesInPerSecond / 1024)) KiB/s ↑ \(String(format: "%.1f", n.bytesOutPerSecond / 1024)) KiB/s")
    }
    if let b = s.battery { print("   电池 \(f(b.percentCharge, 0))%") }
    if let t = s.thermal { print("   热压力 \(t.rawValue)") }
    if cpu.isEmpty { print("   (无 CPU 数据)") }
}

if arguments.isEmpty {
    while true {
        let chunk = input.availableData
        if chunk.isEmpty { break }
        for doc in framer.append(chunk) { emit(doc) }
    }
    if let tail = framer.finish() { emit(tail) }
} else {
    let data = input.readDataToEndOfFile()
    for doc in framer.append(data) { emit(doc) }
    if let tail = framer.finish() { emit(tail) }
}

if count == 0 {
    FileHandle.standardError.write(Data("tmprobe: no samples parsed\n".utf8))
    exit(1)
}
