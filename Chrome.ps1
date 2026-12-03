$FvdExtensionId = 'llaficoajjainaijghjlofdfmbjpebpa'
$FvdOrigin = "chrome-extension_${FvdExtensionId}_0.indexeddb"
$FvdStoreNames = @("$FvdOrigin.leveldb", "$FvdOrigin.blob")

function Get-FvdProfile {
    param([string]$UserDataDir)
    $statePath = Join-Path $UserDataDir 'Local State'
    $state = if (Test-Path -LiteralPath $statePath -PathType Leaf) {
        Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    Get-ChildItem -LiteralPath $UserDataDir -Directory | Where-Object {
        $_.Name -match '^(Default|Profile \d+)$' -and
        (Test-Path -LiteralPath (Join-Path $_.FullName "Extensions\$FvdExtensionId"))
    } | ForEach-Object {
        $name = $null
        $lastUsed = $false
        if ($state -and $state.PSObject.Properties['profile']) {
            if ($state.profile.PSObject.Properties['last_used']) { $lastUsed = $state.profile.last_used -eq $_.Name }
            if ($state.profile.PSObject.Properties['info_cache']) {
                $entry = $state.profile.info_cache.PSObject.Properties[$_.Name]
                if ($entry -and $entry.Value.PSObject.Properties['name']) { $name = $entry.Value.name }
            }
        }
        [pscustomobject]@{ Id = $_.Name; Label = $(if ($name) { "$name ($($_.Name))" } else { $_.Name }); LastUsed = $lastUsed }
    }
}

function Get-ChromeExecutable {
    @(
        (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe')
        (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe')
        if (${env:ProgramFiles(x86)}) { Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe' }
    ) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
}

function Get-FvdStoreStamp {
    param([string]$IndexedDB)
    foreach ($storeName in $FvdStoreNames) {
        $location = Join-Path $IndexedDB $storeName
        if (-not (Test-Path -LiteralPath $location -PathType Container)) { continue }
        Get-ChildItem -LiteralPath $location -File -Recurse |
            Where-Object { $_.Name -notin @('LOCK', 'LOG', 'LOG.old') } |
            Sort-Object -Property FullName |
            ForEach-Object { '{0}|{1}|{2}' -f $_.FullName, $_.Length, $_.LastWriteTimeUtc.Ticks }
    }
}

function Copy-FvdStore {
    param([string]$From, [string]$To)
    if (-not (Test-Path -LiteralPath (Join-Path $From $FvdStoreNames[0]) -PathType Container)) {
        throw 'FVD database missing. Open FVD in the selected Chrome profile first.'
    }
    foreach ($storeName in $FvdStoreNames) {
        $source = Join-Path $From $storeName
        if (-not (Test-Path -LiteralPath $source -PathType Container)) { continue }
        $destination = Join-Path $To $storeName
        New-Item -ItemType Directory -Path $destination -Force | Out-Null
        Get-ChildItem -LiteralPath $source |
            Where-Object { $_.Name -notin @('LOCK', 'LOG', 'LOG.old') } |
            Copy-Item -Destination $destination -Recurse
    }
}

function Assert-FvdProfileClosed {
    param([string]$UserDataDir)
    $wanted = [IO.Path]::GetFullPath($UserDataDir).TrimEnd('\')
    $regular = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data')).TrimEnd('\')
    foreach ($process in @(Get-CimInstance -ClassName Win32_Process -Filter "Name = 'chrome.exe'")) {
        if (-not $process.CommandLine) {
            if ($wanted -eq $regular) { throw 'Close Chrome completely (including background Chrome) and retry.' }
            continue
        }
        if ($process.CommandLine -match '(?:^|\s)--type=') { continue }
        $running = if ($process.CommandLine -match '(?:^|\s)"--user-data-dir=([^"]+)"') { $Matches[1] }
        elseif ($process.CommandLine -match '(?:^|\s)--user-data-dir(?:=|\s+)(?:"([^"]+)"|([^\s"]+))') {
            if ($Matches[1]) { $Matches[1] } else { $Matches[2] }
        } else { $regular }
        if ([IO.Path]::GetFullPath($running).TrimEnd('\') -eq $wanted) {
            throw 'Close Chrome completely (including background Chrome) and retry.'
        }
    }
}

function Send-FvdBrowserCommand {
    param([string]$Method, [hashtable]$Parameters = @{}, [string]$SessionId)
    $context.CommandId++
    $command = @{ id = $context.CommandId; method = $Method; params = $Parameters }
    if ($SessionId) { $command.sessionId = $SessionId }
    $bytes = [Text.Encoding]::UTF8.GetBytes(($command | ConvertTo-Json -Compress -Depth 10))
    $buffer = New-Object byte[] 65536
    $timeout = [Threading.CancellationTokenSource]::new(90000)
    try {
        $null = $context.Socket.SendAsync([ArraySegment[byte]]::new($bytes), [Net.WebSockets.WebSocketMessageType]::Text,
            $true, $timeout.Token).GetAwaiter().GetResult()
        do {
            $message = [IO.MemoryStream]::new()
            try {
                do {
                    $frame = $context.Socket.ReceiveAsync([ArraySegment[byte]]::new($buffer),
                        $timeout.Token).GetAwaiter().GetResult()
                    if ($frame.MessageType -eq [Net.WebSockets.WebSocketMessageType]::Close) { throw 'Temporary Chrome closed.' }
                    $message.Write($buffer, 0, $frame.Count)
                } until ($frame.EndOfMessage)
                $reply = [Text.Encoding]::UTF8.GetString($message.GetBuffer(), 0, [int]$message.Length) | ConvertFrom-Json
            } finally { $message.Dispose() }
        } until ($reply.PSObject.Properties['id'] -and $reply.id -eq $context.CommandId)
        if ($reply.PSObject.Properties['error']) { throw "Chrome $Method failed: $($reply.error.message)" }
        $reply.result
    } finally { $timeout.Dispose() }
}

function Invoke-FvdStoreCopy {
    param([string]$UserDataDir, [string]$Profile, [string]$Scratch, [string]$IncomingJson, [string]$SourceStore)
    if ($Profile -notmatch '^(Default|Profile \d+)$') { throw 'Select a Chrome profile.' }
    $profileDir = Join-Path $UserDataDir $Profile
    $indexedDB = if ($SourceStore) { $SourceStore } else { Join-Path $profileDir 'IndexedDB' }
    $chromePath = Get-ChromeExecutable
    if (-not $chromePath) { throw 'Google Chrome was not found.' }
    $manifestPath = Get-ChildItem -LiteralPath (Join-Path $profileDir "Extensions\$FvdExtensionId") -Directory |
        Where-Object { $_.Name -match '^\d+(?:\.\d+)+_\d+$' } |
        Sort-Object -Property @{ Expression = { [version]($_.Name -split '_')[0] } } -Descending |
        Select-Object -First 1 | ForEach-Object { Join-Path $_.FullName 'manifest.json' }
    if (-not $manifestPath) { throw 'FVD Speed Dial is not installed in the selected profile.' }
    $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $manifest.PSObject.Properties['key']) { throw 'This FVD version does not expose an extension key.' }

    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $isolatedData = Join-Path $Scratch "Chrome-$attempt"
        $isolatedStore = Join-Path $isolatedData 'Default\IndexedDB'
        try {
            $before = (Get-FvdStoreStamp $indexedDB) -join "`n"
            Copy-FvdStore $indexedDB $isolatedStore
            $after = (Get-FvdStoreStamp $indexedDB) -join "`n"
            if ($before -cne $after) { throw 'FVD storage changed during the copy.' }
            break
        } catch {
            if ($attempt -eq 3) { throw "Could not copy the FVD database. Close Chrome and retry. $($_.Exception.Message)" }
            Start-Sleep -Milliseconds 250
        }
    }

    $helper = Join-Path $Scratch 'FvdReader'
    New-Item -ItemType Directory -Path $helper | Out-Null
    @{manifest_version = 3; name = 'FVD Local Store'; version = '1.0'; key = $manifest.key; permissions = @('unlimitedStorage')} |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $helper 'manifest.json') -Encoding Ascii
    '<!doctype html><meta charset="utf-8"><title>FVD Local Store</title>' |
        Set-Content -LiteralPath (Join-Path $helper 'store.html') -Encoding Ascii

    $arguments = @('--headless', '--no-first-run', '--no-default-browser-check', '--disable-background-networking',
        '--disable-component-update', '--disable-sync', '--proxy-server=http://127.0.0.1:9',
        '--remote-debugging-address=127.0.0.1', '--remote-debugging-port=0',
        ('--user-data-dir="' + $isolatedData + '"'), 'about:blank')
    $process = Start-Process -FilePath $chromePath -ArgumentList $arguments -WindowStyle Hidden -PassThru
    $context = @{ Socket = $null; CommandId = 0 }
    try {
        $portFile = Join-Path $isolatedData 'DevToolsActivePort'
        $ready = @()
        $deadline = [DateTime]::UtcNow.AddSeconds(20)
        while ($ready.Count -ne 2 -and [DateTime]::UtcNow -lt $deadline) {
            if ($process.HasExited) { throw "Temporary Chrome exited with code $($process.ExitCode)." }
            if (Test-Path -LiteralPath $portFile) {
                $ready = @(Get-Content -LiteralPath $portFile -ErrorAction SilentlyContinue)
            }
            if ($ready.Count -ne 2) { Start-Sleep -Milliseconds 100 }
        }
        if ($ready.Count -ne 2 -or $ready[0] -notmatch '^\d+$' -or $ready[1] -notmatch '^/devtools/browser/[a-f0-9-]+$') {
            throw 'Chrome did not start its local interface.'
        }
        $context.Socket = [Net.WebSockets.ClientWebSocket]::new()
        $context.Socket.Options.Proxy = [Net.WebProxy]::new()
        $timeout = [Threading.CancellationTokenSource]::new(10000)
        try {
            $null = $context.Socket.ConnectAsync([uri]('ws://127.0.0.1:' + $ready[0] + $ready[1]), $timeout.Token).GetAwaiter().GetResult()
        } finally { $timeout.Dispose() }
        $loaded = Send-FvdBrowserCommand 'Extensions.loadUnpacked' @{ path = $helper }
        if ($loaded.id -ne $FvdExtensionId) { throw 'FVD local store extension ID mismatch.' }
        $target = Send-FvdBrowserCommand 'Target.createTarget' @{ url = 'about:blank' }
        $session = Send-FvdBrowserCommand 'Target.attachToTarget' @{ targetId = $target.targetId; flatten = $true }
        $url = "chrome-extension://$FvdExtensionId/store.html"
        $navigation = Send-FvdBrowserCommand 'Page.navigate' @{ url = $url } $session.sessionId
        if ($navigation.PSObject.Properties['errorText']) { throw $navigation.errorText }
        $deadline = [DateTime]::UtcNow.AddSeconds(10)
        do {
            $location = Send-FvdBrowserCommand 'Runtime.evaluate' @{ expression = 'location.href'; returnByValue = $true } $session.sessionId
            $value = $location.result.PSObject.Properties['value']
            if ($value -and $value.Value -eq $url) { break }
            Start-Sleep -Milliseconds 100
        } while ([DateTime]::UtcNow -lt $deadline)
        if (-not $value -or $value.Value -ne $url) { throw 'FVD local store page did not start.' }
        $source = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'fvd-store.js') -Raw -Encoding UTF8
        $argument = 'null'
        if ($IncomingJson) {
            $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($IncomingJson))
            $argument = "JSON.parse(new TextDecoder().decode(Uint8Array.from(atob('$encoded'), c => c.charCodeAt(0))))"
        }
        $result = Send-FvdBrowserCommand 'Runtime.evaluate' @{
            expression = "$source`nsyncFvd($argument)"; awaitPromise = $true; returnByValue = $true
        } $session.sessionId
        if ($result.PSObject.Properties['exceptionDetails']) { throw $result.exceptionDetails.text }
        $output = $result.result.value | ConvertFrom-Json
        # A graceful browser exit flushes a staged write before its database is moved.
        $null = Send-FvdBrowserCommand 'Browser.close'
        if (-not $process.WaitForExit(10000)) { throw 'Temporary Chrome did not finish closing.' }
        [pscustomobject]@{ Data = $output; IndexedDB = $isolatedStore; SourceStamp = $before }
    } finally {
        if ($context.Socket) { $context.Socket.Dispose() }
        if (-not $process.HasExited) {
            Stop-Process -InputObject $process -Force -ErrorAction SilentlyContinue
            $null = $process.WaitForExit(5000)
        }
        $process.Dispose()
    }
}
