# ChatGPT_VPN_Go - Windows PowerShell 5.1 / 7. No admin or telemetry.
[CmdletBinding()]
param(
    [switch]$SelfTest,
    [switch]$AgentReport,
    [switch]$Network,
    [string]$Proxy
)
$ErrorActionPreference='Stop'
$script:Keys=@('HTTP_PROXY','HTTPS_PROXY','ALL_PROXY','NO_PROXY')
$script:Exe=$null

function Say([string]$Message,[ConsoleColor]$Color='Gray') {
    Write-Host $Message -ForegroundColor $Color
}

function Find-Codex {
    try {
        $pkg=Get-AppxPackage -Name OpenAI.Codex -ErrorAction Stop |
            Sort-Object Version -Descending | Select-Object -First 1
        if ($pkg) {
            $path=Join-Path $pkg.InstallLocation 'app\resources\codex.exe'
            if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
        }
    } catch {}
    $cmd=Get-Command codex.exe -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return $null
}

function Invoke-Native([string]$File,[string]$Arguments,[int]$TimeoutMs,
                       [hashtable]$Override=@{},[switch]$ClearProxy) {
    $p=New-Object System.Diagnostics.Process
    $info=New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName=$File
    $info.Arguments=$Arguments
    $info.WorkingDirectory=$env:USERPROFILE
    $info.UseShellExecute=$false
    $info.CreateNoWindow=$true
    $info.RedirectStandardOutput=$true
    $info.RedirectStandardError=$true
    $info.StandardOutputEncoding=[Text.Encoding]::UTF8
    $info.StandardErrorEncoding=[Text.Encoding]::UTF8
    if ($ClearProxy) {
        foreach ($key in $script:Keys) { $info.EnvironmentVariables.Remove($key) }
    }
    foreach ($key in $Override.Keys) { $info.EnvironmentVariables[$key]=[string]$Override[$key] }
    $p.StartInfo=$info
    try {
        [void]$p.Start()
        $stdout=$p.StandardOutput.ReadToEndAsync()
        $stderr=$p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit($TimeoutMs)) {
            try { $p.Kill() } catch {}
            [void]$p.WaitForExit(2000)
            return [pscustomobject]@{State='timeout';Code=-1;Text=''}
        }
        if (-not $stdout.Wait(2000) -or -not $stderr.Wait(2000)) {
            return [pscustomobject]@{State='timeout';Code=-1;Text=''}
        }
        return [pscustomobject]@{State='done';Code=$p.ExitCode;Text=($stdout.Result+[Environment]::NewLine+$stderr.Result)}
    } catch {
        return [pscustomobject]@{State='error';Code=-1;Text=''}
    } finally { $p.Dispose() }
}

function Parse-Doctor([string]$Text) {
    $clean=[regex]::Replace($Text,([string][char]27+'\[[0-?]*[ -/]*[@-~]'),'')
    $state='unknown'
    $connected=($clean -match '(?im)^\s*handshake result\s+HTTP\s+101\b' -or
        $clean -match '(?im)\bwebsocket\s+connected\s+\(HTTP\s+101\b')
    $failed=$clean -match '(?i)Responses WebSocket failed|handshake transport error|websocket\s+failed'
    if ($connected -and -not $failed) {
        $state='ok'
    } elseif ($failed -and -not $connected) {
        $state='failed'
    }
    $paths=@([regex]::Matches($clean,'(?im)^[ \t]*config\.toml[ \t]+([A-Z]:\\[^\r\n]+?\\config\.toml)[ \t]*\r?$') |
        ForEach-Object { $_.Groups[1].Value.Trim() } | Select-Object -Unique)
    $config=if ($paths.Count -eq 1) { $paths[0] }
    [pscustomobject]@{
        State=$state;Config=$config
        OpenAI=($clean -match '(?im)^\s*model provider[ \t]+openai[ \t]*\r?$')
        Unmanaged=($clean -match '(?im)^\s*managed proxy[ \t]+not configured[ \t]*\r?$')
        ProxyPresent=($clean -match '(?im)^[ \t]*proxy env vars present\b[^\r\n]*\b(?:HTTPS?_PROXY|ALL_PROXY)\b')
    }
}

