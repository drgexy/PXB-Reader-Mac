import Foundation

@main struct BatchCheck {
    static func main() throws {
        let fm = FileManager.default
        let demo = URL(fileURLWithPath: CommandLine.arguments[1])
        let root = demo.deletingLastPathComponent()
        let nested = root.appendingPathComponent("nested")
        let out = root.appendingPathComponent("batch")
        for dir in [nested,out] { try fm.createDirectory(at: dir, withIntermediateDirectories: false) }
        let copy = nested.appendingPathComponent("demo.PXB")
        try fm.copyItem(at: demo, to: copy)
        let inputs = BatchInput([root, demo, nested, copy])
        precondition(inputs.files.count == 2 && inputs.warnings.isEmpty)
        let job = Progress(totalUnitCount: 0)
        let first = try convertBatchItem(demo, into: out, job: job) { _ in }
        let second = try convertBatchItem(copy, into: out, job: job) { _ in }
        precondition(first.count == 2 && second.count == 2 && Set(first + second).count == 4)
        let cancelled = Progress(totalUnitCount: 0)
        do {
            _ = try convertBatchItem(copy, into: out, job: cancelled) { _ in cancelled.cancel() }
            fatalError("Conversion completed after cancellation")
        } catch {
            precondition(cancelled.isCancelled)
        }
        let outputs = try fm.contentsOfDirectory(atPath: out.path)
        precondition(outputs.count == 4 && outputs.allSatisfy { $0.hasSuffix(".tiff") })
        print("Batch discovery, deduplication, z-planes, collisions and cancellation verified.")
    }
}
