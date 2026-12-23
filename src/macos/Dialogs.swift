import Cocoa
import Foundation

// MARK: - UI Helpers

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class ColorBoxView: NSView {
    var fillColor: NSColor = .white { didSet { needsDisplay = true } }
    var borderColor: NSColor? { didSet { needsDisplay = true } }
    var cornerRadius: CGFloat = 0 { didSet { needsDisplay = true } }
    var bottomBorderColor: NSColor? { didSet { needsDisplay = true } }
    var topBorderColor: NSColor? { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let path = NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius)
        fillColor.setFill()
        path.fill()
        if let bc = borderColor {
            bc.setStroke()
            let strokeRect = bounds.insetBy(dx: 0.5, dy: 0.5)
            let bp = NSBezierPath(roundedRect: strokeRect, xRadius: cornerRadius, yRadius: cornerRadius)
            bp.lineWidth = 1.0
            bp.stroke()
        }
        if let bb = bottomBorderColor {
            bb.setFill()
            NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
        }
        if let tb = topBorderColor {
            tb.setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        }
    }
}

final class FlatButton: NSButton {
    var bgColor: NSColor = .white { didSet { needsDisplay = true } }
    var hoverBgColor: NSColor?
    var textColor: NSColor = NSColor(calibratedRed: 30/255, green: 41/255, blue: 59/255, alpha: 1) { didSet { updateTitleAttr() } }
    var borderColor: NSColor? = NSColor(calibratedRed: 203/255, green: 213/255, blue: 225/255, alpha: 1)
    var cornerRadius: CGFloat = 5
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    override var title: String {
        didSet { updateTitleAttr() }
    }

    override var isEnabled: Bool {
        didSet {
            alphaValue = isEnabled ? 1.0 : 0.55
            needsDisplay = true
        }
    }

    convenience init(
        title: String,
        bgColor: NSColor,
        textColor: NSColor,
        borderColor: NSColor? = NSColor(calibratedRed: 203/255, green: 213/255, blue: 225/255, alpha: 1),
        fontSize: CGFloat = 12.5,
        bold: Bool = false,
        target: AnyObject?,
        action: Selector?
    ) {
        self.init(frame: .zero)
        self.bgColor = bgColor
        self.textColor = textColor
        self.borderColor = borderColor
        self.isBordered = false
        self.bezelStyle = .regularSquare
        self.font = bold ? NSFont.systemFont(ofSize: fontSize, weight: .semibold) : NSFont.systemFont(ofSize: fontSize, weight: .regular)
        self.title = title
        self.target = target
        self.action = action
        self.wantsLayer = true
        updateTitleAttr()
    }

    private func updateTitleAttr() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .foregroundColor: textColor,
            .font: font ?? NSFont.systemFont(ofSize: 12.5),
            .paragraphStyle: style
        ]
        attributedTitle = NSAttributedString(string: title, attributes: attrs)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingAreaRef { removeTrackingArea(ta) }
        let ta = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
        addTrackingArea(ta)
        trackingAreaRef = ta
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func draw(_ dirtyRect: NSRect) {
        let fill: NSColor
        if isHighlighted {
            fill = bgColor.blended(withFraction: 0.14, of: .black) ?? bgColor
        } else if isHovered {
            fill = hoverBgColor ?? (bgColor.blended(withFraction: 0.06, of: .black) ?? bgColor)
        } else {
            fill = bgColor
        }
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: cornerRadius, yRadius: cornerRadius)
        fill.setFill()
        path.fill()
        if let bc = borderColor {
            bc.setStroke()
            path.lineWidth = 1.0
            path.stroke()
        }
        super.draw(dirtyRect)
    }
}

enum UITheme {
    static let primaryBlue = NSColor(calibratedRed: 37/255, green: 99/255, blue: 235/255, alpha: 1)
    static let primaryBlueSoft = NSColor(calibratedRed: 239/255, green: 246/255, blue: 255/255, alpha: 1)
    static let primaryBlueText = NSColor(calibratedRed: 29/255, green: 78/255, blue: 216/255, alpha: 1)
    static let slateBg = NSColor(calibratedRed: 248/255, green: 250/255, blue: 252/255, alpha: 1)
    static let slateLight = NSColor(calibratedRed: 241/255, green: 245/255, blue: 249/255, alpha: 1)
    static let slateBorder = NSColor(calibratedRed: 226/255, green: 232/255, blue: 240/255, alpha: 1)
    static let slateInputBorder = NSColor(calibratedRed: 203/255, green: 213/255, blue: 225/255, alpha: 1)
    static let slateText = NSColor(calibratedRed: 30/255, green: 41/255, blue: 59/255, alpha: 1)
    static let slateSubText = NSColor(calibratedRed: 51/255, green: 65/255, blue: 85/255, alpha: 1)
    static let slateMuted = NSColor(calibratedRed: 100/255, green: 116/255, blue: 139/255, alpha: 1)
    static let greenBg = NSColor(calibratedRed: 220/255, green: 252/255, blue: 231/255, alpha: 1)
    static let greenSoftBg = NSColor(calibratedRed: 240/255, green: 253/255, blue: 244/255, alpha: 1)
    static let greenBorder = NSColor(calibratedRed: 134/255, green: 239/255, blue: 172/255, alpha: 1)
    static let greenText = NSColor(calibratedRed: 21/255, green: 128/255, blue: 61/255, alpha: 1)
    static let greenDot = NSColor(calibratedRed: 22/255, green: 163/255, blue: 74/255, alpha: 1)
    static let redBg = NSColor(calibratedRed: 254/255, green: 242/255, blue: 242/255, alpha: 1)
    static let redBorder = NSColor(calibratedRed: 252/255, green: 165/255, blue: 165/255, alpha: 1)
    static let redText = NSColor(calibratedRed: 185/255, green: 28/255, blue: 28/255, alpha: 1)
    static let redDot = NSColor(calibratedRed: 220/255, green: 38/255, blue: 38/255, alpha: 1)
    static let purpleText = NSColor(calibratedRed: 124/255, green: 58/255, blue: 237/255, alpha: 1)
    static let logBg = NSColor(calibratedRed: 15/255, green: 23/255, blue: 42/255, alpha: 1)
    static let logText = NSColor(calibratedRed: 226/255, green: 232/255, blue: 240/255, alpha: 1)
}

func makeLabel(_ text: String, size: CGFloat = 12.5, bold: Bool = false, color: NSColor = UITheme.slateSubText, alignment: NSTextAlignment = .left) -> NSTextField {
    let lbl = NSTextField(labelWithString: text)
    lbl.font = bold ? NSFont.systemFont(ofSize: size, weight: .semibold) : NSFont.systemFont(ofSize: size, weight: .regular)
    lbl.textColor = color
    lbl.alignment = alignment
    lbl.lineBreakMode = .byWordWrapping
    return lbl
}

func makeTextField(_ text: String = "", placeholder: String = "") -> NSTextField {
    let tf = NSTextField(string: text)
    tf.font = NSFont.systemFont(ofSize: 12.5)
    tf.placeholderString = placeholder
    tf.isBezeled = true
    tf.bezelStyle = .roundedBezel
    tf.focusRingType = .exterior
    return tf
}

func makeSecureField(_ text: String = "", placeholder: String = "") -> NSSecureTextField {
    let tf = NSSecureTextField(string: text)
    tf.font = NSFont.systemFont(ofSize: 12.5)
    tf.placeholderString = placeholder
    tf.isBezeled = true
    tf.bezelStyle = .roundedBezel
    tf.focusRingType = .exterior
    return tf
}

func showAlert(title: String, message: String, style: NSAlert.Style = .warning) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.alertStyle = style
    alert.addButton(withTitle: "确定")
    alert.runModal()
}

// MARK: - RuleEditDialog

