# Executed by Troubleshoot.ps1 -SelfTest. All OS, CLI and network data below are fixtures.
function Test-ListenerDiscovery {
    function Get-Process {
        [CmdletBinding()]param()
        [pscustomobject]@{Id=10;ProcessName='FlClashCore'}
        [pscustomobject]@{Id=11;ProcessName='unrelated'}
    }
    function Get-NetTCPConnection {
        [CmdletBinding()]param([string]$State)
        if ($State -ne 'Listen') { throw 'Expected listening sockets only' }
        [pscustomobject]@{OwningProcess=10;LocalAddress='0.0.0.0';LocalPort=7890}
        [pscustomobject]@{OwningProcess=10;LocalAddress='::';LocalPort=23456}
        [pscustomobject]@{OwningProcess=10;LocalAddress='192.0.2.1';LocalPort=1010}
        [pscustomobject]@{OwningProcess=11;LocalAddress='127.0.0.1';LocalPort=2020}
    }
    $candidates=New-Object 'System.Collections.Generic.List[object]'
    Add-Candidate $candidates '127.0.0.1:7890' 'Windows system proxy' 'system'
    Add-ListenerCandidates $candidates
    Assert-True ($candidates.Count -eq 2 -and $candidates[0].Kind -eq 'system') 'deduplicate candidates and keep the system proxy first'
    Assert-True ($candidates[1].Proxy -eq 'http://[::1]:23456' -and $candidates[1].Kind -eq 'listener') 'discover FlClashCore on its actual port'
    Assert-True (-not ($candidates.Proxy -match ':1010$|:2020$')) 'ignore unrelated processes and LAN-only listeners'
}

