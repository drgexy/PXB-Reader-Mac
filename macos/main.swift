import AppKit
import UniformTypeIdentifiers

final class App: NSObject, NSApplicationDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 1120,height: 750),
                          styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
    let canvas = SlideView(), status = NSTextField(labelWithString: "")
    let planes = NSPopUpButton(), outputs = NSPopUpButton(frame: .zero, pullsDown: true)
    var slideControls = [NSControl]()
    lazy var batchWindow = BatchWindow()
    var exporting: Progress?
    let progress = NSProgressIndicator(), cancel = NSButton()

    func button(_ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        return b
    }
    func applicationWillFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 PXB Reader", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 PXB Reader", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        menu.addItem(appItem); appItem.submenu = appMenu
        let file = NSMenu(title: "文件")
        file.addItem(withTitle: "打开切片…", action: #selector(choose), keyEquivalent: "o").target = self
        file.addItem(withTitle: "批量转换…", action: #selector(showBatch), keyEquivalent: "b").target = self
        menu.addItem(withTitle: "文件", action: nil, keyEquivalent: "").submenu = file
        let viewMenu = NSMenu(title: "视图")
        for (name,key,action) in [("适合窗口","0",#selector(fit)),("原始像素","1",#selector(actual)),
                                  ("放大","+",#selector(plus)),("缩小","-",#selector(minus))] {
            viewMenu.addItem(withTitle: name, action: action, keyEquivalent: key).target = self
        }
        menu.addItem(withTitle: "视图", action: nil, keyEquivalent: "").submenu = viewMenu
        let help = NSMenu(title: "帮助")
        help.addItem(withTitle: "PXB Reader 使用说明", action: #selector(showGuide), keyEquivalent: "?").target = self
        menu.addItem(withTitle: "帮助", action: nil, keyEquivalent: "").submenu = help
        NSApp.mainMenu = menu

        window.title = "PXB Reader"; window.minSize = NSSize(width: 770,height: 400)
        let open = button("打开切片…", #selector(choose))
        let fitButton = button("适合窗口", #selector(fit)), actualButton = button("原始像素", #selector(actual))
        let small = button("−", #selector(minus)), big = button("＋", #selector(plus))
        small.toolTip = "缩小"; big.toolTip = "放大"
        outputs.addItems(withTitles: ["导出", "整张切片 · 原分辨率 TIFF…", "当前视野 · PNG…", "当前视野 · JPEG…"])
        for (i,sel) in [(1,#selector(tiff)),(2,#selector(png)),(3,#selector(jpg))] {
            outputs.item(at: i)?.target = self; outputs.item(at: i)?.action = sel
        }
        planes.target = self; planes.action = #selector(planeChanged); planes.isHidden = true
        slideControls = [fitButton,actualButton,small,big,outputs]
        slideControls.forEach { $0.isEnabled = false }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let bar = NSStackView(views: [open,button("批量转换…", #selector(showBatch)),fitButton,actualButton,small,big,planes,spacer,outputs])
        bar.spacing = 8
        status.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        status.lineBreakMode = .byTruncatingMiddle
        status.stringValue = "滚动或捏合缩放，拖动平移"
        progress.isIndeterminate = false; progress.maxValue = 1; progress.isHidden = true
        cancel.title = "取消导出"; cancel.target = self; cancel.action = #selector(stop); cancel.isHidden = true
        let credit = NSTextField(labelWithString: "made by DrGe")
        credit.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        credit.textColor = .secondaryLabelColor
        let footer = NSStackView(views: [status, progress, cancel, credit])
        progress.widthAnchor.constraint(equalToConstant: 130).isActive = true
        let root = NSView()
        for v in [bar,canvas,footer] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo:root.topAnchor, constant:10), bar.leadingAnchor.constraint(equalTo:root.leadingAnchor,constant:12),
            bar.trailingAnchor.constraint(equalTo:root.trailingAnchor,constant:-12),
            canvas.topAnchor.constraint(equalTo:bar.bottomAnchor,constant:9), canvas.leadingAnchor.constraint(equalTo:root.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo:root.trailingAnchor), canvas.bottomAnchor.constraint(equalTo:footer.topAnchor,constant:-7),
            footer.bottomAnchor.constraint(equalTo:root.bottomAnchor,constant:-7), footer.leadingAnchor.constraint(equalTo:root.leadingAnchor,constant:12),
            footer.trailingAnchor.constraint(equalTo:root.trailingAnchor,constant:-12)
        ])
        window.contentView = root; window.center(); window.makeKeyAndOrderFront(nil)
        canvas.dropped = { [weak self] in self?.route($0) }; canvas.setupDrop()
        canvas.changed = { [weak self] in self?.refresh() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        if let path = CommandLine.arguments.dropFirst().first, path.lowercased().hasSuffix(".pxb") {
            load(URL(fileURLWithPath: path))
        }
    }
    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        route(filenames.map { URL(fileURLWithPath:$0) })
        sender.reply(toOpenOrPrint: .success)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard exporting != nil || batchWindow.job != nil else { return .terminateNow }
        let alert = NSAlert(); alert.messageText = "正在导出切片"; alert.informativeText = "可以等待导出完成，或取消后再退出。"
        alert.addButton(withTitle: "继续导出"); alert.addButton(withTitle: "取消导出")
        if alert.runModal() == .alertSecondButtonReturn { stop(); batchWindow.stop() }
        window.makeKeyAndOrderFront(nil)
        return .terminateCancel
    }
    func alert(_ error: Error) { NSAlert(error: error).runModal() }
    @objc func choose() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [UTType(filenameExtension: "pxb") ?? .data]; panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { load(url) }
    }
    @objc func showGuide() {
        guard let url = Bundle.main.url(forResource: "使用说明", withExtension: "txt") else {
            alert(SlideError("无法找到使用说明。")); return
        }
        do {
            let guide = NSAlert()
            guide.messageText = "PXB Reader 使用说明"
            let text = try String(contentsOf: url, encoding: .utf8)
            guide.informativeText = text.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
            guide.addButton(withTitle: "关闭")
            guide.runModal()
        } catch { alert(error) }
    }
    @objc func showBatch() { batchWindow.show() }
    func route(_ urls:[URL]) {
        if urls.count == 1, let url = urls.first, url.pathExtension.lowercased() == "pxb", !url.hasDirectoryPath { load(url) }
        else if !urls.isEmpty { showBatch(); batchWindow.add(urls) }
    }
    func load(_ url: URL) {
        do {
            let slide = try Slide(url)
            let values = Set(slide.levels.map { $0.z }).sorted()
            planes.removeAllItems()
            for z in values { planes.addItem(withTitle: "Z = \(z)"); planes.lastItem?.tag = z }
            planes.isHidden = values.count < 2
            window.title = "\(url.lastPathComponent) — PXB Reader"
            window.representedURL = url
            window.contentView?.layoutSubtreeIfNeeded()
            canvas.load(slide, z: planes.selectedTag())
            slideControls.forEach { $0.isEnabled = true }; outputs.isEnabled = exporting == nil
        } catch { alert(error) }
    }
    @objc func fit() { canvas.fit() }
    @objc func actual() { canvas.magnify(by: 1/(canvas.screenScale*canvas.zoom)) }
    @objc func plus() { canvas.magnify(by: 2) }
    @objc func minus() { canvas.magnify(by: 0.5) }
    @objc func planeChanged() {
        if let s = canvas.slide { canvas.load(s, z: planes.selectedTag()) }
    }
    func refresh() {
        guard let s = canvas.slide else { return }
        if let error = canvas.drawError { status.stringValue = error; return }
        let calibration = s.mpp > 0 ? String(format: "    %.4g µm/px", s.mpp) : ""
        status.stringValue = "\(s.width) × \(s.height) px\(calibration)    " +
            String(format:"%.1f%%", canvas.zoom * canvas.screenScale * 100)
    }
    func target(_ ext: String, _ suffix: String) -> URL? {
        guard let s = canvas.slide else { return nil }
        let panel = NSSavePanel(); panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]; panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(s.url.deletingPathExtension().lastPathComponent)_\(suffix).\(ext)"
        return panel.runModal() == .OK ? panel.url : nil
    }
    @objc func png() { snapshot(jpeg:false) }
    @objc func jpg() { snapshot(jpeg:true) }
    func snapshot(jpeg: Bool) {
        guard let url = target(jpeg ? "jpg" : "png", "view") else { return }
        do { try canvas.snapshot(jpeg: jpeg).write(to: url, options: .atomic) } catch { alert(error) }
    }
    @objc func stop() { exporting?.cancel() }
    @objc func tiff() {
        guard exporting == nil, let source = canvas.slide?.url, let dest = target("tiff","full") else { return }
        let z = canvas.plane, job = Progress(totalUnitCount: 0)
        let replace = FileManager.default.fileExists(atPath: dest.path)
        exporting = job; progress.doubleValue = 0; progress.isHidden = false
        cancel.isHidden = false; outputs.isEnabled = false
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result {
                try exportTIFF(Slide(source), z: z, to: dest, replace: replace, progress: job) { value in
                    DispatchQueue.main.async { self.progress.doubleValue = value }
                }
            }
            DispatchQueue.main.async {
                self.exporting = nil; self.cancel.isHidden = true; self.progress.isHidden = true; self.outputs.isEnabled = true
                switch result {
                case .failure(let error): if !job.isCancelled { self.alert(error) }
                case .success: NSWorkspace.shared.activateFileViewerSelecting([dest])
                }
            }
        }
    }
}

let application = NSApplication.shared
application.setActivationPolicy(.regular)
let delegate = App()
application.delegate = delegate
application.run()