function Doctor([string]$Proxy='',[switch]$ClearProxy) {
    $over=@{}
    if ($Proxy) {
        $bypass='localhost,127.0.0.1,::1'
        if ($env:NO_PROXY) { $bypass=$env:NO_PROXY+','+$bypass }
        $over=@{HTTP_PROXY=$Proxy;HTTPS_PROXY=$Proxy;ALL_PROXY=$Proxy;NO_PROXY=$bypass}
    }
    $result=Invoke-Native $script:Exe 'doctor --network-only' 45000 $over -ClearProxy:$ClearProxy
    $parsed=Parse-Doctor $result.Text
    if ($result.State -ne 'done') { $parsed.State=$result.State }
    elseif ($result.Code -ne 0 -and $parsed.State -eq 'ok') { $parsed.State='unknown' }
    # Raw output stays in memory; no diagnostic log or credentials are uploaded.
    return $parsed
}

function Show-Doctor($Result) {
    switch ($Result.State) {
        'ok' { Say '  WebSocket: HTTP 101 - 握手成功 / connected' Green }
        'failed' { Say '  WebSocket: 握手失败 / failed' Yellow }
        default { Say ('  WebSocket: 无法确认 / inconclusive ('+$Result.State+')') Yellow }
    }
    Say ('  检测到代理变量 / proxy variables: '+$Result.ProxyPresent)
    if ($Result.Config) { Say ('  当前 CLI 配置 / config: '+$Result.Config) }
    else { Say '  未识别配置路径 / config path not recognized' Yellow }
}

function Normalize-LocalProxy([string]$Value) {
    # Explicit loopback HTTP only; no credentials, remote proxies, or PAC.
    $v=$Value.Trim()
    if ($v -match '^\d{1,5}$') { $v='127.0.0.1:'+$v }
    if ($v -notmatch '^(?:http://)?(127\.0\.0\.1|localhost|\[::1\]):([0-9]{1,5})/?$') { return $null }
    $address=$Matches[1].ToLowerInvariant()
    $port=[int]$Matches[2]
    if ($port -lt 1 -or $port -gt 65535) { return $null }
    return ('http://'+$address+':'+$port)
}

function Add-Candidate($List,[string]$Value,[string]$Source,[string]$Kind) {
    $proxy=Normalize-LocalProxy $Value
    if (-not $proxy) { return }
    if (@($List | Where-Object {$_.Proxy -eq $proxy}).Count -eq 0) {
        [void]$List.Add([pscustomobject]@{Proxy=$proxy;Source=$Source;Kind=$Kind})
    }
}

function Add-ListenerCandidates($List) {
    # OS listener metadata only. No connections to candidate ports.
    $names='^(?:xray(?:[-_].*)?|v2ray(?:n)?|mihomo(?:[-_].*)?|clash(?:[-_].*)?|clash-meta|clash-verge(?:[-_].*)?|flclash(?:core)?|sing-box(?:[-_].*)?|nekoray|nekobox|hiddify(?:[-_].*)?|hysteria(?:2)?|v2ray-core)$'
    $procs=@{}
    Get-Process -ErrorAction SilentlyContinue | Where-Object {$_.ProcessName -match $names} |
        ForEach-Object {$procs[[int]$_.Id]=$_.ProcessName}
    if ($procs.Count -eq 0) { return }
    $listeners=Get-NetTCPConnection -State Listen -ErrorAction Stop |
        Where-Object {$procs.ContainsKey([int]$_.OwningProcess) -and
            $_.LocalAddress -in @('127.0.0.1','::1','0.0.0.0','::')}
    $common=@(10808,10809,7890,7897,7891,8080,8888,1080,20171,20172)
    $ranked=$listeners | Sort-Object @{Expression={if ($_.LocalPort -in $common) {0} else {1}}},LocalPort |
        Select-Object -First 20
    foreach ($item in $ranked) {
        $address=if ($item.LocalAddress -in @('::','::1')) {'[::1]'} else {'127.0.0.1'}
        Add-Candidate $List ($address+':'+$item.LocalPort) ('local listener: '+$procs[[int]$item.OwningProcess]) 'listener'
    }
}

function Find-Proxies {
    $list=New-Object 'System.Collections.Generic.List[object]'
    $warnings=New-Object 'System.Collections.Generic.List[string]'
    try {
        $inet=Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
        if ($inet.ProxyEnable -and $inet.ProxyServer) {
            $parts=([string]$inet.ProxyServer).Split(';')
            foreach ($scheme in @('https','http')) {
                foreach ($part in $parts) {
                    if ($part -match ('^\s*'+$scheme+'\s*=(.+)$')) {
                        Add-Candidate $list $Matches[1] ('Windows system proxy ('+$scheme+')') 'system'
                    }
                }
            }
            foreach ($part in $parts) {
                if ($part -notmatch '=') { Add-Candidate $list $part 'Windows system proxy' 'system' }
            }
        }
        if ($inet.AutoConfigURL) { $warnings.Add('pac_configured') }
    } catch { $warnings.Add('system_proxy_unavailable') }
    foreach ($key in @('HTTPS_PROXY','HTTP_PROXY','ALL_PROXY')) {
        foreach ($scope in @('Process','User','Machine')) {
            try {
                $v=[Environment]::GetEnvironmentVariable($key,$scope)
                if ($v) { Add-Candidate $list $v ($key+' ('+$scope+')') 'environment' }
            } catch {}
        }
    }
    try { Add-ListenerCandidates $list }
    catch { $warnings.Add('listener_query_unavailable') }
    return [pscustomobject]@{Candidates=$list.ToArray();Warnings=$warnings.ToArray()}
}

