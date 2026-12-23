import Cocoa
import Darwin

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let startMinimized: Bool
    private let singleInstance: SingleInstanceManager
    private var mainController: MainWindowController?

    init(startMinimized: Bool, singleInstance: SingleInstanceManager) {
        self.startMinimized = startMinimized
        self.singleInstance = singleInstance
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.applicationIconImage = IconFactory.createAppIcon(size: 256)
        setupMainMenu()

        let controller = MainWindowController(startMinimized: startMinimized, singleInstance: singleInstance)
        self.mainController = controller
        controller.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainController?.restoreWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        mainController?.cleanupBeforeExit()
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "隐藏端口转发管理器", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let quitItem = NSMenuItem(title: "退出端口转发管理器", action: #selector(quitFromMenu), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit menu (enables Cmd+C/V/X/A/Z in text fields!)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window menu
        let winMenuItem = NSMenuItem()
        let winMenu = NSMenu(title: "窗口")
        winMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winMenuItem.submenu = winMenu
        mainMenu.addItem(winMenuItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func quitFromMenu() {
        mainController?.onQuitApp()
    }
}

// Ignore SIGPIPE so socket peer resets never kill the process
signal(SIGPIPE, SIG_IGN)

// Parse CLI flags (--minimized / -m)
let args = CommandLine.arguments.dropFirst()
let startMinimized = args.contains { arg in
    let lower = arg.lowercased()
    return lower == "--minimized" || lower == "-m"
}

let singleInstance = SingleInstanceManager()
guard singleInstance.acquireOrActivateExisting() else {
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(startMinimized ? .accessory : .regular)
let delegate = AppDelegate(startMinimized: startMinimized, singleInstance: singleInstance)
app.delegate = delegate
app.run()
