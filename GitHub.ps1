function ConvertTo-FvdRepository {
    param([string]$Repository)
    $invalid = '请输入 GitHub.com 仓库的 owner/repo、HTTPS 或 SSH 地址。'
    if ([string]::IsNullOrWhiteSpace($Repository)) { throw '请先填写 GitHub 私有库地址。' }

    $address = $Repository.Trim()
    $wrappers = @{'"'='"'; "'"="'"; '<'='>'}
    $wrappers[[string][char]0x201C] = [string][char]0x201D
    $wrappers[[string][char]0x2018] = [string][char]0x2019
    if ($address.Length -ge 2 -and $wrappers[[string]$address[0]] -ceq [string]$address[-1]) {
        $address = $address.Substring(1, $address.Length - 2).Trim()
    }
    if ($address -match '[\\\s\p{Cc}]') { throw $invalid }

    # Match approved hosts before extracting a path. Keep all pasted credentials out of the API request.
    $webHost = '(?:www\.)?github\.com'
    $webPrefix = "(?:https://$webHost(?::443)?|http://$webHost(?::80)?|$webHost)"
    $sshPrefix = '(?:git@github\.com:|ssh://git@(?:github\.com(?::22)?|ssh\.github\.com:443)/)'
    $webLink = $address -match "^$webPrefix/(?<path>[^?#]*)(?:[?#].*)?$"
    $path = if ($webLink) { $Matches.path }
    elseif ($address -match "^$sshPrefix(?<path>[^?#]+)$") { $Matches.path }
    else { $address }

    $parts = $path.TrimEnd('/').Split('/')
    if ($parts.Count -lt 2 -or $parts -contains '' -or ($parts -match '^(?:\.|%2e){1,2}$')) { throw $invalid }
    if ($parts.Count -gt 2 -and (-not $webLink -or $parts[2] -notin @(
        'tree','blob','commit','commits','compare','branches','tags','issues','pull','pulls','discussions','releases','actions','wiki','security','settings'
    ))) { throw $invalid }

    $owner = $parts[0]
    $name = $parts[1] -replace '\.git$', ''
    if ($owner -notmatch '^[a-zA-Z0-9][a-zA-Z0-9-]*$' -or $name -notmatch '^[a-zA-Z0-9_.-]+$' -or $name -in @('.', '..')) {
        throw $invalid
    }
    "$owner/$name"
}

function Get-FvdGhExecutable {
    $gh = Get-Command gh.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $gh) { throw 'GitHub CLI (gh.exe) was not found. Install it and run gh auth login.' }
    $gh.Source
}

function Invoke-FvdGh {
    param([string]$Endpoint, [ValidateSet('GET','PUT')][string]$Method = 'GET', [string]$InputFile,
        [int]$TimeoutMilliseconds = 35000)
    if ($Endpoint -notmatch '^[0-9a-zA-Z%._/?=&-]+$') { throw 'Unexpected GitHub API path.' }
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = Get-FvdGhExecutable
    $start.Arguments = "api --hostname github.com --include --method $Method -H Accept:application/vnd.github+json `"$Endpoint`""
    if ($InputFile) { $start.Arguments += " --input `"$InputFile`"" }
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = [Text.Encoding]::UTF8
    $start.StandardErrorEncoding = [Text.Encoding]::UTF8
    $start.EnvironmentVariables['GH_PROMPT_DISABLED'] = '1'
    $start.EnvironmentVariables['NO_COLOR'] = '1'
    $process = [Diagnostics.Process]::Start($start)
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutMilliseconds)) {
            $process.Kill()
            throw 'GitHub request timed out. Check your connection and try again.'
        }
        $response = $stdout.GetAwaiter().GetResult()
        $details = $stderr.GetAwaiter().GetResult().Trim()
        $match = [regex]::Match($response, '(?s)^HTTP/\S+ (?<code>\d{3})[^\n]*\r?\n.*?\r?\n\r?\n(?<body>.*)$')
        if (-not $match.Success) {
            if ($process.ExitCode -eq 4) { return [pscustomobject]@{ Status=401; Text='' } }
            if ($details) { throw "GitHub CLI: $details" }
            throw 'GitHub CLI did not receive an HTTP response. Run gh auth status and check the connection.'
        }
        [pscustomobject]@{ Status = [int]$match.Groups['code'].Value; Text = $match.Groups['body'].Value }
    } finally { $process.Dispose() }
}

function Get-FvdGitHubLogin {
    $response = Invoke-FvdGh 'user' -TimeoutMilliseconds 12000
    if ($response.Status -eq 401) { return $null }
    if ($response.Status -ne 200) { throw "Could not check GitHub login (HTTP $($response.Status))." }

    $account = $response.Text | ConvertFrom-Json
    if (-not $account -or -not $account.PSObject.Properties['login'] -or [string]::IsNullOrWhiteSpace($account.login)) {
        throw 'GitHub did not return an account name.'
    }
    $account.login
}