function Show-DiscoveryWarnings($Discovery) {
    foreach ($warning in $Discovery.Warnings) {
        switch ($warning) {
            'pac_configured' { Say '  检测到 PAC；不自动执行。 / PAC detected; not evaluated.' Yellow }
            'system_proxy_unavailable' { Say '  无法读取系统代理。 / System proxy unavailable.' Yellow }
            'listener_query_unavailable' { Say '  无法枚举监听端口；仍可手动输入。 / Listener enumeration unavailable.' Yellow }
        }
    }
}

function Show-Candidates($Candidates) {
    if ($Candidates.Count -eq 0) { Say '  未发现候选端口。 / No local proxy candidates.' Yellow }
    for ($i=0;$i -lt $Candidates.Count;$i++) {
        Say ('  ['+($i+1)+'] '+$Candidates[$i].Proxy+'  ('+$Candidates[$i].Source+')')
    }
    Say '  候选尚未验证，可能不是 HTTP 代理。 / Candidates are not verified HTTP proxies.'
}

function Choose-Proxy($Candidates) {
    while ($true) {
        Show-Candidates $Candidates
        Say '  M = 手动输入本地 HTTP/Mixed 端口 / manual; 0 = 返回 / back'
        if ($Candidates.Count -gt 0) { Say '  回车 = 测试优先候选（若是你信任的本地代理） / Enter = test first candidate' }
        $choice=(Read-Host '请选择你信任的代理 / Choose a proxy you trust').Trim()
        if ($choice -eq '0') { return $null }
        if (-not $choice) {
            if ($Candidates.Count -gt 0) { return $Candidates[0].Proxy }
            return $null
        }
        if ($choice -eq 'M') {
            $p=Normalize-LocalProxy (Read-Host '端口或地址 / port or address (e.g. 10808)')
            if ($p) { return $p }
        } elseif ($choice -match '^\d{1,3}$' -and [int]$choice -ge 1 -and [int]$choice -le $Candidates.Count) {
            return $Candidates[([int]$choice-1)].Proxy
        }
        Say '无效选择 / Invalid selection.' Yellow
    }
}

function Get-PreflightResult($Run) {
    if ($Run.State -ne 'done' -or $Run.Text -notmatch '^\s*(\d{3}) (\d{3})\s*$') { return 'failed' }
    $connect=$Matches[1]
    $target=$Matches[2]
    if ($connect -eq '407') { return 'authentication-required' }
    if ($Run.Code -eq 0 -and $connect -like '2??' -and $target -match '^[234]\d\d$') {
        return ('HTTP '+$target)
    }
    return 'failed'
}

function Test-HttpProxy([string]$Proxy) {
    $curl=Join-Path $env:SystemRoot 'System32\curl.exe'
    if (-not (Test-Path -LiteralPath $curl -PathType Leaf)) { return 'curl-unavailable' }
    # -q ignores curl config; no auth, redirects, TLS bypass or remote port scanning.
    $argsText='-q --silent --connect-timeout 4 --max-time 9 --noproxy "" --proxy '+
        $Proxy+' --output NUL --write-out "%{http_connect} %{http_code}" https://chatgpt.com/'
    $r=Invoke-Native $curl $argsText 12000
    return Get-PreflightResult $r
}

function Read-EnvFile([string]$Path) {
    $exists=Test-Path -LiteralPath $Path
    [byte[]]$bytes=@()
    $bom=$false
    $text=''
    if ($exists) {
        $item=Get-Item -LiteralPath $Path -Force
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            $item.Length -gt 1048576) { throw 'Unsupported .env file type or size.' }
        $bytes=[IO.File]::ReadAllBytes($Path)
        $bom=($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191)
        $utf=New-Object System.Text.UTF8Encoding($false,$true)
        $offset=if ($bom) {3} else {0}
        $text=$utf.GetString($bytes,$offset,$bytes.Length-$offset)
        if ($text.IndexOf([char]0) -ge 0) { throw 'Unsupported .env encoding.' }
    }
    return [pscustomobject]@{Exists=$exists;Bytes=$bytes;Text=$text;Bom=$bom}
}

