import AppKit

final class SlideView: FileDropView {
    override var isFlipped: Bool { true }
    var slide: Slide?
    var plane = 0
    private(set) var zoom = 1.0
    private var origin = CGPoint.zero
    private var lastMouse: CGPoint?
    private let cache = NSCache<NSString, NSImage>()
    var changed: (() -> Void)?
    var drawError: String?
    override var acceptsFirstResponder: Bool { true }
    var screenScale: Double { Double(window?.backingScaleFactor ?? 1) }
    func load(_ source: Slide, z: Int) {
        slide = source; plane = z
        cache.removeAllObjects(); cache.totalCostLimit = 96 * 1024 * 1024
        drawError = nil; fit()
    }
    func fit() {
        guard let s = slide, bounds.width > 0, bounds.height > 0 else { return }
        zoom = min(bounds.width / CGFloat(s.width), bounds.height / CGFloat(s.height))
        origin = CGPoint(x: (bounds.width - CGFloat(s.width) * zoom) / 2,
                         y: (bounds.height - CGFloat(s.height) * zoom) / 2)
        redraw()
    }
    func magnify(by factor: Double, at point: CGPoint? = nil) {
        guard let s = slide else { return }
        let p = point ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let minimum = min(bounds.width / CGFloat(s.width), bounds.height / CGFloat(s.height)) / 2
        let next = max(min(minimum, 1), min(16.0, zoom * factor))
        origin = CGPoint(x: p.x - (p.x - origin.x) * next / zoom,
                         y: p.y - (p.y - origin.y) * next / zoom)
        zoom = next; redraw()
    }
    private func redraw() {
        if let s = slide {
            let w = CGFloat(s.width) * zoom, h = CGFloat(s.height) * zoom
            origin.x = w <= bounds.width ? (bounds.width-w)/2 : max(bounds.width-w, min(0, origin.x))
            origin.y = h <= bounds.height ? (bounds.height-h)/2 : max(bounds.height-h, min(0, origin.y))
        }
        needsDisplay = true; changed?()
    }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); redraw() }
    override func mouseDown(with event: NSEvent) {
        lastMouse = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2 { magnify(by: 2, at: lastMouse) }
    }
    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let last = lastMouse { origin.x += p.x-last.x; origin.y += p.y-last.y; redraw() }
        lastMouse = p
    }
    override func mouseUp(with event: NSEvent) { lastMouse = nil }
    override func scrollWheel(with event: NSEvent) {
        let delta = Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.012 : 0.10)
        magnify(by: exp(max(-1, min(1, delta))), at: convert(event.locationInWindow, from: nil))
    }
    override func magnify(with event: NSEvent) {
        magnify(by: 1 + Double(event.magnification), at: convert(event.locationInWindow, from: nil))
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.13, alpha: 1).setFill(); dirtyRect.fill()
        guard let s = slide else {
            let message = "拖入 PXB 切片，或点击“打开切片”" as NSString
            let attr: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.lightGray, .font: NSFont.systemFont(ofSize: 18)]
            let size = message.size(withAttributes: attr)
            message.draw(at: CGPoint(x: bounds.midX-size.width/2,y: bounds.midY-size.height/2), withAttributes: attr)
            return
        }
        let levels = s.levels.filter { $0.z == plane }
        guard let selected = levels.last(where: { $0.step * zoom * screenScale <= 1 }) ?? levels.first else { return }
        let factor = selected.step * zoom
        let w = Double(selected.tw) * factor, h = Double(selected.th) * factor
        let slideRect = NSRect(x: origin.x, y: origin.y, width: Double(s.width)*zoom, height: Double(s.height)*zoom)
        let visible = dirtyRect.intersection(slideRect)
        guard !visible.isEmpty else { return }
        let left = max(0,Int(floor((visible.minX-origin.x)/w)))
        let right = min(selected.cols,Int(ceil((visible.maxX-origin.x)/w)))
        let top = max(0,Int(floor((visible.minY-origin.y)/h)))
        let bottom = min(selected.rows,Int(ceil((visible.maxY-origin.y)/h)))
        guard left < right, top < bottom else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        visible.clip()
        do {
            for y in top..<bottom {
                for x in left..<right {
                    let key = "\(plane)/\(selected.scale)/\(x)/\(y)" as NSString
                    let tile: NSImage
                    if let existing = cache.object(forKey: key) { tile = existing }
                    else {
                        tile = try s.image(selected, x: x, y: y)
                        cache.setObject(tile, forKey: key, cost: selected.tw*selected.th*4)
                    }
                    tile.draw(in: NSRect(x: origin.x+Double(x)*w, y: origin.y+Double(y)*h, width: w, height: h),
                              from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
        } catch {
            drawError = error.localizedDescription
            changed?()
        }
    }
    func snapshot(jpeg: Bool) throws -> Data {
        guard let rep = bitmapImageRepForCachingDisplay(in: bounds) else { throw SlideError("无法生成视野图像。") }
        cacheDisplay(in: bounds, to: rep)
        if let drawError { throw SlideError(drawError) }
        let options: [NSBitmapImageRep.PropertyKey: Any] = jpeg ? [.compressionFactor: 0.95] : [:]
        guard let data = rep.representation(using: jpeg ? .jpeg : .png, properties: options) else {
            throw SlideError("视野编码失败。")
        }
        return data
    }
}
