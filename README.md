# PortForwardManager（Windows / macOS 端口转发管理器）

一个轻量级、零外部依赖的跨平台桌面端端口转发工具：
- **Windows**：编译后仅单个 `PortForwardManager.exe`（约 64 KB，C# WinForms）。
- **macOS (Apple Silicon M1/M2/M3/M4 & Intel)**：原生 Swift + AppKit 编译为 `PortForwardManager.app`（约 792 KB），支持顶部菜单栏静默常驻。

两端功能完全一致，且 `rules.json` 与 WebDAV 端到端加密云同步格式（`PFM1`）完全互通，可在 Windows 与 macOS 间无缝同步规则与 SSH 证书。

---

## 核心功能

- **多规则独立管理**：同时管理多条端口转发规则，支持单条 **启动 / 停止 / 重启 / 编辑 / 删除**，也支持 **全部启动 / 全部停止**。
- **活跃连接查看与断开管理**：主表格与状态栏实时展示每条规则（含 TCP 与 SSH 隧道）及全局的活跃连接数；点击工具栏 **连接管理**（或右键规则选择 **查看活跃连接 / 断开该规则全部连接**），可按规则筛选查看每条活跃连接的来源地址、目标地址、状态、连接时长与单连接上下行流量，支持多选 **单条断开** 或 **一键断开全部连接**（TCP 规则不断开监听端口，SSH 规则支持一键重置隧道断开活动连接）。
- **本地 TCP 转发**：Windows 基于 .NET 异步 Socket、macOS 基于原生 `kqueue` 非阻塞事件驱动 Socket（均启用 `TCP_NODELAY` 与 `SO_KEEPALIVE`，内置半关闭超时与连接超时防泄漏），实时统计活跃连接数、累计连接数与上下行流量。
- **SSH 隧道转发**：调用系统内置 OpenSSH（Windows `ssh.exe` / macOS `/usr/bin/ssh`）将远程服务器端口映射到本地，支持心跳保活与断线 5 秒自动重连，提供三种认证模式：
  1. **账号 + 密码**：使用 SSH 用户名与登录密码。
  2. **证书认证**：使用证书/私钥文件（留空则自动使用 `~/.ssh` 默认密钥或 `ssh-agent`），**通行短语可选**。
  3. **证书 + 密码**：同时使用证书/私钥与登录密码认证，**通行短语可选**。
  - 配置弹窗内置 **测试 SSH 连接** 按钮，保存前即可验证账号/证书/连通性与延迟。
- **基础环境自动检测**：启动时自动检查运行时环境、OpenSSH 客户端与 Askpass Shell，缺少依赖时弹出提示（工具栏与托盘菜单也可随时手动触发 **环境检测**）。
- **细粒度开机自启**：
  - 表格中每条规则均可直接勾选/取消 **开机自启**；
  - Windows 注册到 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`，macOS 注册到 `~/Library/LaunchAgents/com.portforwardmanager.app.plist`（**均无需管理员权限**），开机后以 `--minimized` 静默运行到托盘/菜单栏，仅自动启动勾选了“开机自启”的规则。
- **系统托盘 / 菜单栏与单实例保护**：关闭主窗口默认最小化到系统托盘（Windows）或顶部菜单栏（macOS）继续转发；重复打开程序会自动唤起已有窗口，不会多开。
- **规则导入 / 导出**：一键导出所有转发规则为 JSON 文件，方便备份或跨平台迁移；导入时支持 **追加合并** 或 **替换覆盖**。
- **WebDAV 端到端加密云同步（含证书）**：点击工具栏 **云同步**，支持坚果云、Nextcloud、Alist、群晖等任意标准 WebDAV 服务。所有规则与 SSH 证书/私钥在本地经 PBKDF2-HMAC-SHA1 + AES-256-CBC + HMAC-SHA256（`PFM1`）加密后再上传；Windows 与 macOS 完全互通，换机拉取解密后证书自动还原到本机 `keys/` 目录（Windows 配置 NTFS 严格 ACL，macOS 自动设置 `0600` 权限）并修正路径，零手动重配。

---

## 目录结构

```text
├── PortForwardManager.exe      # Windows 独立桌面端主程序（双击即用）
├── PortForwardManager.app/     # macOS 原生应用程序包（Apple Silicon arm64，双击或拖入「应用程序」）
├── rules.json                  # 转发规则配置文件（自动读写）
├── build-exe.bat               # Windows 一键重新编译脚本
├── build-mac.sh                # macOS 一键重新编译脚本（原生 arm64 / x86_64）
├── README.md                   # 说明文档
└── src/
    ├── PortForwardManager.cs   # Windows C# WinForms 源码
    └── macos/                  # macOS Swift + AppKit 源码
        ├── Models.swift
        ├── CryptoAndWebDav.swift
        ├── SystemUtils.swift
        ├── Forwarder.swift
        ├── Dialogs.swift
        ├── MainWindow.swift
        └── main.swift