function Add-NoProxy($List,[string]$Value) {
    if (-not $Value) { return }
    if ($Value -notmatch '^[A-Za-z0-9.,:_/\[\]*% -]+$') { throw 'Complex NO_PROXY syntax; edit manually.' }
    foreach ($part in $Value.Split(',')) {
        $v=$part.Trim()
        if ($v -and -not $List.Contains($v)) { [void]$List.Add($v) }
    }
}

function Build-EnvText([string]$Original,[string]$Proxy,[string]$InheritedNoProxy) {
    # Conservative dotenv editor. Refuse complex/multiline values; never evaluate them.
    $nl=[Environment]::NewLine
    if ($Original.Contains([string][char]10) -and -not $Original.Contains(([string][char]13+[char]10))) {
        $nl=[string][char]10
    }
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $seen=@{}
    $noProxyParts=New-Object 'System.Collections.Generic.List[string]'
    Add-NoProxy $noProxyParts $InheritedNoProxy
    Add-NoProxy $noProxyParts 'localhost,127.0.0.1,::1'
    foreach ($line in [regex]::Split($Original,'\r\n|\n|\r')) {
        if ($line -match '^\s*(?:#.*)?$') { [void]$lines.Add($line);continue }
        if ($line -notmatch '^\s*(?:export[ \t]+)?([A-Za-z_][A-Za-z0-9_]*)[ \t]*=(.*)$') {
            throw 'Complex .env syntax; edit manually.'
        }
        $key=$Matches[1].ToUpperInvariant()
        $value=$Matches[2].Trim()
        if ($value.StartsWith('"') -or $value.StartsWith("'")) {
            $quote=[regex]::Escape([string]$value[0])
            if ($value -notmatch ('^'+$quote+'(?:\\.|[^'+$quote+'\\])*'+$quote+'\s*(?:#.*)?$')) {
                throw 'Multiline or complex quoted .env value; edit manually.'
            }
        } elseif ($value.EndsWith('\')) {
            throw 'Possible multiline .env value; edit manually.'
        }
        if ($key -notin $script:Keys) { [void]$lines.Add($line);continue }
        if ($seen.ContainsKey($key)) { throw 'Duplicate proxy variables; edit manually.' }
        $seen[$key]=$true
        if ($key -eq 'NO_PROXY') {
            if ($value -match '^(["''])([^"'']*)\1\s*(?:#.*)?$') { $value=$Matches[2] }
            else { $value=($value -replace '\s+#.*$','').Trim() }
            Add-NoProxy $noProxyParts $value
        }
    }
    while ($lines.Count -gt 0 -and $lines[$lines.Count-1] -eq '') { $lines.RemoveAt($lines.Count-1) }
    if ($lines.Count -gt 0) { [void]$lines.Add('') }
    foreach ($key in @('HTTP_PROXY','HTTPS_PROXY','ALL_PROXY')) { [void]$lines.Add($key+'='+$Proxy) }
    [void]$lines.Add('NO_PROXY='+($noProxyParts -join ','))
    return (($lines -join $nl)+$nl)
}

function Same-Bytes([byte[]]$A,[byte[]]$B) {
    return ([Convert]::ToBase64String($A) -ceq [Convert]::ToBase64String($B))
}

function Save-Env([string]$Path,$Before,[string]$NewText) {
    $current=Read-EnvFile $Path
    if ($current.Exists -ne $Before.Exists -or -not (Same-Bytes $current.Bytes $Before.Bytes)) {
        throw 'File changed during inspection; no write performed.'
    }
    $utf=New-Object System.Text.UTF8Encoding($false)
    [byte[]]$newBytes=$utf.GetBytes($NewText)
    if ($Before.Bom) { $newBytes=[byte[]](@(239,187,191)+$newBytes) }
    $suffix=(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,8)
    $tmp=$Path+'.tmp-'+$suffix
    $backup=$null
    try {
        [IO.File]::WriteAllBytes($tmp,$newBytes)
        if ($Before.Exists) {
            $backup=$Path+'.bak-'+$suffix
            # Atomic replacement with a same-directory backup on supported Windows filesystems.
            [IO.File]::Replace($tmp,$Path,$backup)
        } else { [IO.File]::Move($tmp,$Path) }
    } finally {
        if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) }
    }
    return [pscustomobject]@{Path=$Path;Backup=$backup;Bytes=$newBytes;BeforeBytes=$Before.Bytes}
}

