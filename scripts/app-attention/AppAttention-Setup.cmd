@echo off
setlocal EnableExtensions
rem ============================================================
rem  App Attention one-file setup. Double-click = install.
rem  Uninstall: AppAttention-Setup.cmd -Uninstall
rem  cmd + PowerShell polyglot: payload starts at the marker line below.
rem ============================================================
set "SLU_ATTN_ARGS=%*"
powershell -NoProfile -ExecutionPolicy Bypass -Command "& { $raw = [IO.File]::ReadAllText('%~f0'); $m = '#PS_' + 'BEGIN#'; $code = $raw.Substring($raw.IndexOf($m) + $m.Length); & ([scriptblock]::Create($code)) }"
set "RC=%errorlevel%"
if not defined SLU_ATTN_NOPAUSE pause
exit /b %RC%
#PS_BEGIN#
# App Attention: 顶部工具栏消息闪烁芯片（微信/钉钉/QQ/企业微信）+ shell hook helper。
# 双击安装；-Uninstall 卸载。安装后重启自动恢复（widget 由 Seelen 启动扫描加载，
# helper 由 HKCU Run 键自启），无需管理员权限，无需编译。
$ErrorActionPreference = 'Stop'
$Uninstall = [bool]($env:SLU_ATTN_ARGS -match '(?i)uninstall')

$WidgetDir = Join-Path $env:APPDATA 'com.seelen.seelen-ui\widgets\app-attention'
$HelperDir = Join-Path $WidgetDir 'helper'
$HelperPs1 = Join-Path $HelperDir 'helper.ps1'
$RunKeyName = 'SeelenAppAttentionHelper'
$RunKeyPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$HelperCmd = "powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$HelperPs1`""

$MetadataYml = @'
id: "@yang/app-attention"
metadata:
  displayName: App Attention
  description: >-
    Flashing icons for apps requesting attention (e.g. unread chat messages in
    WeChat / DingTalk). Keeps flashing until the window is activated. Pure
    indicator: clicks pass through to the windows below.
icon: MdNotificationsActive
preset: Overlay
instances: Single
html: !include index.html
js: !include index.js
css: !include index.css
settings:
  - type: number
    key: top-gap
    label: Gap below the toolbar (px)
    defaultValue: 4
    min: 0
    max: 200
    step: 1
'@

$IndexHtml = @'
<div id="root" role="toolbar" aria-label="App attention"></div>
'@

$IndexJs = @'
const T = window.__TAURI_INTERNALS__;
const invoke = (cmd, args) => T.invoke(cmd, args);
const label = T.metadata.currentWebview.label;
const win = (cmd, args) => invoke(`plugin:window|${cmd}`, { label, ...args });
const fileSrc = (p) => `http://asset.localhost/${encodeURIComponent(p)}`;

// Seelen 2.8.11 drops flash attention of tray-hidden windows (WeChat, DingTalk...),
// so a local helper process tracks the shell hook broadcasts for all windows.
const HELPER = "http://127.0.0.1:37075";
const LAUNCHER = "__LAUNCHER__";

async function listen(event, cb) {
  const handler = T.transformCallback(cb);
  await invoke("plugin:event|listen", { event, target: { kind: "Any" }, handler });
}

const root = document.getElementById("root");
let windows = [];
let packs = [];
let settings = null;
let monitors = [];
const requested = new Set();
let visible = false;
let helperApps = null;
let helperFails = 0;
let lastLaunch = 0;
let lastRenderSig = null;
let lastCount = -1;

function appKey(w) {
  return w.umid || w.process?.path || String(w.process?.id ?? w.hwnd);
}

function dedupe(list) {
  const seen = new Set();
  const out = [];
  for (const w of list) {
    if (!w.attention || w.attention === "None") continue;
    // Seelen's own dialogs (e.g. permission prompts) are not user app attention
    if (/seelen/i.test(w.process?.path || w.appName || "")) continue;
    const key = appKey(w);
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(w);
  }
  return out;
}