function Start-FvdGitHubLogin {
    # GitHub CLI shows the device code and runs the browser authorization flow in its console.
    Start-Process -FilePath (Get-FvdGhExecutable) -ArgumentList @('auth','login','--hostname','github.com','--web','--skip-ssh-key') `
        -WindowStyle Normal -PassThru
}

function Get-FvdRepositoryInfo {
    param([string]$Repository)
    $name = ConvertTo-FvdRepository $Repository
    $response = Invoke-FvdGh "repos/$name"
    if ($response.Status -ne 200) { throw "Could not access $name (HTTP $($response.Status)). Check the repository and gh auth status." }
    $repo = $response.Text | ConvertFrom-Json
    if ($repo.private -ne $true) { throw 'Use a private GitHub repository to store dial URLs.' }
    if (-not $repo.default_branch) { throw 'Initialize the private repository with a README first.' }
    [pscustomobject]@{ Name = $name; Branch = $repo.default_branch }
}

function Get-FvdSnapshotPath {
    param([string]$Profile, [switch]$Legacy)
    if ($Profile -cnotmatch '^(Default|Profile [0-9]+)$') { throw 'Select a valid Chrome profile directory.' }
    $file = if ($Legacy) { 'dials.json' } else { "profiles/$Profile.json" }
    "fvd-speed-dial/$file"
}

function Get-FvdRemoteDocument {
    param([string]$Repository, [string]$Profile, [switch]$Legacy)
    $path = Get-FvdSnapshotPath $Profile -Legacy:$Legacy
    $repo = Get-FvdRepositoryInfo $Repository
    $branch = [uri]::EscapeDataString($repo.Branch)
    $encoded = ($path.Split('/') | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
    $response = Invoke-FvdGh "repos/$($repo.Name)/contents/${encoded}?ref=$branch"
    if ($response.Status -eq 404) {
        return [pscustomobject]@{ Repo=$repo; Profile=$Profile; Path=$path; IsLegacy=[bool]$Legacy; Sha=''; Document=$null }
    }
    if ($response.Status -ne 200) { throw "Could not read $path (HTTP $($response.Status))." }
    $file = $response.Text | ConvertFrom-Json
    if ($file.type -ne 'file' -or $file.sha -notmatch '^[0-9a-f]{40,64}$') { throw "Expected $path to be a regular GitHub file." }
    $content = $file
    if ($file.encoding -ne 'base64') {
        $blob = Invoke-FvdGh "repos/$($repo.Name)/git/blobs/$($file.sha)"
        if ($blob.Status -ne 200) { throw "Could not download the snapshot blob (HTTP $($blob.Status))." }
        $content = $blob.Text | ConvertFrom-Json
    }
    if ($content.encoding -ne 'base64') { throw 'Unexpected GitHub snapshot encoding.' }
    $json = [Text.UTF8Encoding]::new($false,$true).GetString([Convert]::FromBase64String($content.content))
    $document = ConvertTo-FvdDocument ($json | ConvertFrom-Json)
    [pscustomobject]@{ Repo=$repo; Profile=$Profile; Path=$path; IsLegacy=[bool]$Legacy; Sha=$file.sha; Document=$document }
}

function Publish-FvdRemoteDocument {
    param([Parameter(Mandatory)]$Remote, [Parameter(Mandatory)]$Document)
    $snapshotPath = Get-FvdSnapshotPath $Remote.Profile
    if ($Remote.IsLegacy -or $Remote.Path -cne $snapshotPath) { throw 'Preview the Chrome profile snapshot before publishing.' }
    $repo = Get-FvdRepositoryInfo $Remote.Repo.Name
    if ($repo.Branch -cne $Remote.Repo.Branch) { throw 'The default branch changed after the preview. Preview the publish again.' }
    $json = (ConvertTo-FvdJson (ConvertTo-FvdDocument $Document)) + "`n"
    $request = @{
        message = "Update FVD Speed Dial snapshot for $($Remote.Profile)"
        content = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
        branch = $repo.Branch
    }
    if ($Remote.Sha) { $request.sha = $Remote.Sha }
    $encoded = ($snapshotPath.Split('/') | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
    Invoke-WithFvdScratch {
        param($scratch)
        $path = Join-Path $scratch 'github-request.json'
        [IO.File]::WriteAllText($path, (ConvertTo-FvdJson $request), [Text.UTF8Encoding]::new($false))
        $result = Invoke-FvdGh "repos/$($repo.Name)/contents/$encoded" 'PUT' $path
        if ($result.Status -in @(409,422)) {
            throw "GitHub rejected the update (HTTP $($result.Status)). Preview again and check for a remote change or a branch rule."
        }
        if ($result.Status -notin @(200,201)) { throw "Could not publish (HTTP $($result.Status)). Check repository Contents write access." }
        $parsed = $result.Text | ConvertFrom-Json
        [pscustomobject]@{ Commit=$parsed.commit.sha; Repo=$repo.Name; Path=$snapshotPath }
    }
}