function Undo-Env($Change) {
    $current=Read-EnvFile $Change.Path
    if (-not $current.Exists -or -not (Same-Bytes $current.Bytes $Change.Bytes)) {
        throw 'File changed after repair; automatic rollback refused.'
    }
    if ($Change.Backup) {
        $original=Read-EnvFile $Change.Backup
        if (-not $original.Exists -or -not (Same-Bytes $original.Bytes $Change.BeforeBytes)) { throw 'Backup missing or changed; rollback refused.' }
        $tmp=$Change.Path+'.restore-'+[Guid]::NewGuid().ToString('N')
        try {
            [IO.File]::WriteAllBytes($tmp,$original.Bytes)
            [IO.File]::Replace($tmp,$Change.Path,[NullString]::Value)
        } finally { if ([IO.File]::Exists($tmp)) {[IO.File]::Delete($tmp)} }
    } else { [IO.File]::Delete($Change.Path) }
}

function Get-BaselineResult($Baseline) {
    if ($Baseline.State -eq 'ok') { return 'baseline_ok' }
    if ($Baseline.State -ne 'failed') { return 'baseline_inconclusive' }
    if (-not $Baseline.OpenAI -or -not $Baseline.Unmanaged) { return 'manual_review' }
    return 'choose_proxy'
}

function Get-ProxyTrial($Baseline,[string]$Endpoint) {
    $trial=[pscustomobject]@{Result='preflight_failed';Preflight=(Test-HttpProxy $Endpoint);Proxied=$null}
    if ($trial.Preflight -notlike 'HTTP *') { return $trial }
    $trial.Proxied=Doctor $Endpoint -ClearProxy
    $test=$trial.Proxied
    if ($test.State -ne 'ok') {
        $trial.Result='proxied_unconfirmed'
    } elseif (-not $Baseline.Config -or -not $test.Config -or $Baseline.Config -ne $test.Config -or
              -not $test.OpenAI -or -not $test.Unmanaged -or -not $test.ProxyPresent) {
        $trial.Result='manual_review'
    } else {
        $trial.Result='proxy_confirmed'
    }
    return $trial
}

function Get-AgentReport([switch]$RunNetwork,[string]$SelectedProxy,[switch]$InvalidArguments) {
    $ProgressPreference='SilentlyContinue'
    $report=[ordered]@{
        schemaVersion=1;result='inventory';cliFound=$null;candidates=@();warnings=@()
        network=[ordered]@{baseline=$null;preflight=$null;proxied=$null}
    }
    if ($InvalidArguments) { $report.result='invalid_request';return $report }
    try {
        $script:Exe=Find-Codex
        $report.cliFound=[bool]$script:Exe
        $discovery=Find-Proxies
        $report.candidates=@(foreach ($item in $discovery.Candidates) {
            [ordered]@{proxy=$item.Proxy;source=$item.Kind}
        })
        $report.warnings=$discovery.Warnings
        if (-not $RunNetwork) { return $report }
        if (-not $script:Exe) { $report.result='cli_missing';return $report }
        $baseline=Doctor
        $report.network.baseline=$baseline.State
        $report.result=Get-BaselineResult $baseline
        if ($report.result -eq 'choose_proxy' -and $SelectedProxy) {
            $trial=Get-ProxyTrial $baseline $SelectedProxy
            $report.network.preflight=$trial.Preflight
            if ($trial.Proxied) { $report.network.proxied=$trial.Proxied.State }
            $report.result=$trial.Result
        }
    } catch {
        # Only the fixed schema goes to stdout, including on a diagnostic error.
        $report.result='error'
    }
    return $report
}