function Test-AgentDecisions {
    $meta=@('config.toml             D:\PrivateFixture\config.toml',
        'managed proxy           not configured','model provider          openai',
        'proxy env vars present HTTP_PROXY, HTTPS_PROXY') -join [Environment]::NewLine
    $success=$meta+[Environment]::NewLine+'handshake result        HTTP 101 Switching Protocols'
    $failure=$meta+[Environment]::NewLine+'Responses WebSocket failed'
    $endpoint='http://127.0.0.1:23456'
    $f=@{exe='fixture.exe';baseline=$failure;baselineCode=1;proxied=$success;proxiedCode=0
        curlText='200 403';curlCode=0;hasCurl=$true;baselineCalls=0;proxyCalls=0;httpsCalls=0}
    function Find-Codex { return $f.exe }
    function Find-Proxies {
        return [pscustomobject]@{
            Candidates=@([pscustomobject]@{Proxy=$endpoint;Kind='listener';Source='PrivateFixture process'})
            Warnings=@('pac_configured')
        }
    }
    function Test-Path {
        [CmdletBinding()]param([string]$LiteralPath,[string]$PathType)
        if ($LiteralPath -notlike '*\curl.exe') { throw 'Unexpected file access' }
        return $f.hasCurl
    }
    function Invoke-Native([string]$File,[string]$Arguments,[int]$TimeoutMs,[hashtable]$Override=@{},[switch]$ClearProxy) {
        if ($File -like '*\curl.exe') {
            $f.httpsCalls++
            return [pscustomobject]@{State='done';Code=$f.curlCode;Text=$f.curlText}
        }
        if ($Arguments -ne 'doctor --network-only') { throw 'Unexpected CLI command' }
        if ($Override.Count -eq 0) {
            $f.baselineCalls++
            return [pscustomobject]@{State='done';Code=$f.baselineCode;Text=$f.baseline}
        }
        if (-not $ClearProxy -or $Override.HTTPS_PROXY -ne $endpoint) { throw 'Unexpected test proxy' }
        $f.proxyCalls++
        return [pscustomobject]@{State='done';Code=$f.proxiedCode;Text=$f.proxied}
    }

    $r=Get-AgentReport
    Assert-True ($r.result -eq 'inventory' -and $r.schemaVersion -eq 1 -and $f.baselineCalls+$f.httpsCalls+$f.proxyCalls -eq 0) 'inventory makes no network calls'
    Assert-True ($r.candidates.Count -eq 1 -and $r.candidates[0].source -eq 'listener' -and $r.warnings[0] -eq 'pac_configured') 'report returns loopback candidates and discovery warnings'
    $f.exe=$null
    $r=Get-AgentReport -RunNetwork
    Assert-True ($r.result -eq 'cli_missing' -and $r.cliFound -eq $false -and $f.baselineCalls -eq 0) 'missing CLI skips all probes'
    $f.exe='fixture.exe'
    $r=Get-AgentReport -RunNetwork
    Assert-True ($r.result -eq 'choose_proxy' -and $r.network.baseline -eq 'failed' -and $f.httpsCalls -eq 0) 'failed baseline never auto-selects a proxy'
    $f.baseline=$success
    $f.baselineCode=0
    $r=Get-AgentReport -RunNetwork -SelectedProxy $endpoint
    Assert-True ($r.result -eq 'baseline_ok' -and $f.httpsCalls -eq 0) 'working baseline skips the selected proxy'
    $f.baselineCode=1
    $r=Get-AgentReport -RunNetwork -SelectedProxy $endpoint
    Assert-True ($r.result -eq 'baseline_inconclusive' -and $f.httpsCalls -eq 0) 'nonzero Doctor exit cannot confirm success'
    $f.baseline=$failure.Replace('not configured','configured')
    $r=Get-AgentReport -RunNetwork -SelectedProxy $endpoint
    Assert-True ($r.result -eq 'manual_review' -and $f.httpsCalls -eq 0) 'managed baseline stops before any proxy probe'
    $f.baseline=$failure
    $f.curlText='407 000'
    $f.curlCode=56
    $r=Get-AgentReport -RunNetwork -SelectedProxy $endpoint
    Assert-True ($r.result -eq 'preflight_failed' -and $r.network.preflight -eq 'authentication-required' -and $f.proxyCalls -eq 0) '407 CONNECT is recognized even when curl exits nonzero'
    $f.hasCurl=$false
    $r=Get-AgentReport -RunNetwork -SelectedProxy $endpoint
    Assert-True ($r.network.preflight -eq 'curl-unavailable' -and $f.proxyCalls -eq 0) 'missing curl stops before proxied Doctor'
    $f.hasCurl=$true
    $f.curlText='000 200'
    $f.curlCode=0
    $r=Get-AgentReport -RunNetwork -SelectedProxy $endpoint
    Assert-True ($r.network.preflight -eq 'failed' -and $f.proxyCalls -eq 0) 'a response without a CONNECT tunnel cannot pass preflight'
    $f.curlText='200 403'
    $f.proxied=$failure
    $r=Get-AgentReport -RunNetwork -SelectedProxy $endpoint
    Assert-True ($r.result -eq 'proxied_unconfirmed' -and $r.network.preflight -eq 'HTTP 403') 'HTTPS reachability alone cannot confirm WebSocket'
    $f.proxied=$success.Replace('D:\PrivateFixture','D:\OtherFixture')
    $r=Get-AgentReport -RunNetwork -SelectedProxy $endpoint
    Assert-True ($r.result -eq 'manual_review') 'different config paths prevent a repair recommendation'
    $f.proxied=$success.Replace('HTTP_PROXY, HTTPS_PROXY','NO_PROXY')
    $r=Get-AgentReport -RunNetwork -SelectedProxy $endpoint
    Assert-True ($r.result -eq 'manual_review') 'NO_PROXY alone is insufficient proxy evidence'
    $f.proxied=$success
    $r=Get-AgentReport -RunNetwork -SelectedProxy $endpoint
    Assert-True ($r.result -eq 'proxy_confirmed' -and $r.network.proxied -eq 'ok') 'consistent A/B evidence confirms only the tested proxy'
    $json=ConvertTo-Json -InputObject $r -Depth 5 -Compress
    Assert-True ($json -notmatch 'PrivateFixture|fixture\.exe|config\.toml|HTTP_PROXY') 'report omits private paths, process details and raw Doctor output'
    Assert-True ((Parse-Doctor ($success+[Environment]::NewLine+'Responses WebSocket failed')).State -eq 'unknown') 'conflicting WebSocket evidence is inconclusive'
    Assert-True (-not (Parse-Doctor ($success+[Environment]::NewLine+'config.toml   D:\OtherFixture\config.toml')).Config) 'conflicting config paths cannot authorize a write'
}

