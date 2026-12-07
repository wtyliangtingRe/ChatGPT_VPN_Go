# ChatGPT_VPN_Go

**Windows ChatGPT 桌面版 Work / Codex 故障排查：不启用 TUN 的代理配置，以及登录凭据保存错误。**

[English quick guide](#english-quick-guide) · [Agent 排障指南](AGENTS.md) · [官方服务状态](https://status.openai.com/) · [Codex 官方仓库](https://github.com/openai/codex)

> 这是 2026 年 11 月 29–30 日一次 Windows 实机排障的脱敏记录，不是 OpenAI 官方工具或通用修复保证。测试的 Codex Doctor 版本为 `0.171.0-alpha.13.2`。不同版本、安装方式、网络和账户的行为可能不同。请仅使用你有权使用的网络与代理，遵守适用规定和组织网络策略。

## 一键自查工具（v1.1 · Windows 10/11）

**[下载完整 ZIP](https://github.com/wtyliangtingRe/ChatGPT_VPN_Go/archive/refs/heads/main.zip) → 解压全部文件 → 双击 `Start.bat`。** 用普通 Windows 用户运行即可。查端口和离线自测只需要 Windows PowerShell 5.1。网络对照还会调用 Codex CLI 和系统 `curl.exe`，登录恢复会调用 Codex CLI。首次运行前请检查脚本，按所在组织的网络和执行策略使用。启动器的 `ExecutionPolicy Bypass` 仅作用于本次 PowerShell 进程。

| 菜单 | 功能 |
| --- | --- |
| `1` | Work 发送按钮灰色：自动发现本地代理 → 默认 Doctor → 指定代理的 HTTPS 预检与 WebSocket 对照实验 → 按条件给出修复 |
| `2` | `persist_failed / 1307`：经确认后调用官方 CLI 退出和重新登录 |
| `3` | 仅发现本地代理候选端口，不执行网络测试或修改文件 |
| `4` | 可选：指定本次运行的 `CODEX_HOME`，不会修改 Windows 用户/系统变量 |
| `0` | 退出 |

### 交给你的 Agent 排查

可以直接把下面这句话和具体报错发给能操作这台 Windows 电脑的 Agent。

> 我的 Windows 版 ChatGPT / Codex 遇到了「填写症状或报错」。请按 https://github.com/wtyliangtingRe/ChatGPT_VPN_Go/blob/main/AGENTS.md 帮我从只读自查开始。我不清楚本机代理端口，需要改配置或重新登录时，请先告诉我原因。

只读入口 `Troubleshoot.ps1 -AgentReport` 默认在本机查找 CLI 和候选端口，输出一行 JSON。需要联网时再加 `-Network`。如果它帮你把 Work 修好了，欢迎回来点颗 ⭐。命令、结果代码和登录故障的处理步骤都在 [AGENTS.md](AGENTS.md)。

### 自动识别 VPN 的本地代理端口

本工具依次检查启用的 Windows 手动系统代理、当前/用户/系统代理环境变量，以及常见代理进程的本地 TCP 监听端口（如 Xray、v2rayN、Clash/Mihomo、FlClash / FlClashCore、sing-box）。它会把系统代理候选优先列出。例如 `127.0.0.1:10808` 或 `127.0.0.1:7890`，但不会将这些端口写死。若第一项就是你信任的代理，按回车测试它即可；也可选择其他编号或输入 `M` 手动填写。

监听端口不等于 HTTP/Mixed 代理，可能是 SOCKS、控制接口或其他服务。工具不盲扫所有端口、不自动执行 PAC 脚本、不读取 VPN 订阅或密码，也不接管 VPN 路由。仅在你选择可信候选后，向固定的 `https://chatgpt.com/` 执行带正常 TLS 验证的 HTTPS 预检，然后使用 Codex Doctor 测试真正的 WebSocket。纯 TUN/VPN（没有本地 HTTP 代理）、SOCKS-only、远程或需要代理认证的配置不在自动修复范围内。

### 根据诊断结果处理

| 结果 | 工具的处理 |
| --- | --- |
| 默认 Doctor 已显示 HTTP 101 | 不修改配置；提示继续排查桌面实际环境、运行时与版本 |
| 默认握手失败，但指定可信代理后成功 | 显示 Doctor 实际配置目录及拟使用的端口；输入 `FIX` 后备份并更新该目录 `.env` |
| HTTPS 预检失败 | 区分代理要求认证（407）、缺少系统 `curl.exe` 和普通连接失败。可回代理客户端核对 HTTP/Mixed 端口。 |
| HTTPS 正常，WebSocket 仍失败 | 不写入文件；提示检查节点或 WebSocket 支持 |
| Doctor 版本不兼容、配置路径/托管策略不明确或 CLI 不存在 | 不自动写入；转手动指南 |
| 写入 `.env` 后清除临时代理仍无法通过验证 | 尝试恢复原文件（如文件已被其他程序改动，则停止自动回滚） |
| `persist_failed / 1307` | 选择菜单 `2`，输入 `RELOGIN` 后才调用 CLI 登出与登录；不会自动修改 ACL |

修改前请保存任务并退出桌面客户端。脚本仅更新四个代理变量，尽量保留其他配置和 `NO_PROXY` 原有排除项，拒绝复杂/多行或重复代理变量配置；原文件备份为同目录 `.env.bak-日期时间-随机后缀`。备份可能含有其他敏感设置，不要上传或分享。原文件不存在时直接创建 `.env`。验证通过仍需重启桌面 ChatGPT 并实际发送 Work 消息；CLI 的 HTTP 101 不能证明 GUI 已修复。

需要恢复旧设置时，先关闭客户端，将备份恢复为 `.env`（若已有新的配置改动，先检查差异）；如果原本没有 `.env`，只在确认新文件没有其他需要保留的设置时删除它。工具不主动结束任何客户端进程，不改全局代理、注册表或 Windows ACL，不重装软件，不上传日志或读取 `auth.json`。登录恢复会改变对应的本地认证状态。

### 测试状态

原始 Windows 案例验证了手动流程，包括重启桌面后实际发送 Work 消息。v1.1 的 `Self-Test.bat` 使用虚构输入和临时文件，覆盖端口发现、HTTPS 与 WebSocket 判断、只读报告、配置保留和备份回滚。离线自测已在 Windows PowerShell 5.1 和 PowerShell 7.7 通过。本轮测试环境限制 TCP 回环连接（Windows 10013），代理 407 分支使用模拟的 curl 输出验证。用真实代理、真实账号从菜单修复到桌面发送，仍需在遇到故障的电脑上验证。

脚本优先定位打包版 `OpenAI.Codex` 或 PATH 中的 `codex.exe`。只有 npm 命令包装器时可走下面的手动指南。自动识别配置目录支持常见 Windows 盘符绝对路径。

源码：[Start.bat](Start.bat) · [Troubleshoot.ps1](Troubleshoot.ps1) · [Self-Test.bat](Self-Test.bat)

---

以下是完整的手动排障指南，适合一键工具无法确认故障或需要深入排查时使用。

## 1. 先区分两个故障

| 症状 | 优先排查 | 本案例有效的处理 |
| --- | --- | --- |
| 网页 Work、桌面普通聊天正常，但桌面 Work 发送按钮灰色 | Codex 辅助进程没有使用代理，WebSocket 握手失败 | 在实际 `CODEX_HOME` 的 `.env` 配置本地 HTTP 代理，重启桌面客户端 |
| 浏览器认证完成，但 Codex 报 `persist_failed` / `os error 1307` | Windows 本地凭据保存及所有权错误 | 在普通 PowerShell 中使用 Codex CLI 退出并重新登录 |

先检查官方状态页、尝试新会话，确认账户与网络正常。发送按钮变灰也可能与客户端版本、运行时、账户权限等有关；不是所有灰色按钮都由代理造成。

## 2. Work 发送按钮变灰：不使用 TUN 的修复方案

### 2.1 找到当前 Codex 可执行文件

保存工作后，打开普通 PowerShell（不需要管理员权限）。对于本案例使用的 Windows 打包桌面客户端：

```powershell
$pkg = Get-AppxPackage -Name OpenAI.Codex | Select-Object -First 1
if (-not $pkg) { throw 'OpenAI.Codex package not found. Locate your installed Codex CLI instead.' }
$exe = Join-Path $pkg.InstallLocation 'app\resources\codex.exe'
if (-not (Test-Path -LiteralPath $exe)) { throw 'Codex executable not found; check your installed version.' }
Set-Location $env:USERPROFILE
& $exe doctor --network-only
```

如果使用独立安装的 Codex CLI，可先运行 `Get-Command codex`，改用 `codex doctor --network-only`（或将 `$exe` 设为相应的可执行文件路径）。旧版本未必提供该诊断选项，可通过 `codex doctor --help` 检查。不要为了访问打包应用而强行接管 `WindowsApps` 所有权。

### 2.2 检查系统代理端口和真实配置目录

```powershell
Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' |
    Select-Object ProxyEnable,ProxyServer
$env:CODEX_HOME
[Environment]::GetEnvironmentVariable('CODEX_HOME','User')
[Environment]::GetEnvironmentVariable('CODEX_HOME','Machine')
```

只有 `ProxyEnable` 为 `1` 时，`ProxyServer` 才代表已启用的手动系统代理。关闭系统代理后仍可能看到上次保存的地址。实际测试请以代理客户端显示的 **HTTP / Mixed 端口** 为准。`127.0.0.1:10808` 和 `127.0.0.1:7890` 都是示例，SOCKS-only 端口需要单独处理。

尤其要看 `doctor` 输出中的 `config.toml` 路径。默认用户级配置通常是 `%USERPROFILE%\.codex\config.toml`，但若使用自定义 `CODEX_HOME`，可能位于其他磁盘。修改错误目录不会影响当前运行的 Codex。

### 2.3 做一次受控对照测试

在同一 PowerShell 会话里，使用刚才定位的 `$exe`。先记录默认诊断结果，再执行下面的测试（将端口替换成自己的 HTTP / Mixed 端口）：

```powershell
$env:HTTP_PROXY  = 'http://127.0.0.1:10808'
$env:HTTPS_PROXY = $env:HTTP_PROXY
$env:ALL_PROXY   = $env:HTTP_PROXY
$env:NO_PROXY    = (@($env:NO_PROXY, 'localhost', '127.0.0.1', '::1') | Where-Object { $_ }) -join ','
& $exe doctor --network-only
```

这些变量只改变当前 PowerShell 和它启动的子进程；请在专门的测试窗口执行，不会永久改变 Windows 系统代理。若已有其他必要的 `NO_PROXY` 排除项，请保留。

本案例在默认环境中出现 `Responses WebSocket failed`、`no proxy env vars`；添加变量后出现 `connected (HTTP 101 Switching Protocols)` 和 `4 ok · 0 warn · 0 fail`。这表明代理能完成 Codex 的 WebSocket 握手。

如果两次都失败，先确认代理服务正在监听、端口和协议正确，并检查 VPN 节点、网络策略和 WebSocket 支持。不要禁用 TLS 证书校验。

### 2.4 将有效设置保存在实际 CODEX_HOME 的 .env 中

根据 `doctor` 打印的用户级配置文件位置确认目录。以下命令适用于当前 shell 的 `CODEX_HOME` 与诊断结果一致，或确实使用默认目录时：

```powershell
$homeDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE '.codex' }
$homeDir
$envFile = Join-Path $homeDir '.env'
if (Test-Path -LiteralPath $envFile) {
    Copy-Item -LiteralPath $envFile -Destination ($envFile + '.bak-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
}
notepad $envFile
```

若上述目录与诊断结果不同，请停止并改用已经确认的实际用户级配置目录，而不是修改项目级配置或随意迁移 `CODEX_HOME`。确认记事本保存的文件名为 `.env`，而不是 `.env.txt`。

在 `.env` 中添加或更新下列四项；保留其他已有设置，不要重复定义相同的变量。

```dotenv
HTTP_PROXY=http://127.0.0.1:10808
HTTPS_PROXY=http://127.0.0.1:10808
ALL_PROXY=http://127.0.0.1:10808
NO_PROXY=localhost,127.0.0.1,::1
```

`10808` 仅是实测示例；换代理软件或端口后需要相应修改。`HTTPS_PROXY` 使用 `http://` 是因为这里连接的是本地 HTTP CONNECT 代理，不意味着目标 HTTPS 流量被降级。此方式将相关 Codex 进程的代理感知请求交给本地代理，并不等于为所有软件开启全局代理，也不能保证所有桌面辅助进程都使用同一配置。

### 2.5 验证持久配置与桌面功能

在专用测试 PowerShell 窗口清除此前临时设置的变量，再重新运行诊断：

```powershell
Remove-Item Env:HTTP_PROXY,Env:HTTPS_PROXY,Env:ALL_PROXY,Env:NO_PROXY -ErrorAction SilentlyContinue
& $exe doctor --network-only
```

预期关键输出（简化）：

```text
config.toml parse       ok
proxy env vars present HTTP_PROXY, HTTPS_PROXY, ALL_PROXY, NO_PROXY
websocket              connected (HTTP 101 Switching Protocols)
reachability           active provider endpoints are reachable over HTTP
4 ok · 0 warn · 0 fail
```

此时 `respect system proxy: disabled` 不一定是问题；显式代理变量已经生效。如果诊断通过，保存其他工作，彻底退出桌面客户端，保持代理开启，重新启动并新建 Work 会话发送一条短消息。

本案例中，清除临时变量后诊断依然成功，且用户确认桌面 Work 恢复，未开启 TUN、未重装客户端。CLI 通过并不能独立证明所有桌面功能正常，因此最后的 GUI 实测不可省略。

若诊断成功但桌面仍无法使用：确认桌面和 CLI 是否采用相同配置目录；检查版本更新、后台进程和运行时安装状态；查看官方状态与支持说明。不要直接删除历史会话或重置应用。

**回滚：** 恢复 `.env` 备份，或只移除本次新增的代理设置；如果原本没有该文件且其中没有其他内容，可以删除该文件。关闭测试窗口并重新启动客户端。代理环境变量仍可能影响 Codex 启动的子进程，应按需设置。

## 3. 登录错误 persist_failed / os error 1307

典型提示：

```text
Sign-in could not be completed
Sign-in completed but credentials could not be saved locally.
Error code: persist_failed
Details: 这个安全 ID 不能分配为此对象的所有者。 (os error 1307)
```

Windows 将 1307 定义为 `ERROR_INVALID_OWNER`（0x51B）。这里是本地凭据保存阶段的失败，不应与前述 WebSocket 错误混为一谈；具体文件或权限根因尚未确定。

### 3.1 使用普通 PowerShell 重新登录

保存正在执行的任务，完全退出桌面客户端。保持可用网络，使用同一 Windows 用户的非管理员 PowerShell。按照 2.1 定位 `$exe`，随后依次运行：

```powershell
& $exe login status
& $exe logout
& $exe login
& $exe login status
```

独立 CLI 对应命令是 `codex login status`、`codex logout`、`codex login`、`codex login status`。

退出登录会使相应的 Codex 本地认证状态失效，需要重新认证；可能影响共享该认证状态的其他客户端。不要在重要任务仍在运行时操作。浏览器打开后通过正常登录流程完成验证，确认 CLI 登录状态，再重新打开桌面客户端。如果提示完成 Windows 初始化，请按正常界面操作。

本案例用户确认通过该流程恢复使用；未重装客户端，也未主动修改系统 ACL。不能保证其他出现 1307 的系统具有相同根因。

### 3.2 若仍失败：只读检查本地 ACL

```powershell
$homeDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE '.codex' }
whoami
Get-Acl -LiteralPath $homeDir | Format-List Owner,Group,AccessToString
$authFile = Join-Path $homeDir 'auth.json'
if (Test-Path -LiteralPath $authFile) {
    Get-Acl -LiteralPath $authFile | Format-List Owner,Group,AccessToString
}
```

根据实际配置目录调整 `$homeDir`。`auth.json` 不存在也可能是正常的，例如凭据使用系统凭据存储。上面只查询权限元数据，不读取认证内容。若仍无法解决，请向官方支持提供经过脱敏的错误信息，不要盲目运行 `takeown`、递归 `icacls`、删除凭据库或修改系统目录所有权。

## 4. 实测摘要与边界

| 实验 | WebSocket | 总体诊断 |
| --- | --- | --- |
| 默认环境，不含代理变量 | 握手失败 | Degraded |
| 同一 shell 临时指定 HTTP 代理 | HTTP 101 | OK |
| 实际 CODEX_HOME 写入 .env，清除临时变量 | HTTP 101 | OK |
| 重启客户端后 | 用户确认 Work 可以发送 | 实机恢复 |

首次排查还发现运行时包 `NotAvailable` 和 AppX 部署错误 `0x80073D02`，但并未建立这些异常与灰色发送按钮之间的因果关系；不应据此强制重装或修改系统目录权限。普通 HTTP 响应（例如 405）也不能代替 WebSocket 握手或完整的认证功能测试。

**隐私与安全：** 不要公开 `auth.json`、令牌、Cookie、代理账号密码、原始会话日志、私人路径或完整 SID/ACL。提交问题时可提供版本号、症状、脱敏后的 `doctor` 结果、是否配置自定义 `CODEX_HOME` 和前后对照结果。本仓库不收集任何此类数据。仅在有权使用的网络上排障；没有必要修改系统安全策略或关闭证书验证。

## 5. 参考资料

- [OpenAI：网络建议及 ChatGPT/Codex WebSocket 要求](https://help.openai.com/en/articles/9247338-network-recommendations-for-chatgpt-errors-on-web-and-apps)
- [OpenAI：Codex 基础配置](https://developers.openai.com/zh-Hans/docs/config-file/config-basic)
- [Microsoft：Windows 系统错误码（1307 / ERROR_INVALID_OWNER）](https://learn.microsoft.com/en-us/windows/win32/debug/system-error-codes--1300-1699-)
- [OpenAI 官方服务状态](https://status.openai.com/)

以上官方资料解释网络要求、配置和 Windows 错误码；`.env` 持久化及两种恢复流程来自本案例的实测，不是官方针对这些故障发布的保证。

## English quick guide

Download the [repository ZIP](https://github.com/wtyliangtingRe/ChatGPT_VPN_Go/archive/refs/heads/main.zip), extract it, and double-click `Start.bat` as a normal Windows user. Choose `1` for a disabled Work send button, `2` for a sign-in persistence error, or `3` to list local proxy candidates. Menu `4` selects `CODEX_HOME` for the current tool session. Menu `1` offers a backed-up `.env` change after a successful WebSocket comparison and explicit `FIX` confirmation. Menu `2` requires `RELOGIN` before signing out.

**Helping someone as an agent?** Start on the affected Windows PC with `powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File .\Troubleshoot.ps1 -AgentReport`. It emits one JSON object. Network diagnostics are opt-in with `-Network`. A specific HTTP/Mixed loopback port can then be supplied with `-Proxy` after the user confirms it. The result codes, confirmation points, desktop check and optional Star invitation are in [AGENTS.md](AGENTS.md).

`Self-Test.bat` runs offline checks. The v1.1 tests passed under Windows PowerShell 5.1 and PowerShell 7.7. TCP loopback was restricted in the test environment (Windows 10013), so the 407 case used a curl output fixture. The original manual repair was verified on the affected desktop. A full v1.1 repair with a real proxy, sign-in and desktop Work send still needs a matching affected system.

This is a community troubleshooting note based on a Windows case from November 29–30, 2026. Two distinct issues were resolved. It is not an official OpenAI fix or a guarantee for other versions.

**Issue A — Desktop Work send button is disabled, but web Work and normal desktop chat work.** Run Codex Doctor (`codex doctor --network-only`, or use the packaged CLI from section 2.1). Compare its default result with a test using explicit `HTTP_PROXY`, `HTTPS_PROXY`, `ALL_PROXY`, and `NO_PROXY` environment variables (section 2.3). Use your own HTTP/Mixed proxy port. If WebSocket changes from failure to HTTP 101, find the actual user-level config path reported by Doctor; it may be under a custom `CODEX_HOME`. Back up and edit that directory's `.env` as shown in section 2.4. Preserve existing entries. Clear temporary shell variables and rerun Doctor. Fully quit and restart the desktop client, then test a new Work session. In the observed case the diagnostic and the GUI recovered without TUN, reinstallation, or permanent Windows-wide proxy variables. If the GUI still fails, investigate its actual configuration, runtime, version and service status separately.

**Issue B — `persist_failed` / `os error 1307` after browser sign-in.** Windows error 1307 means `ERROR_INVALID_OWNER`. Save work, exit the desktop client, open a normal non-elevated PowerShell session under the same Windows user, and run `codex login status`, `codex logout`, `codex login`, then `codex login status` (or use the packaged `$exe` as in section 3). Complete the regular browser sign-in and reopen the desktop app. This resets local Codex authentication and may affect other clients sharing the credentials. It resolved the reported case; the underlying ownership issue was not independently established. If it persists, inspect ACL metadata without changing ownership and contact support.

Never upload credentials, raw private logs, or personal paths. Do not disable certificate verification or change system directory ownership. Use only networks and proxies you are authorized to use. For official network guidance and Windows error definitions, see section 5.