public final class RuleEditDialog: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let contentView = FlippedView()
    private let existingId: String?
    private let isEdit: Bool

    public private(set) var resultRule: RuleConfig?
    public var startNow: Bool { !isEdit && chkStartNow.state == .on }

    private var rbTcp: NSButton!
    private var rbSsh: NSButton!
    private var txtName: NSTextField!

    private var sshSection: ColorBoxView!
    private var cmbAuthMode: NSPopUpButton!
    private var txtSshHost: NSTextField!
    private var txtSshPort: NSTextField!
    private var txtSshUser: NSTextField!
    private var lblSshPass: NSTextField!
    private var txtSshPassword: NSSecureTextField!
    private var lblSshKey: NSTextField!
    private var txtSshKeyPath: NSTextField!
    private var btnBrowseKey: FlatButton!
    private var lblSshPassphrase: NSTextField!
    private var txtSshPassphrase: NSSecureTextField!
    private var lblPassphraseNote: NSTextField!
    private var lblSshHint: NSTextField!
    private var btnTestSsh: FlatButton!
    private var lblTestStatus: NSTextField!

    private var lblListenHost: NSTextField!
    private var txtListenHost: NSTextField!
    private var lblListenPort: NSTextField!
    private var txtListenPort: NSTextField!

    private var lblTargetHost: NSTextField!
    private var txtTargetHost: NSTextField!
    private var lblTargetPort: NSTextField!
    private var txtTargetPort: NSTextField!

    private var chkAutoStart: NSButton!
    private var chkStartNow: NSButton!
    private var divider: ColorBoxView!
    private var btnCancel: FlatButton!
    private var btnOk: FlatButton!

    private var testToken: SshTestToken?

    public init(existing: RuleConfig?) {
        self.existingId = existing?.id
        self.isEdit = existing != nil

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 576, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        w.title = existing != nil ? "编辑转发规则" : "新增转发规则"
        w.backgroundColor = .white
        w.appearance = NSAppearance(named: .aqua)
        self.window = w
        super.init()
        self.window.delegate = self

        contentView.frame = w.contentView!.bounds
        w.contentView = contentView

        buildControls(existing: existing)
        updateLayout()
    }

    private func buildControls(existing: RuleConfig?) {
        let isSsh = existing?.isSsh ?? false

        // Row 0: Type
        let lblType = makeLabel("转发类型：")
        lblType.frame = NSRect(x: 20, y: 18, width: 88, height: 22)
        contentView.addSubview(lblType)

        rbTcp = NSButton(radioButtonWithTitle: "本地 TCP 转发", target: self, action: #selector(onTypeChanged))
        rbTcp.font = NSFont.systemFont(ofSize: 12.5)
        rbTcp.state = isSsh ? .off : .on
        rbTcp.frame = NSRect(x: 112, y: 18, width: 140, height: 22)
        contentView.addSubview(rbTcp)

        rbSsh = NSButton(radioButtonWithTitle: "SSH 隧道转发（远程映射到本地）", target: self, action: #selector(onTypeChanged))
        rbSsh.font = NSFont.systemFont(ofSize: 12.5)
        rbSsh.state = isSsh ? .on : .off
        rbSsh.frame = NSRect(x: 256, y: 18, width: 280, height: 22)
        contentView.addSubview(rbSsh)

        // Row 1: Name
        let lblName = makeLabel("规则名称：")
        lblName.frame = NSRect(x: 20, y: 52, width: 88, height: 22)
        contentView.addSubview(lblName)

        txtName = makeTextField(existing?.name ?? "", placeholder: "留空将自动生成名称")
        txtName.frame = NSRect(x: 112, y: 49, width: 444, height: 26)
        contentView.addSubview(txtName)

        // SSH Section
        sshSection = ColorBoxView()
        sshSection.fillColor = UITheme.slateBg
        sshSection.borderColor = UITheme.slateBorder
        sshSection.cornerRadius = 6

        let lblAuth = makeLabel("认证模式：")
        lblAuth.frame = NSRect(x: 14, y: 14, width: 78, height: 22)
        sshSection.addSubview(lblAuth)

        cmbAuthMode = NSPopUpButton(frame: NSRect(x: 92, y: 11, width: 430, height: 26), pullsDown: false)
        cmbAuthMode.addItems(withTitles: ["账号 + 密码", "证书认证", "证书 + 密码"])
        let initMode = existing?.effectiveSshAuthMode ?? "password"
        cmbAuthMode.selectItem(at: initMode == "key" ? 1 : (initMode == "key_password" ? 2 : 0))
        cmbAuthMode.target = self
        cmbAuthMode.action = #selector(onAuthModeChanged)
        sshSection.addSubview(cmbAuthMode)

        let lblSshHost = makeLabel("SSH 主机：")
        lblSshHost.frame = NSRect(x: 14, y: 48, width: 78, height: 22)
        sshSection.addSubview(lblSshHost)

        txtSshHost = makeTextField(existing?.sshHost ?? "", placeholder: "IP 或域名")
        txtSshHost.frame = NSRect(x: 92, y: 45, width: 228, height: 26)
        sshSection.addSubview(txtSshHost)

        let lblSshPort = makeLabel("端口：", alignment: .right)
        lblSshPort.frame = NSRect(x: 328, y: 48, width: 64, height: 22)
        sshSection.addSubview(lblSshPort)

        txtSshPort = makeTextField(String(existing?.effectiveSshPort ?? 22))
        txtSshPort.frame = NSRect(x: 398, y: 45, width: 124, height: 26)
        sshSection.addSubview(txtSshPort)

        let lblSshUser = makeLabel("SSH 用户：")
        lblSshUser.frame = NSRect(x: 14, y: 82, width: 78, height: 22)
        sshSection.addSubview(lblSshUser)

        txtSshUser = makeTextField(existing?.sshUser ?? "root")
        txtSshUser.frame = NSRect(x: 92, y: 79, width: 228, height: 26)
        sshSection.addSubview(txtSshUser)

        lblSshPass = makeLabel("密码：", alignment: .right)
        lblSshPass.frame = NSRect(x: 328, y: 82, width: 64, height: 22)
        sshSection.addSubview(lblSshPass)

        txtSshPassword = makeSecureField(existing?.sshPassword ?? "")
        txtSshPassword.frame = NSRect(x: 398, y: 79, width: 124, height: 26)
        sshSection.addSubview(txtSshPassword)

        lblSshKey = makeLabel("证书/私钥：")
        sshSection.addSubview(lblSshKey)

        txtSshKeyPath = makeTextField(existing?.sshKeyPath ?? "", placeholder: "留空自动使用 ~/.ssh 默认密钥")
        sshSection.addSubview(txtSshKeyPath)

        btnBrowseKey = FlatButton(
            title: "浏览...",
            bgColor: .white,
            textColor: UITheme.slateSubText,
            borderColor: UITheme.slateInputBorder,
            fontSize: 12,
            target: self,
            action: #selector(onBrowseKey)
        )
        sshSection.addSubview(btnBrowseKey)

        lblSshPassphrase = makeLabel("通行短语：")
        sshSection.addSubview(lblSshPassphrase)

        txtSshPassphrase = makeSecureField(existing?.sshPassphrase ?? "")
        sshSection.addSubview(txtSshPassphrase)

        lblPassphraseNote = makeLabel("（可选，证书无加密可留空）", size: 11.5, color: UITheme.slateMuted)
        sshSection.addSubview(lblPassphraseNote)

        lblSshHint = makeLabel("", size: 11.5, color: UITheme.slateMuted)
        sshSection.addSubview(lblSshHint)

        btnTestSsh = FlatButton(
            title: "测试 SSH 连接",
            bgColor: UITheme.greenSoftBg,
            textColor: UITheme.greenText,
            borderColor: UITheme.greenBorder,
            fontSize: 12,
            target: self,
            action: #selector(onTestSsh)
        )
        sshSection.addSubview(btnTestSsh)

        lblTestStatus = makeLabel("", size: 12, color: UITheme.slateSubText)
        lblTestStatus.maximumNumberOfLines = 2
        sshSection.addSubview(lblTestStatus)

        contentView.addSubview(sshSection)

        // Listen & Target rows
        lblListenHost = makeLabel("监听地址：")
        contentView.addSubview(lblListenHost)
        txtListenHost = makeTextField(existing?.listenHost ?? "0.0.0.0")
        contentView.addSubview(txtListenHost)
        lblListenPort = makeLabel("端口：", alignment: .right)
        contentView.addSubview(lblListenPort)
        txtListenPort = makeTextField(String(existing?.listenPort ?? 2081))
        contentView.addSubview(txtListenPort)

        lblTargetHost = makeLabel("目标地址：")
        contentView.addSubview(lblTargetHost)
        txtTargetHost = makeTextField(existing?.targetHost ?? "127.0.0.1")
        contentView.addSubview(txtTargetHost)
        lblTargetPort = makeLabel("端口：", alignment: .right)
        contentView.addSubview(lblTargetPort)
        txtTargetPort = makeTextField(String(existing?.targetPort ?? 15556))
        contentView.addSubview(txtTargetPort)

        chkAutoStart = NSButton(checkboxWithTitle: "开机启动时自动开启此转发", target: nil, action: nil)
        chkAutoStart.font = NSFont.systemFont(ofSize: 12.5)
        chkAutoStart.state = (existing?.autoStart ?? true) ? .on : .off
        contentView.addSubview(chkAutoStart)

        chkStartNow = NSButton(checkboxWithTitle: "保存后立即启动", target: nil, action: nil)
        chkStartNow.font = NSFont.systemFont(ofSize: 12.5)
        chkStartNow.state = .on
        chkStartNow.isHidden = isEdit
        contentView.addSubview(chkStartNow)

        divider = ColorBoxView()
        divider.fillColor = UITheme.slateBorder
        contentView.addSubview(divider)

        btnCancel = FlatButton(
            title: "取消",
            bgColor: .white,
            textColor: UITheme.slateSubText,
            borderColor: UITheme.slateInputBorder,
            fontSize: 12.5,
            target: self,
            action: #selector(onCancel)
        )
        btnCancel.keyEquivalent = "\u{1b}"
        contentView.addSubview(btnCancel)

        btnOk = FlatButton(
            title: "保存",
            bgColor: UITheme.primaryBlue,
            textColor: .white,
            borderColor: nil,
            fontSize: 12.5,
            bold: true,
            target: self,
            action: #selector(onSave)
        )
        btnOk.keyEquivalent = "\r"
        contentView.addSubview(btnOk)
    }

    private func updateLayout() {
        let isSsh = (rbSsh.state == .on)
        lblListenHost.stringValue = isSsh ? "本地监听：" : "监听地址："
        lblTargetHost.stringValue = isSsh ? "远程目标：" : "目标地址："

        var y: CGFloat = 88

        if isSsh {
            sshSection.isHidden = false
            let idx = cmbAuthMode.indexOfSelectedItem
            let showPass = (idx == 0 || idx == 2)
            let showKey = (idx == 1 || idx == 2)

            lblSshPass.isHidden = !showPass
            txtSshPassword.isHidden = !showPass

            lblSshKey.isHidden = !showKey
            txtSshKeyPath.isHidden = !showKey
            btnBrowseKey.isHidden = !showKey
            lblSshPassphrase.isHidden = !showKey
            txtSshPassphrase.isHidden = !showKey
            lblPassphraseNote.isHidden = !showKey

            var sy: CGFloat = 114
            if showKey {
                lblSshKey.frame = NSRect(x: 14, y: sy + 3, width: 78, height: 22)
                txtSshKeyPath.frame = NSRect(x: 92, y: sy, width: 332, height: 26)
                btnBrowseKey.frame = NSRect(x: 432, y: sy, width: 90, height: 26)
                sy += 34

                lblSshPassphrase.frame = NSRect(x: 14, y: sy + 3, width: 78, height: 22)
                txtSshPassphrase.frame = NSRect(x: 92, y: sy, width: 228, height: 26)
                lblPassphraseNote.frame = NSRect(x: 328, y: sy + 4, width: 196, height: 20)
                sy += 32
            }

            if idx == 0 {
                lblSshHint.stringValue = "使用 SSH 账号与登录密码连接远程服务器"
            } else if idx == 1 {
                lblSshHint.stringValue = "使用证书/私钥认证；留空证书文件时自动使用 ~/.ssh 默认密钥"
            } else {
                lblSshHint.stringValue = "同时使用证书/私钥与登录密码认证（证书有加密时填写通行短语）"
            }
            lblSshHint.frame = NSRect(x: 92, y: sy, width: 430, height: 18)
            sy += 26

            btnTestSsh.frame = NSRect(x: 92, y: sy, width: 112, height: 28)
            lblTestStatus.frame = NSRect(x: 214, y: sy + 4, width: 308, height: 34)
            sy += 40

            sshSection.frame = NSRect(x: 20, y: y, width: 536, height: sy)
            y += sy + 12
        } else {
            sshSection.isHidden = true
        }

        // Listen row
        lblListenHost.frame = NSRect(x: 20, y: y + 3, width: 88, height: 22)
        txtListenHost.frame = NSRect(x: 112, y: y, width: 228, height: 26)
        lblListenPort.frame = NSRect(x: 348, y: y + 3, width: 74, height: 22)
        txtListenPort.frame = NSRect(x: 428, y: y, width: 128, height: 26)
        y += 36

        // Target row
        lblTargetHost.frame = NSRect(x: 20, y: y + 3, width: 88, height: 22)
        txtTargetHost.frame = NSRect(x: 112, y: y, width: 228, height: 26)
        lblTargetPort.frame = NSRect(x: 348, y: y + 3, width: 74, height: 22)
        txtTargetPort.frame = NSRect(x: 428, y: y, width: 128, height: 26)
        y += 38

        // Checkboxes
        chkAutoStart.frame = NSRect(x: 112, y: y, width: 320, height: 20)
        y += 26
        if !isEdit {
            chkStartNow.frame = NSRect(x: 112, y: y, width: 320, height: 20)
            y += 26
        }

        y += 8
        divider.frame = NSRect(x: 20, y: y, width: 536, height: 1)
        y += 14

        btnCancel.frame = NSRect(x: 368, y: y, width: 90, height: 32)
        btnOk.frame = NSRect(x: 466, y: y, width: 90, height: 32)
        y += 48

        let newSize = NSSize(width: 576, height: y)
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: newSize))
        if window.isVisible {
            let oldTop = window.frame.maxY
            frame.origin = NSPoint(x: window.frame.origin.x, y: oldTop - frame.height)
            window.setFrame(frame, display: true, animate: false)
        } else {
            window.setContentSize(newSize)
        }
        contentView.frame = NSRect(origin: .zero, size: newSize)
    }

    @objc private func onTypeChanged() {
        let isSsh = (rbSsh.state == .on)
        if !isEdit && isSsh && txtListenHost.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) == "0.0.0.0" {
            txtListenHost.stringValue = "127.0.0.1"
        }
        updateLayout()
    }

    @objc private func onAuthModeChanged() {
        updateLayout()
    }

    @objc private func onBrowseKey() {
        let panel = NSOpenPanel()
        panel.title = "选择 SSH 证书/私钥文件"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        let sshDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        if FileManager.default.fileExists(atPath: sshDir.path) {
            panel.directoryURL = sshDir
        }
        if panel.runModal() == .OK, let url = panel.url {
            txtSshKeyPath.stringValue = url.path
        }
    }

    private func selectedAuthMode() -> String {
        switch cmbAuthMode.indexOfSelectedItem {
        case 1: return "key"
        case 2: return "key_password"
        default: return "password"
        }
    }

    @objc private func onTestSsh() {
        guard let sshExe = EnvironmentChecker.findSshExe() else {
            EnvCheckDialog(initialResults: nil).runModal()
            return
        }

        let authMode = selectedAuthMode()
        let sshHost = txtSshHost.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let sshPort = Int(txtSshPort.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 22
        let sshUser = txtSshUser.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let sshKeyPath = txtSshKeyPath.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let sshPassphrase = txtSshPassphrase.stringValue
        let sshPassword = txtSshPassword.stringValue

        if sshHost.isEmpty {
            showAlert(title: "提示", message: "请先填写 SSH 主机地址。")
            return
        }
        if sshPort < 1 || sshPort > 65535 {
            showAlert(title: "提示", message: "SSH 端口必须在 1-65535 之间。")
            return
        }
        if authMode == "password" {
            if sshUser.isEmpty || sshPassword.isEmpty {
                showAlert(title: "提示", message: "请先填写 SSH 用户名和密码。")
                return
            }
        } else if authMode == "key" {
            if !sshKeyPath.isEmpty && !FileManager.default.fileExists(atPath: sshKeyPath) {
                showAlert(title: "提示", message: "指定的证书/私钥文件不存在：\(sshKeyPath)")
                return
            }
        } else if authMode == "key_password" {
            if sshKeyPath.isEmpty || !FileManager.default.fileExists(atPath: sshKeyPath) {
                showAlert(title: "提示", message: "请先选择有效的证书/私钥文件。")
                return
            }
            if sshPassword.isEmpty {
                showAlert(title: "提示", message: "请先填写 SSH 登录密码。")
                return
            }
        }

        testToken?.cancel()
        let token = SshTestToken()
        testToken = token

        btnTestSsh.isEnabled = false
        btnTestSsh.title = "测试中..."
        lblTestStatus.textColor = UITheme.primaryBlue
        lblTestStatus.stringValue = "正在连接 \(sshHost):\(sshPort) ..."

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let (ok, msg) = SshTester.runTest(
                sshExe: sshExe,
                authMode: authMode,
                sshHost: sshHost,
                sshPort: sshPort,
                sshUser: sshUser,
                sshKeyPath: sshKeyPath,
                sshPassphrase: sshPassphrase,
                sshPassword: sshPassword,
                token: token
            )
            DispatchQueue.main.async {
                guard let self = self, !token.isCancelled else { return }
                self.btnTestSsh.isEnabled = true
                self.btnTestSsh.title = "测试 SSH 连接"
                if ok {
                    self.lblTestStatus.textColor = UITheme.greenText
                    self.lblTestStatus.stringValue = msg
                } else {
                    self.lblTestStatus.textColor = UITheme.redText
                    self.lblTestStatus.stringValue = "✗ \(msg)"
                }
            }
        }
    }

    @objc private func onSave() {
        let isSsh = (rbSsh.state == .on)
        let listenHost = txtListenHost.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetHost = txtTargetHost.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let listenPort = Int(txtListenPort.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...65535).contains(listenPort) else {
            showAlert(title: "校验失败", message: "监听端口必须是 1 到 65535 之间的整数。")
            return
        }
        guard let targetPort = Int(txtTargetPort.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...65535).contains(targetPort) else {
            showAlert(title: "校验失败", message: "目标端口必须是 1 到 65535 之间的整数。")
            return
        }

        if listenHost.isEmpty {
            showAlert(title: "校验失败", message: "本地监听地址不能为空。")
            return
        }
        if listenHost != "0.0.0.0" && listenHost != "::" && !isValidIPAddress(listenHost) {
            showAlert(title: "校验失败", message: "本地监听地址必须是有效的 IP（例如 0.0.0.0 或 127.0.0.1）。")
            return
        }
        if targetHost.isEmpty {
            showAlert(title: "校验失败", message: isSsh ? "远程目标地址不能为空（通常为 127.0.0.1）。" : "目标地址不能为空。")
            return
        }

        let sshAuthMode = selectedAuthMode()
        let sshHost = txtSshHost.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let sshPortVal = Int(txtSshPort.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 22
        let sshUser = txtSshUser.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var sshKeyPath = txtSshKeyPath.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var sshPassphrase = txtSshPassphrase.stringValue
        var sshPassword = txtSshPassword.stringValue

        if isSsh {
            if sshHost.isEmpty {
                showAlert(title: "校验失败", message: "请填写 SSH 主机地址（IP 或域名）。")
                return
            }
            if !(1...65535).contains(sshPortVal) {
                showAlert(title: "校验失败", message: "SSH 端口必须是 1 到 65535 之间的整数。")
                return
            }
            if sshAuthMode == "password" {
                if sshUser.isEmpty {
                    showAlert(title: "校验失败", message: "请填写 SSH 用户名。")
                    return
                }
                if sshPassword.isEmpty {
                    showAlert(title: "校验失败", message: "账号 + 密码模式下请填写 SSH 密码。")
                    return
                }
                sshKeyPath = ""
                sshPassphrase = ""
            } else if sshAuthMode == "key" {
                if !sshKeyPath.isEmpty && !FileManager.default.fileExists(atPath: sshKeyPath) {
                    showAlert(title: "校验失败", message: "指定的证书/私钥文件不存在：\(sshKeyPath)")
                    return
                }
                sshPassword = ""
            } else if sshAuthMode == "key_password" {
                if sshKeyPath.isEmpty {
                    showAlert(title: "校验失败", message: "证书 + 密码模式下请选择证书/私钥文件。")
                    return
                }
                if !FileManager.default.fileExists(atPath: sshKeyPath) {
                    showAlert(title: "校验失败", message: "指定的证书/私钥文件不存在：\(sshKeyPath)")
                    return
                }
                if sshPassword.isEmpty {
                    showAlert(title: "校验失败", message: "证书 + 密码模式下请填写 SSH 登录密码。")
                    return
                }
            }
        }

        var name = txtName.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            name = isSsh
                ? "SSH \(sshHost):\(targetPort) -> 本地:\(listenPort)"
                : "\(listenPort) -> \(targetHost):\(targetPort)"
        }

        let finalId: String
        if let eid = existingId, !eid.isEmpty {
            finalId = eid
        } else {
            finalId = "rule-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
        }

        resultRule = RuleConfig(
            id: finalId,
            name: name,
            type: isSsh ? "ssh" : "tcp",
            listenHost: listenHost,
            listenPort: listenPort,
            targetHost: targetHost,
            targetPort: targetPort,
            autoStart: chkAutoStart.state == .on,
            sshHost: isSsh ? sshHost : "",
            sshPort: isSsh ? sshPortVal : 22,
            sshUser: isSsh ? sshUser : "",
            sshAuthMode: isSsh ? sshAuthMode : "",
            sshKeyPath: isSsh ? sshKeyPath : "",
            sshPassphrase: isSsh ? sshPassphrase : "",
            sshPassword: isSsh ? sshPassword : ""
        )

        testToken?.cancel()
        window.orderOut(nil)
        NSApp.stopModal(withCode: .OK)
    }

    @objc private func onCancel() {
        testToken?.cancel()
        window.orderOut(nil)
        NSApp.stopModal(withCode: .cancel)
    }

    public func windowWillClose(_ notification: Notification) {
        testToken?.cancel()
        NSApp.stopModal(withCode: .cancel)
    }

    @discardableResult
    public func runModal() -> NSApplication.ModalResponse {
        window.center()
        return NSApp.runModal(for: window)
    }
}

