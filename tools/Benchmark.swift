import CoreML
import Foundation

func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
let args = CommandLine.arguments
let modes: [String: MLComputeUnits] = ["cpu": .cpuOnly, "gpu": .cpuAndGPU,
                                      "ane": .cpuAndNeuralEngine, "all": .all]
guard args.count == 4, let units = modes[args[2]], let count = Int(args[3]), count > 0 else {
    fatalError("Usage: benchmark DIRECTORY cpu|gpu|ane|all ITERATIONS")
}
let dir = URL(fileURLWithPath: args[1])
let config = MLModelConfiguration()
config.computeUnits = units
let start = now()
let url = try MLModel.compileModel(at: dir.appendingPathComponent("STTNAuto.mlpackage"))
defer { try? FileManager.default.removeItem(at: url) }
let loaded = now()
let model = try MLModel(contentsOf: url, configuration: config)
print(args[2], "compile_ms", loaded-start, "load_ms", now()-loaded)
let shape = model.modelDescription.inputDescriptionsByName["frames"]!.multiArrayConstraint!.shape
let input = try MLMultiArray(shape: shape, dataType: .float16)
let data = try Data(contentsOf: dir.appendingPathComponent("input.f32"))
precondition(data.count == input.count * 4)
data.withUnsafeBytes { raw in
    input.withUnsafeMutableBytes { bytes, _ in
        let dst = bytes.bindMemory(to: Float16.self)
        for (i, x) in raw.bindMemory(to: Float.self).enumerated() { dst[i] = Float16(x) }
    }
}
let features = try MLDictionaryFeatureProvider(dictionary: ["frames": input])
func predict() throws -> MLMultiArray {
    try autoreleasepool { try model.prediction(from: features).featureValue(for: "restored")!.multiArrayValue! }
}
let first = now()
let result = try predict()
print("first_ms", now()-first, "shape", result.shape)
let ref = try Data(contentsOf: dir.appendingPathComponent("reference.f32"))
precondition(result.count * 4 == ref.count && result.dataType == .float16)
var mae = 0.0, peak = 0.0
ref.withUnsafeBytes { bytes in
    for (i, target) in bytes.bindMemory(to: Float.self).enumerated() {
        let delta = abs(result[i].doubleValue - Double(target)) * 127.5
        precondition(delta.isFinite)
        mae += delta
        peak = max(delta, peak)
    }
}
print("MAE_255", mae/Double(result.count), "max_255", peak)
_ = try predict()
var times = [Double]()
for _ in 0..<count {
    let t = now()
    _ = try predict()
    times.append(now()-t)
}
print("ms", times)
times.sort()
print("median", (times[(count-1)/2]+times[count/2])/2, "p95", times[Int(ceil(Double(count)*0.95))-1])
let plan = try await MLComputePlan.load(contentsOf: url, configuration: config)
if case .program(let program) = plan.modelStructure, let main = program.functions["main"] {
    var counts = [String: Int]()
    for op in main.block.operations {
        if let device = plan.deviceUsage(for: op)?.preferred {
            counts["\(device) \(op.operatorName)", default: 0] += 1
        }
    }
    for key in counts.keys.sorted() { print("plan", key, counts[key]!) }
}