function Network-Flow {
    Say '--- 自动检测代理 / Proxy discovery ---' Cyan
    $discovery=Find-Proxies
    Show-DiscoveryWarnings $discovery
    $candidates=$discovery.Candidates
    if (-not $script:Exe) {
        Show-Candidates $candidates
        Say '未找到 Codex CLI。请更新客户端或按 README 定位 CLI。 / CLI not found.' Yellow
        return
    }
    Say '--- 默认环境 WebSocket 检测 / Baseline Doctor ---' Cyan
    $base=Doctor
    Show-Doctor $base
    $baselineResult=Get-BaselineResult $base
    if ($baselineResult -eq 'baseline_ok') {
        Say '当前 CLI 网络正常，不修改代理。若桌面仍异常，检查客户端配置目录、更新及运行时。' Green
        Say 'CLI network OK; GUI may have a different cause.'
        return
    }
    if ($baselineResult -eq 'baseline_inconclusive') {
        Say '无法确认故障：可能是版本不支持 doctor、未登录或运行时异常。请参考 README。' Yellow
        Say 'Inconclusive baseline; no automatic repair.'
        return
    }
    if ($baselineResult -eq 'manual_review') {
        Say '默认提供方或托管代理状态不明，不覆盖自定义或组织网络策略。' Yellow
        Say 'Custom/managed provider or unknown policy; automatic repair skipped.'
        return
    }
    while ($true) {
        $proxy=Choose-Proxy $candidates
        if (-not $proxy) { return }
        Say ('--- HTTPS 预检与 WebSocket 对照 / Testing selected proxy: '+$proxy+' ---') Cyan
        $trial=Get-ProxyTrial $base $proxy
        Say ('  HTTPS: '+$trial.Preflight)
        if ($trial.Result -eq 'preflight_failed') {
            if ($trial.Preflight -eq 'authentication-required') {
                Say '代理要求认证 (407)。请查看代理客户端的认证设置，本工具不接收密码。 / Proxy authentication required.' Yellow
            } else {
                Say '端口未通过预检（或缺少 curl.exe）。确认 HTTP/Mixed 端口及代理在线。 / Check HTTP/Mixed port and curl.' Yellow
            }
            continue
        }
        $test=$trial.Proxied
        Show-Doctor $test
        if ($trial.Result -eq 'proxied_unconfirmed') {
            Say 'HTTP 可达不代表 WebSocket 可用。尝试其他获授权节点或端口；未修改文件。' Yellow
            Say 'No successful WebSocket handshake; no changes.'
            continue
        }
        if ($trial.Result -eq 'manual_review') {
            Say '配置路径或网络策略不一致；只提供手动说明，不自动修改。 / Config/policy ambiguous.' Yellow
            return
        }
        $homeDir=[IO.Path]::GetDirectoryName($test.Config)
        if (-not (Test-Path -LiteralPath $homeDir -PathType Container)) {
            Say '配置目录不存在；请按 README 手动确认。 / Config directory not found.' Yellow
            return
        }
        $path=Join-Path $homeDir '.env'
        Say '默认失败、显式代理成功。 / Proxy A/B test passed.' Green
        Say ('拟修改 / Target: '+$path)
        Say ('拟使用 / Proxy: '+$proxy)
        Say '仅更新代理变量，保留其他设置及 NO_PROXY 排除项；备份可能含敏感配置，请勿上传。'
        Say 'Back up existing .env; preserve other settings. Keep backups private.'
        Say '请先保存任务并彻底退出桌面客户端；此工具不会结束进程。'
        if ((Read-Host '确认该目录属于需要修复的 Codex，输入 FIX 才修改 / Type FIX to apply') -cne 'FIX') {
            Say '已取消，未修改文件。 / Cancelled; no changes.'
            return
        }
        try {
            $before=Read-EnvFile $path
            $newText=Build-EnvText $before.Text $proxy $env:NO_PROXY
            $change=Save-Env $path $before $newText
        } catch {
            Say ('无法安全编辑 .env，停止修复。 / Safe edit stopped: '+$_.Exception.GetType().Name) Yellow
            Say '检查文件、权限及同目录备份，参阅 README 手动操作。'
            return
        }
        if ($change.Backup) { Say ('备份 / Backup: '+$change.Backup) Green }
        Say '--- 清除子进程临时代理后验证持久配置 / Verify saved config ---' Cyan
        $verify=$null
        try { $verify=Doctor -ClearProxy;Show-Doctor $verify }
        catch { Say '无法完成验证。 / Verification could not finish.' Yellow }
        if ($verify -and $verify.State -eq 'ok' -and $verify.ProxyPresent -and $verify.Config -eq $test.Config -and $verify.OpenAI -and $verify.Unmanaged) {
            Say 'CLI 验证通过。保持代理开启，重启 ChatGPT 后发送一条 Work 测试消息。' Green
            Say 'CLI verified. Restart desktop ChatGPT and test a new Work message.'
            Say '若界面仍失败，需检查桌面实际配置；此结果不是 GUI 已恢复的证明。'
            Say '回滚：关闭客户端，恢复上述备份；若原文件不存在，只移除未被其他程序改动的新 .env。'
            return
        }
        Say '持久配置验证未通过，尝试回滚。 / Verification failed; rolling back.' Yellow
        try {
            Undo-Env $change
            Say '已恢复原状。 / Rolled back.' Green
        } catch {
            Say '自动回滚失败或文件已被改动。请勿覆盖新配置；参考备份手动恢复。' Red
        }
        return
    }
}