// MARK: - EnvCheckDialog

public final class EnvCheckDialog: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let contentView = FlippedView()
    private let lblHeaderStatus: NSTextField
    private let cardsContainer = FlippedView()
    private let btnRecheck: FlatButton
    private let btnClose: FlatButton
    private var downloadUrls: [Int: String] = [:]

    public init(initialResults: [DepCheckResult]?) {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 380),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        w.title = "运行环境与基础依赖检测"
        w.backgroundColor = .white
        w.appearance = NSAppearance(named: .aqua)
        self.window = w

        self.lblHeaderStatus = makeLabel("", size: 13.5, bold: true)
        self.btnRecheck = FlatButton(title: "重新检测", bgColor: .white, textColor: UITheme.slateSubText, borderColor: UITheme.slateInputBorder, target: nil, action: nil)
        self.btnClose = FlatButton(title: "关闭", bgColor: UITheme.primaryBlue, textColor: .white, borderColor: nil, bold: true, target: nil, action: nil)

        super.init()
        self.window.delegate = self
        self.window.contentView = contentView

        btnRecheck.target = self
        btnRecheck.action = #selector(onRecheck)
        btnClose.target = self
        btnClose.action = #selector(onClose)
        btnClose.keyEquivalent = "\r"

        contentView.addSubview(lblHeaderStatus)
        contentView.addSubview(cardsContainer)
        contentView.addSubview(btnRecheck)
        contentView.addSubview(btnClose)

        render(results: initialResults ?? EnvironmentChecker.checkAll())
    }

    private func render(results: [DepCheckResult]) {
        let hasMissing = EnvironmentChecker.hasMissingDependencies(results)
        lblHeaderStatus.stringValue = hasMissing
            ? "检测到缺少部分基础依赖，可能影响 SSH 转发功能："
            : "所有基础运行环境均已就绪，可正常使用全部功能。"
        lblHeaderStatus.textColor = hasMissing ? UITheme.redText : UITheme.greenText
        lblHeaderStatus.frame = NSRect(x: 20, y: 18, width: 540, height: 22)

        cardsContainer.subviews.forEach { $0.removeFromSuperview() }
        downloadUrls.removeAll()

        var cy: CGFloat = 0
        let cardWidth: CGFloat = 540
        for (idx, item) in results.enumerated() {
            let card = ColorBoxView()
            card.fillColor = item.installed ? UITheme.slateBg : UITheme.redBg
            card.borderColor = item.installed ? UITheme.slateBorder : UITheme.redBorder
            card.cornerRadius = 6

            var iy: CGFloat = 10
            let lblTitle = makeLabel("\(item.installed ? "✓" : "✗")  \(item.name)", size: 13, bold: true, color: item.installed ? UITheme.greenText : UITheme.redText)
            lblTitle.frame = NSRect(x: 12, y: iy, width: cardWidth - 24, height: 20)
            card.addSubview(lblTitle)
            iy += 23

            let lblDetail = makeLabel("状态：\(item.versionOrDetail)   |   用途：\(item.requiredFor)", size: 12, color: UITheme.slateSubText)
            lblDetail.frame = NSRect(x: 12, y: iy, width: cardWidth - 24, height: 18)
            card.addSubview(lblDetail)
            iy += 21

            if !item.executablePath.isEmpty {
                let lblPath = makeLabel("路径：\(item.executablePath)", size: 11.5, color: UITheme.slateMuted)
                lblPath.lineBreakMode = .byTruncatingMiddle
                lblPath.frame = NSRect(x: 12, y: iy, width: cardWidth - 24, height: 16)
                card.addSubview(lblPath)
                iy += 20
            }

            if !item.installed {
                if let hint = item.installHint {
                    let lblHint = makeLabel("安装建议：\(hint)", size: 11.5, color: UITheme.redText)
                    lblHint.frame = NSRect(x: 12, y: iy, width: cardWidth - 24, height: 16)
                    card.addSubview(lblHint)
                    iy += 20
                }
                let btnUrl = FlatButton(
                    title: "打开官方下载页",
                    bgColor: .white,
                    textColor: UITheme.primaryBlue,
                    borderColor: NSColor(calibratedRed: 147/255, green: 197/255, blue: 253/255, alpha: 1),
                    fontSize: 12,
                    target: self,
                    action: #selector(onOpenUrl(_:))
                )
                btnUrl.tag = idx
                downloadUrls[idx] = item.downloadUrl
                btnUrl.frame = NSRect(x: 12, y: iy + 4, width: 120, height: 26)
                card.addSubview(btnUrl)
                iy += 34
            }

            iy += 6
            card.frame = NSRect(x: 0, y: cy, width: cardWidth, height: iy)
            cardsContainer.addSubview(card)
            cy += iy + 10
        }

        cardsContainer.frame = NSRect(x: 20, y: 50, width: cardWidth, height: cy)

        let btnY = 50 + cy + 8
        btnRecheck.frame = NSRect(x: 372, y: btnY, width: 92, height: 32)
        btnClose.frame = NSRect(x: 472, y: btnY, width: 88, height: 32)

        let totalHeight = btnY + 48
        let newSize = NSSize(width: 580, height: totalHeight)
        window.setContentSize(newSize)
        contentView.frame = NSRect(origin: .zero, size: newSize)
    }

    @objc private func onOpenUrl(_ sender: NSButton) {
        if let url = downloadUrls[sender.tag] {
            EnvironmentChecker.openUrl(url)
        }
    }

    @objc private func onRecheck() {
        render(results: EnvironmentChecker.checkAll())
    }

    @objc private func onClose() {
        window.orderOut(nil)
        NSApp.stopModal(withCode: .OK)
    }

    public func windowWillClose(_ notification: Notification) {
        NSApp.stopModal(withCode: .cancel)
    }

    public func runModal() {
        window.center()
        NSApp.runModal(for: window)
    }
}

