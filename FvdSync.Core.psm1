Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Chrome.ps1')

$GroupFields = [ordered]@{ key='text'; name='text'; position='number'; sync='number' }
$DialFields = [ordered]@{ key='text'; group='text'; url='text'; title='text'; auto_title='text'; display_url='text'
    position='number'; thumb_source_type='text'; thumb_url='text'; get_screen_method='text'; screen_delay='number'
    update_interval='text'; previewTitle='text'; preview_style='text' }

function ConvertTo-FvdDocument {
    param([Parameter(Mandatory)]$Document)
    foreach ($name in @('version','groups','dials')) {
        if (-not $Document.PSObject.Properties[$name]) { throw "Invalid FVD snapshot: missing $name." }
    }
    if ($Document.version -ne 1 -or $Document.groups -isnot [array] -or $Document.dials -isnot [array]) {
        throw 'Invalid or unsupported FVD snapshot. Expected schema version 1.'
    }
    $keys = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $groups = @(foreach ($group in $Document.groups) {
        $row = Read-FvdRecord $group $GroupFields
        if (-not $row.key -or -not $row.name -or -not $keys.Add($row.key)) { throw 'Snapshot has a group with missing fields or a duplicate ID.' }
        $row
    })
    $dialKeys = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $dials = @(foreach ($dial in $Document.dials) {
        $row = Read-FvdRecord $dial $DialFields
        if (-not $row.key -or -not $row.url -or -not $keys.Contains($row.group) -or -not $dialKeys.Add($row.key)) {
            throw 'Snapshot has a dial with a missing URL, a duplicate ID, or an invalid group.'
        }
        if ($row.thumb_url -match '^(data|blob|file|filesystem):') { throw 'Snapshot contains a local or embedded thumbnail.' }
        $row
    })
    # Sorting by ordinal key makes snapshots independent of the Windows locale.
    [pscustomobject][ordered]@{ version=1; groups=@(Sort-FvdRecords $groups); dials=@(Sort-FvdRecords $dials) }
}

function Read-FvdRecord {
    param($Record, $Fields)
    if ($null -eq $Record) { throw 'Snapshot contains an empty record.' }
    $result = [ordered]@{}
    foreach ($name in $Fields.Keys) {
        $property = $Record.PSObject.Properties[$name]
        if (-not $property) { throw "Snapshot record is missing $name." }
        $value = $property.Value
        if ($Fields[$name] -eq 'text' -and $value -isnot [string]) { throw "Snapshot field $name must be text." }
        if ($Fields[$name] -eq 'number' -and (($value -isnot [int] -and $value -isnot [long]) -or [Math]::Abs([double]$value) -gt 9007199254740991)) {
            throw "Snapshot field $name must be an integer."
        }
        $result[$name] = $value
    }
    [pscustomobject]$result
}

