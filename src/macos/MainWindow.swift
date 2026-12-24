import Cocoa
import Foundation
import UniformTypeIdentifiers

public final class MainWindowController: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let startMinimized: Bool
    private let singleInstance: SingleInstanceManager

    private let window: NSWindow
    private var tableView: NSTableView!
    private var logTextView: NSTextView!
    private var chkAutostart: NSButton!
    private var lblSummary: NSTextField!
    private var lblConfig: NSTextField!

    private var statusItem: NSStatusItem!
    private var trayAutostartItem: NSMenuItem!
    private var refreshTimer: Timer?

    private var instances: [ForwarderInstance] = []
    private let logLock = NSLock()
    private var pendingLogs: [String] = []

    private var isExiting = false
    private var shownTrayHint = false
    private var syncingAutostart = false

    public init(startMinimized: Bool, singleInstance: SingleInstanceManager) {
        self.startMinimized = startMinimized
        self.singleInstance = singleInstance

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1220, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        w.isReleasedWhenClosed = false
        w.title = "端口转发管理器"
        w.minSize = NSSize(width: 1060, height: 520)
        w.backgroundColor = UITheme.slateBg
        w.appearance = NSAppearance(named: .aqua)
        self.window = w

        super.init()
        self.window.delegate = self

        buildUi()
        buildStatusItem()
        loadRules()
        syncAutostartUi()

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(onExternalShowWindow),
            name: SingleInstanceManager.showWindowNotification,
            object: nil
        )
    }

    public func start() {
        // Auto-start rules marked autoStart
        for inst in instances where inst.rule.autoStart {
            inst.start()
        }
        rebuildTable()

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshGridAndLogs()
        }

        if startMinimized {
            NSApp.setActivationPolicy(.accessory)
            window.orderOut(nil)
        } else {
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }

        // Background environment check
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let results = EnvironmentChecker.checkAll()
            let missing = EnvironmentChecker.hasMissingDependencies(results)
            for r in results {
                let detail = r.installed ? r.versionOrDetail : "未安装 (\(r.requiredFor))"
                self?.appendLog(source: "env", message: "\(r.name): \(detail)", isError: !r.installed)
            }
            if missing && !(self?.startMinimized ?? false) {
                DispatchQueue.main.async {
                    self?.showEnvCheckDialog(prechecked: results)
                }
            }
        }
    }

    // MARK: - Build UI

    private func buildUi() {
        let root = NSView(frame: window.contentView!.bounds)
        root.autoresizingMask = [.width, .height]
        window.contentView = root

        // Top toolbar
        let topBar = ColorBoxView()
        topBar.fillColor = .white
        topBar.bottomBorderColor = UITheme.slateBorder
        topBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(topBar)

        let leftStack = NSStackView()
        leftStack.orientation = .horizontal
        leftStack.alignment = .centerY
        leftStack.spacing = 6
        leftStack.translatesAutoresizingMaskIntoConstraints = false

        func addBtn(_ title: String, bg: NSColor, fg: NSColor, border: NSColor? = UITheme.slateInputBorder, bold: Bool = false, action: Selector) {
            let btn = FlatButton(title: title, bgColor: bg, textColor: fg, borderColor: border, fontSize: 12.5, bold: bold, target: self, action: action)
            btn.translatesAutoresizingMaskIntoConstraints = false
            let textW = (title as NSString).size(withAttributes: [.font: btn.font!]).width
            btn.widthAnchor.constraint(greaterThanOrEqualToConstant: max(54, ceil(textW) + 20)).isActive = true
            btn.heightAnchor.constraint(equalToConstant: 30).isActive = true
            leftStack.addArrangedSubview(btn)
        }

        func addGap() {
            let spacer = NSView()
            spacer.translatesAutoresizingMaskIntoConstraints = false
            spacer.widthAnchor.constraint(equalToConstant: 8).isActive = true
            spacer.heightAnchor.constraint(equalToConstant: 1).isActive = true
            leftStack.addArrangedSubview(spacer)
        }

        addBtn("+ 新增规则", bg: UITheme.primaryBlue, fg: .white, border: nil, bold: true, action: #selector(onAddRule))
        addBtn("编辑", bg: UITheme.slateLight, fg: UITheme.slateText, action: #selector(onEditRule))
        addBtn("删除", bg: UITheme.redBg, fg: UITheme.redText, action: #selector(onDeleteRule))
        addGap()
        addBtn("启动", bg: UITheme.greenBg, fg: UITheme.greenText, action: #selector(onStartRule))
        addBtn("停止", bg: UITheme.redBg, fg: UITheme.redText, action: #selector(onStopRule))
        addBtn("重启", bg: UITheme.slateLight, fg: UITheme.slateText, action: #selector(onRestartRule))
        addGap()
        addBtn("全部启动", bg: UITheme.slateLight, fg: UITheme.greenText, action: #selector(onStartAll))
        addBtn("全部停止", bg: UITheme.slateLight, fg: UITheme.redText, action: #selector(onStopAll))
        addGap()
        addBtn("连接管理", bg: UITheme.primaryBlueSoft, fg: UITheme.primaryBlueText, action: #selector(onShowConnections))
        addGap()
        addBtn("导出规则", bg: UITheme.slateLight, fg: UITheme.slateText, action: #selector(onExportRules))
        addBtn("导入规则", bg: UITheme.slateLight, fg: UITheme.slateText, action: #selector(onImportRules))
        addBtn("云同步", bg: UITheme.primaryBlueSoft, fg: UITheme.primaryBlueText, action: #selector(onCloudSync))
        addBtn("环境检测", bg: UITheme.slateLight, fg: UITheme.slateText, action: #selector(onEnvCheck))

        chkAutostart = NSButton(checkboxWithTitle: "macOS 开机自启（静默托盘）", target: self, action: #selector(onAutostartChanged))
        chkAutostart.font = NSFont.systemFont(ofSize: 12)
        chkAutostart.translatesAutoresizingMaskIntoConstraints = false

        topBar.addSubview(leftStack)
        topBar.addSubview(chkAutostart)

        // Split view (table top, log bottom)
        let splitView = NSSplitView()
        splitView.isVertical = false
        splitView.dividerStyle = .thin
        splitView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(splitView)

        // Table panel
        let tableScroll = NSScrollView()
        tableScroll.hasVerticalScroller = true
        tableScroll.hasHorizontalScroller = true
        tableScroll.borderType = .noBorder
        tableScroll.backgroundColor = .white

        tableView = NSTableView()
        tableView.backgroundColor = .white
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.gridStyleMask = [.solidHorizontalGridLineMask]
        tableView.gridColor = UITheme.slateBorder
        tableView.rowHeight = 32
        tableView.selectionHighlightStyle = .regular
        tableView.allowsMultipleSelection = false
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(onTableDoubleClick)

        let columnsSpec: [(String, String, CGFloat, CGFloat)] = [
            ("colStatus", "状态", 84, 70),
            ("colType", "类型", 56, 48),
            ("colName", "名称", 150, 90),
            ("colListen", "本地监听", 125, 95),
            ("colTarget", "目标 / SSH 跳转", 200, 120),
            ("colActive", "活跃连接", 68, 56),
            ("colTotal", "累计连接", 68, 56),
            ("colTraffic", "流量 (↑ / ↓)", 135, 95),
            ("colAuto", "开机自启", 66, 60),
            ("colErr", "备注 / 错误", 170, 100)
        ]

        for (id, title, width, minW) in columnsSpec {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = title
            col.width = width
            col.minWidth = minW
            col.resizingMask = .userResizingMask
            tableView.addTableColumn(col)
        }

        // Row context menu
        let rowMenu = NSMenu()
        rowMenu.addItem(NSMenuItem(title: "启动", action: #selector(onContextStart), keyEquivalent: ""))
        rowMenu.addItem(NSMenuItem(title: "停止", action: #selector(onContextStop), keyEquivalent: ""))
        rowMenu.addItem(NSMenuItem(title: "重启", action: #selector(onContextRestart), keyEquivalent: ""))
        rowMenu.addItem(.separator())
        rowMenu.addItem(NSMenuItem(title: "查看活跃连接...", action: #selector(onContextViewConnections), keyEquivalent: ""))
        rowMenu.addItem(NSMenuItem(title: "断开该规则全部连接", action: #selector(onContextCloseAllConnections), keyEquivalent: ""))
        rowMenu.addItem(.separator())
        rowMenu.addItem(NSMenuItem(title: "编辑规则", action: #selector(onContextEdit), keyEquivalent: ""))
        rowMenu.addItem(NSMenuItem(title: "切换开机自启", action: #selector(onContextToggleAuto), keyEquivalent: ""))
        rowMenu.addItem(NSMenuItem(title: "删除规则", action: #selector(onContextDelete), keyEquivalent: ""))
        for item in rowMenu.items { item.target = self }
        tableView.menu = rowMenu

        tableScroll.documentView = tableView
        splitView.addArrangedSubview(tableScroll)

        // Log panel
        let logPanel = NSView()
        let logHeader = ColorBoxView()
        logHeader.fillColor = UITheme.slateLight
        logHeader.bottomBorderColor = UITheme.slateBorder
        logHeader.translatesAutoresizingMaskIntoConstraints = false
        logPanel.addSubview(logHeader)

        let lblLog = makeLabel("运行日志", size: 12, bold: true, color: UITheme.slateSubText)
        lblLog.translatesAutoresizingMaskIntoConstraints = false
        logHeader.addSubview(lblLog)

        let btnClearLog = FlatButton(title: "清空日志", bgColor: .white, textColor: UITheme.slateSubText, borderColor: UITheme.slateInputBorder, fontSize: 11.5, target: self, action: #selector(onClearLog))
        btnClearLog.translatesAutoresizingMaskIntoConstraints = false
        logHeader.addSubview(btnClearLog)

        let logScroll = NSScrollView()
        logScroll.hasVerticalScroller = true
        logScroll.borderType = .noBorder
        logScroll.backgroundColor = UITheme.logBg
        logScroll.translatesAutoresizingMaskIntoConstraints = false

        logTextView = NSTextView()
        logTextView.isEditable = false
        logTextView.isSelectable = true
        logTextView.backgroundColor = UITheme.logBg
        logTextView.textColor = UITheme.logText
        logTextView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        logTextView.autoresizingMask = [.width]
        logTextView.textContainerInset = NSSize(width: 8, height: 6)
        logScroll.documentView = logTextView
        logPanel.addSubview(logScroll)

        NSLayoutConstraint.activate([
            logHeader.topAnchor.constraint(equalTo: logPanel.topAnchor),
            logHeader.leadingAnchor.constraint(equalTo: logPanel.leadingAnchor),
            logHeader.trailingAnchor.constraint(equalTo: logPanel.trailingAnchor),
            logHeader.heightAnchor.constraint(equalToConstant: 32),

            lblLog.leadingAnchor.constraint(equalTo: logHeader.leadingAnchor, constant: 12),
            lblLog.centerYAnchor.constraint(equalTo: logHeader.centerYAnchor),

            btnClearLog.trailingAnchor.constraint(equalTo: logHeader.trailingAnchor, constant: -10),
            btnClearLog.centerYAnchor.constraint(equalTo: logHeader.centerYAnchor),
            btnClearLog.widthAnchor.constraint(equalToConstant: 72),
            btnClearLog.heightAnchor.constraint(equalToConstant: 24),

            logScroll.topAnchor.constraint(equalTo: logHeader.bottomAnchor),
            logScroll.leadingAnchor.constraint(equalTo: logPanel.leadingAnchor),
            logScroll.trailingAnchor.constraint(equalTo: logPanel.trailingAnchor),
            logScroll.bottomAnchor.constraint(equalTo: logPanel.bottomAnchor)
        ])

        splitView.addArrangedSubview(logPanel)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)

        // Status bar
        let statusBar = ColorBoxView()
        statusBar.fillColor = .white
        statusBar.topBorderColor = UITheme.slateBorder
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(statusBar)

        lblSummary = makeLabel("运行中规则: 0 / 0", size: 12, color: UITheme.slateText)
        lblSummary.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(lblSummary)

        lblConfig = makeLabel("配置: \(AppPaths.rulesPath.path)", size: 11.5, color: UITheme.slateMuted, alignment: .right)
        lblConfig.lineBreakMode = .byTruncatingMiddle
        lblConfig.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(lblConfig)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: root.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 52),

            leftStack.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 12),
            leftStack.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            chkAutostart.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -14),
            chkAutostart.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            splitView.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            splitView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: statusBar.topAnchor),

            statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 28),

            lblSummary.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 12),
            lblSummary.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),

            lblConfig.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -12),
            lblConfig.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            lblConfig.leadingAnchor.constraint(greaterThanOrEqualTo: lblSummary.trailingAnchor, constant: 16)
        ])

        // Initial split position (top ~370pt)
        DispatchQueue.main.async {
            splitView.setPosition(370, ofDividerAt: 0)
        }
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = statusItem.button {
            btn.image = IconFactory.createMenuBarIcon()
            btn.toolTip = "端口转发管理器"
        }

        let menu = NSMenu()
        let openItem = NSMenuItem(title: "打开主界面", action: #selector(onTrayRestore), keyEquivalent: "")
        openItem.attributedTitle = NSAttributedString(
            string: "打开主界面",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 13)]
        )
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(.separator())

        let startAllItem = NSMenuItem(title: "全部启动", action: #selector(onStartAll), keyEquivalent: "")
        startAllItem.target = self
        menu.addItem(startAllItem)

        let stopAllItem = NSMenuItem(title: "全部停止", action: #selector(onStopAll), keyEquivalent: "")
        stopAllItem.target = self
        menu.addItem(stopAllItem)

        let connItem = NSMenuItem(title: "连接管理（查看/断开）", action: #selector(onTrayConnections), keyEquivalent: "")
        connItem.target = self
        menu.addItem(connItem)

        trayAutostartItem = NSMenuItem(title: "macOS 开机自启", action: #selector(onTrayToggleAutostart), keyEquivalent: "")
        trayAutostartItem.target = self
        menu.addItem(trayAutostartItem)

        let syncItem = NSMenuItem(title: "云同步 (WebDAV)", action: #selector(onTraySync), keyEquivalent: "")
        syncItem.target = self
        menu.addItem(syncItem)

        let envItem = NSMenuItem(title: "环境检测", action: #selector(onTrayEnvCheck), keyEquivalent: "")
        envItem.target = self
        menu.addItem(envItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出程序", action: #selector(onQuitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    // MARK: - Window & App Lifecycle

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        if !isExiting {
            window.orderOut(nil)
            NSApp.setActivationPolicy(.accessory)
            if !shownTrayHint {
                shownTrayHint = true
                appendLog(source: "system", message: "窗口已隐藏至顶部菜单栏后台运行，点击菜单栏图标可恢复主界面或退出程序。", isError: false)
            }
            return false
        }
        return true
    }

    @objc private func onExternalShowWindow() {
        DispatchQueue.main.async { [weak self] in
            self?.restoreWindow()
        }
    }

    public func restoreWindow() {
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    public func cleanupBeforeExit() {
        isExiting = true
        refreshTimer?.invalidate()
        refreshTimer = nil
        for inst in instances {
            inst.stop()
        }
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
        DistributedNotificationCenter.default().removeObserver(self)
        singleInstance.release()
    }

    @objc private func onTrayRestore() {
        restoreWindow()
    }

    @objc private func onTrayToggleAutostart() {
        let next = (trayAutostartItem.state != .on)
        applyAutostart(next)
    }

    @objc private func onTraySync() {
        restoreWindow()
        showWebDavSyncDialog()
    }

    @objc private func onTrayConnections() {
        restoreWindow()
        showConnectionsDialog(initialRuleId: nil)
    }

    @objc private func onTrayEnvCheck() {
        restoreWindow()
        showEnvCheckDialog(prechecked: nil)
    }

    @objc public func onQuitApp() {
        cleanupBeforeExit()
        NSApp.terminate(nil)
    }

    // MARK: - Persistence

    private func loadRules() {
        instances.removeAll()
        var loaded: [RuleConfig]? = nil

        if FileManager.default.fileExists(atPath: AppPaths.rulesPath.path) {
            do {
                let data = try Data(contentsOf: AppPaths.rulesPath)
                let cfg = try JSONDecoder().decode(AppConfig.self, from: data)
                if let rules = cfg.rules {
                    loaded = rules
                }
            } catch {
                appendLog(source: "system", message: "读取 rules.json 失败: \(error.localizedDescription)", isError: true)
            }
        }

        if loaded == nil {
            let def = RuleConfig(
                id: "default-2081",
                name: "默认转发 (2081 -> 15556)",
                type: "tcp",
                listenHost: "0.0.0.0",
                listenPort: 2081,
                targetHost: "127.0.0.1",
                targetPort: 15556,
                autoStart: true
            )
            loaded = [def]
            saveRules(customList: loaded)
        }

        var existingIds = Set<String>()
        for var rule in loaded ?? [] {
            rule.normalize(existingIds: &existingIds)
            instances.append(ForwarderInstance(rule: rule, log: { [weak self] src, msg, err in
                self?.appendLog(source: src, message: msg, isError: err)
            }))
        }
    }

    private func saveRules(customList: [RuleConfig]? = nil) {
        let list = customList ?? instances.map { $0.rule }
        let json = RulesJsonSerializer.serialize(rules: list)
        do {
            try FileManager.default.createDirectory(at: AppPaths.dataDir, withIntermediateDirectories: true)
            try json.write(to: AppPaths.rulesPath, atomically: true, encoding: .utf8)
        } catch {
            appendLog(source: "system", message: "保存配置失败: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Actions

    private func selectedInstance(preferClickedRow: Bool = false) -> ForwarderInstance? {
        let row = preferClickedRow && tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard row >= 0 && row < instances.count else { return nil }
        return instances[row]
    }

    @objc private func onAddRule() {
        let dlg = RuleEditDialog(existing: nil)
        if dlg.runModal() == .OK, let rule = dlg.resultRule {
            let inst = ForwarderInstance(rule: rule) { [weak self] src, msg, err in
                self?.appendLog(source: src, message: msg, isError: err)
            }
            instances.append(inst)
            saveRules()
            appendLog(source: rule.id, message: "新增规则: \(rule.name)", isError: false)
            if rule.autoStart {
                ensureGlobalAutostartEnabled()
            }
            if dlg.startNow {
                inst.start()
            }
            rebuildTable()
        }
    }

    @objc private func onEditRule() {
        editInstance(selectedInstance())
    }

    @objc private func onContextEdit() {
        editInstance(selectedInstance(preferClickedRow: true))
    }

    @objc private func onTableDoubleClick() {
        let colIdx = tableView.clickedColumn
        if colIdx >= 0 && colIdx < tableView.tableColumns.count &&
            tableView.tableColumns[colIdx].identifier.rawValue == "colAuto" {
            return
        }
        editInstance(selectedInstance(preferClickedRow: true))
    }

    private func editInstance(_ inst: ForwarderInstance?) {
        guard let inst = inst else {
            showAlert(title: "提示", message: "请先选择一条规则。", style: .informational)
            return
        }

        let dlg = RuleEditDialog(existing: inst.rule)
        if dlg.runModal() == .OK, let updated = dlg.resultRule {
            let wasRunning = (inst.status == .running)
            let old = inst.rule
            let endpointChanged =
                old.type != updated.type ||
                old.listenHost != updated.listenHost ||
                old.listenPort != updated.listenPort ||
                old.targetHost != updated.targetHost ||
                old.targetPort != updated.targetPort ||
                old.sshAuthMode != updated.sshAuthMode ||
                old.sshHost != updated.sshHost ||
                old.sshPort != updated.sshPort ||
                old.sshUser != updated.sshUser ||
                old.sshKeyPath != updated.sshKeyPath ||
                old.sshPassphrase != updated.sshPassphrase ||
                old.sshPassword != updated.sshPassword

            if wasRunning && endpointChanged {
                inst.stop()
            }
            inst.rule = updated
            saveRules()
            appendLog(source: updated.id, message: "更新规则: \(updated.name)", isError: false)
            if updated.autoStart {
                ensureGlobalAutostartEnabled()
            }
            if wasRunning && endpointChanged {
                inst.start()
            }
            rebuildTable()
        }
    }

    @objc private func onDeleteRule() {
        deleteInstance(selectedInstance())
    }

    @objc private func onContextDelete() {
        deleteInstance(selectedInstance(preferClickedRow: true))
    }

    private func deleteInstance(_ inst: ForwarderInstance?) {
        guard let inst = inst else {
            showAlert(title: "提示", message: "请先选择一条规则。", style: .informational)
            return
        }
        let alert = NSAlert()
        alert.messageText = "确认删除"
        alert.informativeText = "确定要删除规则「\(inst.rule.name)」吗？"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        if alert.runModal() != .alertFirstButtonReturn { return }

        inst.stop()
        if let idx = instances.firstIndex(where: { $0 === inst }) {
            instances.remove(at: idx)
        }
        saveRules()
        appendLog(source: inst.rule.id, message: "删除规则: \(inst.rule.name)", isError: false)
        rebuildTable()
    }

    @objc private func onStartRule() { startInstance(selectedInstance()) }
    @objc private func onContextStart() { startInstance(selectedInstance(preferClickedRow: true)) }

    private func startInstance(_ inst: ForwarderInstance?) {
        guard let inst = inst else { return }
        if inst.rule.isSsh && EnvironmentChecker.findSshExe() == nil {
            showEnvCheckDialog(prechecked: nil)
            return
        }
        inst.start()
        refreshGridAndLogs()
    }

    @objc private func onStopRule() { stopInstance(selectedInstance()) }
    @objc private func onContextStop() { stopInstance(selectedInstance(preferClickedRow: true)) }

    private func stopInstance(_ inst: ForwarderInstance?) {
        guard let inst = inst else { return }
        inst.stop()
        refreshGridAndLogs()
    }

    @objc private func onRestartRule() { restartInstance(selectedInstance()) }
    @objc private func onContextRestart() { restartInstance(selectedInstance(preferClickedRow: true)) }

    private func restartInstance(_ inst: ForwarderInstance?) {
        guard let inst = inst else { return }
        inst.stop()
        inst.start()
        refreshGridAndLogs()
    }

    @objc private func onStartAll() {
        for inst in instances { inst.start() }
        refreshGridAndLogs()
    }

    @objc private func onStopAll() {
        for inst in instances { inst.stop() }
        refreshGridAndLogs()
    }

    @objc private func onShowConnections() {
        showConnectionsDialog(initialRuleId: nil)
    }

    @objc private func onContextViewConnections() {
        let inst = selectedInstance(preferClickedRow: true)
        showConnectionsDialog(initialRuleId: inst?.rule.id)
    }

    @objc private func onContextCloseAllConnections() {
        guard let inst = selectedInstance(preferClickedRow: true) else { return }
        if inst.rule.isSsh {
            let alert = NSAlert()
            alert.messageText = "断开 SSH 隧道连接"
            alert.informativeText = "将重置 SSH 隧道「\(inst.rule.name)」以断开其全部活动连接并自动重连，确定继续吗？"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "确定")
            alert.addButton(withTitle: "取消")
            if alert.runModal() != .alertFirstButtonReturn { return }
        }
        inst.closeAllConnections()
        refreshGridAndLogs()
    }

    private func showConnectionsDialog(initialRuleId: String?) {
        let dlg = ConnectionsDialog(getInstances: { [weak self] in self?.instances ?? [] }, initialRuleId: initialRuleId)
        dlg.runModal()
        refreshGridAndLogs()
    }

    @objc private func onContextToggleAuto() {
        guard let inst = selectedInstance(preferClickedRow: true) else { return }
        setRuleAutoStart(inst, enabled: !inst.rule.autoStart)
    }

    @objc private func onRowAutoCheckChanged(_ sender: NSButton) {
        let row = sender.tag
        guard row >= 0 && row < instances.count else { return }
        setRuleAutoStart(instances[row], enabled: sender.state == .on)
    }

    private func setRuleAutoStart(_ inst: ForwarderInstance, enabled: Bool) {
        inst.rule.autoStart = enabled
        saveRules()
        appendLog(source: inst.rule.id, message: "规则「\(inst.rule.name)」开机自启: \(enabled ? "开启" : "关闭")", isError: false)
        if enabled {
            ensureGlobalAutostartEnabled()
        }
        refreshGridAndLogs()
    }

    private func ensureGlobalAutostartEnabled() {
        if !StartupManager.isEnabled() {
            do {
                try StartupManager.setEnabled(true)
                appendLog(source: "system", message: "已自动注册 macOS 开机自启（LaunchAgent）", isError: false)
                syncAutostartUi()
            } catch {
                appendLog(source: "system", message: "自动注册 macOS 开机自启失败: \(error.localizedDescription)", isError: true)
            }
        }
    }

    @objc private func onAutostartChanged() {
        if syncingAutostart { return }
        applyAutostart(chkAutostart.state == .on)
    }

    private func applyAutostart(_ enabled: Bool) {
        do {
            try StartupManager.setEnabled(enabled)
            appendLog(source: "system", message: enabled ? "已注册 macOS 开机自启（LaunchAgent）" : "已取消 macOS 开机自启", isError: false)
        } catch {
            showAlert(title: "错误", message: "设置开机自启失败: \(error.localizedDescription)", style: .critical)
        }
        syncAutostartUi()
    }

    private func syncAutostartUi() {
        syncingAutostart = true
        let enabled = StartupManager.isEnabled()
        chkAutostart.state = enabled ? .on : .off
        trayAutostartItem?.state = enabled ? .on : .off
        syncingAutostart = false
        updateSummary()
    }

    @objc private func onExportRules() {
        let panel = NSSavePanel()
        panel.title = "导出转发规则"
        panel.nameFieldStringValue = "port-forward-rules-\(formatTimestamp(format: "yyyyMMdd")).json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let list = instances.map { $0.rule }
        do {
            try RulesJsonSerializer.serialize(rules: list).write(to: url, atomically: true, encoding: .utf8)
            appendLog(source: "system", message: "已导出 \(list.count) 条规则到: \(url.path)", isError: false)
            showAlert(title: "导出成功", message: "成功导出 \(list.count) 条规则到：\n\(url.path)", style: .informational)
        } catch {
            showAlert(title: "错误", message: "导出失败: \(error.localizedDescription)", style: .critical)
        }
    }

    @objc private func onImportRules() {
        let panel = NSOpenPanel()
        panel.title = "导入转发规则"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try Data(contentsOf: url)
            let cfg = try JSONDecoder().decode(AppConfig.self, from: data)
            guard let incoming = cfg.rules, !incoming.isEmpty else {
                showAlert(title: "导入失败", message: "文件中未找到有效的转发规则。")
                return
            }

            let alert = NSAlert()
            alert.messageText = "选择导入方式"
            alert.informativeText = "检测到 \(incoming.count) 条规则。\n\n请选择导入方式："
            alert.alertStyle = .informational
            alert.addButton(withTitle: "追加合并")
            alert.addButton(withTitle: "替换清空")
            alert.addButton(withTitle: "取消")
            let resp = alert.runModal()
            if resp == .alertThirdButtonReturn { return }

            let replaceAll = (resp == .alertSecondButtonReturn)
            applyImportedRules(incoming, replaceAll: replaceAll)
            appendLog(source: "system", message: "已从 \(url.path) 导入 \(incoming.count) 条规则", isError: false)
            showAlert(title: "导入成功", message: "成功导入 \(incoming.count) 条规则。", style: .informational)
        } catch {
            showAlert(title: "错误", message: "导入失败: \(error.localizedDescription)", style: .critical)
        }
    }

    private func applyImportedRules(_ incoming: [RuleConfig], replaceAll: Bool) {
        if replaceAll {
            for inst in instances { inst.stop() }
            instances.removeAll()
        }
        var existingIds = Set(instances.map { $0.rule.id })
        for var r in incoming {
            r.normalize(existingIds: &existingIds)
            instances.append(ForwarderInstance(rule: r) { [weak self] src, msg, err in
                self?.appendLog(source: src, message: msg, isError: err)
            })
        }
        saveRules()
        rebuildTable()
    }

    @objc private func onCloudSync() {
        showWebDavSyncDialog()
    }

    private func showWebDavSyncDialog() {
        let dlg = WebDavSyncDialog(
            getRules: { [weak self] in self?.instances.map { $0.rule } ?? [] },
            applyRules: { [weak self] rules, replaceAll in
                self?.applyImportedRules(rules, replaceAll: replaceAll)
            },
            log: { [weak self] src, msg, err in
                self?.appendLog(source: src, message: msg, isError: err)
            }
        )
        dlg.runModal()
    }

    @objc private func onEnvCheck() {
        showEnvCheckDialog(prechecked: nil)
    }

    private func showEnvCheckDialog(prechecked: [DepCheckResult]?) {
        EnvCheckDialog(initialResults: prechecked).runModal()
    }

    @objc private func onClearLog() {
        logTextView.string = ""
    }

    // MARK: - TableView DataSource & Delegate

    public func numberOfRows(in tableView: NSTableView) -> Int {
        return instances.count
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let colId = tableColumn?.identifier.rawValue, row < instances.count else { return nil }
        let inst = instances[row]

        if colId == "colAuto" {
            let cell = NSView()
            let cb = NSButton(checkboxWithTitle: "", target: self, action: #selector(onRowAutoCheckChanged(_:)))
            cb.state = inst.rule.autoStart ? .on : .off
            cb.tag = row
            cb.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(cb)
            NSLayoutConstraint.activate([
                cb.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                cb.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell
        }

        let cell = NSTableCellView()
        let tf = NSTextField(labelWithString: "")
        tf.lineBreakMode = .byTruncatingTail
        tf.font = NSFont.systemFont(ofSize: 12.5)
        tf.textColor = UITheme.slateText
        tf.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(tf)
        cell.textField = tf
        NSLayoutConstraint.activate([
            tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])

        switch colId {
        case "colStatus":
            switch inst.status {
            case .running:
                tf.stringValue = "● 运行中"
                tf.textColor = UITheme.greenDot
            case .error:
                tf.stringValue = "● 出错"
                tf.textColor = UITheme.redDot
            case .stopped:
                tf.stringValue = "● 已停止"
                tf.textColor = UITheme.slateMuted
            }
            tf.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        case "colType":
            tf.stringValue = inst.rule.isSsh ? "SSH" : "TCP"
            tf.textColor = inst.rule.isSsh ? UITheme.purpleText : UITheme.primaryBlue
            tf.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        case "colName":
            tf.stringValue = inst.rule.name
        case "colListen":
            tf.stringValue = "\(inst.rule.listenHost):\(inst.rule.listenPort)"
        case "colTarget":
            if inst.rule.isSsh {
                tf.stringValue = "\(inst.rule.targetHost):\(inst.rule.targetPort) (经由 \(inst.rule.sshHost ?? ""))"
            } else {
                tf.stringValue = "\(inst.rule.targetHost):\(inst.rule.targetPort)"
            }
        case "colActive":
            tf.stringValue = String(inst.activeConnections)
        case "colTotal":
            tf.stringValue = inst.rule.isSsh ? "-" : String(inst.totalConnections)
        case "colTraffic":
            tf.stringValue = inst.rule.isSsh ? "SSH 隧道" : "↑ \(formatBytes(inst.bytesIn)) / ↓ \(formatBytes(inst.bytesOut))"
        case "colErr":
            tf.stringValue = inst.lastError ?? ""
            tf.textColor = UITheme.redDot
        default:
            break
        }
        return cell
    }

    // MARK: - Refresh & Logging

    private func rebuildTable() {
        let sel = tableView.selectedRow
        tableView.reloadData()
        if sel >= 0 && sel < instances.count {
            tableView.selectRowIndexes(IndexSet(integer: sel), byExtendingSelection: false)
        }
        updateSummary()
    }

    private func refreshGridAndLogs() {
        for inst in instances where inst.rule.isSsh && inst.status == .running {
            inst.refreshSshConnectionsAsync()
        }
        let sel = tableView.selectedRow
        tableView.reloadData()
        if sel >= 0 && sel < instances.count {
            tableView.selectRowIndexes(IndexSet(integer: sel), byExtendingSelection: false)
        }
        updateSummary()

        logLock.lock()
        let lines = pendingLogs
        pendingLogs.removeAll()
        logLock.unlock()

        if !lines.isEmpty {
            let chunk = lines.joined(separator: "\n") + "\n"
            let attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: UITheme.logText,
                .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            ]
            logTextView.textStorage?.append(NSAttributedString(string: chunk, attributes: attrs))
            if logTextView.string.count > 40000 {
                let tail = String(logTextView.string.suffix(20000))
                logTextView.textStorage?.setAttributedString(NSAttributedString(string: tail, attributes: attrs))
            }
            logTextView.scrollToEndOfDocument(nil)
        }
    }

    private func updateSummary() {
        var running = 0
        var activeConns: Int32 = 0
        for inst in instances {
            if inst.status == .running { running += 1 }
            activeConns += inst.activeConnections
        }
        let autoStr = (chkAutostart.state == .on) ? "已开启" : "未开启"
        lblSummary.stringValue = "运行中规则: \(running) / \(instances.count)   |   当前活跃连接: \(activeConns)   |   开机自启: \(autoStr)"
        statusItem?.button?.toolTip = "端口转发管理器 - 运行中 \(running)/\(instances.count)"
    }

    public func appendLog(source: String, message: String, isError: Bool) {
        let timeStr = formatTimestamp(format: "HH:mm:ss")
        let line = "[\(timeStr)] [\(isError ? "ERR" : "INFO")] [\(source)] \(message)"
        logLock.lock()
        pendingLogs.append(line)
        if pendingLogs.count > 300 {
            pendingLogs.removeFirst(pendingLogs.count - 300)
        }
        logLock.unlock()
    }
}