function Login-Flow {
    if (-not $script:Exe) { Say '未找到 Codex CLI。 / CLI not found.' Yellow;return }
    Say '用于 persist_failed / os error 1307 等本地凭据保存失败。' Cyan
    Say 'This logs out the selected CLI and may affect other clients sharing credentials.'
    Say '请先保存任务、退出桌面端并保持授权网络在线。不读取 auth.json、不修改 ACL。'
    if ((Read-Host '输入 STATUS 查看登录状态，或回车跳过 / STATUS to check') -ceq 'STATUS') {
        & $script:Exe login status
    }
    if ((Read-Host '确认要退出并重新登录，输入 RELOGIN / Type RELOGIN to proceed') -cne 'RELOGIN') {
        Say '已取消。 / Cancelled.';return
    }
    & $script:Exe logout
    if ($LASTEXITCODE -ne 0) { Say '退出登录失败，停止。 / Logout failed; stopped.' Yellow;return }
    & $script:Exe login
    if ($LASTEXITCODE -ne 0) { Say '登录未成功，请查看提示。 / Login failed.' Yellow;return }
    & $script:Exe login status
    if ($LASTEXITCODE -eq 0) { Say '重新打开桌面端实测。 / Reopen desktop and test.' Green }
    else { Say 'CLI 登录状态未确认。 / Login status not confirmed.' Yellow }
}

function Assert-True([bool]$Condition,[string]$Name) {
    if (-not $Condition) { throw ('Self-test failed: '+$Name) }
    Say ('PASS '+$Name) Green
}

