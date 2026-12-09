import Foundation

struct BatchInput {
    var files: [URL] = []
    var warnings: [String] = []

    init(_ selections: [URL]) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        var found = Set<URL>()
        var issues = [String]()
        func collect(_ url: URL) throws {
            guard url.pathExtension.lowercased() == "pxb",
                  try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return }
            found.insert(url.resolvingSymlinksInPath().standardizedFileURL)
        }
        for selection in selections {
            let url = selection.resolvingSymlinksInPath().standardizedFileURL
            do {
                if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                    guard let scan = fm.enumerator(at: url, includingPropertiesForKeys: keys,
                        options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { path,error in
                            issues.append("\(path.path): \(error.localizedDescription)"); return true
                        }) else { throw SlideError("无法读取文件夹。") }
                    for case let child as URL in scan {
                        do {
                            if try child.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
                                scan.skipDescendants(); continue
                            }
                            try collect(child)
                        } catch { issues.append("\(child.path): \(error.localizedDescription)") }
                    }
                } else {
                    try collect(url)
                }
            } catch { issues.append("\(url.path): \(error.localizedDescription)") }
        }
        files = found.sorted { $0.path < $1.path }
        warnings = issues
    }
}

func convertBatchItem(_ source: URL, into folder: URL, job: Progress,
                      update: (Double) -> Void) throws -> [URL] {
    let fm = FileManager.default
    let slide = try Slide(source)
    let planes = Set(slide.levels.map { $0.z }).sorted()
    let base = source.deletingPathExtension().lastPathComponent
    var number = 1
    func destinations() -> [URL] {
        let prefix = number == 1 ? base : "\(base)_\(number)"
        return planes.map { z in
            let suffix = planes.count == 1 ? "" : "_z\(z)"
            return folder.appendingPathComponent("\(prefix)\(suffix).tiff")
        }
    }
    var targets = destinations()
    while targets.contains(where: { fm.fileExists(atPath: $0.path) }) {
        number += 1; targets = destinations()
    }
    let staging = folder.appendingPathComponent(".pxb-batch-\(UUID().uuidString)")
    try fm.createDirectory(at: staging, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: staging) }
    var published = [URL]()
    do {
        for (i,z) in planes.enumerated() {
            if job.isCancelled { throw SlideError("已取消。") }
            let temp = staging.appendingPathComponent(String(i))
            try exportTIFF(slide, z: z, to: temp, progress: job) { fraction in
                update((Double(i) + fraction) / Double(planes.count))
            }
        }
        if job.isCancelled { throw SlideError("已取消。") }
        for (i, target) in targets.enumerated() {
            try fm.moveItem(at: staging.appendingPathComponent(String(i)), to: target)
            published.append(target)
        }
        return published
    } catch {
        for url in published { try? fm.removeItem(at: url) }
        throw error
    }
}
