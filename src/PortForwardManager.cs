using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Win32;

namespace PortForwardManager
{
    internal static class NativeMethods
    {
        [DllImport("user32.dll")]
        internal static extern bool SetProcessDPIAware();

        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        internal static extern bool DestroyIcon(IntPtr handle);

        internal const int AF_INET = 2;
        internal const int AF_INET6 = 23;
        internal const int TCP_TABLE_OWNER_PID_CONNECTIONS = 4;
        internal const uint MIB_TCP_STATE_ESTAB = 5;

        [StructLayout(LayoutKind.Sequential)]
        internal struct MIB_TCPROW_OWNER_PID
        {
            public uint state;
            public uint localAddr;
            public uint localPort;
            public uint remoteAddr;
            public uint remotePort;
            public uint owningPid;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct MIB_TCP6ROW_OWNER_PID
        {
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 16)]
            public byte[] localAddr;
            public uint localScopeId;
            public uint localPort;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 16)]
            public byte[] remoteAddr;
            public uint remoteScopeId;
            public uint remotePort;
            public uint state;
            public uint owningPid;
        }

        [DllImport("iphlpapi.dll", SetLastError = true)]
        internal static extern uint GetExtendedTcpTable(
            IntPtr pTcpTable,
            ref int dwOutBufLen,
            bool sort,
            int ipVersion,
            int tblClass,
            uint reserved);

        internal static int NetworkPortToHost(uint netPort)
        {
            return ((int)(netPort & 0xFF) << 8) | ((int)((netPort >> 8) & 0xFF));
        }

        internal static List<ConnectionSnapshot> QueryProcessEstablishedConnections(int pid, RuleConfig rule)
        {
            var result = new List<ConnectionSnapshot>();
            if (pid <= 0 || rule == null) return result;

            long seq = 1;
            DateTime now = DateTime.Now;
            string targetDesc = string.Format("{0}:{1} (经由 {2})", rule.targetHost, rule.targetPort, rule.sshHost ?? "");

            // IPv4 connections
            QueryTcpTableV4(pid, rule, targetDesc, now, ref seq, result);
            // IPv6 connections
            QueryTcpTableV6(pid, rule, targetDesc, now, ref seq, result);

            return result;
        }

        private static void QueryTcpTableV4(int pid, RuleConfig rule, string targetDesc, DateTime now, ref long seq, List<ConnectionSnapshot> result)
        {
            int buffSize = 0;
            GetExtendedTcpTable(IntPtr.Zero, ref buffSize, false, AF_INET, TCP_TABLE_OWNER_PID_CONNECTIONS, 0);
            if (buffSize <= 0) return;

            IntPtr buffPtr = Marshal.AllocHGlobal(buffSize);
            try
            {
                uint ret = GetExtendedTcpTable(buffPtr, ref buffSize, false, AF_INET, TCP_TABLE_OWNER_PID_CONNECTIONS, 0);
                if (ret != 0) return;

                int rowCount = Marshal.ReadInt32(buffPtr);
                IntPtr rowPtr = new IntPtr(buffPtr.ToInt64() + Marshal.SizeOf(typeof(uint)));
                int rowSize = Marshal.SizeOf(typeof(MIB_TCPROW_OWNER_PID));

                for (int i = 0; i < rowCount; i++)
                {
                    var row = (MIB_TCPROW_OWNER_PID)Marshal.PtrToStructure(rowPtr, typeof(MIB_TCPROW_OWNER_PID));
                    rowPtr = new IntPtr(rowPtr.ToInt64() + rowSize);

                    if ((int)row.owningPid != pid) continue;
                    if (row.state != MIB_TCP_STATE_ESTAB) continue;

                    int localPort = NetworkPortToHost(row.localPort);
                    if (localPort != rule.listenPort) continue;

                    int remotePort = NetworkPortToHost(row.remotePort);
                    var remoteIp = new IPAddress(row.remoteAddr);
                    result.Add(new ConnectionSnapshot
                    {
                        Id = seq++,
                        RuleId = rule.id,
                        RuleName = rule.name,
                        IsSsh = true,
                        ClientAddress = string.Format("{0}:{1}", remoteIp.ToString(), remotePort),
                        TargetAddress = targetDesc,
                        State = "SSH 已建立",
                        ConnectedAt = now,
                        BytesIn = 0,
                        BytesOut = 0,
                        CanCloseIndividually = false
                    });
                }
            }
            catch
            {
                // Ignore transient IP helper errors
            }
            finally
            {
                Marshal.FreeHGlobal(buffPtr);
            }
        }

        private static void QueryTcpTableV6(int pid, RuleConfig rule, string targetDesc, DateTime now, ref long seq, List<ConnectionSnapshot> result)
        {
            int buffSize = 0;
            GetExtendedTcpTable(IntPtr.Zero, ref buffSize, false, AF_INET6, TCP_TABLE_OWNER_PID_CONNECTIONS, 0);
            if (buffSize <= 0) return;

            IntPtr buffPtr = Marshal.AllocHGlobal(buffSize);
            try
            {
                uint ret = GetExtendedTcpTable(buffPtr, ref buffSize, false, AF_INET6, TCP_TABLE_OWNER_PID_CONNECTIONS, 0);
                if (ret != 0) return;

                int rowCount = Marshal.ReadInt32(buffPtr);
                IntPtr rowPtr = new IntPtr(buffPtr.ToInt64() + Marshal.SizeOf(typeof(uint)));
                int rowSize = Marshal.SizeOf(typeof(MIB_TCP6ROW_OWNER_PID));

                for (int i = 0; i < rowCount; i++)
                {
                    var row = (MIB_TCP6ROW_OWNER_PID)Marshal.PtrToStructure(rowPtr, typeof(MIB_TCP6ROW_OWNER_PID));
                    rowPtr = new IntPtr(rowPtr.ToInt64() + rowSize);

                    if ((int)row.owningPid != pid) continue;
                    if (row.state != MIB_TCP_STATE_ESTAB) continue;

                    int localPort = NetworkPortToHost(row.localPort);
                    if (localPort != rule.listenPort) continue;

                    int remotePort = NetworkPortToHost(row.remotePort);
                    var remoteIp = new IPAddress(row.remoteAddr);
                    result.Add(new ConnectionSnapshot
                    {
                        Id = seq++,
                        RuleId = rule.id,
                        RuleName = rule.name,
                        IsSsh = true,
                        ClientAddress = string.Format("[{0}]:{1}", remoteIp.ToString(), remotePort),
                        TargetAddress = targetDesc,
                        State = "SSH 已建立",
                        ConnectedAt = now,
                        BytesIn = 0,
                        BytesOut = 0,
                        CanCloseIndividually = false
                    });
                }
            }
            catch
            {
                // Ignore transient IP helper errors
            }
            finally
            {
                Marshal.FreeHGlobal(buffPtr);
            }
        }
    }

    public class ConnectionSnapshot
    {
        public long Id { get; set; }
        public string RuleId { get; set; }
        public string RuleName { get; set; }
        public bool IsSsh { get; set; }
        public string ClientAddress { get; set; }
        public string TargetAddress { get; set; }
        public string State { get; set; }
        public DateTime ConnectedAt { get; set; }
        public long BytesIn { get; set; }
        public long BytesOut { get; set; }
        public bool CanCloseIndividually { get; set; }
    }

    internal class TrackedConnection
    {
        public long Id;
        public string ClientAddress;
        public string TargetAddress;
        public DateTime ConnectedAt;
        public TcpClient Client;
        public TcpClient Target;
        public CancellationTokenSource Cts;
        public volatile bool IsConnected;
        private long _bytesIn;
        private long _bytesOut;

        public long BytesIn { get { return Interlocked.Read(ref _bytesIn); } }
        public long BytesOut { get { return Interlocked.Read(ref _bytesOut); } }

        public void AddBytesIn(long n) { Interlocked.Add(ref _bytesIn, n); }
        public void AddBytesOut(long n) { Interlocked.Add(ref _bytesOut, n); }

        public void Close()
        {
            try { if (Cts != null) Cts.Cancel(); } catch { }
            try { if (Client != null) Client.Close(); } catch { }
            try { if (Target != null) Target.Close(); } catch { }
        }
    }

    public class RuleConfig
    {
        public string id { get; set; }
        public string name { get; set; }
        public string type { get; set; } // "tcp" | "ssh"
        public string listenHost { get; set; }
        public int listenPort { get; set; }
        public string targetHost { get; set; }
        public int targetPort { get; set; }
        public bool autoStart { get; set; }

        // SSH tunnel fields (used when type == "ssh")
        public string sshHost { get; set; }
        public int sshPort { get; set; }
        public string sshUser { get; set; }
        public string sshAuthMode { get; set; } // "password" | "key" | "key_password"
        public string sshKeyPath { get; set; }
        public string sshPassphrase { get; set; }
        public string sshPassword { get; set; }

        public bool IsSsh
        {
            get { return string.Equals(type, "ssh", StringComparison.OrdinalIgnoreCase); }
        }

        public string EffectiveSshAuthMode
        {
            get
            {
                if (!string.IsNullOrEmpty(sshAuthMode)) return sshAuthMode;
                if (!string.IsNullOrEmpty(sshKeyPath) && !string.IsNullOrEmpty(sshPassword)) return "key_password";
                if (!string.IsNullOrEmpty(sshPassword)) return "password";
                return "key";
            }
        }
    }

    public class AppConfig
    {
        public List<RuleConfig> rules { get; set; }
    }

    public enum RuleStatus
    {
        Stopped,
        Running,
        Error
    }

    public class ForwarderInstance
    {
        public RuleConfig Rule { get; set; }
        public RuleStatus Status { get; private set; }
        public string LastError { get; private set; }
        public int ActiveConnections
        {
            get { return Rule.IsSsh ? Volatile.Read(ref _sshActiveCount) : Volatile.Read(ref _activeConnections); }
        }
        public long TotalConnections { get { return Interlocked.Read(ref _totalConnections); } }
        public long BytesIn { get { return Interlocked.Read(ref _bytesIn); } }
        public long BytesOut { get { return Interlocked.Read(ref _bytesOut); } }

        private TcpListener _listener;
        private Process _sshProcess;
        private string _askpassFile;
        private CancellationTokenSource _cts;
        private readonly object _lock = new object();
        private readonly Dictionary<long, TrackedConnection> _connections = new Dictionary<long, TrackedConnection>();
        private long _nextConnId;
        private int _activeConnections;
        private int _sshActiveCount;
        private long _totalConnections;
        private long _bytesIn;
        private long _bytesOut;
        private readonly Action<string, string, bool> _log;

        public ForwarderInstance(RuleConfig rule, Action<string, string, bool> log)
        {
            Rule = rule;
            Status = RuleStatus.Stopped;
            _log = log;
        }

        public bool Start()
        {
            if (Rule.IsSsh)
            {
                return StartSsh();
            }

            lock (_lock)
            {
                if (Status == RuleStatus.Running)
                {
                    return true;
                }

                LastError = null;
                try
                {
                    IPAddress ip;
                    if (string.IsNullOrWhiteSpace(Rule.listenHost) || Rule.listenHost.Trim() == "0.0.0.0")
                    {
                        ip = IPAddress.Any;
                    }
                    else if (Rule.listenHost.Trim() == "::")
                    {
                        ip = IPAddress.IPv6Any;
                    }
                    else
                    {
                        ip = IPAddress.Parse(Rule.listenHost.Trim());
                    }

                    var listener = new TcpListener(ip, Rule.listenPort);
                    listener.Start();

                    _listener = listener;
                    _cts = new CancellationTokenSource();
                    Status = RuleStatus.Running;

                    _log(Rule.id, string.Format("转发已启动: {0}:{1} -> {2}:{3}",
                        Rule.listenHost, Rule.listenPort, Rule.targetHost, Rule.targetPort), false);

                    var token = _cts.Token;
                    Task.Run(() => AcceptLoopAsync(listener, token));
                    return true;
                }
                catch (SocketException ex)
                {
                    Status = RuleStatus.Error;
                    if (ex.SocketErrorCode == SocketError.AddressAlreadyInUse)
                    {
                        LastError = string.Format("端口 {0}:{1} 已被占用", Rule.listenHost, Rule.listenPort);
                    }
                    else
                    {
                        LastError = ex.Message;
                    }
                    _log(Rule.id, "启动失败: " + LastError, true);
                    return false;
                }
                catch (Exception ex)
                {
                    Status = RuleStatus.Error;
                    LastError = ex.Message;
                    _log(Rule.id, "启动失败: " + LastError, true);
                    return false;
                }
            }
        }

        private static string FindSshExe()
        {
            return EnvironmentChecker.FindSshExe();
        }

        private bool StartSsh()
        {
            lock (_lock)
            {
                if (Status == RuleStatus.Running)
                {
                    return true;
                }
                if (string.IsNullOrWhiteSpace(Rule.sshHost))
                {
                    Status = RuleStatus.Error;
                    LastError = "未配置 SSH 服务器地址";
                    _log(Rule.id, "SSH 启动失败: " + LastError, true);
                    return false;
                }
                if (string.IsNullOrEmpty(FindSshExe()))
                {
                    Status = RuleStatus.Error;
                    LastError = "未检测到 OpenSSH (ssh.exe)，请点击「环境检测」安装";
                    _log(Rule.id, "SSH 启动失败: " + LastError, true);
                    return false;
                }

                LastError = null;
                _cts = new CancellationTokenSource();
                Status = RuleStatus.Running;
                var token = _cts.Token;
                var ignored = Task.Run(() => RunSshLoopAsync(token));
                return true;
            }
        }

        private async Task RunSshLoopAsync(CancellationToken token)
        {
            string sshExe = FindSshExe();
            int sshPort = Rule.sshPort > 0 ? Rule.sshPort : 22;
            string listenHost = string.IsNullOrWhiteSpace(Rule.listenHost) ? "127.0.0.1" : Rule.listenHost.Trim();
            string targetHost = string.IsNullOrWhiteSpace(Rule.targetHost) ? "127.0.0.1" : Rule.targetHost.Trim();
            string forwardSpec = string.Format("{0}:{1}:{2}:{3}", listenHost, Rule.listenPort, targetHost, Rule.targetPort);
            string dest = string.IsNullOrWhiteSpace(Rule.sshUser)
                ? Rule.sshHost.Trim()
                : string.Format("{0}@{1}", Rule.sshUser.Trim(), Rule.sshHost.Trim());

            while (!token.IsCancellationRequested)
            {
                Process proc = null;
                string askpassPath = null;
                DateTime launchTime = DateTime.UtcNow;
                string lastStderr = null;

                try
                {
                    var args = new StringBuilder();
                    args.Append("-N -T ");
                    args.Append("-o ExitOnForwardFailure=yes ");
                    args.Append("-o ServerAliveInterval=30 ");
                    args.Append("-o ServerAliveCountMax=3 ");
                    args.Append("-o StrictHostKeyChecking=accept-new ");
                    args.Append("-o ConnectTimeout=15 ");
                    args.AppendFormat("-L {0} ", forwardSpec);
                    args.AppendFormat("-p {0} ", sshPort);

                    string authMode = Rule.EffectiveSshAuthMode;
                    bool hasPassword = !string.IsNullOrEmpty(Rule.sshPassword);
                    bool hasPassphrase = !string.IsNullOrEmpty(Rule.sshPassphrase);
                    bool useAskpass = (authMode == "password" && hasPassword)
                        || (authMode == "key" && hasPassphrase)
                        || (authMode == "key_password" && (hasPassword || hasPassphrase));

                    if (authMode == "password")
                    {
                        args.Append("-o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive ");
                    }
                    else
                    {
                        if (!string.IsNullOrWhiteSpace(Rule.sshKeyPath))
                        {
                            args.AppendFormat("-i \"{0}\" -o IdentitiesOnly=yes ", Rule.sshKeyPath.Trim());
                        }
                        if (authMode == "key" && !hasPassphrase)
                        {
                            args.Append("-o BatchMode=yes ");
                        }
                    }

                    args.Append(dest);

                    var psi = new ProcessStartInfo
                    {
                        FileName = sshExe,
                        Arguments = args.ToString(),
                        UseShellExecute = false,
                        CreateNoWindow = true,
                        RedirectStandardError = true,
                        RedirectStandardOutput = false
                    };

                    if (useAskpass)
                    {
                        askpassPath = Path.Combine(Path.GetTempPath(), "pfm-askpass-" + Guid.NewGuid().ToString("N") + ".cmd");
                        string askpassScript = "@powershell -NoProfile -Command \"$p = $args[0]; if ($p -match 'passphrase') { [Console]::WriteLine($env:PFM_SSH_PASSPHRASE) } else { [Console]::WriteLine($env:PFM_SSH_PASS) }\" %*\r\n";
                        File.WriteAllText(askpassPath, askpassScript, Encoding.ASCII);
                        psi.EnvironmentVariables["SSH_ASKPASS"] = askpassPath;
                        psi.EnvironmentVariables["SSH_ASKPASS_REQUIRE"] = "force";
                        psi.EnvironmentVariables["DISPLAY"] = "pfm:0";
                        psi.EnvironmentVariables["PFM_SSH_PASS"] = Rule.sshPassword ?? "";
                        psi.EnvironmentVariables["PFM_SSH_PASSPHRASE"] = Rule.sshPassphrase ?? "";
                    }

                    proc = new Process { StartInfo = psi };
                    proc.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e)
                    {
                        if (!string.IsNullOrWhiteSpace(e.Data))
                        {
                            string line = e.Data.Trim();
                            lastStderr = line;
                            _log(Rule.id, "[SSH] " + line, true);
                        }
                    };

                    lock (_lock)
                    {
                        if (token.IsCancellationRequested) break;
                        _sshProcess = proc;
                        _askpassFile = askpassPath;
                        Status = RuleStatus.Running;
                        LastError = null;
                    }

                    _log(Rule.id, string.Format("SSH 隧道启动: {0}:{1} -> {2}:{3} (经由 {4}:{5})",
                        listenHost, Rule.listenPort, targetHost, Rule.targetPort, dest, sshPort), false);

                    proc.Start();
                    proc.BeginErrorReadLine();

                    while (!proc.HasExited && !token.IsCancellationRequested)
                    {
                        await Task.Delay(250).ConfigureAwait(false);
                    }

                    if (token.IsCancellationRequested)
                    {
                        break;
                    }

                    double ranSeconds = (DateTime.UtcNow - launchTime).TotalSeconds;
                    int exitCode = proc.ExitCode;

                    if (ranSeconds >= 5.0)
                    {
                        LastError = string.Format("连接断开 (退出码 {0})，5秒后自动重连...", exitCode);
                        _log(Rule.id, "SSH " + LastError, true);
                        await Task.Delay(5000, token).ConfigureAwait(false);
                        continue;
                    }
                    else
                    {
                        lock (_lock)
                        {
                            Status = RuleStatus.Error;
                            LastError = !string.IsNullOrWhiteSpace(lastStderr)
                                ? lastStderr
                                : string.Format("SSH 连接失败 (退出码 {0})", exitCode);
                        }
                        _log(Rule.id, "SSH 启动失败: " + LastError, true);
                        break;
                    }
                }
                catch (OperationCanceledException)
                {
                    break;
                }
                catch (Exception ex)
                {
                    if (!token.IsCancellationRequested)
                    {
                        lock (_lock)
                        {
                            Status = RuleStatus.Error;
                            LastError = ex.Message;
                        }
                        _log(Rule.id, "SSH 异常: " + ex.Message, true);
                    }
                    break;
                }
                finally
                {
                    if (proc != null)
                    {
                        try { if (!proc.HasExited) proc.Kill(); } catch { }
                        try { proc.Dispose(); } catch { }
                    }
                    if (!string.IsNullOrEmpty(askpassPath))
                    {
                        try { if (File.Exists(askpassPath)) File.Delete(askpassPath); } catch { }
                    }
                    lock (_lock)
                    {
                        if (_sshProcess == proc) _sshProcess = null;
                        if (_askpassFile == askpassPath) _askpassFile = null;
                    }
                }
            }
        }

        public void Stop()
        {
            TcpListener listenerToStop;
            Process sshToKill;
            string askpassToDelete;
            CancellationTokenSource ctsToCancel;
            List<TrackedConnection> connsToClose;
            bool wasActive;

            lock (_lock)
            {
                listenerToStop = _listener;
                sshToKill = _sshProcess;
                askpassToDelete = _askpassFile;
                ctsToCancel = _cts;
                wasActive = (_listener != null || _sshProcess != null || _cts != null);
                _listener = null;
                _sshProcess = null;
                _askpassFile = null;
                _cts = null;
                connsToClose = new List<TrackedConnection>(_connections.Values);
                _connections.Clear();
                Status = RuleStatus.Stopped;
                Interlocked.Exchange(ref _activeConnections, 0);
                Interlocked.Exchange(ref _sshActiveCount, 0);
            }

            if (ctsToCancel != null)
            {
                try { ctsToCancel.Cancel(); } catch { }
                try { ctsToCancel.Dispose(); } catch { }
            }

            if (listenerToStop != null)
            {
                try { listenerToStop.Stop(); } catch { }
            }

            if (sshToKill != null)
            {
                try { if (!sshToKill.HasExited) sshToKill.Kill(); } catch { }
                try { sshToKill.Dispose(); } catch { }
            }

            if (!string.IsNullOrEmpty(askpassToDelete))
            {
                try { if (File.Exists(askpassToDelete)) File.Delete(askpassToDelete); } catch { }
            }

            if (wasActive)
            {
                _log(Rule.id, string.Format("{0}已停止: {1}:{2}",
                    Rule.IsSsh ? "SSH 隧道" : "转发", Rule.listenHost, Rule.listenPort), false);
            }

            foreach (var conn in connsToClose)
            {
                conn.Close();
            }
        }

        public List<ConnectionSnapshot> GetActiveConnections()
        {
            if (Rule.IsSsh)
            {
                int pid = 0;
                lock (_lock)
                {
                    if (Status == RuleStatus.Running && _sshProcess != null)
                    {
                        try
                        {
                            if (!_sshProcess.HasExited) pid = _sshProcess.Id;
                        }
                        catch { }
                    }
                }
                var sshList = NativeMethods.QueryProcessEstablishedConnections(pid, Rule);
                Interlocked.Exchange(ref _sshActiveCount, sshList.Count);
                return sshList;
            }

            var list = new List<ConnectionSnapshot>();
            lock (_lock)
            {
                foreach (var conn in _connections.Values)
                {
                    list.Add(new ConnectionSnapshot
                    {
                        Id = conn.Id,
                        RuleId = Rule.id,
                        RuleName = Rule.name,
                        IsSsh = false,
                        ClientAddress = conn.ClientAddress,
                        TargetAddress = conn.TargetAddress,
                        State = conn.IsConnected ? "已连接" : "连接中",
                        ConnectedAt = conn.ConnectedAt,
                        BytesIn = conn.BytesIn,
                        BytesOut = conn.BytesOut,
                        CanCloseIndividually = true
                    });
                }
            }
            list.Sort(delegate(ConnectionSnapshot a, ConnectionSnapshot b) { return a.Id.CompareTo(b.Id); });
            return list;
        }

        public void RefreshSshConnectionCount()
        {
            if (!Rule.IsSsh) return;
            int pid = 0;
            lock (_lock)
            {
                if (Status == RuleStatus.Running && _sshProcess != null)
                {
                    try
                    {
                        if (!_sshProcess.HasExited) pid = _sshProcess.Id;
                    }
                    catch { }
                }
            }
            if (pid <= 0)
            {
                Interlocked.Exchange(ref _sshActiveCount, 0);
                return;
            }
            var sshList = NativeMethods.QueryProcessEstablishedConnections(pid, Rule);
            Interlocked.Exchange(ref _sshActiveCount, sshList.Count);
        }

        public bool CloseConnection(long connId)
        {
            if (Rule.IsSsh) return false;
            TrackedConnection conn = null;
            lock (_lock)
            {
                _connections.TryGetValue(connId, out conn);
            }
            if (conn != null)
            {
                conn.Close();
                _log(Rule.id, string.Format("已手动断开连接 #{0} ({1})", conn.Id, conn.ClientAddress), false);
                return true;
            }
            return false;
        }

        public int CloseAllConnections()
        {
            if (Rule.IsSsh)
            {
                bool wasRunning;
                int count;
                lock (_lock)
                {
                    wasRunning = (Status == RuleStatus.Running);
                    count = Volatile.Read(ref _sshActiveCount);
                }
                if (wasRunning)
                {
                    _log(Rule.id, "正在重置 SSH 隧道以断开全部活动连接...", false);
                    Stop();
                    Start();
                }
                return count;
            }

            List<TrackedConnection> connsToClose;
            lock (_lock)
            {
                connsToClose = new List<TrackedConnection>(_connections.Values);
            }
            foreach (var conn in connsToClose)
            {
                conn.Close();
            }
            if (connsToClose.Count > 0)
            {
                _log(Rule.id, string.Format("已手动断开全部 {0} 条活跃连接（监听保持运行）", connsToClose.Count), false);
            }
            return connsToClose.Count;
        }

        private async Task AcceptLoopAsync(TcpListener listener, CancellationToken token)
        {
            while (!token.IsCancellationRequested)
            {
                TcpClient client = null;
                bool shouldDelay = false;
                try
                {
                    client = await listener.AcceptTcpClientAsync().ConfigureAwait(false);
                }
                catch (ObjectDisposedException)
                {
                    break;
                }
                catch (SocketException)
                {
                    if (token.IsCancellationRequested) break;
                    shouldDelay = true;
                }
                catch (Exception ex)
                {
                    if (!token.IsCancellationRequested)
                    {
                        _log(Rule.id, "接受连接异常: " + ex.Message, true);
                    }
                    break;
                }

                if (shouldDelay)
                {
                    await Task.Delay(100).ConfigureAwait(false);
                    continue;
                }

                if (client != null)
                {
                    var accepted = client;
                    var ignored = Task.Run(() => HandleClientAsync(accepted, token));
                }
            }
        }

        private static void ConfigureSocketKeepAlive(Socket socket)
        {
            if (socket == null) return;
            try
            {
                socket.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.KeepAlive, true);
                // Windows tcp_keepalive: on=1, keepalivetime=60000ms (60s), keepaliveinterval=10000ms (10s)
                var keepAlive = new byte[12];
                BitConverter.GetBytes((uint)1).CopyTo(keepAlive, 0);
                BitConverter.GetBytes((uint)60000).CopyTo(keepAlive, 4);
                BitConverter.GetBytes((uint)10000).CopyTo(keepAlive, 8);
                socket.IOControl(IOControlCode.KeepAliveValues, keepAlive, null);
            }
            catch
            {
                // Non-fatal
            }
        }

        private async Task HandleClientAsync(TcpClient client, CancellationToken token)
        {
            TcpClient target = null;
            TrackedConnection tracked = null;
            CancellationTokenSource connCts = null;
            string remoteAddr = "unknown";
            try
            {
                if (client.Client != null && client.Client.RemoteEndPoint != null)
                {
                    remoteAddr = client.Client.RemoteEndPoint.ToString();
                }

                client.NoDelay = true;
                ConfigureSocketKeepAlive(client.Client);
                target = new TcpClient();
                target.NoDelay = true;
                ConfigureSocketKeepAlive(target.Client);

                connCts = CancellationTokenSource.CreateLinkedTokenSource(token);

                lock (_lock)
                {
                    if (token.IsCancellationRequested)
                    {
                        try { client.Close(); } catch { }
                        try { target.Close(); } catch { }
                        return;
                    }
                    _nextConnId++;
                    tracked = new TrackedConnection
                    {
                        Id = _nextConnId,
                        ClientAddress = remoteAddr,
                        TargetAddress = string.Format("{0}:{1}", Rule.targetHost, Rule.targetPort),
                        ConnectedAt = DateTime.Now,
                        Client = client,
                        Target = target,
                        Cts = connCts,
                        IsConnected = false
                    };
                    _connections[tracked.Id] = tracked;
                }

                Interlocked.Increment(ref _activeConnections);
                Interlocked.Increment(ref _totalConnections);

                var connectTask = target.ConnectAsync(Rule.targetHost, Rule.targetPort);
                var timeoutTask = Task.Delay(10000, connCts.Token);
                var finished = await Task.WhenAny(connectTask, timeoutTask).ConfigureAwait(false);
                if (finished != connectTask)
                {
                    // Observe late exception if connectTask faults after timeout/cancel
                    var ignored = connectTask.ContinueWith(delegate(Task t) { var _ = t.Exception; }, TaskContinuationOptions.OnlyOnFaulted);
                    if (!connCts.IsCancellationRequested)
                    {
                        _log(Rule.id, string.Format("[{0}] 转发连接超时 ({1}:{2})", remoteAddr, Rule.targetHost, Rule.targetPort), true);
                    }
                    return;
                }
                await connectTask.ConfigureAwait(false);
                tracked.IsConnected = true;

                using (var clientStream = client.GetStream())
                using (var targetStream = target.GetStream())
                {
                    var t1 = PumpAsync(clientStream, targetStream, true, tracked, connCts.Token);
                    var t2 = PumpAsync(targetStream, clientStream, false, tracked, connCts.Token);
                    await Task.WhenAny(t1, t2).ConfigureAwait(false);
                    try { connCts.Cancel(); } catch { }
                }
            }
            catch (Exception ex)
            {
                bool manuallyClosed = (connCts != null && connCts.IsCancellationRequested);
                if (!token.IsCancellationRequested && !manuallyClosed && !(ex is ObjectDisposedException))
                {
                    var sockEx = ex as SocketException;
                    if (sockEx == null || sockEx.SocketErrorCode != SocketError.ConnectionReset)
                    {
                        _log(Rule.id, string.Format("[{0}] 转发连接错误 ({1}:{2}): {3}",
                            remoteAddr, Rule.targetHost, Rule.targetPort, ex.Message), true);
                    }
                }
            }
            finally
            {
                if (tracked != null)
                {
                    bool removed = false;
                    lock (_lock)
                    {
                        removed = _connections.Remove(tracked.Id);
                    }
                    if (removed && Volatile.Read(ref _activeConnections) > 0)
                    {
                        Interlocked.Decrement(ref _activeConnections);
                    }
                }
                if (connCts != null)
                {
                    try { connCts.Cancel(); } catch { }
                    try { connCts.Dispose(); } catch { }
                }
                try { client.Close(); } catch { }
                if (target != null)
                {
                    try { target.Close(); } catch { }
                }
            }
        }

        private async Task PumpAsync(NetworkStream src, NetworkStream dst, bool isInbound, TrackedConnection tracked, CancellationToken token)
        {
            var buffer = new byte[16384];
            try
            {
                while (!token.IsCancellationRequested)
                {
                    int read = await src.ReadAsync(buffer, 0, buffer.Length, token).ConfigureAwait(false);
                    if (read <= 0) break;
                    await dst.WriteAsync(buffer, 0, read, token).ConfigureAwait(false);
                    if (isInbound)
                    {
                        Interlocked.Add(ref _bytesIn, read);
                        if (tracked != null) tracked.AddBytesIn(read);
                    }
                    else
                    {
                        Interlocked.Add(ref _bytesOut, read);
                        if (tracked != null) tracked.AddBytesOut(read);
                    }
                }
            }
            catch
            {
                // Normal connection close / cancellation
            }
        }
    }

    internal static class StartupManager
    {
        private const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
        private const string ValueName = "PortForwardManager";

        public static bool IsEnabled()
        {
            try
            {
                using (var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, false))
                {
                    if (key == null) return false;
                    var val = key.GetValue(ValueName) as string;
                    return !string.IsNullOrWhiteSpace(val);
                }
            }
            catch
            {
                return false;
            }
        }

        public static void SetEnabled(bool enabled)
        {
            using (var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, true))
            {
                if (key == null)
                {
                    throw new InvalidOperationException("无法打开当前用户注册表启动项");
                }
                if (enabled)
                {
                    string exePath = Application.ExecutablePath;
                    key.SetValue(ValueName, string.Format("\"{0}\" --minimized", exePath), RegistryValueKind.String);
                }
                else
                {
                    if (key.GetValue(ValueName) != null)
                    {
                        key.DeleteValue(ValueName, false);
                    }
                }
            }
        }
    }

    internal static class IconFactory
    {
        public static Icon CreateAppIcon()
        {
            using (var bmp = new Bitmap(32, 32))
            using (var g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.Clear(Color.Transparent);

                using (var bgBrush = new SolidBrush(Color.FromArgb(37, 99, 235)))
                using (var path = CreateRoundedRect(new Rectangle(1, 1, 30, 30), 7))
                {
                    g.FillPath(bgBrush, path);
                }

                using (var pen = new Pen(Color.White, 2.4f))
                {
                    pen.StartCap = LineCap.Round;
                    pen.EndCap = LineCap.Round;
                    // Top arrow ->
                    g.DrawLine(pen, 7, 11, 24, 11);
                    g.DrawLine(pen, 19, 7, 24, 11);
                    g.DrawLine(pen, 19, 15, 24, 11);
                    // Bottom arrow <-
                    g.DrawLine(pen, 25, 21, 8, 21);
                    g.DrawLine(pen, 13, 17, 8, 21);
                    g.DrawLine(pen, 13, 25, 8, 21);
                }

                IntPtr hIcon = bmp.GetHicon();
                try
                {
                    return (Icon)Icon.FromHandle(hIcon).Clone();
                }
                finally
                {
                    NativeMethods.DestroyIcon(hIcon);
                }
            }
        }

        private static GraphicsPath CreateRoundedRect(Rectangle bounds, int radius)
        {
            int d = radius * 2;
            var path = new GraphicsPath();
            path.AddArc(bounds.X, bounds.Y, d, d, 180, 90);
            path.AddArc(bounds.Right - d, bounds.Y, d, d, 270, 90);
            path.AddArc(bounds.Right - d, bounds.Bottom - d, d, d, 0, 90);
            path.AddArc(bounds.X, bounds.Bottom - d, d, d, 90, 90);
            path.CloseFigure();
            return path;
        }
    }

    public class RuleEditDialog : Form
    {
        private readonly RadioButton _rbTcp;
        private readonly RadioButton _rbSsh;
        private readonly TextBox _txtName;
        private readonly Label _lblListenHost;
        private readonly TextBox _txtListenHost;
        private readonly NumericUpDown _numListenPort;
        private readonly Label _lblTargetHost;
        private readonly TextBox _txtTargetHost;
        private readonly NumericUpDown _numTargetPort;

        private readonly Panel _sshSection;
        private readonly ComboBox _cmbSshAuthMode;
        private readonly TextBox _txtSshHost;
        private readonly NumericUpDown _numSshPort;
        private readonly TextBox _txtSshUser;
        private readonly Label _lblSshPass;
        private readonly TextBox _txtSshPassword;
        private readonly Label _lblSshKey;
        private readonly TextBox _txtSshKeyPath;
        private readonly Button _btnBrowseKey;
        private readonly Label _lblSshPassphrase;
        private readonly TextBox _txtSshPassphrase;
        private readonly Label _lblPassphraseNote;
        private readonly Label _lblSshHint;
        private readonly Button _btnTestSsh;
        private readonly Label _lblTestStatus;
        private CancellationTokenSource _testCts;

        private readonly CheckBox _chkAutoStart;
        private readonly CheckBox _chkStartNow;

        public RuleConfig ResultRule { get; private set; }
        public bool StartNow { get { return _chkStartNow.Visible && _chkStartNow.Checked; } }

        private readonly string _existingId;

        public RuleEditDialog(RuleConfig existing)
        {
            _existingId = existing != null ? existing.id : null;
            bool isEdit = existing != null;
            bool isSsh = isEdit && existing.IsSsh;

            Text = isEdit ? "编辑转发规则" : "新增转发规则";
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.CenterParent;
            Font = new Font("Microsoft YaHei UI", 9.5f);
            BackColor = Color.White;
            AutoScaleMode = AutoScaleMode.None;
            AutoSize = true;
            AutoSizeMode = AutoSizeMode.GrowAndShrink;

            float scale = 1f;
            using (var g = CreateGraphics())
            {
                if (g.DpiX > 96f) scale = g.DpiX / 96f;
            }
            Func<int, int> S = delegate(int px) { return (int)Math.Round(px * scale); };

            int labelColWidth = S(92);
            int hostColWidth = S(220);
            int portLabelColWidth = S(86);
            int portColWidth = S(130);
            int btnHeight = S(34);
            int btnWidth = S(92);

            var root = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                AutoSize = true,
                AutoSizeMode = AutoSizeMode.GrowAndShrink,
                ColumnCount = 4,
                Padding = new Padding(S(20), S(16), S(20), S(16)),
                BackColor = Color.White
            };
            root.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, labelColWidth));
            root.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, hostColWidth));
            root.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, portLabelColWidth));
            root.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, portColWidth));

            int row = 0;

            // Row 0: Type selector
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            root.Controls.Add(MakeLabel("转发类型："), 0, row);
            var typeFlow = new FlowLayoutPanel
            {
                AutoSize = true,
                WrapContents = false,
                Margin = new Padding(0, S(4), 0, S(6))
            };
            _rbTcp = new RadioButton
            {
                Text = "本地 TCP 转发",
                AutoSize = true,
                Checked = !isSsh,
                Margin = new Padding(0, 0, S(16), 0),
                Cursor = Cursors.Hand
            };
            _rbSsh = new RadioButton
            {
                Text = "SSH 隧道转发（远程映射到本地）",
                AutoSize = true,
                Checked = isSsh,
                Margin = new Padding(0),
                Cursor = Cursors.Hand
            };
            typeFlow.Controls.Add(_rbTcp);
            typeFlow.Controls.Add(_rbSsh);
            root.Controls.Add(typeFlow, 1, row);
            root.SetColumnSpan(typeFlow, 3);
            row++;

            // Row 1: Name
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            root.Controls.Add(MakeLabel("规则名称："), 0, row);
            _txtName = new TextBox
            {
                Text = isEdit ? existing.name : "",
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(6), 0, S(6))
            };
            root.Controls.Add(_txtName, 1, row);
            root.SetColumnSpan(_txtName, 3);
            row++;

            // Row 2: SSH Server section (collapsible)
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            _sshSection = new Panel
            {
                Dock = DockStyle.Fill,
                AutoSize = true,
                AutoSizeMode = AutoSizeMode.GrowAndShrink,
                BackColor = Color.FromArgb(248, 250, 252),
                Padding = new Padding(S(12), S(10), S(12), S(10)),
                Margin = new Padding(0, S(6), 0, S(8)),
                Visible = isSsh
            };
            _sshSection.Paint += delegate(object s, PaintEventArgs e)
            {
                using (var pen = new Pen(Color.FromArgb(226, 232, 240)))
                {
                    e.Graphics.DrawRectangle(pen, 0, 0, _sshSection.Width - 1, _sshSection.Height - 1);
                }
            };

            var sshGrid = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                AutoSize = true,
                AutoSizeMode = AutoSizeMode.GrowAndShrink,
                ColumnCount = 4,
                BackColor = Color.Transparent
            };
            sshGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, labelColWidth - S(12)));
            sshGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, hostColWidth));
            sshGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, portLabelColWidth));
            sshGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, portColWidth - S(12)));

            // SSH Row 0: Auth mode selector
            sshGrid.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            sshGrid.Controls.Add(MakeLabel("认证模式："), 0, 0);
            _cmbSshAuthMode = new ComboBox
            {
                DropDownStyle = ComboBoxStyle.DropDownList,
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(5), 0, S(5))
            };
            _cmbSshAuthMode.Items.Add("账号 + 密码");
            _cmbSshAuthMode.Items.Add("证书认证");
            _cmbSshAuthMode.Items.Add("证书 + 密码");
            string initMode = isEdit ? existing.EffectiveSshAuthMode : "password";
            _cmbSshAuthMode.SelectedIndex = initMode == "key" ? 1 : (initMode == "key_password" ? 2 : 0);
            sshGrid.Controls.Add(_cmbSshAuthMode, 1, 0);
            sshGrid.SetColumnSpan(_cmbSshAuthMode, 3);

            // SSH Row 1: Host & Port
            sshGrid.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            sshGrid.Controls.Add(MakeLabel("SSH 主机："), 0, 1);
            _txtSshHost = new TextBox
            {
                Text = isEdit && existing.sshHost != null ? existing.sshHost : "",
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(5), 0, S(5))
            };
            sshGrid.Controls.Add(_txtSshHost, 1, 1);

            var lblSshPort = MakeLabel("端口：");
            lblSshPort.Anchor = AnchorStyles.Right;
            lblSshPort.Margin = new Padding(S(8), 0, S(4), 0);
            sshGrid.Controls.Add(lblSshPort, 2, 1);

            _numSshPort = new NumericUpDown
            {
                Minimum = 1,
                Maximum = 65535,
                Value = (isEdit && existing.sshPort > 0) ? existing.sshPort : 22,
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(5), 0, S(5))
            };
            sshGrid.Controls.Add(_numSshPort, 3, 1);

            // SSH Row 2: User & Password
            sshGrid.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            sshGrid.Controls.Add(MakeLabel("SSH 用户："), 0, 2);
            _txtSshUser = new TextBox
            {
                Text = isEdit && existing.sshUser != null ? existing.sshUser : "root",
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(5), 0, S(5))
            };
            sshGrid.Controls.Add(_txtSshUser, 1, 2);

            _lblSshPass = MakeLabel("密码：");
            _lblSshPass.Anchor = AnchorStyles.Right;
            _lblSshPass.Margin = new Padding(S(8), 0, S(4), 0);
            sshGrid.Controls.Add(_lblSshPass, 2, 2);

            _txtSshPassword = new TextBox
            {
                Text = isEdit && existing.sshPassword != null ? existing.sshPassword : "",
                UseSystemPasswordChar = true,
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(5), 0, S(5))
            };
            sshGrid.Controls.Add(_txtSshPassword, 3, 2);

            // SSH Row 3: Key path + Browse button
            sshGrid.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            _lblSshKey = MakeLabel("证书/私钥：");
            sshGrid.Controls.Add(_lblSshKey, 0, 3);
            _txtSshKeyPath = new TextBox
            {
                Text = isEdit && existing.sshKeyPath != null ? existing.sshKeyPath : "",
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(5), S(8), S(5))
            };
            sshGrid.Controls.Add(_txtSshKeyPath, 1, 3);
            sshGrid.SetColumnSpan(_txtSshKeyPath, 2);

            _btnBrowseKey = new Button
            {
                Text = "浏览...",
                Dock = DockStyle.Fill,
                Height = S(28),
                FlatStyle = FlatStyle.Flat,
                BackColor = Color.White,
                ForeColor = Color.FromArgb(51, 65, 85),
                Margin = new Padding(0, S(4), 0, S(4)),
                Cursor = Cursors.Hand
            };
            _btnBrowseKey.FlatAppearance.BorderColor = Color.FromArgb(203, 213, 225);
            _btnBrowseKey.Click += delegate
            {
                using (var ofd = new OpenFileDialog())
                {
                    ofd.Title = "选择 SSH 证书/私钥文件";
                    string sshDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".ssh");
                    if (Directory.Exists(sshDir)) ofd.InitialDirectory = sshDir;
                    ofd.Filter = "所有文件 (*.*)|*.*";
                    if (ofd.ShowDialog(this) == DialogResult.OK)
                    {
                        _txtSshKeyPath.Text = ofd.FileName;
                    }
                }
            };
            sshGrid.Controls.Add(_btnBrowseKey, 3, 3);

            // SSH Row 4: Passphrase (optional, for key / key+password)
            sshGrid.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            _lblSshPassphrase = MakeLabel("通行短语：");
            sshGrid.Controls.Add(_lblSshPassphrase, 0, 4);
            _txtSshPassphrase = new TextBox
            {
                Text = isEdit && existing.sshPassphrase != null ? existing.sshPassphrase : "",
                UseSystemPasswordChar = true,
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(5), 0, S(5))
            };
            sshGrid.Controls.Add(_txtSshPassphrase, 1, 4);

            _lblPassphraseNote = new Label
            {
                Text = "（可选，证书无加密可留空）",
                AutoSize = true,
                Anchor = AnchorStyles.Left,
                ForeColor = Color.FromArgb(100, 116, 139),
                Font = new Font("Microsoft YaHei UI", 8.5f),
                Margin = new Padding(S(8), 0, 0, 0)
            };
            sshGrid.Controls.Add(_lblPassphraseNote, 2, 4);
            sshGrid.SetColumnSpan(_lblPassphraseNote, 2);

            // SSH Row 5: Hint
            sshGrid.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            _lblSshHint = new Label
            {
                Text = "",
                AutoSize = true,
                ForeColor = Color.FromArgb(100, 116, 139),
                Font = new Font("Microsoft YaHei UI", 8.5f),
                Margin = new Padding(0, S(2), 0, 0)
            };
            sshGrid.Controls.Add(_lblSshHint, 1, 5);
            sshGrid.SetColumnSpan(_lblSshHint, 3);

            // SSH Row 6: Test Connection button + status
            sshGrid.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            var testFlow = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                AutoSize = true,
                WrapContents = true,
                Margin = new Padding(0, S(8), 0, 0)
            };
            _btnTestSsh = new Button
            {
                Text = "测试 SSH 连接",
                AutoSize = true,
                Height = S(30),
                Padding = new Padding(S(10), 0, S(10), 0),
                Margin = new Padding(0, 0, S(10), 0),
                BackColor = Color.FromArgb(240, 253, 244),
                ForeColor = Color.FromArgb(21, 128, 61),
                FlatStyle = FlatStyle.Flat,
                Cursor = Cursors.Hand
            };
            _btnTestSsh.FlatAppearance.BorderColor = Color.FromArgb(134, 239, 172);
            _btnTestSsh.Click += OnTestSshClick;

            _lblTestStatus = new Label
            {
                Text = "",
                AutoSize = true,
                MaximumSize = new Size(S(300), 0),
                Margin = new Padding(0, S(6), 0, 0),
                ForeColor = Color.FromArgb(71, 85, 105)
            };
            testFlow.Controls.Add(_btnTestSsh);
            testFlow.Controls.Add(_lblTestStatus);
            sshGrid.Controls.Add(testFlow, 1, 6);
            sshGrid.SetColumnSpan(testFlow, 3);

            Action updateAuthModeUi = delegate
            {
                int idx = _cmbSshAuthMode.SelectedIndex;
                bool showPass = (idx == 0 || idx == 2);
                bool showKey = (idx == 1 || idx == 2);
                _lblSshPass.Visible = showPass;
                _txtSshPassword.Visible = showPass;
                _lblSshPass.Text = "密码：";
                _lblSshKey.Visible = showKey;
                _txtSshKeyPath.Visible = showKey;
                _btnBrowseKey.Visible = showKey;
                _lblSshPassphrase.Visible = showKey;
                _txtSshPassphrase.Visible = showKey;
                _lblPassphraseNote.Visible = showKey;
                if (idx == 0)
                {
                    _lblSshHint.Text = "使用 SSH 账号与登录密码连接远程服务器";
                }
                else if (idx == 1)
                {
                    _lblSshHint.Text = "使用证书/私钥认证；留空证书文件时自动使用 ~/.ssh 默认密钥";
                }
                else
                {
                    _lblSshHint.Text = "同时使用证书/私钥与登录密码认证（证书有加密时填写通行短语）";
                }
            };
            _cmbSshAuthMode.SelectedIndexChanged += delegate { updateAuthModeUi(); };
            updateAuthModeUi();

            _sshSection.Controls.Add(sshGrid);
            root.Controls.Add(_sshSection, 0, row);
            root.SetColumnSpan(_sshSection, 4);
            row++;

            // Row 3: Listen host & port
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            _lblListenHost = MakeLabel(isSsh ? "本地监听：" : "监听地址：");
            root.Controls.Add(_lblListenHost, 0, row);
            _txtListenHost = new TextBox
            {
                Text = isEdit ? existing.listenHost : "0.0.0.0",
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(6), 0, S(6))
            };
            root.Controls.Add(_txtListenHost, 1, row);

            var lblListenPort = MakeLabel("端口：");
            lblListenPort.Anchor = AnchorStyles.Right;
            lblListenPort.Margin = new Padding(S(8), 0, S(4), 0);
            root.Controls.Add(lblListenPort, 2, row);

            _numListenPort = new NumericUpDown
            {
                Minimum = 1,
                Maximum = 65535,
                Value = isEdit ? existing.listenPort : 2081,
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(6), 0, S(6))
            };
            root.Controls.Add(_numListenPort, 3, row);
            row++;

            // Row 4: Target host & port
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            _lblTargetHost = MakeLabel(isSsh ? "远程目标：" : "目标地址：");
            root.Controls.Add(_lblTargetHost, 0, row);
            _txtTargetHost = new TextBox
            {
                Text = isEdit ? existing.targetHost : "127.0.0.1",
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(6), 0, S(6))
            };
            root.Controls.Add(_txtTargetHost, 1, row);

            var lblTargetPort = MakeLabel("端口：");
            lblTargetPort.Anchor = AnchorStyles.Right;
            lblTargetPort.Margin = new Padding(S(8), 0, S(4), 0);
            root.Controls.Add(lblTargetPort, 2, row);

            _numTargetPort = new NumericUpDown
            {
                Minimum = 1,
                Maximum = 65535,
                Value = isEdit ? existing.targetPort : 15556,
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(6), 0, S(6))
            };
            root.Controls.Add(_numTargetPort, 3, row);
            row++;

            // Row 5: AutoStart checkbox
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            _chkAutoStart = new CheckBox
            {
                AutoSize = true,
                Text = "开机启动时自动开启此转发",
                Checked = isEdit ? existing.autoStart : true,
                Margin = new Padding(0, S(12), 0, S(4)),
                ForeColor = Color.FromArgb(30, 41, 59),
                Cursor = Cursors.Hand
            };
            root.Controls.Add(_chkAutoStart, 1, row);
            root.SetColumnSpan(_chkAutoStart, 3);
            row++;

            // Row 6: StartNow checkbox (only when adding)
            _chkStartNow = new CheckBox
            {
                AutoSize = true,
                Text = "保存后立即启动",
                Checked = true,
                Visible = !isEdit,
                Margin = new Padding(0, S(4), 0, S(4)),
                ForeColor = Color.FromArgb(30, 41, 59),
                Cursor = Cursors.Hand
            };
            if (!isEdit)
            {
                root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
                root.Controls.Add(_chkStartNow, 1, row);
                root.SetColumnSpan(_chkStartNow, 3);
                row++;
            }

            // Divider line
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            var divider = new Panel
            {
                Height = 1,
                Dock = DockStyle.Fill,
                BackColor = Color.FromArgb(226, 232, 240),
                Margin = new Padding(0, S(14), 0, S(14))
            };
            root.Controls.Add(divider, 0, row);
            root.SetColumnSpan(divider, 4);
            row++;

            // Button bar
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            var btnPanel = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                AutoSize = true,
                FlowDirection = FlowDirection.RightToLeft,
                WrapContents = false,
                Margin = new Padding(0)
            };

            var btnCancel = new Button
            {
                Text = "取消",
                Size = new Size(btnWidth, btnHeight),
                Margin = new Padding(S(10), 0, 0, 0),
                FlatStyle = FlatStyle.Flat,
                BackColor = Color.White,
                ForeColor = Color.FromArgb(51, 65, 85),
                Cursor = Cursors.Hand,
                DialogResult = DialogResult.Cancel
            };
            btnCancel.FlatAppearance.BorderColor = Color.FromArgb(203, 213, 225);

            var btnOk = new Button
            {
                Text = "保存",
                Size = new Size(btnWidth, btnHeight),
                Margin = new Padding(0),
                BackColor = Color.FromArgb(37, 99, 235),
                ForeColor = Color.White,
                FlatStyle = FlatStyle.Flat,
                Cursor = Cursors.Hand
            };
            btnOk.FlatAppearance.BorderSize = 0;
            btnOk.Click += OnSaveClick;

            btnPanel.Controls.Add(btnCancel);
            btnPanel.Controls.Add(btnOk);
            root.Controls.Add(btnPanel, 0, row);
            root.SetColumnSpan(btnPanel, 4);

            EventHandler onTypeChanged = delegate
            {
                bool sshSelected = _rbSsh.Checked;
                _sshSection.Visible = sshSelected;
                _lblListenHost.Text = sshSelected ? "本地监听：" : "监听地址：";
                _lblTargetHost.Text = sshSelected ? "远程目标：" : "目标地址：";
                if (!isEdit && sshSelected && _txtListenHost.Text == "0.0.0.0")
                {
                    _txtListenHost.Text = "127.0.0.1";
                }
            };
            _rbTcp.CheckedChanged += onTypeChanged;
            _rbSsh.CheckedChanged += onTypeChanged;

            Controls.Add(root);
            AcceptButton = btnOk;
            CancelButton = btnCancel;
            FormClosed += delegate
            {
                if (_testCts != null)
                {
                    try { _testCts.Cancel(); } catch { }
                    try { _testCts.Dispose(); } catch { }
                    _testCts = null;
                }
            };
        }

        private async void OnTestSshClick(object sender, EventArgs e)
        {
            string sshExe = EnvironmentChecker.FindSshExe();
            if (string.IsNullOrEmpty(sshExe))
            {
                using (var dlg = new EnvCheckDialog(null))
                {
                    dlg.ShowDialog(this);
                }
                return;
            }

            string sshAuthMode = _cmbSshAuthMode.SelectedIndex == 1 ? "key" : (_cmbSshAuthMode.SelectedIndex == 2 ? "key_password" : "password");
            string sshHost = _txtSshHost.Text.Trim();
            int sshPort = (int)_numSshPort.Value;
            string sshUser = _txtSshUser.Text.Trim();
            string sshKeyPath = _txtSshKeyPath.Text.Trim();
            string sshPassphrase = _txtSshPassphrase.Text;
            string sshPassword = _txtSshPassword.Text;

            if (string.IsNullOrEmpty(sshHost))
            {
                MessageBox.Show(this, "请先填写 SSH 主机地址。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            if (sshAuthMode == "password")
            {
                if (string.IsNullOrEmpty(sshUser) || string.IsNullOrEmpty(sshPassword))
                {
                    MessageBox.Show(this, "请先填写 SSH 用户名和密码。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    return;
                }
            }
            else if (sshAuthMode == "key")
            {
                if (!string.IsNullOrEmpty(sshKeyPath) && !File.Exists(sshKeyPath))
                {
                    MessageBox.Show(this, "指定的证书/私钥文件不存在：" + sshKeyPath, "提示", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    return;
                }
            }
            else if (sshAuthMode == "key_password")
            {
                if (string.IsNullOrEmpty(sshKeyPath) || !File.Exists(sshKeyPath))
                {
                    MessageBox.Show(this, "请先选择有效的证书/私钥文件。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    return;
                }
                if (string.IsNullOrEmpty(sshPassword))
                {
                    MessageBox.Show(this, "请先填写 SSH 登录密码。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    return;
                }
            }

            if (_testCts != null)
            {
                try { _testCts.Cancel(); } catch { }
                try { _testCts.Dispose(); } catch { }
            }
            _testCts = new CancellationTokenSource();
            var token = _testCts.Token;

            _btnTestSsh.Enabled = false;
            _btnTestSsh.Text = "测试中...";
            _lblTestStatus.ForeColor = Color.FromArgb(37, 99, 235);
            _lblTestStatus.Text = "正在连接 " + sshHost + ":" + sshPort + " ...";

            var result = await Task.Run(() => RunSshTest(sshExe, sshAuthMode, sshHost, sshPort, sshUser, sshKeyPath, sshPassphrase, sshPassword, token));

            if (IsDisposed || token.IsCancellationRequested) return;

            _btnTestSsh.Enabled = true;
            _btnTestSsh.Text = "测试 SSH 连接";
            if (result.Item1)
            {
                _lblTestStatus.ForeColor = Color.FromArgb(21, 128, 61);
                _lblTestStatus.Text = result.Item2;
            }
            else
            {
                _lblTestStatus.ForeColor = Color.FromArgb(185, 28, 28);
                _lblTestStatus.Text = "✗ " + result.Item2;
            }
        }

        private static Tuple<bool, string> RunSshTest(
            string sshExe, string authMode, string sshHost, int sshPort,
            string sshUser, string sshKeyPath, string sshPassphrase, string sshPassword,
            CancellationToken token)
        {
            string askpassPath = null;
            Process proc = null;
            var sw = Stopwatch.StartNew();

            try
            {
                bool hasPassword = !string.IsNullOrEmpty(sshPassword);
                bool hasPassphrase = !string.IsNullOrEmpty(sshPassphrase);
                bool useAskpass = (authMode == "password" && hasPassword)
                    || (authMode == "key" && hasPassphrase)
                    || (authMode == "key_password" && (hasPassword || hasPassphrase));

                var args = new StringBuilder();
                args.Append("-T ");
                args.Append("-o ConnectTimeout=10 ");
                args.Append("-o StrictHostKeyChecking=accept-new ");
                args.Append("-o NumberOfPasswordPrompts=1 ");
                args.AppendFormat("-p {0} ", sshPort);

                if (authMode == "password")
                {
                    args.Append("-o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive ");
                }
                else
                {
                    if (!string.IsNullOrWhiteSpace(sshKeyPath))
                    {
                        args.AppendFormat("-i \"{0}\" -o IdentitiesOnly=yes ", sshKeyPath.Trim());
                    }
                    if (authMode == "key" && !hasPassphrase)
                    {
                        args.Append("-o BatchMode=yes ");
                    }
                }

                string dest = string.IsNullOrWhiteSpace(sshUser) ? sshHost : (sshUser + "@" + sshHost);
                args.Append(dest);
                args.Append(" exit 0");

                var psi = new ProcessStartInfo
                {
                    FileName = sshExe,
                    Arguments = args.ToString(),
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    RedirectStandardError = true,
                    RedirectStandardOutput = true
                };

                if (useAskpass)
                {
                    askpassPath = Path.Combine(Path.GetTempPath(), "pfm-test-askpass-" + Guid.NewGuid().ToString("N") + ".cmd");
                    string askpassScript = "@powershell -NoProfile -Command \"$p = $args[0]; if ($p -match 'passphrase') { [Console]::WriteLine($env:PFM_SSH_PASSPHRASE) } else { [Console]::WriteLine($env:PFM_SSH_PASS) }\" %*\r\n";
                    File.WriteAllText(askpassPath, askpassScript, Encoding.ASCII);
                    psi.EnvironmentVariables["SSH_ASKPASS"] = askpassPath;
                    psi.EnvironmentVariables["SSH_ASKPASS_REQUIRE"] = "force";
                    psi.EnvironmentVariables["DISPLAY"] = "pfm:0";
                    psi.EnvironmentVariables["PFM_SSH_PASS"] = sshPassword ?? "";
                    psi.EnvironmentVariables["PFM_SSH_PASSPHRASE"] = sshPassphrase ?? "";
                }

                var errBuf = new StringBuilder();
                proc = new Process { StartInfo = psi };
                proc.ErrorDataReceived += delegate(object s, DataReceivedEventArgs ev)
                {
                    if (!string.IsNullOrWhiteSpace(ev.Data))
                    {
                        errBuf.AppendLine(ev.Data.Trim());
                    }
                };

                proc.Start();
                proc.BeginErrorReadLine();

                int waited = 0;
                while (!proc.HasExited && waited < 15000)
                {
                    if (token.IsCancellationRequested)
                    {
                        try { proc.Kill(); } catch { }
                        return Tuple.Create(false, "测试已取消");
                    }
                    Thread.Sleep(100);
                    waited += 100;
                }

                if (!proc.HasExited)
                {
                    try { proc.Kill(); } catch { }
                    return Tuple.Create(false, "连接超时 (15秒)");
                }

                sw.Stop();
                if (proc.ExitCode == 0)
                {
                    return Tuple.Create(true, string.Format("✓ 连接成功 ({0} ms)", sw.ElapsedMilliseconds));
                }

                string errMsg = errBuf.ToString().Trim();
                if (string.IsNullOrEmpty(errMsg))
                {
                    errMsg = string.Format("认证或连接失败 (退出码 {0})", proc.ExitCode);
                }
                else
                {
                    string[] lines = errMsg.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
                    errMsg = lines.Length > 0 ? lines[lines.Length - 1] : errMsg;
                }
                return Tuple.Create(false, errMsg);
            }
            catch (Exception ex)
            {
                return Tuple.Create(false, ex.Message);
            }
            finally
            {
                if (proc != null)
                {
                    try { if (!proc.HasExited) proc.Kill(); } catch { }
                    try { proc.Dispose(); } catch { }
                }
                if (!string.IsNullOrEmpty(askpassPath))
                {
                    try { if (File.Exists(askpassPath)) File.Delete(askpassPath); } catch { }
                }
            }
        }

        private static Label MakeLabel(string text)
        {
            return new Label
            {
                Text = text,
                AutoSize = true,
                Anchor = AnchorStyles.Left,
                TextAlign = ContentAlignment.MiddleLeft,
                Margin = new Padding(0, 0, 6, 0),
                ForeColor = Color.FromArgb(51, 65, 85)
            };
        }

        private void OnSaveClick(object sender, EventArgs e)
        {
            bool isSsh = _rbSsh.Checked;
            string listenHost = _txtListenHost.Text.Trim();
            string targetHost = _txtTargetHost.Text.Trim();
            int listenPort = (int)_numListenPort.Value;
            int targetPort = (int)_numTargetPort.Value;

            if (string.IsNullOrEmpty(listenHost))
            {
                MessageBox.Show(this, "本地监听地址不能为空。", "校验失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            IPAddress parsedIp;
            if (listenHost != "0.0.0.0" && listenHost != "::" && !IPAddress.TryParse(listenHost, out parsedIp))
            {
                MessageBox.Show(this, "本地监听地址必须是有效的 IP（例如 0.0.0.0 或 127.0.0.1）。", "校验失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            if (string.IsNullOrEmpty(targetHost))
            {
                MessageBox.Show(this, isSsh ? "远程目标地址不能为空（通常为 127.0.0.1）。" : "目标地址不能为空。", "校验失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }

            string sshAuthMode = _cmbSshAuthMode.SelectedIndex == 1 ? "key" : (_cmbSshAuthMode.SelectedIndex == 2 ? "key_password" : "password");
            string sshHost = _txtSshHost.Text.Trim();
            int sshPort = (int)_numSshPort.Value;
            string sshUser = _txtSshUser.Text.Trim();
            string sshKeyPath = _txtSshKeyPath.Text.Trim();
            string sshPassphrase = _txtSshPassphrase.Text;
            string sshPassword = _txtSshPassword.Text;

            if (isSsh)
            {
                if (string.IsNullOrEmpty(sshHost))
                {
                    MessageBox.Show(this, "请填写 SSH 主机地址（IP 或域名）。", "校验失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    return;
                }
                if (sshAuthMode == "password")
                {
                    if (string.IsNullOrEmpty(sshUser))
                    {
                        MessageBox.Show(this, "请填写 SSH 用户名。", "校验失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                        return;
                    }
                    if (string.IsNullOrEmpty(sshPassword))
                    {
                        MessageBox.Show(this, "账号 + 密码模式下请填写 SSH 密码。", "校验失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                        return;
                    }
                    sshKeyPath = "";
                    sshPassphrase = "";
                }
                else if (sshAuthMode == "key")
                {
                    if (!string.IsNullOrEmpty(sshKeyPath) && !File.Exists(sshKeyPath))
                    {
                        MessageBox.Show(this, "指定的证书/私钥文件不存在：" + sshKeyPath, "校验失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                        return;
                    }
                    sshPassword = "";
                }
                else if (sshAuthMode == "key_password")
                {
                    if (string.IsNullOrEmpty(sshKeyPath))
                    {
                        MessageBox.Show(this, "证书 + 密码模式下请选择证书/私钥文件。", "校验失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                        return;
                    }
                    if (!File.Exists(sshKeyPath))
                    {
                        MessageBox.Show(this, "指定的证书/私钥文件不存在：" + sshKeyPath, "校验失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                        return;
                    }
                    if (string.IsNullOrEmpty(sshPassword))
                    {
                        MessageBox.Show(this, "证书 + 密码模式下请填写 SSH 登录密码。", "校验失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                        return;
                    }
                }
            }

            string name = _txtName.Text.Trim();
            if (string.IsNullOrEmpty(name))
            {
                name = isSsh
                    ? string.Format("SSH {0}:{1} -> 本地:{2}", sshHost, targetPort, listenPort)
                    : string.Format("{0} -> {1}:{2}", listenPort, targetHost, targetPort);
            }

            ResultRule = new RuleConfig
            {
                id = string.IsNullOrEmpty(_existingId) ? ("rule-" + Guid.NewGuid().ToString("N").Substring(0, 8)) : _existingId,
                name = name,
                type = isSsh ? "ssh" : "tcp",
                listenHost = listenHost,
                listenPort = listenPort,
                targetHost = targetHost,
                targetPort = targetPort,
                autoStart = _chkAutoStart.Checked,
                sshAuthMode = isSsh ? sshAuthMode : "",
                sshHost = isSsh ? sshHost : "",
                sshPort = isSsh ? sshPort : 22,
                sshUser = isSsh ? sshUser : "",
                sshKeyPath = isSsh ? sshKeyPath : "",
                sshPassphrase = isSsh ? sshPassphrase : "",
                sshPassword = isSsh ? sshPassword : ""
            };

            DialogResult = DialogResult.OK;
            Close();
        }
    }

    public class DepCheckResult
    {
        public string Name;
        public bool Installed;
        public string VersionOrDetail;
        public string ExecutablePath;
        public string RequiredFor;
        public string DownloadUrl;
        public bool SupportsWindowsOptionalInstall;
    }

    internal static class EnvironmentChecker
    {
        public const string OpenSshDownloadUrl = "https://github.com/PowerShell/Win32-OpenSSH/releases";
        public const string PowerShellDownloadUrl = "https://github.com/PowerShell/PowerShell/releases";
        public const string DotNetDownloadUrl = "https://dotnet.microsoft.com/download/dotnet-framework/net48";

        public static string FindSshExe()
        {
            string sysSsh = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"OpenSSH\ssh.exe");
            if (File.Exists(sysSsh)) return sysSsh;

            string fromPath = FindInPath("ssh.exe");
            if (!string.IsNullOrEmpty(fromPath)) return fromPath;

            string[] commonPaths =
            {
                @"C:\Program Files\OpenSSH\ssh.exe",
                @"C:\Program Files\Git\usr\bin\ssh.exe",
                @"C:\Program Files (x86)\Git\usr\bin\ssh.exe"
            };
            foreach (var p in commonPaths)
            {
                if (File.Exists(p)) return p;
            }
            return null;
        }

        public static string FindPowerShellExe()
        {
            string sysPs = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
            if (File.Exists(sysPs)) return sysPs;
            return FindInPath("powershell.exe");
        }

        private static string FindInPath(string exeName)
        {
            string pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
            foreach (string rawDir in pathEnv.Split(';'))
            {
                string dir = rawDir.Trim().Trim('"');
                if (string.IsNullOrEmpty(dir)) continue;
                try
                {
                    string candidate = Path.Combine(dir, exeName);
                    if (File.Exists(candidate)) return candidate;
                }
                catch { }
            }
            return null;
        }

        private static string GetCommandVersion(string exePath, string arguments)
        {
            try
            {
                var psi = new ProcessStartInfo
                {
                    FileName = exePath,
                    Arguments = arguments,
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true
                };
                using (var proc = Process.Start(psi))
                {
                    if (proc == null) return "";
                    string stdout = proc.StandardOutput.ReadToEnd();
                    string stderr = proc.StandardError.ReadToEnd();
                    proc.WaitForExit(2000);
                    string combined = (string.IsNullOrWhiteSpace(stdout) ? stderr : stdout).Trim();
                    int nl = combined.IndexOfAny(new[] { '\r', '\n' });
                    return nl > 0 ? combined.Substring(0, nl).Trim() : combined;
                }
            }
            catch
            {
                return "";
            }
        }

        public static List<DepCheckResult> CheckAll()
        {
            var results = new List<DepCheckResult>();

            // 1. .NET Framework
            results.Add(new DepCheckResult
            {
                Name = ".NET Framework 运行时",
                Installed = true,
                VersionOrDetail = "CLR " + Environment.Version.ToString(),
                ExecutablePath = RuntimeEnvironment.GetRuntimeDirectory(),
                RequiredFor = "程序主界面与本地 TCP 转发",
                DownloadUrl = DotNetDownloadUrl,
                SupportsWindowsOptionalInstall = false
            });

            // 2. OpenSSH Client
            string sshPath = FindSshExe();
            string sshVer = !string.IsNullOrEmpty(sshPath) ? GetCommandVersion(sshPath, "-V") : "";
            results.Add(new DepCheckResult
            {
                Name = "OpenSSH 客户端 (ssh.exe)",
                Installed = !string.IsNullOrEmpty(sshPath),
                VersionOrDetail = !string.IsNullOrEmpty(sshPath)
                    ? (string.IsNullOrEmpty(sshVer) ? "已安装" : sshVer)
                    : "未检测到，SSH 隧道转发不可用",
                ExecutablePath = sshPath ?? "",
                RequiredFor = "SSH 隧道转发（远程端口映射）",
                DownloadUrl = OpenSshDownloadUrl,
                SupportsWindowsOptionalInstall = true
            });

            // 3. PowerShell (for SSH_ASKPASS)
            string psPath = FindPowerShellExe();
            results.Add(new DepCheckResult
            {
                Name = "Windows PowerShell",
                Installed = !string.IsNullOrEmpty(psPath),
                VersionOrDetail = !string.IsNullOrEmpty(psPath) ? "已就绪" : "未检测到，SSH 密码/通行短语自动填充可能受限",
                ExecutablePath = psPath ?? "",
                RequiredFor = "SSH 密码与证书通行短语静默认证",
                DownloadUrl = PowerShellDownloadUrl,
                SupportsWindowsOptionalInstall = false
            });

            return results;
        }

        public static bool HasMissingDependencies(List<DepCheckResult> results)
        {
            foreach (var r in results)
            {
                if (!r.Installed) return true;
            }
            return false;
        }

        public static void OpenUrl(string url)
        {
            try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); } catch { }
        }

        public static void OpenWindowsOptionalFeatures()
        {
            try { Process.Start(new ProcessStartInfo("ms-settings:optionalfeatures") { UseShellExecute = true }); } catch { }
        }

        public static void InstallOpenSshElevated()
        {
            try
            {
                var psi = new ProcessStartInfo
                {
                    FileName = "powershell.exe",
                    Arguments = "-NoExit -Command \"Write-Host '正在安装 Windows OpenSSH 客户端，请稍候...'; Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0; Write-Host '安装完成，可关闭此窗口并点击「重新检测」。'\"",
                    UseShellExecute = true,
                    Verb = "runas"
                };
                Process.Start(psi);
            }
            catch (Exception ex)
            {
                MessageBox.Show("未能启动管理员安装窗口: " + ex.Message, "提示", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        }
    }

    public class EnvCheckDialog : Form
    {
        private readonly TableLayoutPanel _listPanel;
        private readonly Label _lblHeaderStatus;
        private readonly Func<int, int> _s;

        public EnvCheckDialog(List<DepCheckResult> initialResults)
        {
            Text = "运行环境与基础依赖检测";
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.CenterParent;
            Font = new Font("Microsoft YaHei UI", 9.5f);
            BackColor = Color.White;
            AutoScaleMode = AutoScaleMode.None;
            AutoSize = true;
            AutoSizeMode = AutoSizeMode.GrowAndShrink;

            float scale = 1f;
            using (var g = CreateGraphics())
            {
                if (g.DpiX > 96f) scale = g.DpiX / 96f;
            }
            _s = delegate(int px) { return (int)Math.Round(px * scale); };

            var root = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                AutoSize = true,
                AutoSizeMode = AutoSizeMode.GrowAndShrink,
                ColumnCount = 1,
                Padding = new Padding(_s(20), _s(16), _s(20), _s(16)),
                BackColor = Color.White
            };

            _lblHeaderStatus = new Label
            {
                AutoSize = true,
                Font = new Font("Microsoft YaHei UI", 10f, FontStyle.Bold),
                Margin = new Padding(0, 0, 0, _s(12))
            };
            root.Controls.Add(_lblHeaderStatus, 0, 0);

            _listPanel = new TableLayoutPanel
            {
                AutoSize = true,
                AutoSizeMode = AutoSizeMode.GrowAndShrink,
                ColumnCount = 1,
                Margin = new Padding(0)
            };
            root.Controls.Add(_listPanel, 0, 1);

            var bottomFlow = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                AutoSize = true,
                FlowDirection = FlowDirection.RightToLeft,
                WrapContents = false,
                Margin = new Padding(0, _s(14), 0, 0)
            };

            var btnClose = new Button
            {
                Text = "关闭",
                Size = new Size(_s(88), _s(34)),
                Margin = new Padding(_s(8), 0, 0, 0),
                FlatStyle = FlatStyle.Flat,
                BackColor = Color.FromArgb(37, 99, 235),
                ForeColor = Color.White,
                Cursor = Cursors.Hand,
                DialogResult = DialogResult.OK
            };
            btnClose.FlatAppearance.BorderSize = 0;

            var btnRecheck = new Button
            {
                Text = "重新检测",
                Size = new Size(_s(96), _s(34)),
                Margin = new Padding(0),
                FlatStyle = FlatStyle.Flat,
                BackColor = Color.White,
                ForeColor = Color.FromArgb(51, 65, 85),
                Cursor = Cursors.Hand
            };
            btnRecheck.FlatAppearance.BorderColor = Color.FromArgb(203, 213, 225);
            btnRecheck.Click += delegate { RenderResults(EnvironmentChecker.CheckAll()); };

            bottomFlow.Controls.Add(btnClose);
            bottomFlow.Controls.Add(btnRecheck);
            root.Controls.Add(bottomFlow, 0, 2);

            Controls.Add(root);
            AcceptButton = btnClose;
            CancelButton = btnClose;

            RenderResults(initialResults ?? EnvironmentChecker.CheckAll());
        }

        private void RenderResults(List<DepCheckResult> results)
        {
            bool hasMissing = EnvironmentChecker.HasMissingDependencies(results);
            _lblHeaderStatus.Text = hasMissing
                ? "检测到缺少部分基础依赖，可能影响 SSH 转发功能："
                : "所有基础运行环境均已就绪，可正常使用全部功能。";
            _lblHeaderStatus.ForeColor = hasMissing ? Color.FromArgb(185, 28, 28) : Color.FromArgb(21, 128, 61);

            _listPanel.SuspendLayout();
            _listPanel.Controls.Clear();
            _listPanel.RowStyles.Clear();

            int cardWidth = _s(540);
            for (int i = 0; i < results.Count; i++)
            {
                var item = results[i];
                _listPanel.RowStyles.Add(new RowStyle(SizeType.AutoSize));

                var card = new Panel
                {
                    Width = cardWidth,
                    AutoSize = true,
                    AutoSizeMode = AutoSizeMode.GrowAndShrink,
                    MinimumSize = new Size(cardWidth, 0),
                    BackColor = item.Installed ? Color.FromArgb(248, 250, 252) : Color.FromArgb(254, 242, 242),
                    Padding = new Padding(_s(12), _s(10), _s(12), _s(10)),
                    Margin = new Padding(0, 0, 0, _s(8))
                };
                Color borderColor = item.Installed ? Color.FromArgb(226, 232, 240) : Color.FromArgb(252, 165, 165);
                card.Paint += delegate(object s, PaintEventArgs e)
                {
                    using (var pen = new Pen(borderColor))
                    {
                        e.Graphics.DrawRectangle(pen, 0, 0, card.Width - 1, card.Height - 1);
                    }
                };

                var inner = new TableLayoutPanel
                {
                    Dock = DockStyle.Fill,
                    AutoSize = true,
                    AutoSizeMode = AutoSizeMode.GrowAndShrink,
                    ColumnCount = 1,
                    BackColor = Color.Transparent
                };

                var lblTitle = new Label
                {
                    Text = string.Format("{0}  {1}", item.Installed ? "✓" : "✗", item.Name),
                    AutoSize = true,
                    Font = new Font("Microsoft YaHei UI", 9.5f, FontStyle.Bold),
                    ForeColor = item.Installed ? Color.FromArgb(21, 128, 61) : Color.FromArgb(185, 28, 28),
                    Margin = new Padding(0, 0, 0, _s(3))
                };
                inner.Controls.Add(lblTitle);

                var lblDetail = new Label
                {
                    Text = string.Format("状态：{0}   |   用途：{1}", item.VersionOrDetail, item.RequiredFor),
                    AutoSize = true,
                    MaximumSize = new Size(cardWidth - _s(28), 0),
                    ForeColor = Color.FromArgb(51, 65, 85),
                    Margin = new Padding(0, 0, 0, _s(2))
                };
                inner.Controls.Add(lblDetail);

                if (!string.IsNullOrEmpty(item.ExecutablePath))
                {
                    var lblPath = new Label
                    {
                        Text = "路径：" + item.ExecutablePath,
                        AutoSize = true,
                        MaximumSize = new Size(cardWidth - _s(28), 0),
                        ForeColor = Color.FromArgb(100, 116, 139),
                        Font = new Font("Microsoft YaHei UI", 8.5f),
                        Margin = new Padding(0)
                    };
                    inner.Controls.Add(lblPath);
                }

                if (!item.Installed)
                {
                    var actionFlow = new FlowLayoutPanel
                    {
                        AutoSize = true,
                        WrapContents = true,
                        Margin = new Padding(0, _s(8), 0, 0)
                    };

                    if (item.SupportsWindowsOptionalInstall)
                    {
                        var btnAutoInstall = new Button
                        {
                            Text = "一键安装 OpenSSH (管理员)",
                            AutoSize = true,
                            Height = _s(28),
                            Padding = new Padding(_s(8), 0, _s(8), 0),
                            Margin = new Padding(0, 0, _s(8), 0),
                            BackColor = Color.FromArgb(37, 99, 235),
                            ForeColor = Color.White,
                            FlatStyle = FlatStyle.Flat,
                            Cursor = Cursors.Hand
                        };
                        btnAutoInstall.FlatAppearance.BorderSize = 0;
                        btnAutoInstall.Click += delegate { EnvironmentChecker.InstallOpenSshElevated(); };
                        actionFlow.Controls.Add(btnAutoInstall);

                        var btnWinSettings = new Button
                        {
                            Text = "打开 Windows 可选功能",
                            AutoSize = true,
                            Height = _s(28),
                            Padding = new Padding(_s(8), 0, _s(8), 0),
                            Margin = new Padding(0, 0, _s(8), 0),
                            BackColor = Color.White,
                            ForeColor = Color.FromArgb(51, 65, 85),
                            FlatStyle = FlatStyle.Flat,
                            Cursor = Cursors.Hand
                        };
                        btnWinSettings.FlatAppearance.BorderColor = Color.FromArgb(203, 213, 225);
                        btnWinSettings.Click += delegate { EnvironmentChecker.OpenWindowsOptionalFeatures(); };
                        actionFlow.Controls.Add(btnWinSettings);
                    }

                    string url = item.DownloadUrl;
                    var btnDownload = new Button
                    {
                        Text = "打开官方下载页",
                        AutoSize = true,
                        Height = _s(28),
                        Padding = new Padding(_s(8), 0, _s(8), 0),
                        Margin = new Padding(0),
                        BackColor = Color.White,
                        ForeColor = Color.FromArgb(37, 99, 235),
                        FlatStyle = FlatStyle.Flat,
                        Cursor = Cursors.Hand
                    };
                    btnDownload.FlatAppearance.BorderColor = Color.FromArgb(147, 197, 253);
                    btnDownload.Click += delegate { EnvironmentChecker.OpenUrl(url); };
                    actionFlow.Controls.Add(btnDownload);

                    inner.Controls.Add(actionFlow);
                }

                card.Controls.Add(inner);
                _listPanel.Controls.Add(card, 0, i);
            }

            _listPanel.ResumeLayout();
        }
    }

    public class SyncConfig
    {
        public string webdavUrl { get; set; }
        public string username { get; set; }
        public string password { get; set; }
        public string masterPassword { get; set; }
        public string lastSyncTime { get; set; }
    }

    public class SyncPayload
    {
        public int version { get; set; }
        public string exportedAt { get; set; }
        public string machineName { get; set; }
        public List<RuleConfig> rules { get; set; }
        public Dictionary<string, string> keys { get; set; }
    }

    internal static class SyncCrypto
    {
        private static readonly byte[] Magic = Encoding.ASCII.GetBytes("PFM1");
        private const int SaltLen = 16;
        private const int IvLen = 16;
        private const int MacLen = 32;
        private const int Iterations = 100000;

        public static byte[] Encrypt(byte[] plaintext, string masterPassword)
        {
            byte[] salt = new byte[SaltLen];
            byte[] iv = new byte[IvLen];
            using (var rng = new RNGCryptoServiceProvider())
            {
                rng.GetBytes(salt);
                rng.GetBytes(iv);
            }

            byte[] encKey;
            byte[] macKey;
            DeriveKeys(masterPassword, salt, out encKey, out macKey);

            byte[] cipherBytes;
            using (var aes = Aes.Create())
            {
                aes.KeySize = 256;
                aes.Mode = CipherMode.CBC;
                aes.Padding = PaddingMode.PKCS7;
                aes.Key = encKey;
                aes.IV = iv;
                using (var ms = new MemoryStream())
                {
                    using (var cs = new CryptoStream(ms, aes.CreateEncryptor(), CryptoStreamMode.Write))
                    {
                        cs.Write(plaintext, 0, plaintext.Length);
                        cs.FlushFinalBlock();
                    }
                    cipherBytes = ms.ToArray();
                }
            }

            byte[] mac = ComputeHmac(macKey, Magic, salt, iv, cipherBytes);

            using (var outMs = new MemoryStream())
            {
                outMs.Write(Magic, 0, Magic.Length);
                outMs.Write(salt, 0, salt.Length);
                outMs.Write(iv, 0, iv.Length);
                outMs.Write(mac, 0, mac.Length);
                outMs.Write(cipherBytes, 0, cipherBytes.Length);
                return outMs.ToArray();
            }
        }

        public static byte[] Decrypt(byte[] envelope, string masterPassword)
        {
            int headerLen = Magic.Length + SaltLen + IvLen + MacLen;
            if (envelope == null || envelope.Length <= headerLen)
            {
                throw new InvalidOperationException("云端备份文件格式无效或已损坏。");
            }

            for (int i = 0; i < Magic.Length; i++)
            {
                if (envelope[i] != Magic[i])
                {
                    throw new InvalidOperationException("云端文件不是有效的 PortForwardManager 加密备份。");
                }
            }

            byte[] salt = new byte[SaltLen];
            byte[] iv = new byte[IvLen];
            byte[] storedMac = new byte[MacLen];
            int cipherLen = envelope.Length - headerLen;
            byte[] cipherBytes = new byte[cipherLen];

            int offset = Magic.Length;
            Buffer.BlockCopy(envelope, offset, salt, 0, SaltLen); offset += SaltLen;
            Buffer.BlockCopy(envelope, offset, iv, 0, IvLen); offset += IvLen;
            Buffer.BlockCopy(envelope, offset, storedMac, 0, MacLen); offset += MacLen;
            Buffer.BlockCopy(envelope, offset, cipherBytes, 0, cipherLen);

            byte[] encKey;
            byte[] macKey;
            DeriveKeys(masterPassword, salt, out encKey, out macKey);

            byte[] computedMac = ComputeHmac(macKey, Magic, salt, iv, cipherBytes);
            int diff = 0;
            for (int i = 0; i < MacLen; i++)
            {
                diff |= storedMac[i] ^ computedMac[i];
            }
            if (diff != 0)
            {
                throw new InvalidOperationException("同步主密码错误，或云端备份文件已被篡改。");
            }

            using (var aes = Aes.Create())
            {
                aes.KeySize = 256;
                aes.Mode = CipherMode.CBC;
                aes.Padding = PaddingMode.PKCS7;
                aes.Key = encKey;
                aes.IV = iv;
                using (var ms = new MemoryStream(cipherBytes))
                using (var cs = new CryptoStream(ms, aes.CreateDecryptor(), CryptoStreamMode.Read))
                using (var plainMs = new MemoryStream())
                {
                    cs.CopyTo(plainMs);
                    return plainMs.ToArray();
                }
            }
        }

        private static void DeriveKeys(string password, byte[] salt, out byte[] encKey, out byte[] macKey)
        {
            using (var kdf = new Rfc2898DeriveBytes(password ?? "", salt, Iterations))
            {
                encKey = kdf.GetBytes(32);
                macKey = kdf.GetBytes(32);
            }
        }

        private static byte[] ComputeHmac(byte[] macKey, byte[] magic, byte[] salt, byte[] iv, byte[] cipher)
        {
            using (var hmac = new HMACSHA256(macKey))
            using (var ms = new MemoryStream())
            {
                ms.Write(magic, 0, magic.Length);
                ms.Write(salt, 0, salt.Length);
                ms.Write(iv, 0, iv.Length);
                ms.Write(cipher, 0, cipher.Length);
                return hmac.ComputeHash(ms.ToArray());
            }
        }
    }

    internal static class WebDavClient
    {
        private const string DefaultFileName = "port-forward-sync.pfmenc";

        static WebDavClient()
        {
            try
            {
                // Enable TLS 1.2 on .NET Framework 4.x
                ServicePointManager.SecurityProtocol |= (SecurityProtocolType)3072 | SecurityProtocolType.Tls11 | SecurityProtocolType.Tls;
            }
            catch { }
        }

        public static void ResolveUrls(string rawUrl, out string folderUrl, out string fileUrl)
        {
            string url = (rawUrl ?? "").Trim();
            if (!url.StartsWith("http://", StringComparison.OrdinalIgnoreCase) &&
                !url.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidOperationException("WebDAV 地址必须以 http:// 或 https:// 开头。");
            }

            if (url.EndsWith(".pfmenc", StringComparison.OrdinalIgnoreCase) ||
                url.EndsWith(".bin", StringComparison.OrdinalIgnoreCase) ||
                url.EndsWith(".dat", StringComparison.OrdinalIgnoreCase))
            {
                fileUrl = url;
                int idx = url.LastIndexOf('/');
                folderUrl = idx > 8 ? url.Substring(0, idx + 1) : url;
            }
            else
            {
                folderUrl = url.EndsWith("/") ? url : (url + "/");
                fileUrl = folderUrl + DefaultFileName;
            }
        }

        private static HttpWebRequest CreateRequest(string url, string method, string username, string password)
        {
            var req = (HttpWebRequest)WebRequest.Create(url);
            req.Method = method;
            req.Timeout = 15000;
            req.ReadWriteTimeout = 15000;
            req.UserAgent = "PortForwardManager/1.0";
            if (!string.IsNullOrEmpty(username))
            {
                string token = Convert.ToBase64String(Encoding.UTF8.GetBytes(username + ":" + (password ?? "")));
                req.Headers["Authorization"] = "Basic " + token;
            }
            return req;
        }

        public static string TestConnection(string rawUrl, string username, string password)
        {
            string folderUrl, fileUrl;
            ResolveUrls(rawUrl, out folderUrl, out fileUrl);

            try
            {
                var req = CreateRequest(folderUrl, "PROPFIND", username, password);
                req.Headers["Depth"] = "0";
                using (var resp = (HttpWebResponse)req.GetResponse())
                {
                    return string.Format("连接成功 (HTTP {0})，同步目标: {1}", (int)resp.StatusCode, fileUrl);
                }
            }
            catch (WebException ex)
            {
                var resp = ex.Response as HttpWebResponse;
                if (resp != null)
                {
                    int code = (int)resp.StatusCode;
                    if (code == 404)
                    {
                        return "认证通过，目标目录尚不存在（首次上传时将自动创建）";
                    }
                    if (code == 401 || code == 403)
                    {
                        throw new InvalidOperationException("认证失败 (HTTP " + code + ")，请检查 WebDAV 账号和应用密码。");
                    }
                    throw new InvalidOperationException("WebDAV 返回错误: HTTP " + code + " " + resp.StatusDescription);
                }
                throw new InvalidOperationException("连接失败: " + ex.Message);
            }
        }

        private static void EnsureFolderExists(string folderUrl, string username, string password)
        {
            try
            {
                var req = CreateRequest(folderUrl, "MKCOL", username, password);
                using (var resp = (HttpWebResponse)req.GetResponse())
                {
                    // Created
                }
            }
            catch (WebException ex)
            {
                var resp = ex.Response as HttpWebResponse;
                if (resp != null)
                {
                    int code = (int)resp.StatusCode;
                    // 405 Method Not Allowed / 301 / 409 usually means folder already exists
                    if (code == 405 || code == 301 || code == 302) return;
                }
            }
        }

        public static string Upload(string rawUrl, string username, string password, byte[] data)
        {
            string folderUrl, fileUrl;
            ResolveUrls(rawUrl, out folderUrl, out fileUrl);

            EnsureFolderExists(folderUrl, username, password);

            try
            {
                var req = CreateRequest(fileUrl, "PUT", username, password);
                req.ContentType = "application/octet-stream";
                req.ContentLength = data.Length;
                using (var stream = req.GetRequestStream())
                {
                    stream.Write(data, 0, data.Length);
                }
                using (var resp = (HttpWebResponse)req.GetResponse())
                {
                    return fileUrl;
                }
            }
            catch (WebException ex)
            {
                var resp = ex.Response as HttpWebResponse;
                if (resp != null)
                {
                    int code = (int)resp.StatusCode;
                    if (code == 401 || code == 403)
                    {
                        throw new InvalidOperationException("WebDAV 认证失败 (HTTP " + code + ")，请检查账号和应用密码。");
                    }
                    throw new InvalidOperationException("上传失败: HTTP " + code + " " + resp.StatusDescription);
                }
                throw new InvalidOperationException("上传失败: " + ex.Message);
            }
        }

        public static byte[] Download(string rawUrl, string username, string password)
        {
            string folderUrl, fileUrl;
            ResolveUrls(rawUrl, out folderUrl, out fileUrl);

            try
            {
                var req = CreateRequest(fileUrl, "GET", username, password);
                using (var resp = (HttpWebResponse)req.GetResponse())
                using (var stream = resp.GetResponseStream())
                using (var ms = new MemoryStream())
                {
                    if (stream != null) stream.CopyTo(ms);
                    return ms.ToArray();
                }
            }
            catch (WebException ex)
            {
                var resp = ex.Response as HttpWebResponse;
                if (resp != null)
                {
                    int code = (int)resp.StatusCode;
                    if (code == 404)
                    {
                        throw new InvalidOperationException("云端尚未找到备份文件 (" + fileUrl + ")，请先在旧机器上执行上传。");
                    }
                    if (code == 401 || code == 403)
                    {
                        throw new InvalidOperationException("WebDAV 认证失败 (HTTP " + code + ")，请检查账号和应用密码。");
                    }
                    throw new InvalidOperationException("下载失败: HTTP " + code + " " + resp.StatusDescription);
                }
                throw new InvalidOperationException("下载失败: " + ex.Message);
            }
        }
    }

    public class WebDavSyncDialog : Form
    {
        private readonly string _syncConfigPath;
        private readonly string _keysDir;
        private readonly Func<List<RuleConfig>> _getRules;
        private readonly Action<List<RuleConfig>, bool> _applyRules;
        private readonly Action<string, string, bool> _log;

        private readonly TextBox _txtUrl;
        private readonly TextBox _txtUser;
        private readonly TextBox _txtPass;
        private readonly TextBox _txtMasterPass;
        private readonly CheckBox _chkSaveConfig;
        private readonly Label _lblStatus;
        private readonly Button _btnTest;
        private readonly Button _btnUpload;
        private readonly Button _btnDownload;

        public WebDavSyncDialog(
            Func<List<RuleConfig>> getRules,
            Action<List<RuleConfig>, bool> applyRules,
            Action<string, string, bool> log)
        {
            _getRules = getRules;
            _applyRules = applyRules;
            _log = log;
            _syncConfigPath = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "sync.json");
            _keysDir = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "keys");

            var saved = LoadSyncConfig();

            Text = "WebDAV 云同步（端到端加密 · 含证书）";
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.CenterParent;
            Font = new Font("Microsoft YaHei UI", 9.5f);
            BackColor = Color.White;
            AutoScaleMode = AutoScaleMode.None;
            AutoSize = true;
            AutoSizeMode = AutoSizeMode.GrowAndShrink;

            float scale = 1f;
            using (var g = CreateGraphics())
            {
                if (g.DpiX > 96f) scale = g.DpiX / 96f;
            }
            Func<int, int> S = delegate(int px) { return (int)Math.Round(px * scale); };

            var root = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                AutoSize = true,
                AutoSizeMode = AutoSizeMode.GrowAndShrink,
                ColumnCount = 2,
                Padding = new Padding(S(22), S(18), S(22), S(18)),
                BackColor = Color.White
            };
            root.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, S(104)));
            root.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, S(390)));

            int row = 0;
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            root.Controls.Add(MakeLabel("WebDAV 地址："), 0, row);
            _txtUrl = new TextBox
            {
                Text = !string.IsNullOrEmpty(saved.webdavUrl) ? saved.webdavUrl : "https://dav.jianguoyun.com/dav/PortForwardManager/",
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(5), 0, S(5))
            };
            root.Controls.Add(_txtUrl, 1, row++);

            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            root.Controls.Add(MakeLabel("WebDAV 账号："), 0, row);
            _txtUser = new TextBox
            {
                Text = saved.username ?? "",
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(5), 0, S(5))
            };
            root.Controls.Add(_txtUser, 1, row++);

            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            root.Controls.Add(MakeLabel("应用密码："), 0, row);
            _txtPass = new TextBox
            {
                Text = saved.password ?? "",
                UseSystemPasswordChar = true,
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(5), 0, S(5))
            };
            root.Controls.Add(_txtPass, 1, row++);

            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            root.Controls.Add(MakeLabel("同步主密码："), 0, row);
            _txtMasterPass = new TextBox
            {
                Text = saved.masterPassword ?? "",
                UseSystemPasswordChar = true,
                Dock = DockStyle.Fill,
                Margin = new Padding(0, S(5), 0, S(5))
            };
            root.Controls.Add(_txtMasterPass, 1, row++);

            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            var lblHint = new Label
            {
                Text = "安全说明：所有规则及 SSH 证书/私钥均先在本地使用「同步主密码」通过 AES-256 加密后再上传，云端无法查看明文。换机拉取后证书会自动还原至本机 keys 目录并修正路径。",
                AutoSize = true,
                MaximumSize = new Size(S(390), 0),
                ForeColor = Color.FromArgb(100, 116, 139),
                Font = new Font("Microsoft YaHei UI", 8.5f),
                Margin = new Padding(0, S(2), 0, S(8))
            };
            root.Controls.Add(lblHint, 1, row++);

            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            _chkSaveConfig = new CheckBox
            {
                Text = "记住 WebDAV 与主密码到本机 sync.json（已加入 .gitignore）",
                AutoSize = true,
                Checked = true,
                Margin = new Padding(0, S(2), 0, S(8)),
                ForeColor = Color.FromArgb(30, 41, 59),
                Cursor = Cursors.Hand
            };
            root.Controls.Add(_chkSaveConfig, 1, row++);

            // Action buttons row
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            var actionFlow = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                AutoSize = true,
                WrapContents = true,
                Margin = new Padding(0, S(6), 0, S(6))
            };

            _btnTest = new Button
            {
                Text = "测试连接",
                AutoSize = true,
                Height = S(34),
                Padding = new Padding(S(10), 0, S(10), 0),
                Margin = new Padding(0, 0, S(8), 0),
                BackColor = Color.White,
                ForeColor = Color.FromArgb(51, 65, 85),
                FlatStyle = FlatStyle.Flat,
                Cursor = Cursors.Hand
            };
            _btnTest.FlatAppearance.BorderColor = Color.FromArgb(203, 213, 225);
            _btnTest.Click += OnTestClick;

            _btnUpload = new Button
            {
                Text = "上传到云端（加密备份）",
                AutoSize = true,
                Height = S(34),
                Padding = new Padding(S(12), 0, S(12), 0),
                Margin = new Padding(0, 0, S(8), 0),
                BackColor = Color.FromArgb(37, 99, 235),
                ForeColor = Color.White,
                FlatStyle = FlatStyle.Flat,
                Cursor = Cursors.Hand
            };
            _btnUpload.FlatAppearance.BorderSize = 0;
            _btnUpload.Click += OnUploadClick;

            _btnDownload = new Button
            {
                Text = "从云端拉取（解密还原）",
                AutoSize = true,
                Height = S(34),
                Padding = new Padding(S(12), 0, S(12), 0),
                Margin = new Padding(0),
                BackColor = Color.FromArgb(240, 253, 244),
                ForeColor = Color.FromArgb(21, 128, 61),
                FlatStyle = FlatStyle.Flat,
                Cursor = Cursors.Hand
            };
            _btnDownload.FlatAppearance.BorderColor = Color.FromArgb(134, 239, 172);
            _btnDownload.Click += OnDownloadClick;

            actionFlow.Controls.Add(_btnTest);
            actionFlow.Controls.Add(_btnUpload);
            actionFlow.Controls.Add(_btnDownload);
            root.Controls.Add(actionFlow, 0, row);
            root.SetColumnSpan(actionFlow, 2);
            row++;

            // Status label
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            _lblStatus = new Label
            {
                Text = string.IsNullOrEmpty(saved.lastSyncTime) ? "提示：支持坚果云、Nextcloud、Alist、群晖等任意标准 WebDAV 服务" : ("上次同步：" + saved.lastSyncTime),
                AutoSize = true,
                MaximumSize = new Size(S(490), 0),
                ForeColor = Color.FromArgb(71, 85, 105),
                Margin = new Padding(0, S(6), 0, S(10))
            };
            root.Controls.Add(_lblStatus, 0, row);
            root.SetColumnSpan(_lblStatus, 2);
            row++;

            // Close button
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            var closeFlow = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                AutoSize = true,
                FlowDirection = FlowDirection.RightToLeft,
                Margin = new Padding(0)
            };
            var btnClose = new Button
            {
                Text = "关闭",
                Size = new Size(S(88), S(32)),
                FlatStyle = FlatStyle.Flat,
                BackColor = Color.White,
                ForeColor = Color.FromArgb(51, 65, 85),
                Cursor = Cursors.Hand,
                DialogResult = DialogResult.Cancel
            };
            btnClose.FlatAppearance.BorderColor = Color.FromArgb(203, 213, 225);
            closeFlow.Controls.Add(btnClose);
            root.Controls.Add(closeFlow, 0, row);
            root.SetColumnSpan(closeFlow, 2);

            Controls.Add(root);
            CancelButton = btnClose;
        }

        private static Label MakeLabel(string text)
        {
            return new Label
            {
                Text = text,
                AutoSize = true,
                Anchor = AnchorStyles.Left,
                TextAlign = ContentAlignment.MiddleLeft,
                ForeColor = Color.FromArgb(51, 65, 85)
            };
        }

        private SyncConfig LoadSyncConfig()
        {
            if (File.Exists(_syncConfigPath))
            {
                try
                {
                    string json = File.ReadAllText(_syncConfigPath, Encoding.UTF8);
                    var serializer = new JavaScriptSerializer();
                    var cfg = serializer.Deserialize<SyncConfig>(json);
                    if (cfg != null) return cfg;
                }
                catch { }
            }
            return new SyncConfig();
        }

        private void SaveSyncConfigIfChecked(string lastSyncTime)
        {
            if (!_chkSaveConfig.Checked) return;
            try
            {
                var cfg = new SyncConfig
                {
                    webdavUrl = _txtUrl.Text.Trim(),
                    username = _txtUser.Text.Trim(),
                    password = _txtPass.Text,
                    masterPassword = _txtMasterPass.Text,
                    lastSyncTime = lastSyncTime ?? ""
                };
                var serializer = new JavaScriptSerializer();
                File.WriteAllText(_syncConfigPath, serializer.Serialize(cfg), new UTF8Encoding(false));
            }
            catch { }
        }

        private void SetBusy(bool busy, string statusText, Color color)
        {
            _btnTest.Enabled = !busy;
            _btnUpload.Enabled = !busy;
            _btnDownload.Enabled = !busy;
            _lblStatus.ForeColor = color;
            _lblStatus.Text = statusText;
        }

        private bool ValidateBasicInputs(bool requireMasterPass)
        {
            if (string.IsNullOrWhiteSpace(_txtUrl.Text))
            {
                MessageBox.Show(this, "请填写 WebDAV 地址。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return false;
            }
            if (requireMasterPass && string.IsNullOrEmpty(_txtMasterPass.Text))
            {
                MessageBox.Show(this, "请填写同步主密码（用于本地 AES-256 加密/解密）。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return false;
            }
            return true;
        }

        private async void OnTestClick(object sender, EventArgs e)
        {
            if (!ValidateBasicInputs(false)) return;
            string url = _txtUrl.Text.Trim();
            string user = _txtUser.Text.Trim();
            string pass = _txtPass.Text;

            SetBusy(true, "正在测试 WebDAV 连接...", Color.FromArgb(37, 99, 235));
            try
            {
                string msg = await Task.Run(() => WebDavClient.TestConnection(url, user, pass));
                if (IsDisposed) return;
                SetBusy(false, "✓ " + msg, Color.FromArgb(21, 128, 61));
            }
            catch (Exception ex)
            {
                if (IsDisposed) return;
                SetBusy(false, "✗ " + ex.Message, Color.FromArgb(185, 28, 28));
            }
        }

        private async void OnUploadClick(object sender, EventArgs e)
        {
            if (!ValidateBasicInputs(true)) return;
            string url = _txtUrl.Text.Trim();
            string user = _txtUser.Text.Trim();
            string pass = _txtPass.Text;
            string masterPass = _txtMasterPass.Text;

            SetBusy(true, "正在打包证书并加密上传...", Color.FromArgb(37, 99, 235));
            try
            {
                var sourceRules = _getRules();
                var clonedRules = new List<RuleConfig>();
                var keysMap = new Dictionary<string, string>();
                var pathToToken = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);

                foreach (var r in sourceRules)
                {
                    var copy = new RuleConfig
                    {
                        id = r.id,
                        name = r.name,
                        type = r.type,
                        listenHost = r.listenHost,
                        listenPort = r.listenPort,
                        targetHost = r.targetHost,
                        targetPort = r.targetPort,
                        autoStart = r.autoStart,
                        sshAuthMode = r.sshAuthMode,
                        sshHost = r.sshHost,
                        sshPort = r.sshPort,
                        sshUser = r.sshUser,
                        sshKeyPath = r.sshKeyPath,
                        sshPassphrase = r.sshPassphrase,
                        sshPassword = r.sshPassword
                    };

                    if (copy.IsSsh && !string.IsNullOrWhiteSpace(copy.sshKeyPath) && File.Exists(copy.sshKeyPath))
                    {
                        string fullPath = Path.GetFullPath(copy.sshKeyPath);
                        string token;
                        if (!pathToToken.TryGetValue(fullPath, out token))
                        {
                            string safeName = Path.GetFileName(fullPath);
                            token = string.Format("{0}_{1}", copy.id, safeName);
                            byte[] keyBytes = File.ReadAllBytes(fullPath);
                            keysMap[token] = Convert.ToBase64String(keyBytes);
                            pathToToken[fullPath] = token;
                        }
                        copy.sshKeyPath = "@sync-key:" + token;
                    }
                    clonedRules.Add(copy);
                }

                var payload = new SyncPayload
                {
                    version = 1,
                    exportedAt = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"),
                    machineName = Environment.MachineName,
                    rules = clonedRules,
                    keys = keysMap
                };

                int keyCount = keysMap.Count;
                int ruleCount = clonedRules.Count;

                string uploadedUrl = await Task.Run(() =>
                {
                    var serializer = new JavaScriptSerializer { MaxJsonLength = 32 * 1024 * 1024 };
                    byte[] plainBytes = Encoding.UTF8.GetBytes(serializer.Serialize(payload));
                    byte[] encBytes = SyncCrypto.Encrypt(plainBytes, masterPass);
                    return WebDavClient.Upload(url, user, pass, encBytes);
                });

                if (IsDisposed) return;
                string nowStr = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss");
                SaveSyncConfigIfChecked(nowStr);
                string okMsg = string.Format("✓ 上传成功：{0} 条规则，{1} 个证书文件 ({2})", ruleCount, keyCount, nowStr);
                SetBusy(false, okMsg, Color.FromArgb(21, 128, 61));
                _log("sync", string.Format("WebDAV 加密上传成功: {0} 条规则, {1} 个证书 -> {2}", ruleCount, keyCount, uploadedUrl), false);
            }
            catch (Exception ex)
            {
                if (IsDisposed) return;
                SetBusy(false, "✗ " + ex.Message, Color.FromArgb(185, 28, 28));
                _log("sync", "WebDAV 上传失败: " + ex.Message, true);
            }
        }

        private async void OnDownloadClick(object sender, EventArgs e)
        {
            if (!ValidateBasicInputs(true)) return;
            string url = _txtUrl.Text.Trim();
            string user = _txtUser.Text.Trim();
            string pass = _txtPass.Text;
            string masterPass = _txtMasterPass.Text;

            SetBusy(true, "正在从云端下载并解密...", Color.FromArgb(37, 99, 235));
            try
            {
                SyncPayload payload = await Task.Run(() =>
                {
                    byte[] encBytes = WebDavClient.Download(url, user, pass);
                    byte[] plainBytes = SyncCrypto.Decrypt(encBytes, masterPass);
                    string json = Encoding.UTF8.GetString(plainBytes);
                    var serializer = new JavaScriptSerializer { MaxJsonLength = 32 * 1024 * 1024 };
                    return serializer.Deserialize<SyncPayload>(json);
                });

                if (IsDisposed) return;
                if (payload == null || payload.rules == null)
                {
                    SetBusy(false, "✗ 云端备份数据为空。", Color.FromArgb(185, 28, 28));
                    return;
                }

                int keyCount = payload.keys != null ? payload.keys.Count : 0;
                var choice = MessageBox.Show(
                    this,
                    string.Format("解密成功！来源机器：{0}（{1}）\r\n包含 {2} 条规则，{3} 个证书文件。\r\n\r\n点击「是」追加合并到现有规则，点击「否」替换清空现有规则。",
                        payload.machineName ?? "未知", payload.exportedAt ?? "", payload.rules.Count, keyCount),
                    "确认还原云端配置",
                    MessageBoxButtons.YesNoCancel,
                    MessageBoxIcon.Question);

                if (choice == DialogResult.Cancel)
                {
                    SetBusy(false, "已取消还原。", Color.FromArgb(71, 85, 105));
                    return;
                }

                // Restore SSH key files into local keys\ folder with strict OpenSSH permissions
                var restoredKeyPaths = new Dictionary<string, string>();
                if (payload.keys != null && payload.keys.Count > 0)
                {
                    if (!Directory.Exists(_keysDir))
                    {
                        Directory.CreateDirectory(_keysDir);
                    }
                    foreach (var kv in payload.keys)
                    {
                        string safeFileName = Path.GetFileName(kv.Key);
                        if (string.IsNullOrEmpty(safeFileName)) continue;
                        string destPath = Path.Combine(_keysDir, safeFileName);
                        byte[] keyBytes = Convert.FromBase64String(kv.Value);
                        File.WriteAllBytes(destPath, keyBytes);
                        ApplyStrictKeyPermissions(destPath);
                        restoredKeyPaths[kv.Key] = destPath;
                    }
                }

                foreach (var r in payload.rules)
                {
                    if (r.IsSsh && !string.IsNullOrEmpty(r.sshKeyPath) && r.sshKeyPath.StartsWith("@sync-key:"))
                    {
                        string token = r.sshKeyPath.Substring("@sync-key:".Length);
                        string localPath;
                        if (restoredKeyPaths.TryGetValue(token, out localPath))
                        {
                            r.sshKeyPath = localPath;
                        }
                    }
                }

                bool replaceAll = (choice == DialogResult.No);
                _applyRules(payload.rules, replaceAll);

                string nowStr = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss");
                SaveSyncConfigIfChecked(nowStr);
                string okMsg = string.Format("✓ 还原成功：{0} 条规则，{1} 个证书已释放至 keys 目录", payload.rules.Count, restoredKeyPaths.Count);
                SetBusy(false, okMsg, Color.FromArgb(21, 128, 61));
                _log("sync", okMsg, false);
            }
            catch (Exception ex)
            {
                if (IsDisposed) return;
                SetBusy(false, "✗ " + ex.Message, Color.FromArgb(185, 28, 28));
                _log("sync", "WebDAV 拉取失败: " + ex.Message, true);
            }
        }

        private static void ApplyStrictKeyPermissions(string filePath)
        {
            try
            {
                var identity = WindowsIdentity.GetCurrent();
                if (identity == null || identity.User == null) return;
                var sec = File.GetAccessControl(filePath);
                sec.SetAccessRuleProtection(true, false);
                foreach (FileSystemAccessRule rule in sec.GetAccessRules(true, true, typeof(SecurityIdentifier)))
                {
                    sec.RemoveAccessRule(rule);
                }
                sec.AddAccessRule(new FileSystemAccessRule(
                    identity.User,
                    FileSystemRights.FullControl,
                    AccessControlType.Allow));
                File.SetAccessControl(filePath, sec);
            }
            catch
            {
                // Non-fatal on filesystems without NTFS ACLs
            }
        }
    }

    public class ConnectionsDialog : Form
    {
        private readonly Func<List<ForwarderInstance>> _getInstances;
        private string _selectedRuleId;
        private readonly List<string> _dropdownRuleIds = new List<string>();
        private List<ConnectionSnapshot> _connections = new List<ConnectionSnapshot>();

        private readonly ComboBox _cmbFilter;
        private readonly Button _btnRefresh;
        private readonly Button _btnCloseSelected;
        private readonly Button _btnCloseAll;
        private readonly DataGridView _grid;
        private readonly Label _lblSummary;
        private readonly System.Windows.Forms.Timer _refreshTimer;
        private bool _updatingFilter;

        public ConnectionsDialog(Func<List<ForwarderInstance>> getInstances, string initialRuleId)
        {
            _getInstances = getInstances;
            _selectedRuleId = initialRuleId;

            Text = "活跃连接管理（查看 / 断开连接）";
            Size = new Size(920, 520);
            MinimumSize = new Size(760, 380);
            StartPosition = FormStartPosition.CenterParent;
            Font = new Font("Microsoft YaHei UI", 9.5f);
            BackColor = Color.FromArgb(248, 250, 252);
            ShowInTaskbar = false;

            // Top bar
            var topBar = new Panel
            {
                Dock = DockStyle.Top,
                Height = 52,
                BackColor = Color.White,
                Padding = new Padding(14, 10, 14, 10)
            };
            topBar.Paint += delegate(object s, PaintEventArgs e)
            {
                using (var pen = new Pen(Color.FromArgb(226, 232, 240)))
                {
                    e.Graphics.DrawLine(pen, 0, topBar.Height - 1, topBar.Width, topBar.Height - 1);
                }
            };

            var leftFlow = new FlowLayoutPanel
            {
                Dock = DockStyle.Left,
                AutoSize = true,
                WrapContents = false,
                Padding = new Padding(0, 2, 0, 0)
            };

            var lblFilter = new Label
            {
                Text = "筛选规则：",
                AutoSize = true,
                Margin = new Padding(0, 6, 4, 0),
                ForeColor = Color.FromArgb(51, 65, 85)
            };

            _cmbFilter = new ComboBox
            {
                DropDownStyle = ComboBoxStyle.DropDownList,
                Width = 260,
                Margin = new Padding(0, 2, 8, 0)
            };
            _cmbFilter.SelectedIndexChanged += OnFilterChanged;

            _btnRefresh = MakeBtn("刷新", Color.FromArgb(241, 245, 249), Color.FromArgb(30, 41, 59), Color.FromArgb(203, 213, 225));
            _btnRefresh.Click += delegate { RefreshConnections(); };

            leftFlow.Controls.Add(lblFilter);
            leftFlow.Controls.Add(_cmbFilter);
            leftFlow.Controls.Add(_btnRefresh);

            var rightFlow = new FlowLayoutPanel
            {
                Dock = DockStyle.Right,
                AutoSize = true,
                WrapContents = false,
                FlowDirection = FlowDirection.RightToLeft,
                Padding = new Padding(0, 2, 0, 0)
            };

            _btnCloseAll = MakeBtn("断开当前全部连接", Color.FromArgb(220, 38, 38), Color.White, Color.FromArgb(220, 38, 38));
            _btnCloseAll.FlatAppearance.BorderSize = 0;
            _btnCloseAll.Margin = new Padding(0);
            _btnCloseAll.Click += OnCloseAllClick;

            _btnCloseSelected = MakeBtn("断开选中连接", Color.FromArgb(254, 242, 242), Color.FromArgb(185, 28, 28), Color.FromArgb(252, 165, 165));
            _btnCloseSelected.Margin = new Padding(0, 0, 8, 0);
            _btnCloseSelected.Click += OnCloseSelectedClick;

            rightFlow.Controls.Add(_btnCloseAll);
            rightFlow.Controls.Add(_btnCloseSelected);

            topBar.Controls.Add(leftFlow);
            topBar.Controls.Add(rightFlow);

            // Grid
            _grid = new DataGridView
            {
                Dock = DockStyle.Fill,
                BackgroundColor = Color.White,
                BorderStyle = BorderStyle.None,
                AllowUserToAddRows = false,
                AllowUserToDeleteRows = false,
                AllowUserToResizeRows = false,
                ReadOnly = true,
                MultiSelect = true,
                SelectionMode = DataGridViewSelectionMode.FullRowSelect,
                RowHeadersVisible = false,
                EnableHeadersVisualStyles = false,
                AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.Fill,
                CellBorderStyle = DataGridViewCellBorderStyle.SingleHorizontal,
                GridColor = Color.FromArgb(226, 232, 240)
            };
            _grid.ColumnHeadersDefaultCellStyle.BackColor = Color.FromArgb(241, 245, 249);
            _grid.ColumnHeadersDefaultCellStyle.ForeColor = Color.FromArgb(71, 85, 105);
            _grid.ColumnHeadersDefaultCellStyle.Font = new Font("Microsoft YaHei UI", 9f, FontStyle.Bold);
            _grid.ColumnHeadersHeight = 34;
            _grid.RowTemplate.Height = 32;
            _grid.DefaultCellStyle.SelectionBackColor = Color.FromArgb(219, 234, 254);
            _grid.DefaultCellStyle.SelectionForeColor = Color.FromArgb(15, 23, 42);

            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colId", HeaderText = "ID", FillWeight = 8 });
            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colRule", HeaderText = "规则名称", FillWeight = 16 });
            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colType", HeaderText = "类型", FillWeight = 7 });
            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colClient", HeaderText = "客户端地址", FillWeight = 18 });
            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colTarget", HeaderText = "目标地址", FillWeight = 21 });
            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colState", HeaderText = "状态", FillWeight = 10 });
            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colDuration", HeaderText = "连接时长", FillWeight = 10 });
            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colTraffic", HeaderText = "流量 (↑ / ↓)", FillWeight = 15 });

            var ctxMenu = new ContextMenuStrip();
            ctxMenu.Items.Add("断开选中连接", null, OnCloseSelectedClick);
            ctxMenu.Items.Add("断开该规则全部连接", null, OnCloseRuleAllClick);
            _grid.ContextMenuStrip = ctxMenu;
            _grid.CellMouseDown += delegate(object s, DataGridViewCellMouseEventArgs e)
            {
                if (e.Button == MouseButtons.Right && e.RowIndex >= 0 && !_grid.Rows[e.RowIndex].Selected)
                {
                    _grid.ClearSelection();
                    _grid.Rows[e.RowIndex].Selected = true;
                }
            };

            // Bottom bar
            var bottomBar = new Panel
            {
                Dock = DockStyle.Bottom,
                Height = 46,
                BackColor = Color.White,
                Padding = new Padding(14, 8, 14, 8)
            };
            bottomBar.Paint += delegate(object s, PaintEventArgs e)
            {
                using (var pen = new Pen(Color.FromArgb(226, 232, 240)))
                {
                    e.Graphics.DrawLine(pen, 0, 0, bottomBar.Width, 0);
                }
            };

            _lblSummary = new Label
            {
                Text = "当前显示活跃连接: 0   |   全局活跃连接: 0",
                Dock = DockStyle.Left,
                AutoSize = true,
                Padding = new Padding(0, 6, 0, 0),
                ForeColor = Color.FromArgb(71, 85, 105)
            };

            var btnClose = MakeBtn("关闭", Color.White, Color.FromArgb(51, 65, 85), Color.FromArgb(203, 213, 225));
            btnClose.Dock = DockStyle.Right;
            btnClose.Width = 84;
            btnClose.DialogResult = DialogResult.OK;

            bottomBar.Controls.Add(_lblSummary);
            bottomBar.Controls.Add(btnClose);

            Controls.Add(_grid);
            Controls.Add(topBar);
            Controls.Add(bottomBar);
            CancelButton = btnClose;

            RebuildFilterDropdown();
            RefreshConnections();

            _refreshTimer = new System.Windows.Forms.Timer { Interval = 1000 };
            _refreshTimer.Tick += delegate { RefreshConnections(); };
            _refreshTimer.Start();

            FormClosed += delegate
            {
                if (_refreshTimer != null)
                {
                    _refreshTimer.Stop();
                    _refreshTimer.Dispose();
                }
            };
        }

        private static Button MakeBtn(string text, Color bg, Color fg, Color border)
        {
            var btn = new Button
            {
                Text = text,
                AutoSize = true,
                MinimumSize = new Size(64, 30),
                Padding = new Padding(8, 0, 8, 0),
                BackColor = bg,
                ForeColor = fg,
                FlatStyle = FlatStyle.Flat,
                Cursor = Cursors.Hand
            };
            btn.FlatAppearance.BorderColor = border;
            return btn;
        }

        private void RebuildFilterDropdown()
        {
            _updatingFilter = true;
            _cmbFilter.Items.Clear();
            _dropdownRuleIds.Clear();

            _cmbFilter.Items.Add("全部规则");
            _dropdownRuleIds.Add(null);

            var insts = _getInstances();
            int selIdx = 0;
            for (int i = 0; i < insts.Count; i++)
            {
                var r = insts[i].Rule;
                string tag = r.IsSsh ? "SSH" : "TCP";
                _cmbFilter.Items.Add(string.Format("[{0}] {1} (:{2})", tag, r.name, r.listenPort));
                _dropdownRuleIds.Add(r.id);
                if (!string.IsNullOrEmpty(_selectedRuleId) && r.id == _selectedRuleId)
                {
                    selIdx = i + 1;
                }
            }
            _cmbFilter.SelectedIndex = selIdx;
            _selectedRuleId = _dropdownRuleIds[selIdx];
            _updatingFilter = false;
        }

        private void OnFilterChanged(object sender, EventArgs e)
        {
            if (_updatingFilter) return;
            int idx = _cmbFilter.SelectedIndex;
            _selectedRuleId = (idx >= 0 && idx < _dropdownRuleIds.Count) ? _dropdownRuleIds[idx] : null;
            RefreshConnections();
        }

        private void RefreshConnections()
        {
            var prevKeys = new HashSet<string>();
            foreach (DataGridViewRow row in _grid.SelectedRows)
            {
                if (row.Index >= 0 && row.Index < _connections.Count)
                {
                    var c = _connections[row.Index];
                    prevKeys.Add(c.RuleId + "#" + c.Id);
                }
            }

            var insts = _getInstances();
            int globalTotal = 0;
            var filtered = new List<ConnectionSnapshot>();
            foreach (var inst in insts)
            {
                var list = inst.GetActiveConnections();
                globalTotal += list.Count;
                if (string.IsNullOrEmpty(_selectedRuleId) || inst.Rule.id == _selectedRuleId)
                {
                    filtered.AddRange(list);
                }
            }

            _connections = filtered;
            _grid.SuspendLayout();
            _grid.Rows.Clear();
            DateTime now = DateTime.Now;
            for (int i = 0; i < _connections.Count; i++)
            {
                var c = _connections[i];
                int rIdx = _grid.Rows.Add();
                var row = _grid.Rows[rIdx];
                row.Cells["colId"].Value = c.IsSsh ? ("SSH-" + c.Id) : ("#" + c.Id);
                row.Cells["colRule"].Value = c.RuleName;
                row.Cells["colType"].Value = c.IsSsh ? "SSH" : "TCP";
                row.Cells["colType"].Style.ForeColor = c.IsSsh ? Color.FromArgb(124, 58, 237) : Color.FromArgb(37, 99, 235);
                row.Cells["colClient"].Value = c.ClientAddress;
                row.Cells["colTarget"].Value = c.TargetAddress;
                row.Cells["colState"].Value = c.State;
                row.Cells["colState"].Style.ForeColor = Color.FromArgb(22, 163, 74);
                row.Cells["colDuration"].Value = c.IsSsh ? "-" : FormatDuration(now - c.ConnectedAt);
                row.Cells["colTraffic"].Value = c.IsSsh ? "-" : string.Format("↑ {0} / ↓ {1}", FormatBytes(c.BytesIn), FormatBytes(c.BytesOut));
                if (prevKeys.Contains(c.RuleId + "#" + c.Id))
                {
                    row.Selected = true;
                }
            }
            _grid.ResumeLayout();

            _lblSummary.Text = string.Format("当前显示活跃连接: {0}   |   全局活跃连接: {1}   （TCP 可单条断开，SSH 断开将重置隧道）",
                _connections.Count, globalTotal);
            _btnCloseAll.Enabled = _connections.Count > 0;
        }

        private void OnCloseSelectedClick(object sender, EventArgs e)
        {
            if (_grid.SelectedRows.Count == 0)
            {
                MessageBox.Show(this, "请先在列表中选择要断开的连接。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }

            var instMap = new Dictionary<string, ForwarderInstance>();
            foreach (var inst in _getInstances())
            {
                instMap[inst.Rule.id] = inst;
            }

            var sshRules = new List<ForwarderInstance>();
            var seenSsh = new HashSet<string>();

            foreach (DataGridViewRow row in _grid.SelectedRows)
            {
                if (row.Index < 0 || row.Index >= _connections.Count) continue;
                var c = _connections[row.Index];
                ForwarderInstance inst;
                if (!instMap.TryGetValue(c.RuleId, out inst)) continue;

                if (c.CanCloseIndividually)
                {
                    inst.CloseConnection(c.Id);
                }
                else if (!seenSsh.Contains(c.RuleId))
                {
                    seenSsh.Add(c.RuleId);
                    sshRules.Add(inst);
                }
            }

            if (sshRules.Count > 0)
            {
                var names = new List<string>();
                foreach (var s in sshRules) names.Add(s.Rule.name);
                if (MessageBox.Show(
                    this,
                    "SSH 隧道连接由 ssh.exe 托管，无法仅断开单条连接。\r\n是否重置以下 SSH 隧道以断开其全部活动连接？\r\n\r\n" + string.Join("、", names.ToArray()),
                    "断开 SSH 隧道连接",
                    MessageBoxButtons.YesNo,
                    MessageBoxIcon.Question) == DialogResult.Yes)
                {
                    foreach (var s in sshRules) s.CloseAllConnections();
                }
            }

            RefreshConnections();
        }

        private void OnCloseRuleAllClick(object sender, EventArgs e)
        {
            if (_grid.SelectedRows.Count == 0) return;
            int idx = _grid.SelectedRows[0].Index;
            if (idx < 0 || idx >= _connections.Count) return;
            string ruleId = _connections[idx].RuleId;
            foreach (var inst in _getInstances())
            {
                if (inst.Rule.id == ruleId)
                {
                    inst.CloseAllConnections();
                    break;
                }
            }
            RefreshConnections();
        }

        private void OnCloseAllClick(object sender, EventArgs e)
        {
            if (_connections.Count == 0) return;
            string scopeDesc = string.IsNullOrEmpty(_selectedRuleId) ? "全部规则" : "当前筛选规则";
            if (MessageBox.Show(
                this,
                string.Format("确定要断开「{0}」下的全部 {1} 条活跃连接吗？\r\n（TCP 规则监听端口会保持运行；SSH 规则将自动重连隧道。）", scopeDesc, _connections.Count),
                "确认断开全部连接",
                MessageBoxButtons.YesNo,
                MessageBoxIcon.Warning) != DialogResult.Yes)
            {
                return;
            }

            foreach (var inst in _getInstances())
            {
                if (string.IsNullOrEmpty(_selectedRuleId) || inst.Rule.id == _selectedRuleId)
                {
                    if (inst.ActiveConnections > 0)
                    {
                        inst.CloseAllConnections();
                    }
                }
            }
            RefreshConnections();
        }

        private static string FormatDuration(TimeSpan ts)
        {
            if (ts.TotalSeconds < 0) ts = TimeSpan.Zero;
            int totalSec = (int)ts.TotalSeconds;
            int h = totalSec / 3600;
            int m = (totalSec % 3600) / 60;
            int s = totalSec % 60;
            return h > 0
                ? string.Format("{0:D2}:{1:D2}:{2:D2}", h, m, s)
                : string.Format("{0:D2}:{1:D2}", m, s);
        }

        private static string FormatBytes(long bytes)
        {
            if (bytes <= 0) return "0 B";
            string[] units = { "B", "KB", "MB", "GB", "TB" };
            int idx = 0;
            double val = bytes;
            while (val >= 1024 && idx < units.Length - 1)
            {
                val /= 1024;
                idx++;
            }
            return string.Format(idx == 0 ? "{0:0} {1}" : "{0:0.0} {1}", val, units[idx]);
        }
    }

    public class MainForm : Form
    {
        private readonly string _configPath;
        private readonly List<ForwarderInstance> _instances = new List<ForwarderInstance>();
        private readonly object _logLock = new object();
        private readonly Queue<string> _pendingLogs = new Queue<string>();

        private DataGridView _grid;
        private TextBox _txtLog;
        private CheckBox _chkAutostart;
        private ToolStripStatusLabel _lblSummary;
        private ToolStripStatusLabel _lblConfig;
        private NotifyIcon _trayIcon;
        private ToolStripMenuItem _trayAutostartItem;
        private System.Windows.Forms.Timer _refreshTimer;

        private bool _exiting;
        private bool _shownTrayTip;
        private bool _syncingAutostart;
        private readonly bool _startMinimized;

        public MainForm(bool startMinimized)
        {
            _startMinimized = startMinimized;
            _configPath = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "rules.json");

            Text = "端口转发管理器";
            Size = new Size(1180, 640);
            MinimumSize = new Size(1000, 520);
            StartPosition = FormStartPosition.CenterScreen;
            Font = new Font("Microsoft YaHei UI", 9.5f);
            BackColor = Color.FromArgb(248, 250, 252);
            Icon = IconFactory.CreateAppIcon();

            InitializeUi();
            InitializeTray();
            LoadRules();
            SyncAutostartUi();

            _refreshTimer = new System.Windows.Forms.Timer { Interval = 1000 };
            _refreshTimer.Tick += delegate { RefreshGridAndLogs(); };
            _refreshTimer.Start();

            Load += OnFormLoad;
            FormClosing += OnFormClosing;
        }

        private void InitializeUi()
        {
            // Top toolbar
            var topPanel = new Panel
            {
                Dock = DockStyle.Top,
                Height = 56,
                BackColor = Color.White,
                Padding = new Padding(14, 10, 14, 10)
            };
            topPanel.Paint += delegate(object s, PaintEventArgs e)
            {
                using (var pen = new Pen(Color.FromArgb(226, 232, 240)))
                {
                    e.Graphics.DrawLine(pen, 0, topPanel.Height - 1, topPanel.Width, topPanel.Height - 1);
                }
            };

            var leftFlow = new FlowLayoutPanel
            {
                Dock = DockStyle.Left,
                AutoSize = true,
                WrapContents = false,
                Padding = new Padding(0, 2, 0, 0)
            };

            var btnAdd = CreateButton("+ 新增规则", Color.FromArgb(37, 99, 235), Color.White);
            btnAdd.Click += delegate { AddRule(); };

            var btnEdit = CreateButton("编辑", Color.FromArgb(241, 245, 249), Color.FromArgb(30, 41, 59));
            btnEdit.Click += delegate { EditSelectedRule(); };

            var btnDelete = CreateButton("删除", Color.FromArgb(254, 242, 242), Color.FromArgb(185, 28, 28));
            btnDelete.Click += delegate { DeleteSelectedRule(); };

            var btnStart = CreateButton("启动", Color.FromArgb(220, 252, 231), Color.FromArgb(21, 128, 61));
            btnStart.Click += delegate { StartSelectedRule(); };

            var btnStop = CreateButton("停止", Color.FromArgb(254, 242, 242), Color.FromArgb(185, 28, 28));
            btnStop.Click += delegate { StopSelectedRule(); };

            var btnRestart = CreateButton("重启", Color.FromArgb(241, 245, 249), Color.FromArgb(30, 41, 59));
            btnRestart.Click += delegate { RestartSelectedRule(); };

            var btnStartAll = CreateButton("全部启动", Color.FromArgb(241, 245, 249), Color.FromArgb(21, 128, 61));
            btnStartAll.Click += delegate { StartAllRules(); };

            var btnStopAll = CreateButton("全部停止", Color.FromArgb(241, 245, 249), Color.FromArgb(185, 28, 28));
            btnStopAll.Click += delegate { StopAllRules(); };

            var btnConnections = CreateButton("连接管理", Color.FromArgb(239, 246, 255), Color.FromArgb(29, 78, 216));
            btnConnections.Click += delegate { ShowConnectionsDialog(null); };

            var btnExport = CreateButton("导出规则", Color.FromArgb(241, 245, 249), Color.FromArgb(30, 41, 59));
            btnExport.Click += delegate { ExportRules(); };

            var btnImport = CreateButton("导入规则", Color.FromArgb(241, 245, 249), Color.FromArgb(30, 41, 59));
            btnImport.Click += delegate { ImportRules(); };

            var btnEnvCheck = CreateButton("环境检测", Color.FromArgb(241, 245, 249), Color.FromArgb(30, 41, 59));
            btnEnvCheck.Click += delegate { ShowEnvCheckDialog(null); };

            var btnSync = CreateButton("云同步", Color.FromArgb(239, 246, 255), Color.FromArgb(29, 78, 216));
            btnSync.Click += delegate { ShowWebDavSyncDialog(); };

            leftFlow.Controls.Add(btnAdd);
            leftFlow.Controls.Add(btnEdit);
            leftFlow.Controls.Add(btnDelete);
            leftFlow.Controls.Add(new Panel { Width = 8, Height = 1 });
            leftFlow.Controls.Add(btnStart);
            leftFlow.Controls.Add(btnStop);
            leftFlow.Controls.Add(btnRestart);
            leftFlow.Controls.Add(new Panel { Width = 8, Height = 1 });
            leftFlow.Controls.Add(btnStartAll);
            leftFlow.Controls.Add(btnStopAll);
            leftFlow.Controls.Add(new Panel { Width = 8, Height = 1 });
            leftFlow.Controls.Add(btnConnections);
            leftFlow.Controls.Add(new Panel { Width = 8, Height = 1 });
            leftFlow.Controls.Add(btnExport);
            leftFlow.Controls.Add(btnImport);
            leftFlow.Controls.Add(btnSync);
            leftFlow.Controls.Add(btnEnvCheck);

            _chkAutostart = new CheckBox
            {
                Dock = DockStyle.Right,
                AutoSize = true,
                Text = "Windows 开机自启（静默托盘）",
                TextAlign = ContentAlignment.MiddleRight,
                Padding = new Padding(0, 6, 4, 0),
                ForeColor = Color.FromArgb(30, 41, 59),
                Cursor = Cursors.Hand
            };
            _chkAutostart.CheckedChanged += OnAutostartCheckboxChanged;

            topPanel.Controls.Add(leftFlow);
            topPanel.Controls.Add(_chkAutostart);

            // Split container for rules table + logs
            var split = new SplitContainer
            {
                Dock = DockStyle.Fill,
                Orientation = Orientation.Horizontal,
                SplitterDistance = 350,
                SplitterWidth = 6,
                BackColor = Color.FromArgb(226, 232, 240)
            };

            // Rules Grid
            _grid = new DataGridView
            {
                Dock = DockStyle.Fill,
                BackgroundColor = Color.White,
                BorderStyle = BorderStyle.None,
                AllowUserToAddRows = false,
                AllowUserToDeleteRows = false,
                AllowUserToResizeRows = false,
                ReadOnly = true,
                MultiSelect = false,
                SelectionMode = DataGridViewSelectionMode.FullRowSelect,
                RowHeadersVisible = false,
                EnableHeadersVisualStyles = false,
                AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.Fill,
                CellBorderStyle = DataGridViewCellBorderStyle.SingleHorizontal,
                GridColor = Color.FromArgb(226, 232, 240)
            };
            _grid.ColumnHeadersDefaultCellStyle.BackColor = Color.FromArgb(241, 245, 249);
            _grid.ColumnHeadersDefaultCellStyle.ForeColor = Color.FromArgb(71, 85, 105);
            _grid.ColumnHeadersDefaultCellStyle.Font = new Font("Microsoft YaHei UI", 9f, FontStyle.Bold);
            _grid.ColumnHeadersHeight = 36;
            _grid.RowTemplate.Height = 34;
            _grid.DefaultCellStyle.SelectionBackColor = Color.FromArgb(219, 234, 254);
            _grid.DefaultCellStyle.SelectionForeColor = Color.FromArgb(15, 23, 42);

            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colStatus", HeaderText = "状态", FillWeight = 10 });
            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colType", HeaderText = "类型", FillWeight = 7 });
            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colName", HeaderText = "名称", FillWeight = 17 });
            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colListen", HeaderText = "本地监听", FillWeight = 14 });
            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colTarget", HeaderText = "目标 / SSH 跳转", FillWeight = 22 });
            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colActive", HeaderText = "活跃连接", FillWeight = 8 });
            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colTotal", HeaderText = "累计连接", FillWeight = 8 });
            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colTraffic", HeaderText = "流量 (↑ / ↓)", FillWeight = 15 });
            _grid.Columns.Add(new DataGridViewCheckBoxColumn { Name = "colAuto", HeaderText = "开机自启", FillWeight = 9 });
            _grid.Columns.Add(new DataGridViewTextBoxColumn { Name = "colErr", HeaderText = "备注 / 错误", FillWeight = 18 });

            _grid.CellContentClick += delegate(object s, DataGridViewCellEventArgs e)
            {
                if (e.RowIndex >= 0 && e.ColumnIndex >= 0 && _grid.Columns[e.ColumnIndex].Name == "colAuto")
                {
                    if (e.RowIndex < _instances.Count)
                    {
                        var inst = _instances[e.RowIndex];
                        SetRuleAutoStart(inst, !inst.Rule.autoStart);
                    }
                }
            };

            _grid.CellDoubleClick += delegate(object s, DataGridViewCellEventArgs e)
            {
                if (e.RowIndex >= 0 && e.ColumnIndex >= 0 && _grid.Columns[e.ColumnIndex].Name != "colAuto")
                {
                    EditSelectedRule();
                }
            };

            // Row context menu
            var rowMenu = new ContextMenuStrip();
            rowMenu.Items.Add("启动", null, delegate { StartSelectedRule(); });
            rowMenu.Items.Add("停止", null, delegate { StopSelectedRule(); });
            rowMenu.Items.Add("重启", null, delegate { RestartSelectedRule(); });
            rowMenu.Items.Add(new ToolStripSeparator());
            rowMenu.Items.Add("查看活跃连接...", null, delegate
            {
                var sel = GetSelectedInstance();
                ShowConnectionsDialog(sel != null ? sel.Rule.id : null);
            });
            rowMenu.Items.Add("断开该规则全部连接", null, delegate { CloseSelectedRuleConnections(); });
            rowMenu.Items.Add(new ToolStripSeparator());
            rowMenu.Items.Add("编辑规则", null, delegate { EditSelectedRule(); });
            rowMenu.Items.Add("切换开机自启", null, delegate { ToggleSelectedAutoStart(); });
            rowMenu.Items.Add("删除规则", null, delegate { DeleteSelectedRule(); });
            _grid.ContextMenuStrip = rowMenu;
            _grid.CellMouseDown += delegate(object s, DataGridViewCellMouseEventArgs e)
            {
                if (e.Button == MouseButtons.Right && e.RowIndex >= 0)
                {
                    _grid.ClearSelection();
                    _grid.Rows[e.RowIndex].Selected = true;
                }
            };

            split.Panel1.Controls.Add(_grid);

            // Log Panel
            var logHeader = new Panel
            {
                Dock = DockStyle.Top,
                Height = 32,
                BackColor = Color.FromArgb(241, 245, 249),
                Padding = new Padding(12, 4, 12, 4)
            };
            var lblLog = new Label
            {
                Text = "运行日志",
                Dock = DockStyle.Left,
                AutoSize = true,
                TextAlign = ContentAlignment.MiddleLeft,
                Font = new Font("Microsoft YaHei UI", 9f, FontStyle.Bold),
                ForeColor = Color.FromArgb(71, 85, 105)
            };
            var btnClearLog = new Button
            {
                Text = "清空日志",
                Dock = DockStyle.Right,
                Width = 76,
                FlatStyle = FlatStyle.Flat,
                BackColor = Color.White,
                ForeColor = Color.FromArgb(71, 85, 105),
                Font = new Font("Microsoft YaHei UI", 8.5f)
            };
            btnClearLog.FlatAppearance.BorderColor = Color.FromArgb(203, 213, 225);
            btnClearLog.Click += delegate { _txtLog.Clear(); };
            logHeader.Controls.Add(lblLog);
            logHeader.Controls.Add(btnClearLog);

            _txtLog = new TextBox
            {
                Dock = DockStyle.Fill,
                Multiline = true,
                ReadOnly = true,
                ScrollBars = ScrollBars.Vertical,
                BackColor = Color.FromArgb(15, 23, 42),
                ForeColor = Color.FromArgb(226, 232, 240),
                BorderStyle = BorderStyle.None,
                Font = new Font("Consolas", 9.5f)
            };

            split.Panel2.Controls.Add(_txtLog);
            split.Panel2.Controls.Add(logHeader);

            // Status Strip
            var statusStrip = new StatusStrip
            {
                BackColor = Color.White,
                SizingGrip = false
            };
            _lblSummary = new ToolStripStatusLabel { Text = "运行中: 0 / 0" };
            _lblConfig = new ToolStripStatusLabel
            {
                Text = "配置: " + _configPath,
                Spring = true,
                TextAlign = ContentAlignment.MiddleRight,
                ForeColor = Color.FromArgb(100, 116, 139)
            };
            statusStrip.Items.Add(_lblSummary);
            statusStrip.Items.Add(_lblConfig);

            Controls.Add(split);
            Controls.Add(topPanel);
            Controls.Add(statusStrip);
        }

        private static Button CreateButton(string text, Color backColor, Color foreColor)
        {
            var btn = new Button
            {
                Text = text,
                AutoSize = true,
                MinimumSize = new Size(64, 32),
                Padding = new Padding(8, 0, 8, 0),
                Margin = new Padding(0, 0, 6, 0),
                BackColor = backColor,
                ForeColor = foreColor,
                FlatStyle = FlatStyle.Flat,
                Cursor = Cursors.Hand
            };
            btn.FlatAppearance.BorderColor = Color.FromArgb(203, 213, 225);
            btn.FlatAppearance.BorderSize = backColor == Color.FromArgb(37, 99, 235) ? 0 : 1;
            return btn;
        }

        private void InitializeTray()
        {
            var trayMenu = new ContextMenuStrip();
            var openItem = new ToolStripMenuItem("打开主界面", null, delegate { RestoreWindow(); });
            openItem.Font = new Font(openItem.Font, FontStyle.Bold);

            _trayAutostartItem = new ToolStripMenuItem("Windows 开机自启")
            {
                CheckOnClick = true
            };
            _trayAutostartItem.Click += delegate
            {
                ApplyAutostart(_trayAutostartItem.Checked);
            };

            trayMenu.Items.Add(openItem);
            trayMenu.Items.Add(new ToolStripSeparator());
            trayMenu.Items.Add("全部启动", null, delegate { StartAllRules(); });
            trayMenu.Items.Add("全部停止", null, delegate { StopAllRules(); });
            trayMenu.Items.Add("连接管理（查看/断开）", null, delegate { RestoreWindow(); ShowConnectionsDialog(null); });
            trayMenu.Items.Add(_trayAutostartItem);
            trayMenu.Items.Add("云同步 (WebDAV)", null, delegate { RestoreWindow(); ShowWebDavSyncDialog(); });
            trayMenu.Items.Add("环境检测", null, delegate { RestoreWindow(); ShowEnvCheckDialog(null); });
            trayMenu.Items.Add(new ToolStripSeparator());
            trayMenu.Items.Add("退出程序", null, delegate { ExitApplication(); });

            _trayIcon = new NotifyIcon
            {
                Icon = Icon,
                Text = "端口转发管理器",
                Visible = true,
                ContextMenuStrip = trayMenu
            };
            _trayIcon.DoubleClick += delegate { RestoreWindow(); };
        }

        private void OnFormLoad(object sender, EventArgs e)
        {
            foreach (var inst in _instances)
            {
                if (inst.Rule.autoStart)
                {
                    inst.Start();
                }
            }
            RebuildGrid();

            if (_startMinimized)
            {
                BeginInvoke(new Action(delegate
                {
                    Hide();
                    ShowInTaskbar = false;
                }));
            }

            // Background environment dependency check
            var ignored = Task.Run(delegate
            {
                var results = EnvironmentChecker.CheckAll();
                bool missing = EnvironmentChecker.HasMissingDependencies(results);
                foreach (var r in results)
                {
                    AppendLog("env", string.Format("{0}: {1}", r.Name, r.Installed ? r.VersionOrDetail : "未安装 (" + r.RequiredFor + ")"), !r.Installed);
                }
                if (missing && !_startMinimized)
                {
                    try
                    {
                        BeginInvoke(new Action(delegate
                        {
                            if (!IsDisposed)
                            {
                                ShowEnvCheckDialog(results);
                            }
                        }));
                    }
                    catch { }
                }
            });
        }

        private void ShowEnvCheckDialog(List<DepCheckResult> prechecked)
        {
            using (var dlg = new EnvCheckDialog(prechecked))
            {
                dlg.ShowDialog(this);
            }
        }

        private void ShowConnectionsDialog(string initialRuleId)
        {
            using (var dlg = new ConnectionsDialog(delegate { return new List<ForwarderInstance>(_instances); }, initialRuleId))
            {
                dlg.ShowDialog(this);
            }
            RefreshGridAndLogs();
        }

        private void CloseSelectedRuleConnections()
        {
            var inst = GetSelectedInstance();
            if (inst == null) return;
            if (inst.Rule.IsSsh)
            {
                if (MessageBox.Show(
                    this,
                    string.Format("将重置 SSH 隧道「{0}」以断开其全部活动连接并自动重连，确定继续吗？", inst.Rule.name),
                    "断开 SSH 隧道连接",
                    MessageBoxButtons.YesNo,
                    MessageBoxIcon.Question) != DialogResult.Yes)
                {
                    return;
                }
            }
            inst.CloseAllConnections();
            RefreshGridAndLogs();
        }

        private void ShowWebDavSyncDialog()
        {
            Func<List<RuleConfig>> getRules = delegate
            {
                var list = new List<RuleConfig>();
                foreach (var inst in _instances)
                {
                    list.Add(inst.Rule);
                }
                return list;
            };

            Action<List<RuleConfig>, bool> applyRules = delegate(List<RuleConfig> incoming, bool replaceAll)
            {
                if (replaceAll)
                {
                    foreach (var inst in _instances)
                    {
                        inst.Stop();
                    }
                    _instances.Clear();
                }

                var existingIds = new HashSet<string>();
                foreach (var inst in _instances) existingIds.Add(inst.Rule.id);

                foreach (var r in incoming)
                {
                    if (string.IsNullOrEmpty(r.id) || existingIds.Contains(r.id))
                    {
                        r.id = "rule-" + Guid.NewGuid().ToString("N").Substring(0, 8);
                    }
                    if (string.IsNullOrEmpty(r.type)) r.type = "tcp";
                    if (string.IsNullOrEmpty(r.listenHost)) r.listenHost = "0.0.0.0";
                    if (string.IsNullOrEmpty(r.targetHost)) r.targetHost = "127.0.0.1";
                    if (r.sshPort <= 0) r.sshPort = 22;
                    existingIds.Add(r.id);
                    _instances.Add(new ForwarderInstance(r, AppendLog));
                }

                SaveRules();
                RebuildGrid();
            };

            using (var dlg = new WebDavSyncDialog(getRules, applyRules, AppendLog))
            {
                dlg.ShowDialog(this);
            }
        }

        private void OnFormClosing(object sender, FormClosingEventArgs e)
        {
            if (!_exiting && e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                Hide();
                ShowInTaskbar = false;
                if (!_shownTrayTip)
                {
                    _shownTrayTip = true;
                    _trayIcon.ShowBalloonTip(2000, "端口转发管理器", "已最小化到系统托盘继续在后台转发，右键托盘图标可退出。", ToolTipIcon.Info);
                }
                return;
            }
            CleanupOnExit();
        }

        public void RestoreWindow()
        {
            if (InvokeRequired)
            {
                BeginInvoke(new Action(RestoreWindow));
                return;
            }
            ShowInTaskbar = true;
            Show();
            if (WindowState == FormWindowState.Minimized)
            {
                WindowState = FormWindowState.Normal;
            }
            Activate();
        }

        private void ExitApplication()
        {
            _exiting = true;
            CleanupOnExit();
            Application.Exit();
        }

        private void CleanupOnExit()
        {
            if (_refreshTimer != null)
            {
                _refreshTimer.Stop();
                _refreshTimer.Dispose();
                _refreshTimer = null;
            }
            foreach (var inst in _instances)
            {
                inst.Stop();
            }
            if (_trayIcon != null)
            {
                _trayIcon.Visible = false;
                _trayIcon.Dispose();
                _trayIcon = null;
            }
        }

        private void LoadRules()
        {
            _instances.Clear();
            List<RuleConfig> loaded = null;

            if (File.Exists(_configPath))
            {
                try
                {
                    string json = File.ReadAllText(_configPath, Encoding.UTF8);
                    var serializer = new JavaScriptSerializer();
                    var cfg = serializer.Deserialize<AppConfig>(json);
                    if (cfg != null && cfg.rules != null)
                    {
                        loaded = cfg.rules;
                    }
                }
                catch (Exception ex)
                {
                    AppendLog("system", "读取 rules.json 失败: " + ex.Message, true);
                }
            }

            if (loaded == null)
            {
                loaded = new List<RuleConfig>
                {
                    new RuleConfig
                    {
                        id = "default-2081",
                        name = "默认转发 (2081 -> 15556)",
                        listenHost = "0.0.0.0",
                        listenPort = 2081,
                        targetHost = "127.0.0.1",
                        targetPort = 15556,
                        autoStart = true
                    }
                };
                SaveRules(loaded);
            }

            foreach (var rule in loaded)
            {
                if (string.IsNullOrEmpty(rule.id))
                {
                    rule.id = "rule-" + Guid.NewGuid().ToString("N").Substring(0, 8);
                }
                if (string.IsNullOrEmpty(rule.type)) rule.type = "tcp";
                if (string.IsNullOrEmpty(rule.listenHost)) rule.listenHost = "0.0.0.0";
                if (string.IsNullOrEmpty(rule.targetHost)) rule.targetHost = "127.0.0.1";
                if (rule.sshPort <= 0) rule.sshPort = 22;
                _instances.Add(new ForwarderInstance(rule, AppendLog));
            }
        }

        private static string SerializeRulesJson(List<RuleConfig> list)
        {
            var sb = new StringBuilder();
            sb.AppendLine("{");
            sb.AppendLine("  \"rules\": [");
            for (int i = 0; i < list.Count; i++)
            {
                var r = list[i];
                sb.AppendLine("    {");
                sb.AppendFormat("      \"id\": \"{0}\",\r\n", EscapeJson(r.id));
                sb.AppendFormat("      \"name\": \"{0}\",\r\n", EscapeJson(r.name));
                sb.AppendFormat("      \"type\": \"{0}\",\r\n", EscapeJson(string.IsNullOrEmpty(r.type) ? "tcp" : r.type));
                sb.AppendFormat("      \"listenHost\": \"{0}\",\r\n", EscapeJson(r.listenHost));
                sb.AppendFormat("      \"listenPort\": {0},\r\n", r.listenPort);
                sb.AppendFormat("      \"targetHost\": \"{0}\",\r\n", EscapeJson(r.targetHost));
                sb.AppendFormat("      \"targetPort\": {0},\r\n", r.targetPort);
                if (r.IsSsh)
                {
                    sb.AppendFormat("      \"sshAuthMode\": \"{0}\",\r\n", EscapeJson(r.EffectiveSshAuthMode));
                    sb.AppendFormat("      \"sshHost\": \"{0}\",\r\n", EscapeJson(r.sshHost));
                    sb.AppendFormat("      \"sshPort\": {0},\r\n", r.sshPort > 0 ? r.sshPort : 22);
                    sb.AppendFormat("      \"sshUser\": \"{0}\",\r\n", EscapeJson(r.sshUser));
                    sb.AppendFormat("      \"sshKeyPath\": \"{0}\",\r\n", EscapeJson(r.sshKeyPath));
                    sb.AppendFormat("      \"sshPassphrase\": \"{0}\",\r\n", EscapeJson(r.sshPassphrase));
                    sb.AppendFormat("      \"sshPassword\": \"{0}\",\r\n", EscapeJson(r.sshPassword));
                }
                sb.AppendFormat("      \"autoStart\": {0}\r\n", r.autoStart ? "true" : "false");
                sb.Append("    }");
                if (i < list.Count - 1) sb.Append(",");
                sb.AppendLine();
            }
            sb.AppendLine("  ]");
            sb.AppendLine("}");
            return sb.ToString();
        }

        private void SaveRules(List<RuleConfig> customList = null)
        {
            var list = customList;
            if (list == null)
            {
                list = new List<RuleConfig>();
                foreach (var inst in _instances)
                {
                    list.Add(inst.Rule);
                }
            }

            try
            {
                string tmp = _configPath + ".tmp";
                File.WriteAllText(tmp, SerializeRulesJson(list), new UTF8Encoding(false));
                if (File.Exists(_configPath))
                {
                    File.Delete(_configPath);
                }
                File.Move(tmp, _configPath);
            }
            catch (Exception ex)
            {
                AppendLog("system", "保存配置失败: " + ex.Message, true);
            }
        }

        private void ExportRules()
        {
            var list = new List<RuleConfig>();
            foreach (var inst in _instances)
            {
                list.Add(inst.Rule);
            }

            using (var sfd = new SaveFileDialog())
            {
                sfd.Title = "导出转发规则";
                sfd.Filter = "JSON 配置文件 (*.json)|*.json|所有文件 (*.*)|*.*";
                sfd.FileName = string.Format("port-forward-rules-{0}.json", DateTime.Now.ToString("yyyyMMdd"));
                if (sfd.ShowDialog(this) != DialogResult.OK) return;

                try
                {
                    File.WriteAllText(sfd.FileName, SerializeRulesJson(list), new UTF8Encoding(false));
                    AppendLog("system", string.Format("已导出 {0} 条规则到: {1}", list.Count, sfd.FileName), false);
                    MessageBox.Show(this, string.Format("成功导出 {0} 条规则到：\r\n{1}", list.Count, sfd.FileName),
                        "导出成功", MessageBoxButtons.OK, MessageBoxIcon.Information);
                }
                catch (Exception ex)
                {
                    MessageBox.Show(this, "导出失败: " + ex.Message, "错误", MessageBoxButtons.OK, MessageBoxIcon.Error);
                }
            }
        }

        private void ImportRules()
        {
            using (var ofd = new OpenFileDialog())
            {
                ofd.Title = "导入转发规则";
                ofd.Filter = "JSON 配置文件 (*.json)|*.json|所有文件 (*.*)|*.*";
                if (ofd.ShowDialog(this) != DialogResult.OK) return;

                try
                {
                    string json = File.ReadAllText(ofd.FileName, Encoding.UTF8);
                    var serializer = new JavaScriptSerializer();
                    var cfg = serializer.Deserialize<AppConfig>(json);
                    if (cfg == null || cfg.rules == null || cfg.rules.Count == 0)
                    {
                        MessageBox.Show(this, "文件中未找到有效的转发规则。", "导入失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                        return;
                    }

                    var choice = MessageBox.Show(
                        this,
                        string.Format("检测到 {0} 条规则。\r\n\r\n点击「是」追加合并到现有规则，点击「否」替换清空现有规则。", cfg.rules.Count),
                        "选择导入方式",
                        MessageBoxButtons.YesNoCancel,
                        MessageBoxIcon.Question);

                    if (choice == DialogResult.Cancel) return;

                    if (choice == DialogResult.No)
                    {
                        foreach (var inst in _instances)
                        {
                            inst.Stop();
                        }
                        _instances.Clear();
                    }

                    var existingIds = new HashSet<string>();
                    foreach (var inst in _instances) existingIds.Add(inst.Rule.id);

                    int added = 0;
                    foreach (var r in cfg.rules)
                    {
                        if (string.IsNullOrEmpty(r.id) || existingIds.Contains(r.id))
                        {
                            r.id = "rule-" + Guid.NewGuid().ToString("N").Substring(0, 8);
                        }
                        if (string.IsNullOrEmpty(r.type)) r.type = "tcp";
                        if (string.IsNullOrEmpty(r.listenHost)) r.listenHost = "0.0.0.0";
                        if (string.IsNullOrEmpty(r.targetHost)) r.targetHost = "127.0.0.1";
                        if (r.sshPort <= 0) r.sshPort = 22;
                        existingIds.Add(r.id);
                        _instances.Add(new ForwarderInstance(r, AppendLog));
                        added++;
                    }

                    SaveRules();
                    RebuildGrid();
                    AppendLog("system", string.Format("已从 {0} 导入 {1} 条规则", ofd.FileName, added), false);
                    MessageBox.Show(this, string.Format("成功导入 {0} 条规则。", added),
                        "导入成功", MessageBoxButtons.OK, MessageBoxIcon.Information);
                }
                catch (Exception ex)
                {
                    MessageBox.Show(this, "导入失败: " + ex.Message, "错误", MessageBoxButtons.OK, MessageBoxIcon.Error);
                }
            }
        }

        private static string EscapeJson(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            return s.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", "\\r").Replace("\n", "\\n");
        }

        private ForwarderInstance GetSelectedInstance()
        {
            if (_grid.SelectedRows.Count == 0) return null;
            int idx = _grid.SelectedRows[0].Index;
            if (idx < 0 || idx >= _instances.Count) return null;
            return _instances[idx];
        }

        private void AddRule()
        {
            using (var dlg = new RuleEditDialog(null))
            {
                if (dlg.ShowDialog(this) == DialogResult.OK)
                {
                    var inst = new ForwarderInstance(dlg.ResultRule, AppendLog);
                    _instances.Add(inst);
                    SaveRules();
                    AppendLog(inst.Rule.id, "新增规则: " + inst.Rule.name, false);
                    if (inst.Rule.autoStart)
                    {
                        EnsureGlobalAutostartEnabled();
                    }
                    if (dlg.StartNow)
                    {
                        inst.Start();
                    }
                    RebuildGrid();
                }
            }
        }

        private void EditSelectedRule()
        {
            var inst = GetSelectedInstance();
            if (inst == null)
            {
                MessageBox.Show(this, "请先选择一条规则。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }

            using (var dlg = new RuleEditDialog(inst.Rule))
            {
                if (dlg.ShowDialog(this) == DialogResult.OK)
                {
                    bool wasRunning = inst.Status == RuleStatus.Running;
                    var old = inst.Rule;
                    var updated = dlg.ResultRule;
                    bool endpointChanged =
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
                        old.sshPassword != updated.sshPassword;

                    if (wasRunning && endpointChanged)
                    {
                        inst.Stop();
                    }

                    inst.Rule = updated;
                    SaveRules();
                    AppendLog(updated.id, "更新规则: " + updated.name, false);
                    if (updated.autoStart)
                    {
                        EnsureGlobalAutostartEnabled();
                    }

                    if (wasRunning && endpointChanged)
                    {
                        inst.Start();
                    }
                    RebuildGrid();
                }
            }
        }

        private void ToggleSelectedAutoStart()
        {
            var inst = GetSelectedInstance();
            if (inst == null) return;
            SetRuleAutoStart(inst, !inst.Rule.autoStart);
        }

        private void SetRuleAutoStart(ForwarderInstance inst, bool enabled)
        {
            inst.Rule.autoStart = enabled;
            SaveRules();
            AppendLog(inst.Rule.id, string.Format("规则「{0}」开机自启: {1}", inst.Rule.name, enabled ? "开启" : "关闭"), false);
            if (enabled)
            {
                EnsureGlobalAutostartEnabled();
            }
            RefreshGridAndLogs();
        }

        private void EnsureGlobalAutostartEnabled()
        {
            if (!StartupManager.IsEnabled())
            {
                try
                {
                    StartupManager.SetEnabled(true);
                    AppendLog("system", "已自动注册 Windows 开机自启（当前用户启动项）", false);
                    SyncAutostartUi();
                }
                catch (Exception ex)
                {
                    AppendLog("system", "自动注册 Windows 开机自启失败: " + ex.Message, true);
                }
            }
        }

        private void DeleteSelectedRule()
        {
            var inst = GetSelectedInstance();
            if (inst == null)
            {
                MessageBox.Show(this, "请先选择一条规则。", "提示", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }
            if (MessageBox.Show(this, string.Format("确定要删除规则「{0}」吗？", inst.Rule.name),
                "确认删除", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes)
            {
                return;
            }
            inst.Stop();
            _instances.Remove(inst);
            SaveRules();
            AppendLog(inst.Rule.id, "删除规则: " + inst.Rule.name, false);
            RebuildGrid();
        }

        private void StartSelectedRule()
        {
            var inst = GetSelectedInstance();
            if (inst == null) return;
            if (inst.Rule.IsSsh && string.IsNullOrEmpty(EnvironmentChecker.FindSshExe()))
            {
                ShowEnvCheckDialog(null);
                return;
            }
            inst.Start();
            RefreshGridAndLogs();
        }

        private void StopSelectedRule()
        {
            var inst = GetSelectedInstance();
            if (inst == null) return;
            inst.Stop();
            RefreshGridAndLogs();
        }

        private void RestartSelectedRule()
        {
            var inst = GetSelectedInstance();
            if (inst == null) return;
            inst.Stop();
            inst.Start();
            RefreshGridAndLogs();
        }

        private void StartAllRules()
        {
            foreach (var inst in _instances)
            {
                inst.Start();
            }
            RefreshGridAndLogs();
        }

        private void StopAllRules()
        {
            foreach (var inst in _instances)
            {
                inst.Stop();
            }
            RefreshGridAndLogs();
        }

        private void OnAutostartCheckboxChanged(object sender, EventArgs e)
        {
            if (_syncingAutostart) return;
            ApplyAutostart(_chkAutostart.Checked);
        }

        private void ApplyAutostart(bool enabled)
        {
            try
            {
                StartupManager.SetEnabled(enabled);
                AppendLog("system", enabled ? "已注册 Windows 开机自启（当前用户启动项）" : "已取消 Windows 开机自启", false);
            }
            catch (Exception ex)
            {
                MessageBox.Show(this, "设置开机自启失败: " + ex.Message, "错误", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            SyncAutostartUi();
        }

        private void SyncAutostartUi()
        {
            _syncingAutostart = true;
            bool enabled = StartupManager.IsEnabled();
            _chkAutostart.Checked = enabled;
            if (_trayAutostartItem != null)
            {
                _trayAutostartItem.Checked = enabled;
            }
            _syncingAutostart = false;
        }

        private void RebuildGrid()
        {
            int selectedIdx = _grid.SelectedRows.Count > 0 ? _grid.SelectedRows[0].Index : -1;
            _grid.Rows.Clear();
            foreach (var inst in _instances)
            {
                int rowIdx = _grid.Rows.Add();
                UpdateRow(_grid.Rows[rowIdx], inst);
            }
            if (selectedIdx >= 0 && selectedIdx < _grid.Rows.Count)
            {
                _grid.Rows[selectedIdx].Selected = true;
            }
            UpdateSummary();
        }

        private void RefreshGridAndLogs()
        {
            foreach (var inst in _instances)
            {
                if (inst.Rule.IsSsh && inst.Status == RuleStatus.Running)
                {
                    inst.RefreshSshConnectionCount();
                }
            }

            if (_grid.Rows.Count != _instances.Count)
            {
                RebuildGrid();
            }
            else
            {
                for (int i = 0; i < _instances.Count; i++)
                {
                    UpdateRow(_grid.Rows[i], _instances[i]);
                }
                UpdateSummary();
            }

            List<string> lines = null;
            lock (_logLock)
            {
                if (_pendingLogs.Count > 0)
                {
                    lines = new List<string>(_pendingLogs);
                    _pendingLogs.Clear();
                }
            }
            if (lines != null && lines.Count > 0)
            {
                var sb = new StringBuilder();
                foreach (var line in lines)
                {
                    sb.AppendLine(line);
                }
                _txtLog.AppendText(sb.ToString());
                if (_txtLog.TextLength > 40000)
                {
                    _txtLog.Text = _txtLog.Text.Substring(_txtLog.TextLength - 20000);
                    _txtLog.SelectionStart = _txtLog.TextLength;
                    _txtLog.ScrollToCaret();
                }
            }
        }

        private static readonly Font StatusBoldFont = new Font("Microsoft YaHei UI", 9f, FontStyle.Bold);

        private static void UpdateRow(DataGridViewRow row, ForwarderInstance inst)
        {
            string statusText;
            Color statusColor;
            if (inst.Status == RuleStatus.Running)
            {
                statusText = "● 运行中";
                statusColor = Color.FromArgb(22, 163, 74);
            }
            else if (inst.Status == RuleStatus.Error)
            {
                statusText = "● 出错";
                statusColor = Color.FromArgb(220, 38, 38);
            }
            else
            {
                statusText = "● 已停止";
                statusColor = Color.FromArgb(100, 116, 139);
            }

            row.Cells["colStatus"].Value = statusText;
            row.Cells["colStatus"].Style.ForeColor = statusColor;
            row.Cells["colStatus"].Style.Font = StatusBoldFont;
            row.Cells["colType"].Value = inst.Rule.IsSsh ? "SSH" : "TCP";
            row.Cells["colType"].Style.ForeColor = inst.Rule.IsSsh ? Color.FromArgb(124, 58, 237) : Color.FromArgb(37, 99, 235);
            row.Cells["colType"].Style.Font = StatusBoldFont;
            row.Cells["colName"].Value = inst.Rule.name;
            row.Cells["colListen"].Value = string.Format("{0}:{1}", inst.Rule.listenHost, inst.Rule.listenPort);
            row.Cells["colTarget"].Value = inst.Rule.IsSsh
                ? string.Format("{0}:{1} (经由 {2})", inst.Rule.targetHost, inst.Rule.targetPort, inst.Rule.sshHost)
                : string.Format("{0}:{1}", inst.Rule.targetHost, inst.Rule.targetPort);
            row.Cells["colActive"].Value = inst.ActiveConnections.ToString();
            row.Cells["colTotal"].Value = inst.Rule.IsSsh ? "-" : inst.TotalConnections.ToString();
            row.Cells["colTraffic"].Value = inst.Rule.IsSsh ? "SSH 隧道" : string.Format("↑ {0} / ↓ {1}", FormatBytes(inst.BytesIn), FormatBytes(inst.BytesOut));
            row.Cells["colAuto"].Value = inst.Rule.autoStart;
            row.Cells["colErr"].Value = inst.LastError ?? "";
            row.Cells["colErr"].Style.ForeColor = Color.FromArgb(220, 38, 38);
        }

        private void UpdateSummary()
        {
            int running = 0;
            int activeConns = 0;
            foreach (var inst in _instances)
            {
                if (inst.Status == RuleStatus.Running) running++;
                activeConns += inst.ActiveConnections;
            }
            _lblSummary.Text = string.Format("运行中规则: {0} / {1}   |   当前活跃连接: {2}   |   开机自启: {3}",
                running, _instances.Count, activeConns, _chkAutostart.Checked ? "已开启" : "未开启");

            if (_trayIcon != null)
            {
                string tip = string.Format("端口转发管理器 - 运行中 {0}/{1}", running, _instances.Count);
                if (tip.Length > 63) tip = tip.Substring(0, 63);
                _trayIcon.Text = tip;
            }
        }

        private void AppendLog(string source, string message, bool isError)
        {
            string line = string.Format("[{0}] [{1}] [{2}] {3}",
                DateTime.Now.ToString("HH:mm:ss"),
                isError ? "ERR" : "INFO",
                source,
                message);
            lock (_logLock)
            {
                _pendingLogs.Enqueue(line);
                while (_pendingLogs.Count > 300)
                {
                    _pendingLogs.Dequeue();
                }
            }
        }

        private static string FormatBytes(long bytes)
        {
            if (bytes <= 0) return "0 B";
            string[] units = { "B", "KB", "MB", "GB", "TB" };
            int idx = 0;
            double val = bytes;
            while (val >= 1024 && idx < units.Length - 1)
            {
                val /= 1024;
                idx++;
            }
            return string.Format(idx == 0 ? "{0:0} {1}" : "{0:0.0} {1}", val, units[idx]);
        }
    }

    internal static class Program
    {
        private const string MutexName = @"Local\PortForwardManager_SingleInstance";
        private const string ShowEventName = @"Local\PortForwardManager_ShowWindow";

        [STAThread]
        private static void Main(string[] args)
        {
            try { NativeMethods.SetProcessDPIAware(); } catch { }

            bool createdNew;
            using (var mutex = new Mutex(true, MutexName, out createdNew))
            {
                if (!createdNew)
                {
                    try
                    {
                        using (var ev = EventWaitHandle.OpenExisting(ShowEventName))
                        {
                            ev.Set();
                        }
                    }
                    catch { }
                    return;
                }

                bool startMinimized = false;
                if (args != null)
                {
                    foreach (var arg in args)
                    {
                        if (string.Equals(arg, "--minimized", StringComparison.OrdinalIgnoreCase) ||
                            string.Equals(arg, "-m", StringComparison.OrdinalIgnoreCase))
                        {
                            startMinimized = true;
                        }
                    }
                }

                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);

                var mainForm = new MainForm(startMinimized);
                using (var showEvent = new EventWaitHandle(false, EventResetMode.AutoReset, ShowEventName))
                {
                    var waiter = new Thread(delegate()
                    {
                        while (true)
                        {
                            showEvent.WaitOne();
                            if (mainForm.IsDisposed) break;
                            try { mainForm.RestoreWindow(); } catch { break; }
                        }
                    });
                    waiter.IsBackground = true;
                    waiter.Start();

                    Application.Run(mainForm);
                }
            }
        }
    }
}