function Test-InteractiveRepair {
    $dir=Join-Path ([IO.Path]::GetTempPath()) ('ChatGPT-VPN-Go-flow-'+[guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($dir)
    $path=Join-Path $dir '.env'
    $config=Join-Path $dir 'config.toml'
    $endpoint='http://127.0.0.1:23456'
    $responses=New-Object 'System.Collections.Generic.Queue[string]'
    $fixture=@{mode='throw';verifyCalls=0}
    function Find-Proxies {
        [pscustomobject]@{Candidates=@([pscustomobject]@{Proxy=$endpoint;Source='fixture'});Warnings=@()}
    }
    function Test-HttpProxy([string]$Proxy) { return 'HTTP 200' }
    function Read-Host([string]$Prompt) { return $responses.Dequeue() }
    function Doctor([string]$Proxy,[switch]$ClearProxy) {
        $state='failed'
        if ($Proxy) { $state='ok' }
        elseif ($ClearProxy) {
            $fixture.verifyCalls++
            if ($fixture.mode -eq 'other-writer') { [IO.File]::WriteAllText($path,'FIXTURE_EDIT=keep') }
            if ($fixture.mode -ne 'success') { throw 'Fixture verification interruption' }
            $state='ok'
        }
        return [pscustomobject]@{State=$state;Config=$config;OpenAI=$true;Unmanaged=$true;ProxyPresent=($state -eq 'ok')}
    }
    $savedExe=$script:Exe
    $savedBypass=$env:NO_PROXY
    try {
        $script:Exe='fixture.exe'
        $env:NO_PROXY='fixture.test'
        [IO.File]::WriteAllText($path,'EXAMPLE=keep')
        $before=[IO.File]::ReadAllBytes($path)
        $responses.Enqueue('1')
        $responses.Enqueue('cancel')
        Network-Flow 6>$null
        Assert-True ((Same-Bytes $before ([IO.File]::ReadAllBytes($path))) -and [IO.Directory]::GetFiles($dir).Count -eq 1) 'cancelling FIX leaves config and directory untouched'
        foreach ($mode in @('throw','success','other-writer')) {
            $fixture.mode=$mode
            $responses.Enqueue('1')
            $responses.Enqueue('FIX')
            Network-Flow 6>$null
            switch ($mode) {
                'throw' {
                    $backups=[IO.Directory]::GetFiles($dir,'.env.bak-*')
                    Assert-True ((Same-Bytes $before ([IO.File]::ReadAllBytes($path))) -and $backups.Count -eq 1 -and
                        (Same-Bytes $before ([IO.File]::ReadAllBytes($backups[0])))) 'verification exception restores exact original and retains backup'
                }
                'success' {
                    $text=[IO.File]::ReadAllText($path)
                    Assert-True ($text.Contains('HTTP_PROXY='+$endpoint) -and $text.Contains('EXAMPLE=keep') -and $text.Contains('fixture.test')) 'verified menu repair keeps proposed change and pre-existing settings'
                }
                'other-writer' {
                    Assert-True ([IO.File]::ReadAllText($path) -ceq 'FIXTURE_EDIT=keep') 'rollback preserves changes made after repair by another writer'
                }
            }
        }
        Assert-True ($fixture.verifyCalls -eq 3 -and $responses.Count -eq 0) 'only confirmed repairs reach persistent verification'
    } finally {
        $script:Exe=$savedExe
        [Environment]::SetEnvironmentVariable('NO_PROXY',$savedBypass,'Process')
        [IO.File]::Delete($path)
        foreach ($backup in [IO.Directory]::GetFiles($dir,'.env.bak-*')) { [IO.File]::Delete($backup) }
        [IO.Directory]::Delete($dir)
    }
}

Test-ListenerDiscovery
Test-AgentDecisions
Test-InteractiveRepair
