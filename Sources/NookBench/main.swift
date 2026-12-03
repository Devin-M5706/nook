import Foundation
import NookCore

// nook-bench: deterministic performance and accuracy numbers for CI. Prints one flat
// JSON object of metric -> number. Synthetic inputs only: no personal data, and the
// same inputs on every run, so a change in a number is a change in the code (or noise
// on the runner, for the timing ones).

var metrics: [String: Double] = [:]

// MARK: - Claude usage scan

struct LCG {
    var seed: UInt64
    mutating func next() -> Double {   // 0..<1
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 11) / Double(1 << 53)
    }
}

func writeTranscripts(to root: URL, files: Int, linesPerFile: Int) throws {
    var rng = LCG(seed: 7)
    let filler = String(repeating: "lorem ipsum dolor sit amet ", count: 40)   // ~1 KB per message
    let start = Date().addingTimeInterval(-20 * 3600)
    let fmt = ISO8601DateFormatter()
    fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    for f in 0..<files {
        let dir = root.appendingPathComponent("-bench-project-\(f % 4)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var out = ""
        for i in 0..<linesPerFile {
            let ts = fmt.string(from: start.addingTimeInterval(Double(f * linesPerFile + i) * 2))
            if i % 2 == 0 {
                out += #"{"type":"user","timestamp":"\#(ts)","sessionId":"s\#(f)","message":{"role":"user","content":"\#(filler)"}}"# + "\n"
            } else {
                let model = rng.next() < 0.7 ? "claude-opus-5-5" : "claude-sonnet-5-5"
                let input = Int(rng.next() * 4000), output = Int(rng.next() * 2000)
                out += #"{"type":"assistant","timestamp":"\#(ts)","sessionId":"s\#(f)","requestId":"r\#(f)-\#(i)","message":{"id":"m\#(f)-\#(i)","model":"\#(model)","role":"assistant","content":[{"type":"text","text":"\#(filler)"}],"usage":{"input_tokens":\#(input),"output_tokens":\#(output),"cache_creation_input_tokens":0,"cache_read_input_tokens":\#(input * 3)}}}"# + "\n"
            }
        }
        try out.write(to: dir.appendingPathComponent("bench-\(f).jsonl"), atomically: false, encoding: .utf8)
    }
}

let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("nook-bench-\(getpid())", isDirectory: true)
defer { try? FileManager.default.removeItem(at: tmp) }
try writeTranscripts(to: tmp, files: 24, linesPerFile: 1200)   // ~30 MB

var coldBest = Double.infinity
var cold: Benchmarks.ScanResult?
for _ in 0..<3 {
    let r = Benchmarks.UsageScan(projects: tmp).scan()
    if r.seconds < coldBest { coldBest = r.seconds; cold = r }
}
metrics["claude_scan.cold_ms"] = coldBest * 1000
metrics["claude_scan.mb_per_s"] = Double(cold!.bytes) / 1_048_576 / max(coldBest, 1e-9)
metrics["claude_scan.entries"] = Double(cold!.entries)

// Incremental: append 50 lines to one file, rescan.
let scan = Benchmarks.UsageScan(projects: tmp)
_ = scan.scan()
let target = tmp.appendingPathComponent("-bench-project-0/bench-0.jsonl")
let handle = try FileHandle(forWritingTo: target)
handle.seekToEndOfFile()
let ts = ISO8601DateFormatter().string(from: Date())
for i in 0..<50 {
    let line = #"{"type":"assistant","timestamp":"\#(ts)","requestId":"rx\#(i)","message":{"id":"mx\#(i)","model":"claude-opus-5-5","usage":{"input_tokens":1,"output_tokens":1}}}"# + "\n"
    handle.write(line.data(using: .utf8)!)
}
try handle.close()
metrics["claude_scan.incremental_ms"] = scan.scan().seconds * 1000

// MARK: - Knock detection

/// A level laptop with sensor noise plus damped knocks at the given times.
func stream(seconds: Double, knocks: [(t: Double, peak: Double, ring: Double)], noise: Double = 0.0015,
            seed: UInt64) -> [AccelerationSample] {
    var rng = LCG(seed: seed)
    func n() -> Double { (rng.next() * 2 - 1) * noise }
    var out: [AccelerationSample] = []
    let rate = 200.0
    for i in 0..<Int(seconds * rate) {
        let t = Double(i) / rate
        var x = n(), y = n()
        for k in knocks where t >= k.t && t < k.t + k.ring * 3 {
            let dt = t - k.t
            let v = k.peak * exp(-dt / (k.ring / 2.5)) * cos(2 * .pi * 60 * dt)
            x += v; y += 0.5 * v
        }
        out.append(AccelerationSample(time: t, x: x, y: y, z: -1 + n()))
    }
    return out
}

func count(_ samples: [AccelerationSample], _ c: DoubleTapRecognizer.Configuration = .init()) -> Int {
    var r = DoubleTapRecognizer(configuration: c)
    return samples.reduce(0) { $0 + (r.process($1) ? 1 : 0) }
}

// 40 double knocks with varied strength, ring and spacing, 3 s apart.
var rng = LCG(seed: 11)
var pairs: [(Double, Double, Double)] = []
for p in 0..<40 {
    let t = 1.0 + Double(p) * 3
    let peak = 0.05 + rng.next() * 0.15, ring = 0.05 + rng.next() * 0.15, gap = 0.15 + rng.next() * 0.2
    pairs.append((t, peak, ring)); pairs.append((t + gap, peak * (0.8 + rng.next() * 0.4), ring))
}
let detected = count(stream(seconds: 122, knocks: pairs, seed: 1))
metrics["knock.detect_rate"] = Double(detected) / 40

// Typing: 60 s of keystrokes every 90-250 ms; every recognised double is a false positive.
var keys: [(Double, Double, Double)] = []
var t = 0.5
while t < 60 { keys.append((t, 0.01 + rng.next() * 0.05, 0.03)); t += 0.09 + rng.next() * 0.16 }
// Typing keystrokes here are as hard as real knocks, so the recogniser alone can be
// fooled; the app then drops any double tap within inputSuppression of a key press.
let typing = stream(seconds: 61, knocks: keys, seed: 2)
var typingRecognizer = DoubleTapRecognizer()
let typingFires = typing.filter { typingRecognizer.process($0) }.map(\.time)
metrics["knock.false_positives_typing_per_min"] = Double(typingFires.count)
let keyTimes = keys.map(\.0)
metrics["knock.false_positives_typing_app_per_min"] = Double(typingFires.filter { fire in
    !keyTimes.contains { $0 <= fire && fire - $0 < DoubleTapRecognizer.inputSuppression }
}.count)

// Single and triple knocks: neither is a double tap.
let singles = (0..<20).map { (1.0 + Double($0) * 3, 0.1, 0.1) }
let triples = (0..<20).flatMap { i -> [(Double, Double, Double)] in
    let s = 1.0 + Double(i) * 3; return [(s, 0.1, 0.08), (s + 0.25, 0.1, 0.08), (s + 0.5, 0.1, 0.08)]
}
metrics["knock.false_positives_single"] = Double(count(stream(seconds: 62, knocks: singles, seed: 3)))
metrics["knock.false_positives_triple"] = Double(count(stream(seconds: 62, knocks: triples, seed: 4)))

// Recogniser throughput (samples per second of CPU), so a slower filter shows up.
let long = stream(seconds: 300, knocks: [], seed: 5)
let t0 = DispatchTime.now()
_ = count(long)
let secs = Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e9
metrics["knock.recognizer_msamples_per_s"] = Double(long.count) / secs / 1e6

let json = try JSONSerialization.data(withJSONObject: metrics, options: [.sortedKeys, .prettyPrinted])
print(String(data: json, encoding: .utf8)!)
