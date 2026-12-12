# App Attention 安装说明

顶部工具栏消息闪烁提醒：微信 / 钉钉 / QQ / 企业微信等应用收到消息时，在**顶部工具栏右下方**显示持续闪烁的应用图标芯片，直到你激活（点开）对应窗口才消失。

单文件安装脚本：`AppAttention-Setup.cmd`（与本说明同目录）。双击即装，无需管理员权限、无需编译、无需安装任何工具链。

---

## 1. 为什么需要它

Seelen UI 2.8.11 的窗口列表会过滤掉隐藏窗口。微信 / 钉钉收消息后退到托盘时主窗口是隐藏的，原生任务栏的"闪烁提醒"（FlashWindowEx）因此被 Seelen 丢弃——工具栏上没有任何提示。

本插件用一个本地 helper 进程直接监听 Windows shell hook 广播（对所有窗口生效，含托盘隐藏窗口），把"请求注意"状态喂给一个 Seelen 第三方 widget 显示为闪烁芯片。**机制是通用的**：任何会闪任务栏按钮的应用都支持，不限于上述四个。

## 2. 环境要求

- Windows 10 / 11（自带 PowerShell 5.1 即可）
- 已安装 Seelen UI（开发验证版本：MSIX 2.8.11；widget 使用 Tauri 内部接口，大版本升级后若失效见 §7）
- 不需要管理员权限，不需要 Rust / Node / Deno 等任何开发工具

## 3. 安装

1. 把 `AppAttention-Setup.cmd` 拷到任意目录（路径含中文、空格均可）。
2. **双击运行**。窗口会依次打印：
   ```
   文件已写入: C:\Users\<用户名>\AppData\Roaming\com.seelen.seelen-ui\widgets\app-attention
   已注册开机自启: SeelenAppAttentionHelper
   helper 已启动            （或：helper 已在运行）
   widget 已注册到运行中的 Seelen UI
   helper ping 正常: True
   App Attention 安装完成。
   请按任意键继续. . .
   ```
3. 按任意键关闭即可。Seelen 正在运行时立即生效；**Seelen 未运行时**文件与自启项照样装好，widget 会在 Seelen 下次启动时自动加载。

重复双击 = 覆盖升级（幂等），不会装出第二份。

### 安装脚本做了什么

| 步骤 | 内容 |
| --- | --- |
| 写文件 | 在 `%APPDATA%\com.seelen.seelen-ui\widgets\app-attention\` 释放 widget（metadata.yml / index.html / index.js / index.css）与 helper（helper\helper.ps1、helper\start.cmd） |
| 注册自启 | HKCU `Software\Microsoft\Windows\CurrentVersion\Run` 下新增 `SeelenAppAttentionHelper`，登录时隐藏启动 helper |
| 启动 helper | 端口 37075 未被占用时立即拉起；已占用则跳过（单实例守卫） |
| 注册 widget | Seelen 在运行：`slu resource unload/load widget` 刷新注册；未运行：跳过（启动时自动扫描加载） |
| 自检 | ping `http://127.0.0.1:37075/ping` 并打印结果 |

## 4. 卸载

```
AppAttention-Setup.cmd -Uninstall
```

依次：从 Seelen 卸载 widget → 停止 helper 进程 → 删除开机自启项 → 删除整个 widget 目录。不留残留。

## 5. 重启后会自动恢复吗

会，两条独立链路：

- **widget**：Seelen 启动时扫描用户 widgets 目录并加载，启用状态持久化在 Seelen 设置里 → 自动回来。
- **helper**：HKCU Run 键登录自启 → 自动回来。

因此安装一次后不再需要运行脚本，也不依赖 Seelen 的 `open_file` 权限弹窗。

## 6. 使用与配置

- **芯片位置**：主屏右上角、工具栏正下方。与工具栏的间距可在 Seelen 设置 → 部件 → App Attention → `Gap below the toolbar (px)` 调整（默认 4）。
- **闪烁**：整 chip 明暗持续闪烁；消息未读期间一直闪，**点开对应应用窗口后自动消失**（点工具栏上该应用的托盘图标即可）。
- **多应用**：同时有多条未读时并排显示多个芯片。
- **图标**：优先用 Seelen 图标包里的真实应用图标；取不到时显示应用名首字母色块。
- **配色**：跟随 Windows 系统 accent 色。
- **不挡操作**：芯片图层完全点击穿透，最大化窗口的关闭 / 最大化 / 还原按钮不受影响。芯片本身不可点击（纯指示器）。
- Seelen 自身的弹窗（如权限请求）不会显示为芯片。