// MARK: - ConnectionsDialog

public final class ConnectionsDialog: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let window: NSWindow
    private let getInstances: () -> [ForwarderInstance]
    private var selectedRuleId: String? // nil means all rules

    private var cmbRuleFilter: NSPopUpButton!
    private var lblSummary: NSTextField!
    private var tableView: NSTableView!
    private var btnCloseSelected: FlatButton!
    private var btnCloseAll: FlatButton!

    private var ruleIdsInDropdown: [String?] = [nil]
    private var connections: [ConnectionSnapshot] = []
    private var refreshTimer: Timer?

    public init(getInstances: @escaping () -> [ForwarderInstance], initialRuleId: String? = nil) {
        self.getInstances = getInstances
        self.selectedRuleId = initialRuleId

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 500),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        w.title = "活跃连接管理（查看 / 断开连接）"
        w.minSize = NSSize(width: 740, height: 360)
        w.backgroundColor = UITheme.slateBg
        w.appearance = NSAppearance(named: .aqua)
        self.window = w
        super.init()
        self.window.delegate = self

        buildUi()
        rebuildFilterDropdown()
        refreshConnections()

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshConnections()
        }
    }

    private func buildUi() {
        let root = NSView(frame: window.contentView!.bounds)
        root.autoresizingMask = [.width, .height]
        window.contentView = root

        let topBar = ColorBoxView()
        topBar.fillColor = .white
        topBar.bottomBorderColor = UITheme.slateBorder
        topBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(topBar)

        let lblFilter = makeLabel("筛选规则：", size: 12.5, color: UITheme.slateSubText)
        lblFilter.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(lblFilter)

        cmbRuleFilter = NSPopUpButton(frame: .zero, pullsDown: false)
        cmbRuleFilter.font = NSFont.systemFont(ofSize: 12.5)
        cmbRuleFilter.target = self
        cmbRuleFilter.action = #selector(onFilterChanged)
        cmbRuleFilter.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(cmbRuleFilter)

        let btnRefresh = FlatButton(title: "刷新", bgColor: UITheme.slateLight, textColor: UITheme.slateText, borderColor: UITheme.slateInputBorder, fontSize: 12.5, target: self, action: #selector(onRefresh))
        btnRefresh.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(btnRefresh)

        btnCloseSelected = FlatButton(title: "断开选中连接", bgColor: UITheme.redBg, textColor: UITheme.redText, borderColor: UITheme.redBorder, fontSize: 12.5, target: self, action: #selector(onCloseSelected))
        btnCloseSelected.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(btnCloseSelected)

        btnCloseAll = FlatButton(title: "断开当前全部连接", bgColor: UITheme.redDot, textColor: .white, borderColor: nil, fontSize: 12.5, bold: true, target: self, action: #selector(onCloseAll))
        btnCloseAll.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(btnCloseAll)

        // Table
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .noBorder
        scroll.backgroundColor = .white
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scroll)

        tableView = NSTableView()
        tableView.backgroundColor = .white
        tableView.gridStyleMask = [.solidHorizontalGridLineMask]
        tableView.gridColor = UITheme.slateBorder
        tableView.rowHeight = 30
        tableView.allowsMultipleSelection = true
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self

        let cols: [(String, String, CGFloat, CGFloat)] = [
            ("colId", "ID", 64, 52),
            ("colRule", "规则名称", 150, 90),
            ("colType", "类型", 52, 46),
            ("colClient", "客户端地址", 155, 110),
            ("colTarget", "目标地址", 185, 120),
            ("colState", "状态", 78, 66),
            ("colDuration", "连接时长", 78, 66),
            ("colTraffic", "流量 (↑ / ↓)", 130, 95)
        ]
        for (id, title, w, minW) in cols {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title
            c.width = w
            c.minWidth = minW
            c.resizingMask = .userResizingMask
            tableView.addTableColumn(c)
        }

        let menu = NSMenu()
        let miCloseSel = NSMenuItem(title: "断开选中连接", action: #selector(onContextCloseSelected), keyEquivalent: "")
        miCloseSel.target = self
        let miCloseRule = NSMenuItem(title: "断开该规则全部连接", action: #selector(onContextCloseRule), keyEquivalent: "")
        miCloseRule.target = self
        menu.addItem(miCloseSel)
        menu.addItem(miCloseRule)
        tableView.menu = menu

        scroll.documentView = tableView

        // Bottom bar
        let bottomBar = ColorBoxView()
        bottomBar.fillColor = .white
        bottomBar.topBorderColor = UITheme.slateBorder
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(bottomBar)

        lblSummary = makeLabel("当前显示活跃连接: 0   |   全局活跃连接: 0", size: 12, color: UITheme.slateSubText)
        lblSummary.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(lblSummary)

        let btnClose = FlatButton(title: "关闭", bgColor: .white, textColor: UITheme.slateSubText, borderColor: UITheme.slateInputBorder, fontSize: 12.5, target: self, action: #selector(onCloseDialog))
        btnClose.keyEquivalent = "\u{1b}"
        btnClose.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(btnClose)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: root.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 50),

            lblFilter.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 14),
            lblFilter.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            cmbRuleFilter.leadingAnchor.constraint(equalTo: lblFilter.trailingAnchor, constant: 4),
            cmbRuleFilter.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            cmbRuleFilter.widthAnchor.constraint(greaterThanOrEqualToConstant: 240),
            cmbRuleFilter.widthAnchor.constraint(lessThanOrEqualToConstant: 340),

            btnRefresh.leadingAnchor.constraint(equalTo: cmbRuleFilter.trailingAnchor, constant: 10),
            btnRefresh.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            btnRefresh.widthAnchor.constraint(equalToConstant: 60),
            btnRefresh.heightAnchor.constraint(equalToConstant: 28),

            btnCloseAll.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -14),
            btnCloseAll.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            btnCloseAll.widthAnchor.constraint(equalToConstant: 128),
            btnCloseAll.heightAnchor.constraint(equalToConstant: 28),

            btnCloseSelected.trailingAnchor.constraint(equalTo: btnCloseAll.leadingAnchor, constant: -8),
            btnCloseSelected.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            btnCloseSelected.widthAnchor.constraint(equalToConstant: 104),
            btnCloseSelected.heightAnchor.constraint(equalToConstant: 28),

            scroll.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),

            bottomBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            bottomBar.heightAnchor.constraint(equalToConstant: 42),

            lblSummary.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor, constant: 14),
            lblSummary.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),

            btnClose.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -14),
            btnClose.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
            btnClose.widthAnchor.constraint(equalToConstant: 80),
            btnClose.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    private func rebuildFilterDropdown() {
        let insts = getInstances()
        cmbRuleFilter.removeAllItems()
        ruleIdsInDropdown = [nil]
        cmbRuleFilter.addItem(withTitle: "全部规则")

        var selectIdx = 0
        for (i, inst) in insts.enumerated() {
            let tag = inst.rule.isSsh ? "SSH" : "TCP"
            cmbRuleFilter.addItem(withTitle: "[\(tag)] \(inst.rule.name) (:\(inst.rule.listenPort))")
            ruleIdsInDropdown.append(inst.rule.id)
            if inst.rule.id == selectedRuleId {
                selectIdx = i + 1
            }
        }
        cmbRuleFilter.selectItem(at: selectIdx)
        selectedRuleId = ruleIdsInDropdown[selectIdx]
    }

    private func refreshConnections() {
        let prevSelectedKeys: Set<String> = Set(tableView.selectedRowIndexes.compactMap { idx in
            guard idx >= 0 && idx < connections.count else { return nil }
            let c = connections[idx]
            return "\(c.ruleId)#\(c.id)"
        })

        let insts = getInstances()
        var totalGlobal = 0
        var filtered: [ConnectionSnapshot] = []

        for inst in insts {
            let conns = inst.getActiveConnections()
            totalGlobal += conns.count
            if selectedRuleId == nil || inst.rule.id == selectedRuleId {
                filtered.append(contentsOf: conns)
            }
        }

        connections = filtered
        tableView.reloadData()

        if !prevSelectedKeys.isEmpty {
            let newIndices = NSMutableIndexSet()
            for (idx, c) in connections.enumerated() {
                if prevSelectedKeys.contains("\(c.ruleId)#\(c.id)") {
                    newIndices.add(idx)
                }
            }
            if newIndices.count > 0 {
                tableView.selectRowIndexes(newIndices as IndexSet, byExtendingSelection: false)
            }
        }

        lblSummary.stringValue = "当前显示活跃连接: \(connections.count)   |   全局活跃连接: \(totalGlobal)   （TCP 可单条断开，SSH 断开将重置隧道）"
        btnCloseAll.isEnabled = !connections.isEmpty
    }

    @objc private func onFilterChanged() {
        let idx = cmbRuleFilter.indexOfSelectedItem
        if idx >= 0 && idx < ruleIdsInDropdown.count {
            selectedRuleId = ruleIdsInDropdown[idx]
        } else {
            selectedRuleId = nil
        }
        refreshConnections()
    }

    @objc private func onRefresh() {
        refreshConnections()
    }

    @objc private func onCloseSelected() {
        closeRows(tableView.selectedRowIndexes)
    }

    @objc private func onContextCloseSelected() {
        let rows: IndexSet
        if tableView.clickedRow >= 0 && !tableView.selectedRowIndexes.contains(tableView.clickedRow) {
            rows = IndexSet(integer: tableView.clickedRow)
        } else {
            rows = tableView.selectedRowIndexes
        }
        closeRows(rows)
    }

    private func closeRows(_ rows: IndexSet) {
        guard !rows.isEmpty else {
            showAlert(title: "提示", message: "请先在列表中选择要断开的连接。", style: .informational)
            return
        }
        let instMap = Dictionary(uniqueKeysWithValues: getInstances().map { ($0.rule.id, $0) })
        var sshRulesToReset: [ForwarderInstance] = []
        var seenSsh = Set<String>()

        for row in rows where row >= 0 && row < connections.count {
            let c = connections[row]
            guard let inst = instMap[c.ruleId] else { continue }
            if c.canCloseIndividually {
                inst.closeConnection(id: c.id)
            } else if !seenSsh.contains(c.ruleId) {
                seenSsh.insert(c.ruleId)
                sshRulesToReset.append(inst)
            }
        }

        if !sshRulesToReset.isEmpty {
            let names = sshRulesToReset.map { $0.rule.name }.joined(separator: "、")
            let alert = NSAlert()
            alert.messageText = "断开 SSH 隧道连接"
            alert.informativeText = "SSH 隧道连接由 ssh 进程托管，无法仅断开单条连接。\n是否重置以下 SSH 隧道以断开其全部活动连接？\n\n\(names)"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "重置隧道")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn {
                for inst in sshRulesToReset {
                    inst.closeAllConnections()
                }
            }
        }

        refreshConnections()
    }

    @objc private func onContextCloseRule() {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard row >= 0 && row < connections.count else { return }
        let targetRuleId = connections[row].ruleId
        if let inst = getInstances().first(where: { $0.rule.id == targetRuleId }) {
            inst.closeAllConnections()
            refreshConnections()
        }
    }

    @objc private func onCloseAll() {
        guard !connections.isEmpty else { return }
        let scopeDesc = selectedRuleId == nil ? "全部规则" : "当前筛选规则"
        let alert = NSAlert()
        alert.messageText = "确认断开全部连接"
        alert.informativeText = "确定要断开「\(scopeDesc)」下的全部 \(connections.count) 条活跃连接吗？\n（TCP 规则监听端口会保持运行；SSH 规则将自动重连隧道。）"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "全部断开")
        alert.addButton(withTitle: "取消")
        if alert.runModal() != .alertFirstButtonReturn { return }

        let insts = getInstances()
        for inst in insts {
            if selectedRuleId == nil || inst.rule.id == selectedRuleId {
                if inst.activeConnections > 0 {
                    inst.closeAllConnections()
                }
            }
        }
        refreshConnections()
    }

    @objc private func onCloseDialog() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        window.orderOut(nil)
        NSApp.stopModal(withCode: .OK)
    }

    public func windowWillClose(_ notification: Notification) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        NSApp.stopModal(withCode: .cancel)
    }

    public func numberOfRows(in tableView: NSTableView) -> Int {
        return connections.count
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let colId = tableColumn?.identifier.rawValue, row < connections.count else { return nil }
        let c = connections[row]

        let cell = NSTableCellView()
        let tf = NSTextField(labelWithString: "")
        tf.lineBreakMode = .byTruncatingTail
        tf.font = NSFont.systemFont(ofSize: 12)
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
        case "colId":
            tf.stringValue = c.isSsh ? "SSH-\(c.id)" : "#\(c.id)"
            tf.textColor = UITheme.slateMuted
        case "colRule":
            tf.stringValue = c.ruleName
        case "colType":
            tf.stringValue = c.isSsh ? "SSH" : "TCP"
            tf.textColor = c.isSsh ? UITheme.purpleText : UITheme.primaryBlue
            tf.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        case "colClient":
            tf.stringValue = c.clientAddress
            tf.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        case "colTarget":
            tf.stringValue = c.targetAddress
            tf.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        case "colState":
            tf.stringValue = c.state
            tf.textColor = c.state == "关闭中" ? UITheme.redDot : UITheme.greenDot
            tf.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        case "colDuration":
            tf.stringValue = c.isSsh ? "-" : formatDuration(Date().timeIntervalSince(c.connectedAt))
            tf.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        case "colTraffic":
            tf.stringValue = c.isSsh ? "-" : "↑ \(formatBytes(c.bytesIn)) / ↓ \(formatBytes(c.bytesOut))"
        default:
            break
        }
        return cell
    }

    public func runModal() {
        window.center()
        NSApp.runModal(for: window)
    }
}