function Sort-FvdRecords {
    param([array]$Records)
    $byKey = [Collections.Generic.SortedDictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($row in $Records) { $byKey.Add($row.key, $row) }
    foreach ($row in $byKey.Values) { $row }
}

function ConvertTo-FvdJson {
    param([Parameter(Mandatory)]$Document)
    ConvertTo-Json -InputObject $Document -Depth 10 -Compress
}

function Compare-FvdDocument {
    param([Parameter(Mandatory)]$Before, [Parameter(Mandatory)]$After)
    foreach ($kind in @('groups','dials')) {
        $previous = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
        $next = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
        foreach ($row in $Before.$kind) { $previous.Add($row.key, $row) }
        foreach ($row in $After.$kind) { $next.Add($row.key, $row) }
        $groupNames = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
        foreach ($group in $Before.groups) { $groupNames[$group.key] = $group.name }
        foreach ($group in $After.groups) { $groupNames[$group.key] = $group.name }
        foreach ($row in $After.$kind) {
            $change = if (-not $previous.ContainsKey($row.key)) { 'Add' }
            elseif ((ConvertTo-FvdJson $previous[$row.key]) -cne (ConvertTo-FvdJson $row)) { 'Modify' }
            if ($change) {
                $earlier = if ($change -eq 'Modify') { $previous[$row.key] }
                New-FvdChange $kind $row $change $groupNames $earlier
            }
        }
        foreach ($row in $Before.$kind) {
            if (-not $next.ContainsKey($row.key)) { New-FvdChange $kind $row 'Delete' $groupNames }
        }
    }
}

function New-FvdChange {
    param($Kind, $Row, $Change, $GroupNames, $Earlier)
    $fields = @(if ($Earlier) {
        foreach ($property in $Row.PSObject.Properties) {
            if ($property.Value -cne $Earlier.PSObject.Properties[$property.Name].Value) { $property.Name }
        }
    })
    if ($Kind -eq 'groups') {
        [pscustomobject]@{ Change=$Change; Kind=$Kind; Name=$Row.name; Group=''; Url=''; Fields=$fields }
    } else {
        $title = if ($Row.title) { $Row.title } elseif ($Row.auto_title) { $Row.auto_title } else { $Row.url }
        [pscustomobject]@{ Change=$Change; Kind=$Kind; Name=$title; Group=$GroupNames[$Row.group]; Url=$Row.url; Fields=$fields }
    }
}

function Invoke-WithFvdScratch {
    param([scriptblock]$Operation)
    $scratchParent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
    $scratch = [IO.Path]::GetFullPath((Join-Path $scratchParent ('fvd-sync-' + [guid]::NewGuid().ToString('N'))))
    New-Item -ItemType Directory -Path $scratch | Out-Null
    try { & $Operation $scratch }
    finally {
        if ([IO.Path]::GetDirectoryName($scratch) -eq $scratchParent -and (Test-Path -LiteralPath $scratch -PathType Container)) {
            for ($attempt=1; $attempt -le 3; $attempt++) {
                try { Remove-Item -LiteralPath $scratch -Force -Recurse; break }
                catch { if ($attempt -eq 3) { Write-Warning "Temporary database remains at $scratch" } else { Start-Sleep -Milliseconds 250 } }
            }
        }
    }
}

function Get-FvdLocalDocument {
    param([string]$UserDataDir, [string]$Profile)
    if ($Profile -notmatch '^(Default|Profile \d+)$') { throw 'Select a Chrome profile.' }
    if (Test-Path -LiteralPath (Join-Path $UserDataDir "$Profile\FvdSpeedDialSync\pending\swap.json") -PathType Leaf) {
        throw 'A local FVD update was interrupted. Close Chrome and choose Recovery before reading this profile.'
    }
    Read-FvdStoreDocument $UserDataDir $Profile
}

function Read-FvdStoreDocument {
    param([string]$UserDataDir, [string]$Profile, [string]$SourceStore)
    Invoke-WithFvdScratch {
        param($scratch)
        $copy = Invoke-FvdStoreCopy $UserDataDir $Profile $scratch -SourceStore $SourceStore
        [pscustomobject]@{ Document=(ConvertTo-FvdDocument $copy.Data.document); Omitted=$copy.Data.omitted; SourceStamp=$copy.SourceStamp }
    }
}

function Get-FvdBackups {
    param([string]$UserDataDir, [string]$Profile)
    if ($Profile -notmatch '^(Default|Profile \d+)$') { throw 'Select a Chrome profile.' }
    $root = Join-Path (Join-Path $UserDataDir $Profile) 'FvdSpeedDialSync'
    if (Test-Path -LiteralPath $root -PathType Container) {
        Get-ChildItem -LiteralPath $root -Directory -Filter 'backup-*' |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "before\$($FvdStoreNames[0])") -PathType Container } |
            Sort-Object Name -Descending
    }
}

function Get-FvdBackupStorePath {
    param([string]$ProfileRoot, [string]$BackupName)
    if ($BackupName -notmatch '^backup-\d{8}-\d{9}-[a-f0-9]{8}$') { throw 'Invalid local backup name.' }
    $path = Join-Path $ProfileRoot "FvdSpeedDialSync\$BackupName\before"
    if (-not (Test-Path -LiteralPath (Join-Path $path $FvdStoreNames[0]) -PathType Container)) {
        throw 'The selected FVD backup could not be found.'
    }
    $path
}

function Get-FvdBackupDocument {
    param([string]$UserDataDir, [string]$Profile, [string]$BackupName)
    if ($Profile -notmatch '^(Default|Profile \d+)$') { throw 'Select a Chrome profile.' }
    $source = Get-FvdBackupStorePath (Join-Path $UserDataDir $Profile) $BackupName
    Read-FvdStoreDocument $UserDataDir $Profile $source
}