function Test-PureFunctions {
    # No network or real config/credential access. File tests use a temporary directory.
    Assert-True ((Normalize-LocalProxy '10808') -eq 'http://127.0.0.1:10808') 'numeric port'
    Assert-True ((Normalize-LocalProxy 'http://[::1]:7890') -eq 'http://[::1]:7890') 'IPv6 loopback'
    Assert-True (-not (Normalize-LocalProxy 'socks5://127.0.0.1:1080')) 'reject SOCKS'
    Assert-True (-not (Normalize-LocalProxy 'http://example.org:8080')) 'reject remote'
    Assert-True (-not (Normalize-LocalProxy 'http://user:pass@127.0.0.1:8080')) 'reject credentials'
    Assert-True (-not (Normalize-LocalProxy '65536')) 'reject out-of-range'
    $nl=[Environment]::NewLine
    $fixture=@('config.toml             D:\Example\Codex\home\config.toml',
        'managed proxy           not configured','model provider          openai',
        'proxy env vars present HTTP_PROXY, HTTPS_PROXY',
        'handshake result        HTTP 101 Switching Protocols') -join $nl
    $p=Parse-Doctor $fixture
    Assert-True ($p.State -eq 'ok' -and $p.Config -eq 'D:\Example\Codex\home\config.toml' -and $p.OpenAI -and $p.Unmanaged -and $p.ProxyPresent) 'parse successful Doctor'
    Assert-True ((Parse-Doctor 'Responses WebSocket failed').State -eq 'failed') 'parse failure'
    Assert-True ((Parse-Doctor 'HTTP 405').State -eq 'unknown') 'HTTP is not WebSocket'
    $old=@('# preserve','EXAMPLE=value','http_proxy=http://127.0.0.1:9999','NO_PROXY=example.test') -join $nl
    $new=Build-EnvText $old 'http://127.0.0.1:10808' 'other.test'
    Assert-True ($new.Contains('EXAMPLE=value') -and $new.Contains('# preserve') -and -not $new.Contains(':9999')) 'preserve unrelated settings'
    Assert-True ($new.Contains('example.test') -and $new.Contains('other.test') -and $new.Contains('localhost')) 'preserve NO_PROXY'
    Assert-True (([regex]::Matches($new,'(?im)^HTTP_PROXY=')).Count -eq 1) 'one proxy assignment'
    $rejected=$false
    try { [void](Build-EnvText ('HTTP_PROXY=a'+$nl+'http_proxy=b') 'http://127.0.0.1:10808' '') } catch { $rejected=$true }
    Assert-True $rejected 'reject duplicate'
    $rejected=$false
    try { [void](Build-EnvText ('SECRET="line1'+$nl+'line2"') 'http://127.0.0.1:10808' '') } catch { $rejected=$true }
    Assert-True $rejected 'reject multiline'
    $dir=Join-Path ([IO.Path]::GetTempPath()) ('ChatGPT-VPN-Go-test-'+[Guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($dir)
    try {
        $file=Join-Path $dir '.env'
        [IO.File]::WriteAllText($file,$old,(New-Object System.Text.UTF8Encoding($true)))
        $before=Read-EnvFile $file
        $change=Save-Env $file $before $new
        $backup=Read-EnvFile $change.Backup
        Assert-True ($backup.Exists -and (Same-Bytes $before.Bytes $backup.Bytes)) 'backup preserves original bytes'
        $saved=Read-EnvFile $file
        Assert-True ($saved.Bom -and $saved.Text -eq $new) 'write preserves UTF-8 BOM'
        Undo-Env $change
        $restored=Read-EnvFile $file
        Assert-True (Same-Bytes $before.Bytes $restored.Bytes) 'restore exact bytes'
        $newFile=Join-Path $dir 'new.env'
        $change=Save-Env $newFile (Read-EnvFile $newFile) $new
        Assert-True ((Read-EnvFile $newFile).Exists) 'create new .env'
        Undo-Env $change
        Assert-True (-not (Test-Path -LiteralPath $newFile)) 'rollback new .env'
    } finally { Remove-Item -LiteralPath $dir -Recurse -Force }
}

function Main {
    $id=[Security.Principal.WindowsIdentity]::GetCurrent()
    $principal=New-Object Security.Principal.WindowsPrincipal($id)
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Say '请用普通用户身份运行 Start.bat，不要以管理员身份运行。' Yellow
        return
    }
    $script:Exe=Find-Codex
    Say 'ChatGPT_VPN_Go - Windows 自查与引导修复 / Troubleshooter v1.1' Cyan
    Say '非官方工具；仅在获授权网络上使用。 / Community tool; authorized networks only.'
    Say '不上传诊断数据，不修改 Windows 代理或 ACL，不关闭证书验证。'
    if ($script:Exe) { Say '已找到 Codex CLI / Codex CLI found.' Green }
    else { Say '未找到 Codex CLI；仍可查找代理。 / CLI not found.' Yellow }
    if ($env:CODEX_HOME) { Say ('当前 CODEX_HOME: '+$env:CODEX_HOME) }
    else { Say '当前 shell 未设置 CODEX_HOME；以 Doctor 实际路径为准。' }
    while ($true) {
        Write-Host ''
        Say '[1] Work 发送按钮灰色 / WebSocket 自查与引导修复' Cyan
        Say '[2] persist_failed / 1307 登录恢复 / Login recovery' Cyan
        Say '[3] 只查代理候选端口 / Discover local proxy ports' Cyan
        Say '[4] 指定本次 CODEX_HOME（可选，不改系统） / Session-only CODEX_HOME' Cyan
        Say '[0] 退出 / Exit'
        $choice=(Read-Host '选择 / Select').Trim()
        switch ($choice) {
            '1' { Network-Flow }
            '2' { Login-Flow }
            '3' { $d=Find-Proxies;Show-DiscoveryWarnings $d;Show-Candidates $d.Candidates }
            '4' {
                $path=(Read-Host '完整目录路径，留空取消 / Absolute directory').Trim('"').Trim()
                if ($path) {
                    if ($path -match '^[A-Za-z]:\\' -and (Test-Path -LiteralPath $path -PathType Container)) {
                        $env:CODEX_HOME=$path
                        Say '仅本次工具及子进程生效；退出即失效。 / Session-only.' Green
                    } else { Say '目录无效。 / Invalid directory.' Yellow }
                }
            }
            '0' { return }
            default { Say '无效选择 / Invalid selection.' Yellow }
        }
    }
}
if ($AgentReport) {
    $endpoint=Normalize-LocalProxy $Proxy
    $invalid=$SelfTest -or ($PSBoundParameters.ContainsKey('Proxy') -and (-not $Network -or -not $endpoint))
    $report=Get-AgentReport -RunNetwork:$Network -SelectedProxy $endpoint -InvalidArguments:$invalid 3>$null 4>$null 5>$null 6>$null
    ConvertTo-Json -InputObject $report -Depth 5 -Compress
    if ($report.result -eq 'invalid_request') { exit 2 }
    if ($report.result -eq 'error') { exit 1 }
    exit 0
}
if ($Network -or $PSBoundParameters.ContainsKey('Proxy')) {
    Say '请将 -Network 和 -Proxy 用于 -AgentReport。 / These options require -AgentReport.' Yellow
    exit 2
}
try {
    if ($SelfTest) {
        Test-PureFunctions
        & (Join-Path $PSScriptRoot 'tests\Diagnostics.Tests.ps1')
        Say 'All self-tests passed.' Green
    } else { Main }
} catch {
    Say ('诊断停止。 / Stopped: '+$_.Exception.GetType().Name) Red
    if ($SelfTest) { Say $_.Exception.Message Red }
    else { Say '如已写入 .env，请参阅屏幕备份位置和 README；不要分享认证文件。' }
    exit 1
}
