import AppKit
import UniformTypeIdentifiers

final class BatchWindow: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let window = NSWindow(contentRect: NSRect(x:0,y:0,width:810,height:475),
                          styleMask:[.titled,.closable,.resizable,.miniaturizable], backing:.buffered, defer:false)
    let table = NSTableView(), path = NSTextField(labelWithString:"请选择输出文件夹")
    let summary = NSTextField(labelWithString:"添加 PXB 文件或拖入文件夹，子文件夹也会被扫描。")
    let progress = NSProgressIndicator()
    private var rows = [URL](), notes = [URL:String](), outputs = [URL:[URL]]()
    private var scans = 0
    private(set) var job: Progress?
    private var destination: URL?
    private let start = NSButton(), cancel = NSButton(), clear = NSButton(), picker = NSButton()
    private let addFiles = NSButton(), addFolders = NSButton()

    override init() {
        super.init()
        window.title = "批量转换 · PXB → TIFF"; window.isReleasedWhenClosed = false
        window.minSize = NSSize(width:700,height:360); window.setContentSize(NSSize(width:810,height:475))
        func setup(_ b:NSButton, _ title:String, _ sel:Selector) {
            b.title = title; b.bezelStyle = .rounded; b.target = self; b.action = sel
        }
        setup(addFiles,"添加文件…",#selector(files)); setup(addFolders,"添加文件夹…",#selector(folders))
        setup(clear,"清空列表",#selector(reset)); setup(start,"开始转换",#selector(run))
        setup(cancel,"取消转换",#selector(stop)); setup(picker,"选择输出文件夹…",#selector(chooseDestination))
        let openDir = NSButton(title:"在 Finder 中显示",target:self,action:#selector(reveal))
        let top = NSStackView(views:[addFiles,addFolders,clear])
        let dest = NSStackView(views:[picker,path,openDir])
        path.lineBreakMode = .byTruncatingMiddle; path.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        table.delegate = self; table.dataSource = self; table.usesAlternatingRowBackgroundColors = true
        table.target = self; table.doubleAction = #selector(revealRow); table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        for (id,label,width) in [("name","切片文件",290),("result","转换结果",440)] {
            let column = NSTableColumn(identifier:NSUserInterfaceItemIdentifier(id))
            column.title = label; column.width = CGFloat(width); table.addTableColumn(column)
        }
        let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder
        progress.isIndeterminate = false; progress.minValue = 0; progress.maxValue = 1
        summary.lineBreakMode = .byTruncatingTail
        let controls = NSStackView(views:[start,cancel,progress])
        let root = FileDropView(frame:NSRect(x:0,y:0,width:810,height:475))
        root.dropped = { [weak self] in self?.add($0) }; root.setupDrop()
        for v in [top,scroll,dest,controls,summary] {
            v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v)
            v.leadingAnchor.constraint(equalTo:root.leadingAnchor,constant:16).isActive = true
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo:root.topAnchor,constant:16),
            scroll.topAnchor.constraint(equalTo:top.bottomAnchor,constant:12),
            scroll.trailingAnchor.constraint(equalTo:root.trailingAnchor,constant:-16),
            dest.topAnchor.constraint(equalTo:scroll.bottomAnchor,constant:12),
            dest.trailingAnchor.constraint(equalTo:root.trailingAnchor,constant:-16),
            controls.topAnchor.constraint(equalTo:dest.bottomAnchor,constant:10),
            controls.trailingAnchor.constraint(equalTo:root.trailingAnchor,constant:-16),
            summary.topAnchor.constraint(equalTo:controls.bottomAnchor,constant:10),
            summary.trailingAnchor.constraint(equalTo:root.trailingAnchor,constant:-16),
            summary.bottomAnchor.constraint(equalTo:root.bottomAnchor,constant:-14)
        ])
        window.contentView = root; window.center(); refresh()
    }
    func show() { window.makeKeyAndOrderFront(nil) }
    func numberOfRows(in tableView:NSTableView) -> Int { rows.count }
    func tableView(_ tableView:NSTableView,viewFor column:NSTableColumn?,row:Int) -> NSView? {
        let url = rows[row]
        let name = column?.identifier.rawValue == "name"
        let text = NSTextField(labelWithString:name ? url.lastPathComponent : notes[url] ?? "等待转换")
        text.lineBreakMode = .byTruncatingMiddle
        text.toolTip = name ? url.path : (outputs[url]?.map(\.path).joined(separator:"\n") ?? text.stringValue)
        return text
    }
    private func refresh() {
        start.isEnabled = job == nil && destination != nil && scans == 0 && rows.contains { outputs[$0] == nil }
        clear.isEnabled = job == nil && scans == 0 && !rows.isEmpty; picker.isEnabled = job == nil
        cancel.isEnabled = job != nil && job?.isCancelled == false
    }
    private func pick(folders:Bool) {
        let p = NSOpenPanel(); p.canChooseDirectories = folders; p.canChooseFiles = !folders
        p.allowsMultipleSelection = true
        if !folders { p.allowedContentTypes = [UTType(filenameExtension:"pxb") ?? .data] }
        if p.runModal() == .OK { add(p.urls) }
    }
    @objc private func files() { pick(folders:false) }
    @objc private func folders() { pick(folders:true) }
    func add(_ urls:[URL]) {
        scans += 1; summary.stringValue = "正在查找 PXB 文件…"; refresh()
        DispatchQueue.global(qos:.userInitiated).async {
            let input = BatchInput(urls)
            DispatchQueue.main.async {
                self.scans -= 1
                let existing = Set(self.rows)
                let added = input.files.filter { !existing.contains($0) }
                self.rows.append(contentsOf:added); self.table.reloadData()
                self.summary.stringValue = input.files.isEmpty ? "未找到 PXB 文件" : "已添加 \(added.count) 个文件，队列共 \(self.rows.count) 个"
                if !input.warnings.isEmpty {
                    self.summary.stringValue += " · \(input.warnings.count) 个路径读取失败"
                    self.summary.toolTip = input.warnings.joined(separator:"\n")
                }
                self.refresh()
            }
        }
    }
    @objc private func chooseDestination() {
        let p = NSOpenPanel(); p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true
        if p.runModal() == .OK, let folder = p.url { setDestination(folder) }
    }
    func setDestination(_ folder:URL) {
        if destination != folder { outputs.removeAll(); notes.removeAll(); table.reloadData() }
        destination = folder; path.stringValue = folder.path; path.toolTip = folder.path; refresh()
    }
    @objc private func reveal() { if let folder = destination { NSWorkspace.shared.open(folder) } }
    @objc private func revealRow() {
        let i = table.clickedRow
        if rows.indices.contains(i) { NSWorkspace.shared.activateFileViewerSelecting(outputs[rows[i]] ?? [rows[i]]) }
    }
    @objc private func reset() {
        rows.removeAll(); notes.removeAll(); outputs.removeAll(); table.reloadData()
        summary.stringValue = "队列已清空"; progress.doubleValue = 0; refresh()
    }
    @objc func stop() { job?.cancel(); summary.stringValue = "正在取消…"; refresh() }
    @objc func run() {
        guard job == nil, scans == 0, let folder = destination else { return }
        let tasks = rows.filter { outputs[$0] == nil }
        guard !tasks.isEmpty else { return }
        let token = Progress(totalUnitCount:0); job = token
        for item in tasks { notes[item] = "等待转换" }
        table.reloadData(); progress.doubleValue = 0; refresh()
        DispatchQueue.global(qos:.userInitiated).async {
            var successes = 0, failures = 0
            for (i,source) in tasks.enumerated() {
                if token.isCancelled { break }
                DispatchQueue.main.async {
                    self.notes[source] = "转换中"; self.table.reloadData()
                    self.summary.stringValue = "\(i+1)/\(tasks.count) · \(source.lastPathComponent)"
                }
                do {
                    let files = try convertBatchItem(source, into:folder, job:token) { value in
                        DispatchQueue.main.async { self.progress.doubleValue = (Double(i)+value)/Double(tasks.count) }
                    }
                    successes += 1
                    DispatchQueue.main.async {
                        self.outputs[source] = files
                        self.notes[source] = "已完成 · " + files.map(\.lastPathComponent).joined(separator:"、")
                        self.table.reloadData()
                    }
                } catch {
                    let cancelled = token.isCancelled
                    if !cancelled { failures += 1 }
                    let reason = cancelled ? "已取消" : "失败 · " + error.localizedDescription
                    DispatchQueue.main.async { self.notes[source] = reason; self.table.reloadData() }
                }
            }
            let report = "\(token.isCancelled ? "已取消" : "转换结束") · 成功 \(successes) · 失败 \(failures) · 未处理 \(tasks.count-successes-failures)"
            DispatchQueue.main.async {
                self.job = nil; self.summary.stringValue = report
                if !token.isCancelled { self.progress.doubleValue = 1 }
                self.refresh()
            }
        }
    }
}