function Move-FvdStoreDirectory {
    param([string]$From, [string]$To, [string]$ProfileRoot)
    $prefix = [IO.Path]::GetFullPath($ProfileRoot).TrimEnd('\') + '\'
    foreach ($path in @($From,$To)) {
        if (-not [IO.Path]::GetFullPath($path).StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
            throw 'FVD database path lies outside the selected profile.'
        }
        $entry = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
        if ($entry -and ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Unexpected link in FVD database: $path" }
    }
    [IO.Directory]::Move($From, $To)
}

function Repair-FvdPendingSwap {
    param([string]$ProfileRoot)
    $folder = Join-Path $ProfileRoot 'FvdSpeedDialSync'
    $pending = Join-Path $folder 'pending'
    if (-not (Test-Path -LiteralPath $pending -PathType Container)) { return }
    $journalPath = Join-Path $pending 'swap.json'
    if (Test-Path -LiteralPath $journalPath -PathType Leaf) {
        $journal = Get-Content -LiteralPath $journalPath -Raw | ConvertFrom-Json
        foreach ($name in $FvdStoreNames) {
            $original = Join-Path $pending "before\$name"
            $live = Join-Path $ProfileRoot "IndexedDB\$name"
            $saved = Test-Path -LiteralPath $original -PathType Container
            if ($saved -or $name -notin $journal.original) {
                if (Test-Path -LiteralPath $live -PathType Container) {
                    $aside = Join-Path $pending ('replaced-' + [guid]::NewGuid().ToString('N'))
                    Move-FvdStoreDirectory $live $aside $ProfileRoot
                }
                if ($saved) { Move-FvdStoreDirectory $original $live $ProfileRoot }
            }
        }
    }
    $name = 'interrupted-' + [guid]::NewGuid().ToString('N')
    Move-FvdStoreDirectory $pending (Join-Path $folder $name) $ProfileRoot
}

function Invoke-FvdSwap {
    param([string]$UserDataDir, [string]$ProfileRoot, [string]$StagedStore, [string]$ExpectedStamp, [string]$ExpectedSourceStamp)
    $indexedDB = Join-Path $ProfileRoot 'IndexedDB'
    $folder = Join-Path $ProfileRoot 'FvdSpeedDialSync'
    $pending = Join-Path $folder 'pending'
    $originals = Join-Path $pending 'before'
    $next = Join-Path $pending 'next'
    New-Item -ItemType Directory -Path $originals -Force | Out-Null
    try {
        Copy-FvdStore $StagedStore $next
        if ($ExpectedSourceStamp -and ((Get-FvdStoreStamp $StagedStore) -join "`n") -cne $ExpectedSourceStamp) {
            throw 'The selected backup changed after the preview. Preview the restore again.'
        }
        Assert-FvdProfileClosed $UserDataDir
        if (((Get-FvdStoreStamp $indexedDB) -join "`n") -cne $ExpectedStamp) { throw 'FVD changed after the preview. Preview the operation again.' }
        $names = @($FvdStoreNames | Where-Object { Test-Path -LiteralPath (Join-Path $indexedDB $_) -PathType Container })
        $journalPath = Join-Path $pending 'swap.json'
        [IO.File]::WriteAllText(($journalPath + '.tmp'), (ConvertTo-FvdJson @{original=$names}))
        [IO.File]::Move(($journalPath + '.tmp'), $journalPath)
        foreach ($name in $names) {
            Move-FvdStoreDirectory (Join-Path $indexedDB $name) (Join-Path $originals $name) $ProfileRoot
        }
        foreach ($name in $FvdStoreNames) {
            $path = Join-Path $next $name
            if (Test-Path -LiteralPath $path -PathType Container) {
                Move-FvdStoreDirectory $path (Join-Path $indexedDB $name) $ProfileRoot
            }
        }
        $backup = Join-Path $folder ('backup-' + (Get-Date -Format 'yyyyMMdd-HHmmssfff') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8))
        Move-FvdStoreDirectory $pending $backup $ProfileRoot
        $backup
    } catch {
        $failure = $_
        try { Repair-FvdPendingSwap $ProfileRoot }
        catch { throw "Local update was interrupted. Close Chrome and choose Recovery before opening FVD. Backup journal: $pending" }
        throw $failure
    }
}

function Invoke-FvdProfileWrite {
    param([string]$UserDataDir, [string]$Profile, [scriptblock]$Action)
    if ($Profile -notmatch '^(Default|Profile \d+)$') { throw 'Select a Chrome profile.' }
    $root = [IO.Path]::GetFullPath((Join-Path $UserDataDir $Profile))
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try { $identity = [Convert]::ToBase64String($algorithm.ComputeHash([Text.Encoding]::UTF8.GetBytes($root.ToUpperInvariant()))).Replace('/','_').Replace('+','-') }
    finally { $algorithm.Dispose() }
    $mutex = [Threading.Mutex]::new($false, ('Local\FvdSpeedDialSync-' + $identity))
    $owned = $false
    try {
        try { $owned = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owned = $true }
        if (-not $owned) { throw 'Another window is updating this profile.' }
        Assert-FvdProfileClosed $UserDataDir
        Repair-FvdPendingSwap $root
        & $Action $root
    } finally {
        if ($owned) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Apply-FvdLocalDocument {
    param([string]$UserDataDir, [string]$Profile, $Document, $ExpectedLocal)
    $incoming = ConvertTo-FvdJson (ConvertTo-FvdDocument $Document)
    Invoke-FvdProfileWrite $UserDataDir $Profile {
        param($targetProfileRoot)
        Invoke-WithFvdScratch {
            param($scratch)
            $staged = Invoke-FvdStoreCopy $UserDataDir $Profile $scratch $incoming
            $before = ConvertTo-FvdJson (ConvertTo-FvdDocument $staged.Data.before.document)
            if ($before -cne (ConvertTo-FvdJson $ExpectedLocal)) { throw 'FVD changed after the preview. Preview the pull again.' }
            if ((ConvertTo-FvdJson (ConvertTo-FvdDocument $staged.Data.document)) -cne $incoming) {
                throw 'Staged FVD data did not match the remote snapshot.'
            }
            Invoke-FvdSwap $UserDataDir $targetProfileRoot $staged.IndexedDB $staged.SourceStamp
        }
    }
}

function Restore-FvdLocalBackup {
    param([string]$UserDataDir, [string]$Profile, [string]$BackupName, $ExpectedLocal, [string]$ExpectedBackupStamp)
    Invoke-FvdProfileWrite $UserDataDir $Profile {
        param($root)
        $backupStore = Get-FvdBackupStorePath $root $BackupName
        $backupStamp = (Get-FvdStoreStamp $backupStore) -join "`n"
        if ($ExpectedBackupStamp -and $backupStamp -cne $ExpectedBackupStamp) {
            throw 'The selected backup changed after the preview. Preview the restore again.'
        }
        $stamp = if ($ExpectedLocal) {
            $current = Get-FvdLocalDocument $UserDataDir $Profile
            if ((ConvertTo-FvdJson $current.Document) -cne (ConvertTo-FvdJson $ExpectedLocal)) {
                throw 'FVD changed after the preview. Preview the restore again.'
            }
            $current.SourceStamp
        } else {
            (Get-FvdStoreStamp (Join-Path $root 'IndexedDB')) -join "`n"
        }
        Invoke-FvdSwap $UserDataDir $root $backupStore $stamp -ExpectedSourceStamp $backupStamp
    }
}

function Repair-FvdLocalProfile {
    param([string]$UserDataDir, [string]$Profile)
    Invoke-FvdProfileWrite $UserDataDir $Profile {}
}

. (Join-Path $PSScriptRoot 'GitHub.ps1')
Export-ModuleMember -Function Get-FvdProfile, Get-FvdLocalDocument, Compare-FvdDocument, Apply-FvdLocalDocument, Get-FvdBackups,
    Get-FvdBackupDocument, Restore-FvdLocalBackup, Repair-FvdLocalProfile, Get-FvdRemoteDocument, Publish-FvdRemoteDocument, ConvertTo-FvdRepository,
    Get-FvdGitHubLogin, Start-FvdGitHubLogin