function iconFor(w) {
  const path = w.process?.path;
  const file = path ? path.split(/[\\/]/).pop() : null;
  for (const pack of packs) {
    const dir = pack?.metadata?.internal?.path || pack?.metadata?.path;
    if (!dir) continue;
    for (const e of pack.entries || []) {
      if (e.redirect) continue;
      const hit = (w.umid && e.umid === w.umid) || (path && e.path === path) || (file && e.path === file);
      if (hit && e.icon?.base) return fileSrc(`${dir}\\${e.icon.base}`);
    }
  }
  return null;
}

function render() {
  const apps = helperApps ? dedupe(helperApps) : dedupe(windows);
  const sig = apps.map((w) => `${appKey(w)}|${w.attention}|${iconFor(w)}`).join(",");
  if (sig !== lastRenderSig) {
    lastRenderSig = sig;
    root.replaceChildren();
    for (const w of apps) {
      const key = appKey(w);
      const src = iconFor(w);
      if (!src && !requested.has(key)) {
        requested.add(key);
        invoke("get_icon", { path: w.process?.path ?? null, umid: w.umid ?? null }).catch(() => {});
      }

      const btn = document.createElement("button");
      btn.className = "attn-btn";
      btn.title = w.title || w.appName || "";
      if (src) {
        const img = document.createElement("img");
        img.src = src;
        img.alt = "";
        img.onerror = () => requested.delete(key);
        btn.appendChild(img);
      } else {
        const fb = document.createElement("span");
        fb.className = "attn-fallback";
        fb.textContent = (w.appName || "?").trim().charAt(0).toUpperCase() || "?";
        btn.appendChild(fb);
      }
      root.appendChild(btn);
    }
  }
  if (apps.length !== lastCount) {
    lastCount = apps.length;
    updateVisibility(apps.length);
  }
}

async function updateVisibility(count) {
  if (count > 0) {
    await place(count);
    if (!visible) {
      visible = true;
      await win("show");
    }
  } else if (visible) {
    visible = false;
    await win("hide");
  }
}

async function place(count) {
  const m = monitors.find((x) => x.isPrimary) || monitors[0];
  if (!m) return;
  const scale = m.scaleFactor || 1;
  const tb = settings?.byWidget?.["@seelen/fancy-toolbar"];
  const tbCss = tb ? (tb.itemSize ?? 36) + (tb.padding ?? 4) * 2 + (tb.margin ?? 4) * 2 : 52;
  const gap = settings?.byWidget?.["@yang/app-attention"]?.["top-gap"] ?? 4;
  const item = 40;
  const width = Math.round((count * item + 4) * scale);
  const height = Math.round(item * scale);
  const x = Math.round(m.rect.right - width - 8 * scale);
  const y = Math.round(
    m.rect.top + (tb?.position === "Bottom" ? 8 : tbCss + gap) * scale,
  );
  await win("set_size", { value: { Physical: { width, height } } });
  await win("set_position", { value: { Physical: { x, y } } });
  // WebView2 child bounds can desync from the host after a resize; nudge to resync
  await win("set_size", { value: { Physical: { width: width + 1, height } } });
  await win("set_size", { value: { Physical: { width, height } } });
}

function applyAccent(colors) {
  const a = colors?.accent;
  let css = null;
  if (typeof a === "string") css = a;
  else if (a && typeof a.r === "number") css = `rgb(${a.r}, ${a.g}, ${a.b})`;
  if (css) document.documentElement.style.setProperty("--attn-accent", css);
}

async function hfetch(path, ms) {
  const ctl = new AbortController();
  const t = setTimeout(() => ctl.abort(), ms);
  try {
    const r = await fetch(HELPER + path, { signal: ctl.signal });
    return await r.json();
  } finally {
    clearTimeout(t);
  }
}

async function ensureHelper() {
  const now = Date.now();
  if (now - lastLaunch < 30000) return;
  lastLaunch = now;
  await invoke("open_file", { path: LAUNCHER }).catch((e) => console.error("[attn] launch failed", e));
}

