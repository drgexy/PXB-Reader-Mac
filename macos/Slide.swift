import AppKit
import ImageIO
import SQLite3

struct SlideError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Level {
    let z: Int, scale: Double, step: Double, width: Int, height: Int, tw: Int, th: Int
    var cols: Int { (width - 1) / tw + 1 }
    var rows: Int { (height - 1) / th + 1 }
}

final class Slide {
    let url: URL
    private var db: OpaquePointer?
    private var fetch: OpaquePointer?
    var width = 0, height = 0, mpp = 0.0
    var levels = [Level]()

    init(_ url: URL) throws {
        self.url = url
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw SlideError("无法只读打开文件。")
        }
        guard sqlite3_exec(db, "BEGIN", nil, nil, nil) == SQLITE_OK else { throw dbError() }
        let meta = try prepare("SELECT BigImageWidth,BigImageHeight,MPP FROM st_baseinfo")
        defer { sqlite3_finalize(meta) }
        guard sqlite3_step(meta) == SQLITE_ROW else { throw SlideError("缺少切片元数据。") }
        width = Int(sqlite3_column_int64(meta, 0))
        height = Int(sqlite3_column_int64(meta, 1))
        mpp = sqlite3_column_double(meta, 2)
        guard width > 0, height > 0, width <= Int(Int32.max), height <= Int(Int32.max),
              sqlite3_step(meta) == SQLITE_DONE else { throw SlideError("切片尺寸或元数据异常。") }
        fetch = try prepare("SELECT Title FROM ST_TITLE WHERE xPos=? AND yPos=? AND zPos=? AND Scale=?")
        let list = try prepare("SELECT DISTINCT zPos,Scale FROM ST_TITLE ORDER BY Scale DESC,zPos")
        defer { sqlite3_finalize(list) }
        var status = sqlite3_step(list)
        var top = 0.0
        while status == SQLITE_ROW {
            let z = Int(sqlite3_column_int64(list, 0)), scale = sqlite3_column_double(list, 1)
            if levels.isEmpty { top = scale }
            guard scale.isFinite && scale > 0 else { throw SlideError("无效的分辨率层级。") }
            let step = top / scale
            let first = try tile(x: 0, y: 0, z: z, scale: scale)
            let header = try JPEGHeader(first)
            guard step.isFinite else { throw SlideError("无效的缩放比例。") }
            levels.append(Level(z: z, scale: scale, step: step,
                                width: max(1, Int(ceil(Double(width) / step))),
                                height: max(1, Int(ceil(Double(height) / step))),
                                tw: header.width, th: header.height))
            status = sqlite3_step(list)
        }
        guard status == SQLITE_DONE, !levels.isEmpty else { throw SlideError("未读取到完整的图像层级。") }
    }

    deinit { sqlite3_finalize(fetch); sqlite3_close_v2(db) }
    private func dbError() -> SlideError { SlideError(String(cString: sqlite3_errmsg(db))) }
    private func prepare(_ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw dbError() }
        return stmt
    }

    func tile(x: Int, y: Int, z: Int, scale: Double) throws -> Data {
        defer { sqlite3_reset(fetch) }
        sqlite3_bind_int64(fetch, 1, Int64(x)); sqlite3_bind_int64(fetch, 2, Int64(y))
        sqlite3_bind_int64(fetch, 3, Int64(z)); sqlite3_bind_double(fetch, 4, scale)
        guard sqlite3_step(fetch) == SQLITE_ROW, let ptr = sqlite3_column_blob(fetch, 0) else {
            throw SlideError("无法读取图块 (\(x), \(y))，Scale=\(scale)，Z=\(z)。")
        }
        let data = Data(bytes: ptr, count: Int(sqlite3_column_bytes(fetch, 0)))
        guard sqlite3_step(fetch) == SQLITE_DONE else { throw SlideError("图块坐标重复或数据库读取失败。") }
        return data
    }

    func image(_ level: Level, x: Int, y: Int) throws -> NSImage {
        let bytes = try tile(x: x, y: y, z: level.z, scale: level.scale)
        guard let src = CGImageSourceCreateWithData(bytes as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil),
              cg.width == level.tw, cg.height == level.th else { throw SlideError("JPEG 图块解码失败。") }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

// Read the JPEG frame header to preserve the original chroma subsampling in TIFF.
struct JPEGHeader: Equatable {
    let width: Int, height: Int, horizontal: Int, vertical: Int
    init(_ data: Data) throws {
        let invalid = SlideError("仅支持完整的 8 位三分量 YCbCr JPEG 图块。")
        guard data.count > 4, data[0] == 255, data[1] == 216,
              data.suffix(2).elementsEqual([255,217]) else { throw invalid }
        var i = 2
        while i + 4 < data.count && data[i] == 255 {
            while i < data.count && data[i] == 255 { i += 1 }
            guard i + 2 < data.count else { throw invalid }
            let marker = data[i]
            i += 1
            let len = Int(data[i]) * 256 + Int(data[i+1])
            guard len >= 2, len <= data.count - i else { throw invalid }
            if [0xc0,0xc1,0xc2].contains(marker) {
                guard len == 17, data[i+2] == 8, data[i+7] == 3, data[i+8] == 1,
                      data[i+11] == 2, data[i+14] == 3, data[i+12] == 0x11,
                      data[i+15] == 0x11 else { throw invalid }
                height = Int(data[i+3]) * 256 + Int(data[i+4])
                width = Int(data[i+5]) * 256 + Int(data[i+6])
                horizontal = Int(data[i+9] >> 4); vertical = Int(data[i+9] & 15)
                guard width > 0, height > 0, [1,2,4].contains(horizontal),
                      [1,2,4].contains(vertical) else { throw invalid }
                return
            }
            if marker == 0xda { throw invalid }
            i += len
        }
        throw invalid
    }
}