// MARK: - ConnectionsDialog

public final class ConnectionsDialog: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let window: NSWindow
    private let getInstances: () -> [ForwarderInstance]
    private var selectedRuleId: String? // nil means all rules

    private var cmbRuleFilter: NSPopUpButton!
    private var lblSummary: NSTextField!
    private var tableView: NSTableView!
    private var btnCloseSelected: FlatButton!
    private var btnCloseAll: FlatButton!

    private var ruleIdsInDropdown: [String?] = [nil]
    private var connections: [ConnectionSnapshot] = []
    private var refreshTimer: Timer?

    public init(getInstances: @escaping () -> [ForwarderInstance], initialRuleId: String? = nil) {
        self.getInstances = getInstances
        self.selectedRuleId = initialRuleId

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 500),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        w.title = "活跃连接管理（查看 / 断开连接）"
        w.minSize = NSSize(width: 740, height: 360)
        w.backgroundColor = UITheme.slateBg
        w.appearance = NSAppearance(named: .aqua)
        self.window = w
        super.init()
        self.window.delegate = self

        buildUi()
        rebuildFilterDropdown()
        refreshConnections()

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshConnections()
        }
    }

    private func buildUi() {
        let root = NSView(frame: window.contentView!.bounds)
        root.autoresizingMask = [.width, .height]
        window.contentView = root

        let topBar = ColorBoxView()
        topBar.fillColor = .white
        topBar.bottomBorderColor = UITheme.slateBorder
        topBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(topBar)

        let lblFilter = makeLabel("筛选规则：", size: 12.5, color: UITheme.slateSubText)
        lblFilter.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(lblFilter)

        cmbRuleFilter = NSPopUpButton(frame: .zero, pullsDown: false)
        cmbRuleFilter.font = NSFont.systemFont(ofSize: 12.5)
        cmbRuleFilter.target = self
        cmbRuleFilter.action = #selector(onFilterChanged)
        cmbRuleFilter.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(cmbRuleFilter)

        let btnRefresh = FlatButton(title: "刷新", bgColor: UITheme.slateLight, textColor: UITheme.slateText, borderColor: UITheme.slateInputBorder, fontSize: 12.5, target: self, action: #selector(onRefresh))
        btnRefresh.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(btnRefresh)

        btnCloseSelected = FlatButton(title: "断开选中连接", bgColor: UITheme.redBg, textColor: UITheme.redText, borderColor: UITheme.redBorder, fontSize: 12.5, target: self, action: #selector(onCloseSelected))
        btnCloseSelected.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(btnCloseSelected)

        btnCloseAll = FlatButton(title: "断开当前全部连接", bgColor: UITheme.redDot, textColor: .white, borderColor: nil, fontSize: 12.5, bold: true, target: self, action: #selector(onCloseAll))
        btnCloseAll.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(btnCloseAll)

        // Table
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .noBorder
        scroll.backgroundColor = .white
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scroll)

        tableView = NSTableView()
        tableView.backgroundColor = .white
        tableView.gridStyleMask = [.solidHorizontalGridLineMask]
        tableView.gridColor = UITheme.slateBorder
        tableView.rowHeight = 30
        tableView.allowsMultipleSelection = true
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self

        let cols: [(String, String, CGFloat, CGFloat)] = [
            ("colId", "ID", 64, 52),
            ("colRule", "规则名称", 150, 90),
            ("colType", "类型", 52, 46),
            ("colClient", "客户端地址", 155, 110),
            ("colTarget", "目标地址", 185, 120),
            ("colState", "状态", 78, 66),
            ("colDuration", "连接时长", 78, 66),
            ("colTraffic", "流量 (↑ / ↓)", 130, 95)
        ]
        for (id, title, w, minW) in cols {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title
            c.width = w
            c.minWidth = minW
            c.resizingMask = .userResizingMask
            tableView.addTableColumn(c)
        }

        let menu = NSMenu()
        let miCloseSel = NSMenuItem(title: "断开选中连接", action: #selector(onContextCloseSelected), keyEquivalent: "")
        miCloseSel.target = self
        let miCloseRule = NSMenuItem(title: "断开该规则全部连接", action: #selector(onContextCloseRule), keyEquivalent: "")
        miCloseRule.target = self
        menu.addItem(miCloseSel)
        menu.addItem(miCloseRule)
        tableView.menu = menu

        scroll.documentView = tableView

        // Bottom bar
        let bottomBar = ColorBoxView()
        bottomBar.fillColor = .white
        bottomBar.topBorderColor = UITheme.slateBorder
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(bottomBar)

        lblSummary = makeLabel("当前显示活跃连接: 0   |   全局活跃连接: 0", size: 12, color: UITheme.slateSubText)
        lblSummary.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(lblSummary)

        let btnClose = FlatButton(title: "关闭", bgColor: .white, textColor: UITheme.slateSubText, borderColor: UITheme.slateInputBorder, fontSize: 12.5, target: self, action: #selector(onCloseDialog))
        btnClose.keyEquivalent = "\u{1b}"
        btnClose.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(btnClose)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: root.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 50),

            lblFilter.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 14),
            lblFilter.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            cmbRuleFilter.leadingAnchor.constraint(equalTo: lblFilter.trailingAnchor, constant: 4),
            cmbRuleFilter.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            cmbRuleFilter.widthAnchor.constraint(greaterThanOrEqualToConstant: 240),
            cmbRuleFilter.widthAnchor.constraint(lessThanOrEqualToConstant: 340),

            btnRefresh.leadingAnchor.constraint(equalTo: cmbRuleFilter.trailingAnchor, constant: 10),
            btnRefresh.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            btnRefresh.widthAnchor.constraint(equalToConstant: 60),
            btnRefresh.heightAnchor.constraint(equalToConstant: 28),

            btnCloseAll.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -14),
            btnCloseAll.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            btnCloseAll.widthAnchor.constraint(equalToConstant: 128),
            btnCloseAll.heightAnchor.constraint(equalToConstant: 28),

            btnCloseSelected.trailingAnchor.constraint(equalTo: btnCloseAll.leadingAnchor, constant: -8),
            btnCloseSelected.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            btnCloseSelected.widthAnchor.constraint(equalToConstant: 104),
            btnCloseSelected.heightAnchor.constraint(equalToConstant: 28),

            scroll.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),

            bottomBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            bottomBar.heightAnchor.constraint(equalToConstant: 42),

            lblSummary.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor, constant: 14),
            lblSummary.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),

            btnClose.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -14),
            btnClose.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
            btnClose.widthAnchor.constraint(equalToConstant: 80),
            btnClose.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    private func rebuildFilterDropdown() {
        let insts = getInstances()
        cmbRuleFilter.removeAllItems()
        ruleIdsInDropdown = [nil]
        cmbRuleFilter.addItem(withTitle: "全部规则")

        var selectIdx = 0
        for (i, inst) in insts.enumerated() {
            let tag = inst.rule.isSsh ? "SSH" : "TCP"
            cmbRuleFilter.addItem(withTitle: "[\(tag)] \(inst.rule.name) (:\(inst.rule.listenPort))")
            ruleIdsInDropdown.append(inst.rule.id)
            if inst.rule.id == selectedRuleId {
                selectIdx = i + 1
            }
        }
        cmbRuleFilter.selectItem(at: selectIdx)
        selectedRuleId = ruleIdsInDropdown[selectIdx]
    }

    private func refreshConnections() {
        let prevSelectedKeys: Set<String> = Set(tableView.selectedRowIndexes.compactMap { idx in
            guard idx >= 0 && idx < connections.count else { return nil }
            let c = connections[idx]
            return "\(c.ruleId)#\(c.id)"
        })

        let insts = getInstances()
        var totalGlobal = 0
        var filtered: [ConnectionSnapshot] = []

        for inst in insts {
            let conns = inst.getActiveConnections()
            totalGlobal += conns.count
            if selectedRuleId == nil || inst.rule.id == selectedRuleId {
                filtered.append(contentsOf: conns)
            }
        }

        connections = filtered
        tableView.reloadData()

        if !prevSelectedKeys.isEmpty {
            let newIndices = NSMutableIndexSet()
            for (idx, c) in connections.enumerated() {
                if prevSelectedKeys.contains("\(c.ruleId)#\(c.id)") {
                    newIndices.add(idx)
                }
            }
            if newIndices.count > 0 {
                tableView.selectRowIndexes(newIndices as IndexSet, byExtendingSelection: false)
            }
        }

        lblSummary.stringValue = "当前显示活跃连接: \(connections.count)   |   全局活跃连接: \(totalGlobal)   （TCP 可单条断开，SSH 断开将重置隧道）"
        btnCloseAll.isEnabled = !connections.isEmpty
    }

    @objc private func onFilterChanged() {
        let idx = cmbRuleFilter.indexOfSelectedItem
        if idx >= 0 && idx < ruleIdsInDropdown.count {
            selectedRuleId = ruleIdsInDropdown[idx]
        } else {
            selectedRuleId = nil
        }
        refreshConnections()
    }

    @objc private func onRefresh() {
        refreshConnections()
    }

    @objc private func onCloseSelected() {
        closeRows(tableView.selectedRowIndexes)
    }

    @objc private func onContextCloseSelected() {
        let rows: IndexSet
        if tableView.clickedRow >= 0 && !tableView.selectedRowIndexes.contains(tableView.clickedRow) {
            rows = IndexSet(integer: tableView.clickedRow)
        } else {
            rows = tableView.selectedRowIndexes
        }
        closeRows(rows)
    }

    private func closeRows(_ rows: IndexSet) {
        guard !rows.isEmpty else {
            showAlert(title: "提示", message: "请先在列表中选择要断开的连接。", style: .informational)
            return
        }
        let instMap = Dictionary(uniqueKeysWithValues: getInstances().map { ($0.rule.id, $0) })
        var sshRulesToReset: [ForwarderInstance] = []
        var seenSsh = Set<String>()

        for row in rows where row >= 0 && row < connections.count {
            let c = connections[row]
            guard let inst = instMap[c.ruleId] else { continue }
            if c.canCloseIndividually {
                inst.closeConnection(id: c.id)
            } else if !seenSsh.contains(c.ruleId) {
                seenSsh.insert(c.ruleId)
                sshRulesToReset.append(inst)
            }
        }

        if !sshRulesToReset.isEmpty {
            let names = sshRulesToReset.map { $0.rule.name }.joined(separator: "、")
            let alert = NSAlert()
            alert.messageText = "断开 SSH 隧道连接"
            alert.informativeText = "SSH 隧道连接由 ssh 进程托管，无法仅断开单条连接。\n是否重置以下 SSH 隧道以断开其全部活动连接？\n\n\(names)"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "重置隧道")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn {
                for inst in sshRulesToReset {
                    inst.closeAllConnections()
                }
            }
        }

        refreshConnections()
    }

    @objc private func onContextCloseRule() {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard row >= 0 && row < connections.count else { return }
        let targetRuleId = connections[row].ruleId
        if let inst = getInstances().first(where: { $0.rule.id == targetRuleId }) {
            inst.closeAllConnections()
            refreshConnections()
        }
    }

    @objc private func onCloseAll() {
        guard !connections.isEmpty else { return }
        let scopeDesc = selectedRuleId == nil ? "全部规则" : "当前筛选规则"
        let alert = NSAlert()
        alert.messageText = "确认断开全部连接"
        alert.informativeText = "确定要断开「\(scopeDesc)」下的全部 \(connections.count) 条活跃连接吗？\n（TCP 规则监听端口会保持运行；SSH 规则将自动重连隧道。）"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "全部断开")
        alert.addButton(withTitle: "取消")
        if alert.runModal() != .alertFirstButtonReturn { return }

        let insts = getInstances()
        for inst in insts {
            if selectedRuleId == nil || inst.rule.id == selectedRuleId {
                if inst.activeConnections > 0 {
                    inst.closeAllConnections()
                }
            }
        }
        refreshConnections()
    }

    @objc private func onCloseDialog() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        window.orderOut(nil)
        NSApp.stopModal(withCode: .OK)
    }

    public func windowWillClose(_ notification: Notification) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        NSApp.stopModal(withCode: .cancel)
    }

    public func numberOfRows(in tableView: NSTableView) -> Int {
        return connections.count
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let colId = tableColumn?.identifier.rawValue, row < connections.count else { return nil }
        let c = connections[row]

        let cell = NSTableCellView()
        let tf = NSTextField(labelWithString: "")
        tf.lineBreakMode = .byTruncatingTail
        tf.font = NSFont.systemFont(ofSize: 12)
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
        case "colId":
            tf.stringValue = c.isSsh ? "SSH-\(c.id)" : "#\(c.id)"
            tf.textColor = UITheme.slateMuted
        case "colRule":
            tf.stringValue = c.ruleName
        case "colType":
            tf.stringValue = c.isSsh ? "SSH" : "TCP"
            tf.textColor = c.isSsh ? UITheme.purpleText : UITheme.primaryBlue
            tf.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        case "colClient":
            tf.stringValue = c.clientAddress
            tf.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        case "colTarget":
            tf.stringValue = c.targetAddress
            tf.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        case "colState":
            tf.stringValue = c.state
            tf.textColor = c.state == "关闭中" ? UITheme.redDot : UITheme.greenDot
            tf.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        case "colDuration":
            tf.stringValue = c.isSsh ? "-" : formatDuration(Date().timeIntervalSince(c.connectedAt))
            tf.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        case "colTraffic":
            tf.stringValue = c.isSsh ? "-" : "↑ \(formatBytes(c.bytesIn)) / ↓ \(formatBytes(c.bytesOut))"
        default:
            break
        }
        return cell
    }

    public func runModal() {
        window.center()
        NSApp.runModal(for: window)
    }
}