async function pollHelper() {
  try {
    const list = await hfetch("/attention", 800);
    helperFails = 0;
    helperApps = (list || []).map((e) => ({
      hwnd: e.hwnd,
      title: e.title,
      appName: e.proc,
      process: { id: e.pid, path: e.path },
      attention: e.state,
    }));
  } catch {
    helperFails++;
    helperApps = null;
    // a single timeout must not trigger a relaunch (and its permission dialog)
    if (helperFails >= 3) await ensureHelper();
  }
  render();
}

await invoke("normalize_self_device_pixel_ratio").catch(() => {});
// pure indicator: clicks pass through to whatever is below (toolbar/desktop)
await win("set_ignore_cursor_events", { ignore: true }).catch(() => {});

const [w, p, s, m, c] = await Promise.all([
  invoke("get_user_app_windows"),
  invoke("state_get_icon_packs"),
  invoke("state_get_settings"),
  invoke("get_connected_monitors"),
  invoke("get_system_colors").catch(() => null),
]);
windows = w || [];
packs = p || [];
settings = s;
monitors = m || [];
applyAccent(c);

await listen("icon-packs", (e) => {
  packs = e.payload || [];
  lastRenderSig = null;
  render();
});
await listen("settings-changed", (e) => {
  settings = e.payload;
  if (visible) place(lastCount);
});
await listen("system::monitors-changed", (e) => {
  monitors = e.payload || [];
  if (visible) place(lastCount);
});

render();
await invoke("set_current_widget_status", { status: "Ready" });

pollHelper();
setInterval(pollHelper, 1000);

// fallback source (Seelen's own list) + stale-entry safety net while helper is down
setInterval(async () => {
  try {
    windows = (await invoke("get_user_app_windows")) || [];
    if (!helperApps) render();
  } catch (e) {
    console.error("[attn] refresh failed", e);
  }
}, 3000);
'@

$IndexCss = @'
#root {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 4px;
  padding: 2px;
  height: 100%;
  box-sizing: border-box;
}

