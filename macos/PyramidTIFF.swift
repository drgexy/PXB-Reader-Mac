import Foundation

private extension Data {
    mutating func put<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}

private struct Tag {
    let id: UInt16, type: UInt16, count: UInt64, value: UInt64
    init(_ id: UInt16, _ type: UInt16, _ count: UInt64, _ value: UInt64) {
        self.id = id; self.type = type; self.count = count; self.value = value
    }
}

private func arrayTag(_ file: FileHandle, _ id: UInt16, _ values: [UInt64]) throws -> Tag {
    if values.count == 1 { return Tag(id, 16, 1, values[0]) }
    let offset = try align(file)
    var bytes = Data(capacity: values.count * 8)
    for value in values { bytes.put(value) }
    try file.write(contentsOf: bytes)
    return Tag(id, 16, UInt64(values.count), offset)
}

private func align(_ file: FileHandle) throws -> UInt64 {
    let offset = try file.offset(), padding = (8 - offset % 8) % 8
    if padding > 0 { try file.write(contentsOf: Data(count: Int(padding))) }
    return offset + padding
}

private func resolution(_ pixelsPerCM: Double) throws -> UInt64 {
    guard pixelsPerCM.isFinite, pixelsPerCM > 0, pixelsPerCM < Double(UInt32.max) else {
        throw SlideError("像素间距超出 TIFF 可表示范围。")
    }
    let denominator = min(1000000, floor(Double(UInt32.max) / pixelsPerCM))
    return UInt64((pixelsPerCM * denominator).rounded()) | (UInt64(denominator) << 32)
}

// Each page stores independent JPEG streams. Only their TIFF directory and tile map are new.
func exportTIFF(_ slide: Slide, z: Int, to destination: URL, replace: Bool = false,
                progress: Progress = Progress(totalUnitCount: 0),
                update: (Double) -> Void = { _ in }) throws {
    let levels = slide.levels.filter { $0.z == z }
    guard !levels.isEmpty else { throw SlideError("找不到所选焦平面。") }
    let fm = FileManager.default
    guard destination.resolvingSymlinksInPath().standardizedFileURL != slide.url.resolvingSymlinksInPath().standardizedFileURL
    else { throw SlideError("输出路径与原文件相同。") }
    let staged = destination.deletingLastPathComponent().appendingPathComponent(".pxb-\(UUID().uuidString).tmp")
    guard fm.createFile(atPath: staged.path, contents: nil) else { throw SlideError("无法创建输出文件。") }
    defer { try? fm.removeItem(at: staged) }
    let file = try FileHandle(forWritingTo: staged)
    defer { try? file.close() }
    var header = Data([0x49,0x49,43,0,8,0,0,0])
    header.put(UInt64(0))
    try file.write(contentsOf: header)
    var link = UInt64(8), done = 0
    let total = levels.reduce(0.0) { $0 + Double($1.cols) * Double($1.rows) }
    for (index, level) in levels.enumerated() {
        let sample = try JPEGHeader(slide.tile(x: 0, y: 0, z: z, scale: level.scale))
        guard sample.width % 16 == 0, sample.height % 16 == 0 else {
            throw SlideError("TIFF 要求瓦片宽高均为 16 的倍数。")
        }
        var offsets = [UInt64](), lengths = [UInt64]()
        for y in 0..<level.rows {
            for x in 0..<level.cols {
                if progress.isCancelled { throw SlideError("已取消导出。") }
                let bytes = try slide.tile(x: x, y: y, z: z, scale: level.scale)
                guard try JPEGHeader(bytes) == sample else { throw SlideError("同层图块的尺寸或颜色采样不一致。") }
                offsets.append(try file.offset()); lengths.append(UInt64(bytes.count))
                try file.write(contentsOf: bytes)
                done += 1
                if done % 256 == 0 { update(Double(done) / total) }
            }
        }
        var tags = [
            Tag(254,4,1,index == 0 ? 0 : 1), Tag(256,4,1,UInt64(level.width)), Tag(257,4,1,UInt64(level.height)),
            Tag(258,3,3,8 | (8 << 16) | (8 << 32)), Tag(259,3,1,7), Tag(262,3,1,6),
            Tag(277,3,1,3), Tag(284,3,1,1), Tag(322,4,1,UInt64(sample.width)), Tag(323,4,1,UInt64(sample.height)),
            try arrayTag(file, 324, offsets), try arrayTag(file, 325, lengths),
            Tag(530,3,2,UInt64(sample.horizontal) | (UInt64(sample.vertical) << 16))
        ]
        if slide.mpp > 0 {
            let r = try resolution(10000 / (slide.mpp * level.step))
            tags += [Tag(282,5,1,r), Tag(283,5,1,r), Tag(296,3,1,3)]
        }
        let ifd = try align(file)
        var directory = Data()
        directory.put(UInt64(tags.count))
        for tag in tags.sorted(by: { $0.id < $1.id }) {
            directory.put(tag.id); directory.put(tag.type); directory.put(tag.count); directory.put(tag.value)
        }
        let next = ifd + UInt64(directory.count)
        directory.put(UInt64(0))
        try file.write(contentsOf: directory)
        try file.seek(toOffset: link)
        var pointer = Data(); pointer.put(ifd)
        try file.write(contentsOf: pointer)
        try file.seekToEnd()
        link = next
    }
    try file.synchronize()
    if progress.isCancelled { throw SlideError("已取消导出。") }
    if replace && fm.fileExists(atPath: destination.path) {
        _ = try fm.replaceItemAt(destination, withItemAt: staged)
    } else {
        try fm.moveItem(at: staged, to: destination)
    }
    update(1)
}