// MARK: - WebDavSyncDialog

public final class WebDavSyncDialog: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let contentView = FlippedView()

    private let getRules: () -> [RuleConfig]
    private let applyRules: ([RuleConfig], Bool) -> Void
    private let logCallback: (String, String, Bool) -> Void

    private var txtUrl: NSTextField!
    private var txtUser: NSTextField!
    private var txtPass: NSSecureTextField!
    private var txtMasterPass: NSSecureTextField!
    private var chkSaveConfig: NSButton!
    private var btnTest: FlatButton!
    private var btnUpload: FlatButton!
    private var btnDownload: FlatButton!
    private var lblStatus: NSTextField!
    private var isClosed = false

    public init(
        getRules: @escaping () -> [RuleConfig],
        applyRules: @escaping ([RuleConfig], Bool) -> Void,
        log: @escaping (String, String, Bool) -> Void
    ) {
        self.getRules = getRules
        self.applyRules = applyRules
        self.logCallback = log

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 556, height: 356),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        w.title = "WebDAV 云同步（端到端加密 · 含证书）"
        w.backgroundColor = .white
        w.appearance = NSAppearance(named: .aqua)
        self.window = w
        super.init()
        self.window.delegate = self

        contentView.frame = w.contentView!.bounds
        w.contentView = contentView

        buildUi()
    }

    private func buildUi() {
        let saved = loadSyncConfig()
        var y: CGFloat = 20

        let lblUrl = makeLabel("WebDAV 地址：")
        lblUrl.frame = NSRect(x: 22, y: y + 3, width: 102, height: 20)
        contentView.addSubview(lblUrl)
        txtUrl = makeTextField((saved.webdavUrl?.isEmpty == false) ? saved.webdavUrl! : "https://dav.jianguoyun.com/dav/PortForwardManager/")
        txtUrl.frame = NSRect(x: 126, y: y, width: 408, height: 26)
        contentView.addSubview(txtUrl)
        y += 36

        let lblUser = makeLabel("WebDAV 账号：")
        lblUser.frame = NSRect(x: 22, y: y + 3, width: 102, height: 20)
        contentView.addSubview(lblUser)
        txtUser = makeTextField(saved.username ?? "")
        txtUser.frame = NSRect(x: 126, y: y, width: 408, height: 26)
        contentView.addSubview(txtUser)
        y += 36

        let lblPass = makeLabel("应用密码：")
        lblPass.frame = NSRect(x: 22, y: y + 3, width: 102, height: 20)
        contentView.addSubview(lblPass)
        txtPass = makeSecureField(saved.password ?? "")
        txtPass.frame = NSRect(x: 126, y: y, width: 408, height: 26)
        contentView.addSubview(txtPass)
        y += 36

        let lblMaster = makeLabel("同步主密码：")
        lblMaster.frame = NSRect(x: 22, y: y + 3, width: 102, height: 20)
        contentView.addSubview(lblMaster)
        txtMasterPass = makeSecureField(saved.masterPassword ?? "")
        txtMasterPass.frame = NSRect(x: 126, y: y, width: 408, height: 26)
        contentView.addSubview(txtMasterPass)
        y += 34

        let lblHint = makeLabel(
            "安全说明：所有规则及 SSH 证书/私钥均先在本地使用「同步主密码」通过 AES-256 加密后再上传，云端无法查看明文。换机拉取后证书会自动还原至本机 keys 目录（权限 0600）并修正路径，与 Windows 版本完全互通。",
            size: 11.5,
            color: UITheme.slateMuted
        )
        lblHint.frame = NSRect(x: 126, y: y, width: 408, height: 48)
        contentView.addSubview(lblHint)
        y += 54

        chkSaveConfig = NSButton(checkboxWithTitle: "记住 WebDAV 与主密码到本机 sync.json", target: nil, action: nil)
        chkSaveConfig.font = NSFont.systemFont(ofSize: 12.5)
        chkSaveConfig.state = .on
        chkSaveConfig.frame = NSRect(x: 126, y: y, width: 380, height: 20)
        contentView.addSubview(chkSaveConfig)
        y += 32

        btnTest = FlatButton(title: "测试连接", bgColor: .white, textColor: UITheme.slateSubText, borderColor: UITheme.slateInputBorder, fontSize: 12.5, target: self, action: #selector(onTest))
        btnTest.frame = NSRect(x: 22, y: y, width: 96, height: 32)
        contentView.addSubview(btnTest)

        btnUpload = FlatButton(title: "上传到云端（加密备份）", bgColor: UITheme.primaryBlue, textColor: .white, borderColor: nil, fontSize: 12.5, bold: true, target: self, action: #selector(onUpload))
        btnUpload.frame = NSRect(x: 126, y: y, width: 196, height: 32)
        contentView.addSubview(btnUpload)

        btnDownload = FlatButton(title: "从云端拉取（解密还原）", bgColor: UITheme.greenSoftBg, textColor: UITheme.greenText, borderColor: UITheme.greenBorder, fontSize: 12.5, target: self, action: #selector(onDownload))
        btnDownload.frame = NSRect(x: 330, y: y, width: 204, height: 32)
        contentView.addSubview(btnDownload)
        y += 42

        let initialStatus = (saved.lastSyncTime?.isEmpty == false)
            ? "上次同步：\(saved.lastSyncTime!)"
            : "提示：支持坚果云、Nextcloud、Alist、群晖等任意标准 WebDAV 服务"
        lblStatus = makeLabel(initialStatus, size: 12, color: UITheme.slateSubText)
        lblStatus.frame = NSRect(x: 22, y: y, width: 512, height: 36)
        contentView.addSubview(lblStatus)
        y += 42

        let btnClose = FlatButton(title: "关闭", bgColor: .white, textColor: UITheme.slateSubText, borderColor: UITheme.slateInputBorder, fontSize: 12.5, target: self, action: #selector(onClose))
        btnClose.keyEquivalent = "\u{1b}"
        btnClose.frame = NSRect(x: 446, y: y, width: 88, height: 30)
        contentView.addSubview(btnClose)
        y += 44

        let size = NSSize(width: 556, height: y)
        window.setContentSize(size)
        contentView.frame = NSRect(origin: .zero, size: size)
    }

    private func loadSyncConfig() -> SyncConfig {
        let path = AppPaths.syncConfigPath
        if let data = try? Data(contentsOf: path),
           let cfg = try? JSONDecoder().decode(SyncConfig.self, from: data) {
            return cfg
        }
        return SyncConfig()
    }

    private func saveSyncConfigIfChecked(lastSyncTime: String) {
        guard chkSaveConfig.state == .on else { return }
        let cfg = SyncConfig(
            webdavUrl: txtUrl.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            username: txtUser.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            password: txtPass.stringValue,
            masterPassword: txtMasterPass.stringValue,
            lastSyncTime: lastSyncTime
        )
        if let data = try? JSONEncoder().encode(cfg) {
            try? data.write(to: AppPaths.syncConfigPath, options: .atomic)
            chmod(AppPaths.syncConfigPath.path, 0o600)
        }
    }

    private func setBusy(_ busy: Bool, text: String, color: NSColor) {
        btnTest.isEnabled = !busy
        btnUpload.isEnabled = !busy
        btnDownload.isEnabled = !busy
        lblStatus.textColor = color
        lblStatus.stringValue = text
    }

    private func validateInputs(requireMasterPass: Bool) -> Bool {
        if txtUrl.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            showAlert(title: "提示", message: "请填写 WebDAV 地址。")
            return false
        }
        if requireMasterPass && txtMasterPass.stringValue.isEmpty {
            showAlert(title: "提示", message: "请填写同步主密码（用于本地 AES-256 加密/解密）。")
            return false
        }
        return true
    }

    @objc private func onTest() {
        guard validateInputs(requireMasterPass: false) else { return }
        let url = txtUrl.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = txtUser.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = txtPass.stringValue

        setBusy(true, text: "正在测试 WebDAV 连接...", color: UITheme.primaryBlue)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let msg = try WebDavClient.testConnection(rawUrl: url, username: user, password: pass)
                DispatchQueue.main.async {
                    guard let self = self, !self.isClosed else { return }
                    self.setBusy(false, text: "✓ \(msg)", color: UITheme.greenText)
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self = self, !self.isClosed else { return }
                    self.setBusy(false, text: "✗ \(error.localizedDescription)", color: UITheme.redText)
                }
            }
        }
    }

    @objc private func onUpload() {
        guard validateInputs(requireMasterPass: true) else { return }
        let url = txtUrl.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = txtUser.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = txtPass.stringValue
        let masterPass = txtMasterPass.stringValue

        setBusy(true, text: "正在打包证书并加密上传...", color: UITheme.primaryBlue)

        let sourceRules = getRules()
        var clonedRules: [RuleConfig] = []
        var keysMap: [String: String] = [:]
        var pathToToken: [String: String] = [:]

        for r in sourceRules {
            var copy = r
            if copy.isSsh, let kp = copy.sshKeyPath, !kp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let fullPath = URL(fileURLWithPath: kp).standardizedFileURL.path
                if FileManager.default.fileExists(atPath: fullPath),
                   let keyBytes = try? Data(contentsOf: URL(fileURLWithPath: fullPath)) {
                    let token: String
                    if let existing = pathToToken[fullPath] {
                        token = existing
                    } else {
                        let safeName = URL(fileURLWithPath: fullPath).lastPathComponent
                        token = "\(copy.id)_\(safeName)"
                        keysMap[token] = keyBytes.base64EncodedString()
                        pathToToken[fullPath] = token
                    }
                    copy.sshKeyPath = "@sync-key:\(token)"
                }
            }
            clonedRules.append(copy)
        }

        let machineName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let payload = SyncPayload(
            version: 1,
            exportedAt: formatTimestamp(),
            machineName: machineName,
            rules: clonedRules,
            keys: keysMap
        )
        let ruleCount = clonedRules.count
        let keyCount = keysMap.count

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let plainBytes = try JSONEncoder().encode(payload)
                let encBytes = try SyncCrypto.encrypt(plaintext: plainBytes, masterPassword: masterPass)
                let uploadedUrl = try WebDavClient.upload(rawUrl: url, username: user, password: pass, data: encBytes)
                DispatchQueue.main.async {
                    guard let self = self, !self.isClosed else { return }
                    let nowStr = formatTimestamp()
                    self.saveSyncConfigIfChecked(lastSyncTime: nowStr)
                    let okMsg = "✓ 上传成功：\(ruleCount) 条规则，\(keyCount) 个证书文件 (\(nowStr))"
                    self.setBusy(false, text: okMsg, color: UITheme.greenText)
                    self.logCallback("sync", "WebDAV 加密上传成功: \(ruleCount) 条规则, \(keyCount) 个证书 -> \(uploadedUrl)", false)
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self = self, !self.isClosed else { return }
                    self.setBusy(false, text: "✗ \(error.localizedDescription)", color: UITheme.redText)
                    self.logCallback("sync", "WebDAV 上传失败: \(error.localizedDescription)", true)
                }
            }
        }
    }

    @objc private func onDownload() {
        guard validateInputs(requireMasterPass: true) else { return }
        let url = txtUrl.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = txtUser.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = txtPass.stringValue
        let masterPass = txtMasterPass.stringValue

        setBusy(true, text: "正在从云端下载并解密...", color: UITheme.primaryBlue)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let encBytes = try WebDavClient.download(rawUrl: url, username: user, password: pass)
                let plainBytes = try SyncCrypto.decrypt(envelope: encBytes, masterPassword: masterPass)
                let payload = try JSONDecoder().decode(SyncPayload.self, from: plainBytes)

                DispatchQueue.main.async {
                    guard let self = self, !self.isClosed else { return }
                    guard var incomingRules = payload.rules else {
                        self.setBusy(false, text: "✗ 云端备份数据为空。", color: UITheme.redText)
                        return
                    }

                    let keyCount = payload.keys?.count ?? 0
                    let alert = NSAlert()
                    alert.messageText = "确认还原云端配置"
                    alert.informativeText = "解密成功！来源机器：\(payload.machineName ?? "未知")（\(payload.exportedAt ?? "")）\n包含 \(incomingRules.count) 条规则，\(keyCount) 个证书文件。\n\n请选择还原方式："
                    alert.alertStyle = .informational
                    alert.addButton(withTitle: "追加合并")
                    alert.addButton(withTitle: "替换清空")
                    alert.addButton(withTitle: "取消")
                    let resp = alert.runModal()
                    if resp == .alertThirdButtonReturn {
                        self.setBusy(false, text: "已取消还原。", color: UITheme.slateSubText)
                        return
                    }

                    var restoredKeyPaths: [String: String] = [:]
                    if let keys = payload.keys, !keys.isEmpty {
                        let keysDir = AppPaths.keysDir
                        try? FileManager.default.createDirectory(at: keysDir, withIntermediateDirectories: true)
                        chmod(keysDir.path, 0o700)
                        for (token, b64) in keys {
                            let safeName = URL(fileURLWithPath: token).lastPathComponent
                            if safeName.isEmpty { continue }
                            guard let keyBytes = Data(base64Encoded: b64) else { continue }
                            let destUrl = keysDir.appendingPathComponent(safeName)
                            do {
                                try keyBytes.write(to: destUrl, options: .atomic)
                                chmod(destUrl.path, 0o600)
                                restoredKeyPaths[token] = destUrl.path
                            } catch {
                                self.logCallback("sync", "还原证书 \(safeName) 失败: \(error.localizedDescription)", true)
                            }
                        }
                    }

                    for i in 0..<incomingRules.count {
                        if incomingRules[i].isSsh,
                           let kp = incomingRules[i].sshKeyPath,
                           kp.hasPrefix("@sync-key:") {
                            let token = String(kp.dropFirst("@sync-key:".count))
                            if let localPath = restoredKeyPaths[token] {
                                incomingRules[i].sshKeyPath = localPath
                            }
                        }
                    }

                    let replaceAll = (resp == .alertSecondButtonReturn)
                    self.applyRules(incomingRules, replaceAll)

                    let nowStr = formatTimestamp()
                    self.saveSyncConfigIfChecked(lastSyncTime: nowStr)
                    let okMsg = "✓ 还原成功：\(incomingRules.count) 条规则，\(restoredKeyPaths.count) 个证书已释放至 keys 目录"
                    self.setBusy(false, text: okMsg, color: UITheme.greenText)
                    self.logCallback("sync", okMsg, false)
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self = self, !self.isClosed else { return }
                    self.setBusy(false, text: "✗ \(error.localizedDescription)", color: UITheme.redText)
                    self.logCallback("sync", "WebDAV 拉取失败: \(error.localizedDescription)", true)
                }
            }
        }
    }

    @objc private func onClose() {
        isClosed = true
        window.orderOut(nil)
        NSApp.stopModal(withCode: .cancel)
    }

    public func windowWillClose(_ notification: Notification) {
        isClosed = true
        NSApp.stopModal(withCode: .cancel)
    }

    public func runModal() {
        window.center()
        NSApp.runModal(for: window)
    }
}