.attn-btn {
  width: 36px;
  height: 36px;
  padding: 4px;
  border: none;
  border-radius: var(--radius-m, 8px);
  background-color: color-mix(in srgb, var(--attn-accent, #0078d4) 30%, transparent);
  display: grid;
  place-items: center;
  animation: slu-attn-flash 0.5s ease-in-out infinite alternate;
}

.attn-btn img {
  width: 28px;
  height: 28px;
  object-fit: contain;
}

.attn-fallback {
  width: 28px;
  height: 28px;
  border-radius: var(--radius-s, 6px);
  display: grid;
  place-items: center;
  font: 600 14px system-ui;
  color: #fff;
  background-color: var(--attn-accent, #0078d4);
}

@keyframes slu-attn-flash {
  from {
    opacity: 1;
  }
  to {
    opacity: 0.15;
  }
}
'@

$HelperPs1Content = @'
# slu-attn helper: tracks FlashWindowEx attention for ALL top-level windows
# (including tray-hidden ones, which Seelen 2.8.11 ignores) and serves the state
# on http://127.0.0.1:37075 for the @yang/app-attention widget.
# Single instance: exits immediately if the port is already bound.
Add-Type -AssemblyName System.Windows.Forms
Add-Type -ReferencedAssemblies @("System.Windows.Forms.dll", "System.dll") @"
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

public class AttnHelperForm : Form {
    [DllImport("user32.dll")] public static extern bool RegisterShellHookWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern uint RegisterWindowMessage(string name);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool attach);
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr h, int i, int v);
    public delegate bool EnumWindowsProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc cb, IntPtr l);

    public class Entry {
        public long hwnd; public int pid; public string proc; public string path;
        public string title; public string state; public long lastToggle; public bool lit;
    }

    private const int Port = 37075;
    private const long FlashEndGraceMs = 1200;

    private uint shellMsg;
    private Dictionary<long, Entry> entries = new Dictionary<long, Entry>();
    private TcpListener listener;
    private string logPath;
    private Timer timer;
    private int tickCount;

    public AttnHelperForm(string logPath) {
        this.logPath = logPath;
        shellMsg = RegisterWindowMessage("SHELLHOOK");
        RegisterShellHookWindow(this.Handle);
        try {
            listener = new TcpListener(IPAddress.Loopback, Port);
            listener.Start();
        } catch (Exception e) {
            Log("another instance owns the port, exiting: " + e.Message);
            Environment.Exit(0);
        }
        timer = new Timer();
        timer.Interval = 200;
        timer.Tick += delegate { Tick(); };
        timer.Start();
        Log("ready pid=" + Process.GetCurrentProcess().Id);
    }

    protected override void SetVisibleCore(bool value) { base.SetVisibleCore(false); }

    protected override void WndProc(ref Message m) {
        if (m.Msg == (int)shellMsg) {
            long code = m.WParam.ToInt64();
            long hwnd = m.LParam.ToInt64();
            if (code == 32774) OnFlash(hwnd);          // HSHELL_FLASH
            else if (code == 6) OnRedraw(hwnd);       // HSHELL_REDRAW
            else if (code == 4 || code == 32772) Clear(hwnd, "activated");
            else if (code == 2) Clear(hwnd, "destroyed");
        }
        base.WndProc(ref m);
    }

    private long Now() { return DateTime.UtcNow.Ticks / TimeSpan.TicksPerMillisecond; }

    private void OnFlash(long hwnd) {
        Entry e;
        if (!entries.TryGetValue(hwnd, out e)) {
            e = new Entry();
            e.hwnd = hwnd;
            uint pid; GetWindowThreadProcessId((IntPtr)hwnd, out pid);
            e.pid = (int)pid;
            e.proc = "?"; e.path = null;
            try {
                Process p = Process.GetProcessById((int)pid);
                e.proc = p.ProcessName;
                try { e.path = p.MainModule.FileName; } catch {}
            } catch {}
            entries[hwnd] = e;
            Log("FLASH new hwnd=" + hwnd + " proc=" + e.proc);
        }
        e.title = Title(hwnd);
        e.lastToggle = Now();
        e.lit = true;
        e.state = "Flashing";
    }

    private void OnRedraw(long hwnd) {
        Entry e;
        if (entries.TryGetValue(hwnd, out e) && e.state == "Flashing") {
            e.lastToggle = Now();
            e.lit = false;
        }
    }

    private void Clear(long hwnd, string why) {
        if (entries.Remove(hwnd)) Log("clear hwnd=" + hwnd + " " + why);
    }

    private string Title(long hwnd) {
        StringBuilder sb = new StringBuilder(512);
        GetWindowText((IntPtr)hwnd, sb, sb.Capacity);
        return sb.ToString();
    }

    private void Tick() {
        long now = Now();
        List<long> dead = null;
        foreach (Entry e in entries.Values) {
            if (!IsWindow((IntPtr)e.hwnd)) {
                if (dead == null) dead = new List<long>();
                dead.Add(e.hwnd);
                continue;
            }
            // latch: keep the chip until the window is activated, even if the app
            // stopped flashing (unread messages must stay visible)
            if (e.state == "Flashing" && now - e.lastToggle > FlashEndGraceMs) {
                e.state = "Highlighted";
                Log("latched hwnd=" + e.hwnd + " proc=" + e.proc);
            }
        }
        if (dead != null) foreach (long h in dead) Clear(h, "gone");
        if (++tickCount % 5 == 0) ApplyClickThrough();
        ServeHttp();
    }

    // The overlay must never swallow clicks meant for apps underneath (e.g. the
    // close/maximize buttons of a maximized window). Tauri's ignore-cursor-events
    // only touches the host HWND, and WS_EX_TRANSPARENT alone does not affect
    // hit-testing: the host needs WS_EX_LAYERED | WS_EX_TRANSPARENT. Re-assert
    // periodically because widget reloads recreate the window.
    private void ApplyClickThrough() {
        List<IntPtr> found = new List<IntPtr>();
        EnumWindowsProc cb = delegate(IntPtr h, IntPtr l) {
            if (!IsWindowVisible(h)) return true;
            StringBuilder c = new StringBuilder(64);
            GetClassName(h, c, c.Capacity);
            if (c.ToString() != "Tauri Window") return true;
            StringBuilder t = new StringBuilder(128);
            GetWindowText(h, t, t.Capacity);
            if (t.ToString() == "App Attention") found.Add(h);
            return true;
        };
        EnumWindows(cb, IntPtr.Zero);
        foreach (IntPtr h in found) {
            int ex = GetWindowLong(h, -20);
            int want = ex | 0x80020; // WS_EX_LAYERED | WS_EX_TRANSPARENT
            if (want != ex) {
                SetWindowLong(h, -20, want);
                Log("clickthrough applied hwnd=" + h.ToInt64());
            }
        }
    }

    private void ServeHttp() {
        while (listener.Pending()) {
            using (TcpClient c = listener.AcceptTcpClient()) {
                c.ReceiveTimeout = 500;
                NetworkStream ns = c.GetStream();
                byte[] buf = new byte[4096];
                int n = 0;
                try { n = ns.Read(buf, 0, buf.Length); } catch {}
                string req = Encoding.ASCII.GetString(buf, 0, n);
                string[] parts = req.Split('\n')[0].Split(' ');
                string target = parts.Length > 1 ? parts[1] : "/";
                string status = "200 OK";
                string body;
                if (target == "/attention") body = Json();
                else if (target == "/ping") body = "{\"ok\":true}";
                else if (target.StartsWith("/focus?hwnd=")) {
                    long hwnd;
                    body = "{\"ok\":false}";
                    if (long.TryParse(target.Substring(12), out hwnd)) {
                        IntPtr h = (IntPtr)hwnd;
                        ShowWindow(h, 9); // SW_RESTORE
                        // background processes can't steal focus without these tricks
                        uint dummy;
                        uint cur = GetCurrentThreadId();
                        uint tgt = GetWindowThreadProcessId(h, out dummy);
                        uint fg = GetWindowThreadProcessId(GetForegroundWindow(), out dummy);
                        AttachThreadInput(cur, fg, true);
                        AttachThreadInput(cur, tgt, true);
                        keybd_event(0x12, 0, 0, UIntPtr.Zero); // ALT down
                        SetForegroundWindow(h);
                        keybd_event(0x12, 0, 2, UIntPtr.Zero); // ALT up
                        AttachThreadInput(cur, tgt, false);
                        AttachThreadInput(cur, fg, false);
                        SetForegroundWindow(h);
                        Log("focus hwnd=" + hwnd);
                        body = "{\"ok\":true}";
                    }
                } else { status = "404 Not Found"; body = "{}"; }
                byte[] payload = Encoding.UTF8.GetBytes(body);
                string head = "HTTP/1.1 " + status + "\r\nContent-Type: application/json\r\nContent-Length: "
                    + payload.Length + "\r\nConnection: close\r\nAccess-Control-Allow-Origin: *\r\n\r\n";
                byte[] headB = Encoding.ASCII.GetBytes(head);
                try {
                    ns.Write(headB, 0, headB.Length);
                    ns.Write(payload, 0, payload.Length);
                    ns.Flush();
                } catch {}
            }
        }
    }

    private string J(string s) {
        if (s == null) return "null";
        return "\"" + s.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", " ").Replace("\n", " ") + "\"";
    }

    private string Json() {
        StringBuilder sb = new StringBuilder("[");
        bool first = true;
        foreach (Entry e in entries.Values) {
            if (!first) sb.Append(",");
            first = false;
            sb.Append("{\"hwnd\":").Append(e.hwnd)
              .Append(",\"pid\":").Append(e.pid)
              .Append(",\"proc\":").Append(J(e.proc))
              .Append(",\"path\":").Append(J(e.path))
              .Append(",\"title\":").Append(J(e.title))
              .Append(",\"state\":").Append(J(e.state)).Append("}");
        }
        return sb.Append("]").ToString();
    }

    private void Log(string line) {
        try {
            File.AppendAllText(logPath, DateTime.Now.ToString("HH:mm:ss.fff") + " " + line + "\r\n");
        } catch {}
    }
}
"@
$form = New-Object AttnHelperForm((Join-Path $PSScriptRoot "helper.log"))
[System.Windows.Forms.Application]::Run($form)
'@