## 7. 故障排查

先确认 helper 活着：浏览器或 curl 打开 `http://127.0.0.1:37075/ping`，应返回 `{"ok":true}`。

| 现象 | 处理 |
| --- | --- |
| 收消息无芯片 | ① ping 不通 → helper 没跑：双击 `helper\start.cmd` 或重新登录（自启项）；② ping 通但无芯片 → Seelen 设置里确认 App Attention 部件已启用；③ 仍无 → 命令行 `slu resource load widget "%APPDATA%\com.seelen.seelen-ui\widgets\app-attention"` 重新注册 |
| 芯片不闪 / 位置错乱 | 重新双击安装脚本覆盖刷新；查看 `helper\helper.log` 与 Seelen 日志 `%LOCALAPPDATA%\com.seelen.seelen-ui\logs\Seelen UI.log` |
| 图层挡住点击 | helper 每秒会自动补点击穿透风格；若持续出现，确认 helper 在运行（ping），再重新双击安装 |
| 弹出"部件权限请求" | 仅当 helper 意外死亡且 widget 尝试自启时出现。点"是"允许自启；已注册 Run 键自启的机器上基本不会再弹，点"否"或关闭也不影响开机自启链路 |
| helper 启动后立刻退出 | 正常：端口 37075 已被另一个 helper 占用（单实例守卫），日志会写 `another instance owns the port, exiting` |
| Seelen 大版本升级后失效 | widget 依赖 Tauri 内部接口与 2.8.11 的图标包字段格式；先重新双击安装刷新，仍失效则查 Seelen 日志中 widget 报错 |

日志位置：`%APPDATA%\com.seelen.seelen-ui\widgets\app-attention\helper\helper.log`（记录 FLASH / latch / clear / clickthrough 事件，含时间戳）。

## 8. 安装后的文件清单

```
%APPDATA%\com.seelen.seelen-ui\widgets\app-attention\
  metadata.yml        widget 定义（id: @yang/app-attention）
  index.html          挂载点
  index.js            轮询 helper、渲染芯片、定位窗口
  index.css           闪烁动画与芯片样式
  helper\
    helper.ps1        shell hook 监听 + HTTP 服务 + 点击穿透维护
    start.cmd         手动启动入口
    helper.log        运行日志（运行时生成）
```

注册表：`HKCU\Software\Microsoft\Windows\CurrentVersion\Run\SeelenAppAttentionHelper`

## 9. 技术附录（维护者向）

- helper 为隐藏 WinForms STA 窗口，`RegisterShellHookWindow` 接收 `HSHELL_FLASH(32774)` / `HSHELL_REDRAW(6)` / `HSHELL_WINDOWACTIVATED(4|32772)` / `HSHELL_WINDOWDESTROYED(2)`。
- 状态机：Flashing → 1200ms 无新广播后 latch 为 Highlighted（未读保持显示）→ 窗口激活或销毁时清除。
- HTTP 仅监听 127.0.0.1:37075：`/ping`、`/attention`、`/focus?hwnd=`（后者当前未使用，保留备用）。
- 点击穿透：Tauri 的 `set_ignore_cursor_events` 只改宿主 HWND 且对 hit-test 不够；helper 每秒给宿主窗口补 `WS_EX_LAYERED | WS_EX_TRANSPARENT (0x80020)`，整棵 WebView2 窗口树穿透且渲染不受影响。widget 重载重建窗口后 1 秒内自动补上。
- 坐标一律物理像素（主屏 scale=2 时 CSS×2）；widget  resize 后对 WebView2 子窗口做 ±1 宽度 nudge 防 bounds 脱同步。
- 安装脚本为 cmd + PowerShell 混合单文件：cmd 头纯 ASCII + CRLF，`#PS_BEGIN#` 标记行之后为 PowerShell 载荷（以 UTF-8 自读，中文输出安全）；标记字面量全文件仅出现一次。
- 仓库内 `src/static/plugins/tb_app_attention/` 等改动是"改后端原生支持"的备用路线，**当前部署不依赖它们**，可留可删。