// MARK: - ConnectionsDialog

public final class ConnectionsDialog: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let window: NSWindow
    private let getInstances: () -> [ForwarderInstance]
    private var selectedRuleId: String? // nil means all rules

    private var cmbRuleFilter: NSPopUpButton!
    private var lblSummary: NSTextField!
    private var tableView: NSTableView!
    private var btnCloseSelected: FlatButton!
    private var btnCloseAll: FlatButton!

    private var ruleIdsInDropdown: [String?] = [nil]
    private var connections: [ConnectionSnapshot] = []
    private var refreshTimer: Timer?

    public init(getInstances: @escaping () -> [ForwarderInstance], initialRuleId: String? = nil) {
        self.getInstances = getInstances
        self.selectedRuleId = initialRuleId

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 500),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        w.title = "活跃连接管理（查看 / 断开连接）"
        w.minSize = NSSize(width: 740, height: 360)
        w.backgroundColor = UITheme.slateBg
        w.appearance = NSAppearance(named: .aqua)
        self.window = w
        super.init()
        self.window.delegate = self

        buildUi()
        rebuildFilterDropdown()
        refreshConnections()

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshConnections()
        }
    }

    private func buildUi() {
        let root = NSView(frame: window.contentView!.bounds)
        root.autoresizingMask = [.width, .height]
        window.contentView = root

        let topBar = ColorBoxView()
        topBar.fillColor = .white
        topBar.bottomBorderColor = UITheme.slateBorder
        topBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(topBar)

        let lblFilter = makeLabel("筛选规则：", size: 12.5, color: UITheme.slateSubText)
        lblFilter.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(lblFilter)

        cmbRuleFilter = NSPopUpButton(frame: .zero, pullsDown: false)
        cmbRuleFilter.font = NSFont.systemFont(ofSize: 12.5)
        cmbRuleFilter.target = self
        cmbRuleFilter.action = #selector(onFilterChanged)
        cmbRuleFilter.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(cmbRuleFilter)

        let btnRefresh = FlatButton(title: "刷新", bgColor: UITheme.slateLight, textColor: UITheme.slateText, borderColor: UITheme.slateInputBorder, fontSize: 12.5, target: self, action: #selector(onRefresh))
        btnRefresh.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(btnRefresh)

        btnCloseSelected = FlatButton(title: "断开选中连接", bgColor: UITheme.redBg, textColor: UITheme.redText, borderColor: UITheme.redBorder, fontSize: 12.5, target: self, action: #selector(onCloseSelected))
        btnCloseSelected.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(btnCloseSelected)

        btnCloseAll = FlatButton(title: "断开当前全部连接", bgColor: UITheme.redDot, textColor: .white, borderColor: nil, fontSize: 12.5, bold: true, target: self, action: #selector(onCloseAll))
        btnCloseAll.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(btnCloseAll)

        // Table
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .noBorder
        scroll.backgroundColor = .white
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scroll)

        tableView = NSTableView()
        tableView.backgroundColor = .white
        tableView.gridStyleMask = [.solidHorizontalGridLineMask]
        tableView.gridColor = UITheme.slateBorder
        tableView.rowHeight = 30
        tableView.allowsMultipleSelection = true
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.dataSource = self
        tableView.delegate = self

        let cols: [(String, String, CGFloat, CGFloat)] = [
            ("colId", "ID", 64, 52),
            ("colRule", "规则名称", 150, 90),
            ("colType", "类型", 52, 46),
            ("colClient", "客户端地址", 155, 110),
            ("colTarget", "目标地址", 185, 120),
            ("colState", "状态", 78, 66),
            ("colDuration", "连接时长", 78, 66),
            ("colTraffic", "流量 (↑ / ↓)", 130, 95)
        ]
        for (id, title, w, minW) in cols {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title
            c.width = w
            c.minWidth = minW
            c.resizingMask = .userResizingMask
            tableView.addTableColumn(c)
        }

        let menu = NSMenu()
        let miCloseSel = NSMenuItem(title: "断开选中连接", action: #selector(onContextCloseSelected), keyEquivalent: "")
        miCloseSel.target = self
        let miCloseRule = NSMenuItem(title: "断开该规则全部连接", action: #selector(onContextCloseRule), keyEquivalent: "")
        miCloseRule.target = self
        menu.addItem(miCloseSel)
        menu.addItem(miCloseRule)
        tableView.menu = menu

        scroll.documentView = tableView

        // Bottom bar
        let bottomBar = ColorBoxView()
        bottomBar.fillColor = .white
        bottomBar.topBorderColor = UITheme.slateBorder
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(bottomBar)

        lblSummary = makeLabel("当前显示活跃连接: 0   |   全局活跃连接: 0", size: 12, color: UITheme.slateSubText)
        lblSummary.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(lblSummary)

        let btnClose = FlatButton(title: "关闭", bgColor: .white, textColor: UITheme.slateSubText, borderColor: UITheme.slateInputBorder, fontSize: 12.5, target: self, action: #selector(onCloseDialog))
        btnClose.keyEquivalent = "\u{1b}"
        btnClose.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(btnClose)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: root.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 50),

            lblFilter.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 14),
            lblFilter.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

            cmbRuleFilter.leadingAnchor.constraint(equalTo: lblFilter.trailingAnchor, constant: 4),
            cmbRuleFilter.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            cmbRuleFilter.widthAnchor.constraint(greaterThanOrEqualToConstant: 240),
            cmbRuleFilter.widthAnchor.constraint(lessThanOrEqualToConstant: 340),

            btnRefresh.leadingAnchor.constraint(equalTo: cmbRuleFilter.trailingAnchor, constant: 10),
            btnRefresh.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            btnRefresh.widthAnchor.constraint(equalToConstant: 60),
            btnRefresh.heightAnchor.constraint(equalToConstant: 28),

            btnCloseAll.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -14),
            btnCloseAll.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            btnCloseAll.widthAnchor.constraint(equalToConstant: 128),
            btnCloseAll.heightAnchor.constraint(equalToConstant: 28),

            btnCloseSelected.trailingAnchor.constraint(equalTo: btnCloseAll.leadingAnchor, constant: -8),
            btnCloseSelected.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            btnCloseSelected.widthAnchor.constraint(equalToConstant: 104),
            btnCloseSelected.heightAnchor.constraint(equalToConstant: 28),

            scroll.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),

            bottomBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            bottomBar.heightAnchor.constraint(equalToConstant: 42),

            lblSummary.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor, constant: 14),
            lblSummary.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),

            btnClose.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -14),
            btnClose.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
            btnClose.widthAnchor.constraint(equalToConstant: 80),
            btnClose.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    private func rebuildFilterDropdown() {
        let insts = getInstances()
        cmbRuleFilter.removeAllItems()
        ruleIdsInDropdown = [nil]
        cmbRuleFilter.addItem(withTitle: "全部规则")

        var selectIdx = 0
        for (i, inst) in insts.enumerated() {
            let tag = inst.rule.isSsh ? "SSH" : "TCP"
            cmbRuleFilter.addItem(withTitle: "[\(tag)] \(inst.rule.name) (:\(inst.rule.listenPort))")
            ruleIdsInDropdown.append(inst.rule.id)
            if inst.rule.id == selectedRuleId {
                selectIdx = i + 1
            }
        }
        cmbRuleFilter.selectItem(at: selectIdx)
        selectedRuleId = ruleIdsInDropdown[selectIdx]
    }

    private func refreshConnections() {
        let prevSelectedKeys: Set<String> = Set(tableView.selectedRowIndexes.compactMap { idx in
            guard idx >= 0 && idx < connections.count else { return nil }
            let c = connections[idx]
            return "\(c.ruleId)#\(c.id)"
        })

        let insts = getInstances()
        var totalGlobal = 0
        var filtered: [ConnectionSnapshot] = []

        for inst in insts {
            let conns = inst.getActiveConnections()
            totalGlobal += conns.count
            if selectedRuleId == nil || inst.rule.id == selectedRuleId {
                filtered.append(contentsOf: conns)
            }
        }

        connections = filtered
        tableView.reloadData()

        if !prevSelectedKeys.isEmpty {
            let newIndices = NSMutableIndexSet()
            for (idx, c) in connections.enumerated() {
                if prevSelectedKeys.contains("\(c.ruleId)#\(c.id)") {
                    newIndices.add(idx)
                }
            }
            if newIndices.count > 0 {
                tableView.selectRowIndexes(newIndices as IndexSet, byExtendingSelection: false)
            }
        }

        lblSummary.stringValue = "当前显示活跃连接: \(connections.count)   |   全局活跃连接: \(totalGlobal)   （TCP 可单条断开，SSH 断开将重置隧道）"
        btnCloseAll.isEnabled = !connections.isEmpty
    }

    @objc private func onFilterChanged() {
        let idx = cmbRuleFilter.indexOfSelectedItem
        if idx >= 0 && idx < ruleIdsInDropdown.count {
            selectedRuleId = ruleIdsInDropdown[idx]
        } else {
            selectedRuleId = nil
        }
        refreshConnections()
    }

    @objc private func onRefresh() {
        refreshConnections()
    }

    @objc private func onCloseSelected() {
        closeRows(tableView.selectedRowIndexes)
    }

    @objc private func onContextCloseSelected() {
        let rows: IndexSet
        if tableView.clickedRow >= 0 && !tableView.selectedRowIndexes.contains(tableView.clickedRow) {
            rows = IndexSet(integer: tableView.clickedRow)
        } else {
            rows = tableView.selectedRowIndexes
        }
        closeRows(rows)
    }

    private func closeRows(_ rows: IndexSet) {
        guard !rows.isEmpty else {
            showAlert(title: "提示", message: "请先在列表中选择要断开的连接。", style: .informational)
            return
        }
        let instMap = Dictionary(uniqueKeysWithValues: getInstances().map { ($0.rule.id, $0) })
        var sshRulesToReset: [ForwarderInstance] = []
        var seenSsh = Set<String>()

        for row in rows where row >= 0 && row < connections.count {
            let c = connections[row]
            guard let inst = instMap[c.ruleId] else { continue }
            if c.canCloseIndividually {
                inst.closeConnection(id: c.id)
            } else if !seenSsh.contains(c.ruleId) {
                seenSsh.insert(c.ruleId)
                sshRulesToReset.append(inst)
            }
        }

        if !sshRulesToReset.isEmpty {
            let names = sshRulesToReset.map { $0.rule.name }.joined(separator: "、")
            let alert = NSAlert()
            alert.messageText = "断开 SSH 隧道连接"
            alert.informativeText = "SSH 隧道连接由 ssh 进程托管，无法仅断开单条连接。\n是否重置以下 SSH 隧道以断开其全部活动连接？\n\n\(names)"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "重置隧道")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn {
                for inst in sshRulesToReset {
                    inst.closeAllConnections()
                }
            }
        }

        refreshConnections()
    }

    @objc private func onContextCloseRule() {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard row >= 0 && row < connections.count else { return }
        let targetRuleId = connections[row].ruleId
        if let inst = getInstances().first(where: { $0.rule.id == targetRuleId }) {
            inst.closeAllConnections()
            refreshConnections()
        }
    }

    @objc private func onCloseAll() {
        guard !connections.isEmpty else { return }
        let scopeDesc = selectedRuleId == nil ? "全部规则" : "当前筛选规则"
        let alert = NSAlert()
        alert.messageText = "确认断开全部连接"
        alert.informativeText = "确定要断开「\(scopeDesc)」下的全部 \(connections.count) 条活跃连接吗？\n（TCP 规则监听端口会保持运行；SSH 规则将自动重连隧道。）"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "全部断开")
        alert.addButton(withTitle: "取消")
        if alert.runModal() != .alertFirstButtonReturn { return }

        let insts = getInstances()
        for inst in insts {
            if selectedRuleId == nil || inst.rule.id == selectedRuleId {
                if inst.activeConnections > 0 {
                    inst.closeAllConnections()
                }
            }
        }
        refreshConnections()
    }

    @objc private func onCloseDialog() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        window.orderOut(nil)
        NSApp.stopModal(withCode: .OK)
    }

    public func windowWillClose(_ notification: Notification) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        NSApp.stopModal(withCode: .cancel)
    }

    public func numberOfRows(in tableView: NSTableView) -> Int {
        return connections.count
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let colId = tableColumn?.identifier.rawValue, row < connections.count else { return nil }
        let c = connections[row]

        let cell = NSTableCellView()
        let tf = NSTextField(labelWithString: "")
        tf.lineBreakMode = .byTruncatingTail
        tf.font = NSFont.systemFont(ofSize: 12)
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
        case "colId":
            tf.stringValue = c.isSsh ? "SSH-\(c.id)" : "#\(c.id)"
            tf.textColor = UITheme.slateMuted
        case "colRule":
            tf.stringValue = c.ruleName
        case "colType":
            tf.stringValue = c.isSsh ? "SSH" : "TCP"
            tf.textColor = c.isSsh ? UITheme.purpleText : UITheme.primaryBlue
            tf.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        case "colClient":
            tf.stringValue = c.clientAddress
            tf.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        case "colTarget":
            tf.stringValue = c.targetAddress
            tf.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        case "colState":
            tf.stringValue = c.state
            tf.textColor = c.state == "关闭中" ? UITheme.redDot : UITheme.greenDot
            tf.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        case "colDuration":
            tf.stringValue = c.isSsh ? "-" : formatDuration(Date().timeIntervalSince(c.connectedAt))
            tf.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        case "colTraffic":
            tf.stringValue = c.isSsh ? "-" : "↑ \(formatBytes(c.bytesIn)) / ↓ \(formatBytes(c.bytesOut))"
        default:
            break
        }
        return cell
    }

    public func runModal() {
        window.center()
        NSApp.runModal(for: window)
    }
}