$StartCmd = @'
@echo off
start "" powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0helper.ps1"
'@

function Write-Utf8NoBom([string]$Path, [string]$Text) {
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding $false))
}

function Stop-Helper {
    $conns = Get-NetTCPConnection -LocalPort 37075 -State Listen -ErrorAction SilentlyContinue
    foreach ($c in $conns) {
        Stop-Process -Id $c.OwningProcess -Force -ErrorAction SilentlyContinue
    }
}

if ($Uninstall) {
    $slu = Get-Command slu -ErrorAction SilentlyContinue
    if ($slu) { & slu resource unload widget $WidgetDir 2>$null }
    Stop-Helper
    if (Test-Path $RunKeyPath) {
        Remove-ItemProperty -Path $RunKeyPath -Name $RunKeyName -ErrorAction SilentlyContinue
    }
    if (Test-Path $WidgetDir) { Remove-Item $WidgetDir -Recurse -Force }
    Write-Output 'App Attention 已卸载（widget、helper、开机自启项均已移除）。'
    return
}

New-Item -ItemType Directory -Path $HelperDir -Force | Out-Null

$launcher = Join-Path $HelperDir 'start.cmd'
$js = $IndexJs.Replace('__LAUNCHER__', $launcher.Replace('\', '\\'))
Write-Utf8NoBom (Join-Path $WidgetDir 'metadata.yml') $MetadataYml
Write-Utf8NoBom (Join-Path $WidgetDir 'index.html') $IndexHtml
Write-Utf8NoBom (Join-Path $WidgetDir 'index.js') $js
Write-Utf8NoBom (Join-Path $WidgetDir 'index.css') $IndexCss
Write-Utf8NoBom $HelperPs1 $HelperPs1Content
Write-Utf8NoBom $launcher $StartCmd
Write-Output "文件已写入: $WidgetDir"

if (-not (Test-Path $RunKeyPath)) { New-Item -Path $RunKeyPath -Force | Out-Null }
Set-ItemProperty -Path $RunKeyPath -Name $RunKeyName -Value $HelperCmd
Write-Output "已注册开机自启: $RunKeyName"

if (-not (Get-NetTCPConnection -LocalPort 37075 -State Listen -ErrorAction SilentlyContinue)) {
    Start-Process powershell.exe -ArgumentList '-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass',
        '-WindowStyle', 'Hidden', '-File', "`"$HelperPs1`"" -WindowStyle Hidden
    Start-Sleep -Milliseconds 1500
    Write-Output 'helper 已启动'
} else {
    Write-Output 'helper 已在运行'
}

$slu = Get-Command slu -ErrorAction SilentlyContinue
$seelen = Get-Process seelen-ui -ErrorAction SilentlyContinue
if ($slu -and $seelen) {
    & slu resource unload widget $WidgetDir 2>$null
    & slu resource load widget $WidgetDir
    Write-Output 'widget 已注册到运行中的 Seelen UI'
} else {
    Write-Output 'Seelen UI 未运行: widget 将在下次启动时自动加载'
}

try {
    $ping = Invoke-RestMethod 'http://127.0.0.1:37075/ping' -TimeoutSec 2
    Write-Output "helper ping 正常: $($ping.ok)"
} catch {
    Write-Output '警告: helper 未响应 127.0.0.1:37075'
}
Write-Output 'App Attention 安装完成。'