```

---

## 快速上手

1. **直接运行**
   - **Windows**：双击 `PortForwardManager.exe` 启动管理界面。
   - **macOS (M1 等 Apple Silicon)**：双击 `PortForwardManager.app`（或将其拖到 `/Applications` 应用程序目录，或在终端执行 `open PortForwardManager.app`）启动管理界面。
   - 若要开机静默启动，勾选主界面右上角的 **开机自启（静默托盘）**，并在规则列表中勾选需要开机自动开启的转发即可。

2. **新增本地 TCP 转发**
   - 点击 **+ 新增规则**，选择 **本地 TCP 转发**。
   - 填写本地监听地址与端口（如 `0.0.0.0:2081`）和目标地址与端口（如 `127.0.0.1:15556`），点击 **保存**。

3. **新增 SSH 隧道转发（远程端口映射到本地）**
   - 点击 **+ 新增规则**，选择 **SSH 隧道转发**。
   - 先选择 **认证模式**（`账号 + 密码` / `证书认证` / `证书 + 密码`），填写 SSH 主机、端口、用户名及对应凭证（证书模式下通行短语可留空）。
   - 填写 **本地监听**（如 `127.0.0.1:13306`）与 **远程目标**（如远程服务器本机的 `127.0.0.1:3306`），点击 **保存** 后即可通过本地 `127.0.0.1:13306` 访问远程端口。

4. **退出程序**
   - 点击窗口关闭按钮仅隐藏到系统托盘（Windows）或顶部菜单栏（macOS），转发不会中断。
   - 如需彻底停止所有转发并退出，请右键托盘图标（Windows）或点击顶部菜单栏图标（macOS）选择 **退出程序**（macOS 也可使用 `Cmd + Q`）。

---

## 配置文件说明 (`rules.json`)

- **Windows**：自动在 `.exe` 同目录读写 `rules.json`、`sync.json` 与 `keys/`。
- **macOS**：默认存储在 `~/Library/Application Support/PortForwardManager/`（状态栏右下角会显示实际路径；若 `.app` 同目录已存在 `rules.json`，则自动启用便携模式读取同目录配置）。

示例格式如下：

```json
{
  "rules": [
    {
      "id": "default-2081",
      "name": "默认转发 (2081 -> 15556)",
      "type": "tcp",
      "listenHost": "0.0.0.0",
      "listenPort": 2081,
      "targetHost": "127.0.0.1",
      "targetPort": 15556,
      "autoStart": true
    },
    {
      "id": "rule-ssh-db",
      "name": "远程 MySQL",
      "type": "ssh",
      "listenHost": "127.0.0.1",
      "listenPort": 13306,
      "targetHost": "127.0.0.1",
      "targetPort": 3306,
      "sshAuthMode": "key",
      "sshHost": "192.168.1.100",
      "sshPort": 22,
      "sshUser": "root",
      "sshKeyPath": "C:\\Users\\yourname\\.ssh\\id_ed25519",
      "sshPassphrase": "",
      "sshPassword": "",
      "autoStart": false
    }
  ]
}
```

---

## 运行环境与重新编译

### Windows
- **运行环境**：Windows 10 / 11（依赖系统内置 .NET Framework 4.x；SSH 转发依赖系统内置 OpenSSH `C:\Windows\System32\OpenSSH\ssh.exe`）。
- **自行修改后编译**：退出正在运行的 `PortForwardManager.exe`，然后双击执行 `build-exe.bat` 即可通过系统自带的 `csc.exe` 一键重新编译生成 `PortForwardManager.exe`。

### macOS (Apple Silicon M1/M2/M3/M4 & Intel)
- **运行环境**：macOS 12.0+（零第三方依赖；SSH 转发直接调用系统内置 `/usr/bin/ssh`）。
- **自行修改后编译**：退出正在运行的 `PortForwardManager.app`，在终端执行：
  ```bash
  ./build-mac.sh
  ```
  脚本会自动检测本机芯片架构（M1/Apple Silicon 编译为原生 `arm64`），使用系统自带 `swiftc` 重新编译并打包生成 `PortForwardManager.app`（含应用图标与本地自签名）。

### GitHub Actions 自动构建
- 仓库已配置 [build.yml](.github/workflows/build.yml)：每次推送代码到 `master` 或在 GitHub Actions 页面手动触发，会自动在 `windows-latest`（官方 `csc.exe`）与 `macos-14`（Apple Silicon `arm64`）上分别编译并产出 `PortForwardManager-Windows`（`PortForwardManager.exe`）和 `PortForwardManager-macOS-arm64`（`PortForwardManager-macOS-arm64.zip`）构建产物；推送 `v*` 标签时还会自动创建 GitHub Release 并附带双平台安装包。

---

## 免责声明

本项目仅供**技术学习、研究及个人合法授权环境下的网络调试使用**。使用者在使用本工具时应严格遵守所在国家或地区的相关法律法规及所在网络的安全管理规定，严禁用于任何未经授权的网络访问、渗透或违法违规用途。因违规使用本工具所产生的一切直接或间接后果及法律责任，均由使用者自行承担，作者不承担任何责任。

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
