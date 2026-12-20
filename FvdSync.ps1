[CmdletBinding()]
param([string]$UserDataDir = (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data'))

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
if (-not ('FvdSync.MonitorDpiForm' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot 'MonitorDpiForm.cs') -ReferencedAssemblies System.Windows.Forms.dll,System.Drawing.dll
}
# Set the STA thread's DPI context before WinForms creates any window handles.
$previousDpiContext = [FvdSync.MonitorDpiForm]::SetThreadDpiAwarenessContext([IntPtr]::new(-4)) # Per-monitor v2
[Windows.Forms.Application]::EnableVisualStyles()
Import-Module (Join-Path $PSScriptRoot 'FvdSync.Core.psm1') -Force -DisableNameChecking

$settingsDirectory = Join-Path $env:LOCALAPPDATA 'FvdSpeedDialSync'
$settingsPath = Join-Path $settingsDirectory 'settings.json'
$profileAliasesDirectory = Join-Path $settingsDirectory 'profile-aliases'
$settings = if (Test-Path -LiteralPath $settingsPath -PathType Leaf) {
    try { Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
}

$form = [FvdSync.MonitorDpiForm]::new()
$form.SuspendLayout()
$form.Text = 'FVD Speed Dial 同步器'
$form.ClientSize = [Drawing.Size]::new(860, 552)
$form.MinimumSize = [Drawing.Size]::new(740, 460)
$form.StartPosition = 'CenterScreen'

$useColors = -not [Windows.Forms.SystemInformation]::HighContrast
$surface = [Drawing.Color]::FromArgb(243, 246, 250)
$ink = [Drawing.Color]::FromArgb(18, 26, 41)
$muted = [Drawing.Color]::FromArgb(56, 71, 90)
$outline = [Drawing.Color]::FromArgb(105, 121, 141)
$accent = [Drawing.Color]::FromArgb(25, 82, 159)
$buttonHover = [Drawing.Color]::FromArgb(230, 239, 252)
$disabledFill = [Drawing.Color]::FromArgb(231, 237, 245)
if ($useColors) { $form.BackColor = $surface }

$layout = [Windows.Forms.TableLayoutPanel]::new()
$layout.Dock = 'Fill'
$layout.Padding = [Windows.Forms.Padding]::new(20, 16, 20, 12)
$layout.ColumnCount = 1
$layout.RowCount = 5
$null = $layout.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent', 100))
foreach ($height in @(112,48,24)) { $null = $layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute', $height)) }
$null = $layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent', 100))
$null = $layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute', 34))
$form.Controls.Add($layout)

$configuration = [Windows.Forms.TableLayoutPanel]::new()
$configuration.Dock = 'Fill'
$configuration.Margin = [Windows.Forms.Padding]::Empty
$configuration.Padding = [Windows.Forms.Padding]::new(16,12,16,12)
$configuration.ColumnCount = 3
$configuration.RowCount = 3
$null = $configuration.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent', 58))
$null = $configuration.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute', 24))
$null = $configuration.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent', 42))
foreach ($height in @(22,31)) { $null = $configuration.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute', $height)) }
$null = $configuration.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent', 100))
if ($useColors) { $configuration.BackColor = [Drawing.Color]::White }
$layout.Controls.Add($configuration, 0, 0)

function Add-FieldLabel {
    param([string]$Text, [int]$Column)
    $label = [Windows.Forms.Label]::new()
    $label.Text = $Text
    $label.Dock = 'Fill'
    $label.Margin = [Windows.Forms.Padding]::Empty
    $label.TextAlign = 'MiddleLeft'
    if ($useColors) { $label.ForeColor = $ink }
    $configuration.Controls.Add($label, $Column, 0)
}

function Add-SyncInput {
    param([Windows.Forms.Control]$InputControl, [int]$Column, [int]$TabIndex)
    $frame = [Windows.Forms.Panel]::new()
    $frame.Dock = 'Fill'
    $frame.TabIndex = $TabIndex
    $frame.Margin = [Windows.Forms.Padding]::new(0,1,0,4)
    $body = $InputControl
    if ($useColors -and $InputControl -is [Windows.Forms.ComboBox]) {
        # Clip the native outline while keeping the native arrow and drop-down list.
        $body = [Windows.Forms.Panel]::new()
        $body.Controls.Add($InputControl)
    }
    $frame.Tag = $InputControl
    $frame.Controls.Add($body)
    $frame.Add_Layout({
        param($sender, $layoutEvent)
        if (-not $sender.Controls.Count) { return }
        # Center the native field using its measured height at the current DPI.
        $field = $sender.Tag
        $body = $sender.Controls[0]
        $width = [Math]::Max(0, $sender.ClientSize.Width - $sender.Padding.Horizontal)
        $crop = if ($body -eq $field) { 0 } else { [int][Math]::Min(2, [Math]::Round($form.MonitorDpi / 96)) }
        $height = $field.Height - 2 * $crop
        $top = [Math]::Max(0, [int][Math]::Floor(($sender.ClientSize.Height - $height) / 2))
        $body.SetBounds($sender.Padding.Left, $top, $width, $height)
        if ($crop) { $field.SetBounds(-$crop, -$crop, $width + 2 * $crop, $field.Height, 'Location,Width') }
    })

    if ($useColors) {
        $frame.Padding = [Windows.Forms.Padding]::new(7,0,7,0)
        $frame.BackColor = [Drawing.Color]::White
        $InputControl.BackColor = [Drawing.Color]::White
        $InputControl.ForeColor = $ink
        if ($InputControl -is [Windows.Forms.TextBox]) { $InputControl.BorderStyle = 'None' }

        $frame.Add_Paint({
            param($sender, $paint)
            $color = if ($sender.ContainsFocus) { $accent } else { $outline }
            $pen = [Drawing.Pen]::new($color, [float]($form.MonitorDpi / 96))
            try {
                $pen.Alignment = 'Inset'
                $paint.Graphics.DrawRectangle($pen, 0, 0, $sender.ClientSize.Width - 1, $sender.ClientSize.Height - 1)
            } finally { $pen.Dispose() }
        })
        $frame.Add_Enter({ param($sender, $eventArgs) $sender.Invalidate() })
        $frame.Add_Leave({ param($sender, $eventArgs) $sender.Invalidate() })
        $frame.Add_Click({ param($sender, $eventArgs) [void]$sender.Tag.Focus() })
    }
    $configuration.Controls.Add($frame, $Column, 1)
}

Add-FieldLabel 'GitHub 私有库' 0
$repository = [Windows.Forms.TextBox]::new()
$repository.AccessibleName = 'GitHub 私有库'
Add-SyncInput $repository 0 0
if ($settings -and $settings.PSObject.Properties['Repository']) { $repository.Text = $settings.Repository }

Add-FieldLabel 'Chrome 配置' 2
$profile = [Windows.Forms.ComboBox]::new()
$profile.DropDownStyle = 'DropDownList'
$profile.AccessibleName = 'Chrome 配置'
$profile.DisplayMember = 'Label'
Add-SyncInput $profile 2 1

function New-ButtonGroup {
    $group = [Windows.Forms.FlowLayoutPanel]::new()
    $group.Dock = 'Fill'
    $group.Margin = [Windows.Forms.Padding]::Empty
    $group.WrapContents = $false
    $group
}

function New-SyncButton {
    param([string]$Text, [int]$Width)
    $button = [Windows.Forms.Button]::new()
    $button.Text = $Text
    $button.Size = [Drawing.Size]::new($Width, 29)
    $button.Margin = [Windows.Forms.Padding]::new(0,0,8,0)
    if ($useColors) {
        $button.FlatStyle = 'Flat'
        $button.UseVisualStyleBackColor = $false
        $button.BackColor = [Drawing.Color]::White
        $button.ForeColor = $ink
        $button.FlatAppearance.BorderColor = $outline
        $button.FlatAppearance.MouseOverBackColor = $buttonHover
    }
    $button
}

$githubActions = New-ButtonGroup
$githubActions.TabIndex = 2
$checkGitHub = New-SyncButton '检查登录' 88
$loginGitHub = New-SyncButton '登录 GitHub' 108
$githubActions.Controls.AddRange([Windows.Forms.Control[]]@($checkGitHub,$loginGitHub))
$configuration.Controls.Add($githubActions, 0, 2)

$chromeActions = New-ButtonGroup
$chromeActions.TabIndex = 3
$refresh = New-SyncButton '刷新配置' 88
$renameProfile = New-SyncButton '显示名称' 96
$chromeActions.Controls.AddRange([Windows.Forms.Control[]]@($refresh,$renameProfile))
$configuration.Controls.Add($chromeActions, 2, 2)

$actionBar = [Windows.Forms.TableLayoutPanel]::new()
$actionBar.Dock = 'Fill'
$actionBar.Margin = [Windows.Forms.Padding]::new(0,9,0,8)
$actionBar.ColumnCount = 2
$actionBar.RowCount = 1
$null = $actionBar.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent', 100))
$null = $actionBar.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute', 122))
$null = $actionBar.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent', 100))
$layout.Controls.Add($actionBar, 0, 1)

$syncActions = New-ButtonGroup
$publish = New-SyncButton '拨号推送' 96
$pull = New-SyncButton '拨号拉取' 96
$apply = New-SyncButton '确定' 98
$cancelPreview = New-SyncButton '取消' 98
$apply.Enabled = $false
$cancelPreview.Visible = $false
$syncActions.Controls.AddRange([Windows.Forms.Control[]]@($publish,$pull,$apply,$cancelPreview))
$actionBar.Controls.Add($syncActions, 0, 0)

$restore = New-SyncButton '恢复本机备份' 122
$restore.Dock = 'Top'
$restore.Margin = [Windows.Forms.Padding]::Empty
$actionBar.Controls.Add($restore, 1, 0)

function Update-ApplyAppearance {
    $apply.BackColor = if ($apply.Enabled) { $accent } else { $disabledFill }
    $apply.ForeColor = if ($apply.Enabled) { [Drawing.Color]::White } else { $muted }
    $apply.FlatAppearance.BorderColor = if ($apply.Enabled) { $accent } else { $outline }
    $apply.FlatAppearance.MouseOverBackColor = if ($apply.Enabled) { [Drawing.Color]::FromArgb(17,62,127) } else { $disabledFill }
}

if ($useColors) {
    $apply.Add_EnabledChanged({ Update-ApplyAppearance })
    Update-ApplyAppearance
}

$previewTitle = [Windows.Forms.Label]::new()
$previewTitle.Text = '差异预览'
$previewTitle.Dock = 'Fill'
$previewTitle.Margin = [Windows.Forms.Padding]::Empty
$previewTitle.TextAlign = 'MiddleLeft'
if ($useColors) { $previewTitle.ForeColor = $ink }
$layout.Controls.Add($previewTitle, 0, 2)

$mainButtons = @($checkGitHub,$loginGitHub,$refresh,$renameProfile,$publish,$pull,$apply,$cancelPreview,$restore)
$headingLabels = @($configuration.GetControlFromPosition(0,0),$configuration.GetControlFromPosition(2,0),$previewTitle)
$script:emphasisFont = $null
function Update-ControlEmphasis {
    $previous = $script:emphasisFont
    $script:emphasisFont = [Drawing.Font]::new($form.Font, [Drawing.FontStyle]::Bold)
    foreach ($control in ($mainButtons + $headingLabels)) { $control.Font = $script:emphasisFont }
    if ($useColors) {
        $thickness = [int][Math]::Round($form.MonitorDpi / 96)
        foreach ($button in $mainButtons) { $button.FlatAppearance.BorderSize = $thickness }
    }
    if ($previous) { $previous.Dispose() }
}
Update-ControlEmphasis
$form.Add_MonitorDpiChanged({
    Update-ControlEmphasis
    $configuration.GetControlFromPosition(0,1).PerformLayout()
    $configuration.GetControlFromPosition(2,1).PerformLayout()
})

$script:pendingAction = $null
$script:githubLoginProcess = $null
$githubLoginTimer = [Windows.Forms.Timer]::new()
$githubLoginTimer.Interval = 400

$grid = [Windows.Forms.DataGridView]::new()
$grid.AccessibleName = '差异预览'
$grid.Dock = 'Fill'
$grid.Margin = [Windows.Forms.Padding]::Empty
$grid.ReadOnly = $true
$grid.MultiSelect = $false
$grid.SelectionMode = 'FullRowSelect'
$grid.AllowUserToAddRows = $false
$grid.AllowUserToDeleteRows = $false
$grid.RowHeadersVisible = $false
$grid.BackgroundColor = [Drawing.SystemColors]::Window
$grid.AutoSizeColumnsMode = 'Fill'
$grid.ColumnHeadersHeightSizeMode = 'AutoSize'
$grid.DefaultCellStyle.SelectionBackColor = [Drawing.SystemColors]::Highlight
foreach ($column in @(@('Change','变化',56), @('Kind','类型',52), @('Name','名称',170), @('Group','分组',105), @('URL','网址',235), @('Fields','修改项',125))) {
    $index = $grid.Columns.Add([string]$column[0], [string]$column[1])
    $grid.Columns[$index].FillWeight = [float]$column[2] / 7
}
$layout.Controls.Add($grid, 0, 3)
function Resize-PreviewRows {
    $height = [int][Math]::Round(24 * $form.MonitorDpi / 96)
    $grid.RowTemplate.Height = $height
    foreach ($row in $grid.Rows) { $row.Height = $height }
}
Resize-PreviewRows
$form.Add_MonitorDpiChanged({ Resize-PreviewRows })

$status = [Windows.Forms.Label]::new()
$status.Dock = 'Fill'
$status.Margin = [Windows.Forms.Padding]::Empty
$status.TextAlign = 'MiddleLeft'
$status.Text = '填写 owner/repo、HTTPS 或 SSH 仓库地址。'
if ($useColors) { $status.ForeColor = $muted }
$layout.Controls.Add($status, 0, 4)

function Set-SyncStatus {
    param([string]$Text)
    $status.Text = $Text
    $status.Refresh()
}

function Get-SelectedProfile {
    if (-not $profile.SelectedItem) { throw '找不到已安装 FVD Speed Dial 的 Chrome 配置。' }
    $profile.SelectedItem.Id
}

function Get-ProfileAliasFile {
    param([string]$ProfileId)
    if ($ProfileId -cnotmatch '^(Default|Profile [0-9]+)$') { throw '请选择有效的 Chrome 配置。' }
    Join-Path $profileAliasesDirectory "$ProfileId.txt"
}

function Get-ProfileAlias {
    param([string]$ProfileId)
    $path = Get-ProfileAliasFile $ProfileId
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8).Trim()
    }
}

function Save-ProfileAlias {
    param([string]$ProfileId, [string]$DisplayName)
    $path = Get-ProfileAliasFile $ProfileId
    if (-not $DisplayName) {
        if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path }
        return
    }

    New-Item -ItemType Directory -Path $profileAliasesDirectory -Force | Out-Null
    $temporary = Join-Path $profileAliasesDirectory ([guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllText($temporary, $DisplayName, [Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($path)) { [IO.File]::Replace($temporary, $path, [NullString]::Value) }
        else { [IO.File]::Move($temporary, $path) }
    } finally {
        if (Test-Path -LiteralPath $temporary -PathType Leaf) { Remove-Item -LiteralPath $temporary }
    }
}

function Update-ProfileList {
    $previous = if ($profile.SelectedItem) { $profile.SelectedItem.Id }
    elseif ($settings -and $settings.PSObject.Properties['Profile']) { $settings.Profile }
    $profiles = @(Get-FvdProfile $UserDataDir)
    $profile.Items.Clear()
    foreach ($item in $profiles) {
        $alias = Get-ProfileAlias $item.Id
        if ($alias) { $item.Label = "$alias ($($item.Id))" }
        $null = $profile.Items.Add($item)
    }
    $choice = $profiles | Where-Object Id -eq $previous | Select-Object -First 1
    if (-not $choice) { $choice = $profiles | Where-Object LastUsed | Select-Object -First 1 }
    if ($choice) { $profile.SelectedItem = $choice }
    elseif ($profile.Items.Count) { $profile.SelectedIndex = 0 }
    $renameProfile.Enabled = [bool]$profile.SelectedItem
    if (-not $profiles.Count) { Set-SyncStatus '未找到安装 FVD Speed Dial 的 Chrome 配置。' }
}

function Save-SyncSettings {
    param([string]$Repo, [string]$SelectedProfile)
    New-Item -ItemType Directory -Path $settingsDirectory -Force | Out-Null
    $text = @{Repository="https://github.com/$Repo"; Profile=$SelectedProfile} | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($settingsPath, $text, [Text.UTF8Encoding]::new($false))
}

function Get-SelectedRepository {
    $repo = ConvertTo-FvdRepository $repository.Text
    $address = "https://github.com/$repo"
    if ($repository.Text -cne $address) { $repository.Text = $address }
    $repo
}

function Normalize-RepositoryField {
    if ([string]::IsNullOrWhiteSpace($repository.Text)) { return }
    try { $null = Get-SelectedRepository }
    catch { Set-SyncStatus $_.Exception.Message }
}

function Show-SyncChanges {
    param([array]$Changes, [string]$Direction, [int]$Omitted, [switch]$DialCounts)
    $grid.Rows.Clear()
    $verbs = @{Add='新增'; Modify='修改'; Delete='删除'}
    $counts = @{Add=0; Modify=0; Delete=0}
    $labels = @{name='名称'; position='顺序'; sync='分组同步标记'; group='所属分组'; url='网址'; title='标题'
        auto_title='自动标题'; display_url='显示网址'; thumb_source_type='缩略图类型'; thumb_url='缩略图地址'
        get_screen_method='截图方式'; screen_delay='截图延迟'; update_interval='更新间隔'; previewTitle='预览标题'; preview_style='预览样式'}
    foreach ($change in $Changes) {
        $kind = if ($change.Kind -eq 'groups') { '分组' } else { '拨号' }
        $fields = @($change.Fields | ForEach-Object { $labels[$_] }) -join '、'
        $null = $grid.Rows.Add([object[]]@($verbs[$change.Change], $kind, $change.Name, $change.Group, $change.Url, $fields))
        if (-not $DialCounts -or $change.Kind -eq 'dials') { $counts[$change.Change]++ }
    }
    $prefix = if ($DialCounts) { '拨号' } else { '' }
    $summary = "$Direction  ·  ${prefix}新增 $($counts.Add)  ·  修改 $($counts.Modify)  ·  删除 $($counts.Delete)"
    if ($Omitted) { $summary += "  ·  跳过 $Omitted 条无网址的缩略图记录" }
    Set-SyncStatus $summary
    $summary
}

function Clear-SyncPreview {
    $script:pendingAction = $null
    $apply.Enabled = $false
    $cancelPreview.Visible = $false
    $grid.Rows.Clear()
}

function Set-SyncPreview {
    param($Preview)
    $script:pendingAction = $Preview
    $apply.Enabled = $true
    $cancelPreview.Visible = $true
}

function Confirm-SyncAction {
    param([string]$Message)
    [Windows.Forms.MessageBox]::Show($form, $Message, $form.Text, 'OKCancel', 'Question', 'Button2') -eq 'OK'
}

function Invoke-UiAction {
    param([scriptblock]$Operation)
    $form.UseWaitCursor = $true
    $actionBar.Enabled = $false
    $configuration.Enabled = $false
    try { & $Operation }
    catch {
        Set-SyncStatus '操作未完成。'
        $null = [Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, $form.Text, 'OK', 'Error')
    } finally {
        $form.UseWaitCursor = $false
        $actionBar.Enabled = $true
        $configuration.Enabled = $true
    }
}

function Update-GitHubLoginStatus {
    Set-SyncStatus '正在检查 GitHub 登录…'
    $login = Get-FvdGitHubLogin
    if ($login) { Set-SyncStatus "GitHub 已登录：@$login" }
    else { Set-SyncStatus 'GitHub 未登录或凭据已失效。请点「登录 GitHub」。' }
}

function Set-GitHubLoginInProgress {
    param([bool]$InProgress)
    foreach ($button in @($checkGitHub, $loginGitHub, $publish, $pull)) { $button.Enabled = -not $InProgress }
}

$checkGitHub.Add_Click({ Invoke-UiAction { Update-GitHubLoginStatus } })
$loginGitHub.Add_Click({
    Invoke-UiAction {
        $script:githubLoginProcess = Start-FvdGitHubLogin
        Clear-SyncPreview
        Set-GitHubLoginInProgress $true
        Set-SyncStatus '请按 GitHub CLI 窗口的提示在浏览器完成授权。'
        $githubLoginTimer.Start()
    }
})
$githubLoginTimer.Add_Tick({
    if ($form.UseWaitCursor -or -not $script:githubLoginProcess -or -not $script:githubLoginProcess.HasExited) { return }

    $githubLoginTimer.Stop()
    $code = $script:githubLoginProcess.ExitCode
    $script:githubLoginProcess.Dispose()
    $script:githubLoginProcess = $null
    Set-GitHubLoginInProgress $false
    if ($code -eq 0) { Invoke-UiAction { Update-GitHubLoginStatus } }
    else { Set-SyncStatus 'GitHub 登录未完成。可再次点击「登录 GitHub」。' }
})

$publish.Add_Click({
    Invoke-UiAction {
        Clear-SyncPreview
        $selected = Get-SelectedProfile
        $repo = Get-SelectedRepository
        Set-SyncStatus '正在读取 GitHub 快照和 Chrome 配置…'
        $remote = Get-FvdRemoteDocument $repo $selected
        $local = Get-FvdLocalDocument $UserDataDir $selected
        $from = if ($remote.Document) { $remote.Document } else { [pscustomobject]@{groups=@(); dials=@()} }
        $changes = @(Compare-FvdDocument $from $local.Document)
        $summary = Show-SyncChanges $changes "推送到 $($remote.Path)" $local.Omitted
        Save-SyncSettings $repo $selected
        if ($remote.Document -and -not $changes.Count) { Set-SyncStatus "$($remote.Path) 已是最新。"; return }
        Set-SyncPreview @{Kind='Publish'; Profile=$selected; Repo=$repo; Remote=$remote; Local=$local; Summary=$summary}
    }
})

$pull.Add_Click({
    Invoke-UiAction {
        Clear-SyncPreview
        $selected = Get-SelectedProfile
        $repo = Get-SelectedRepository
        Set-SyncStatus '正在读取 GitHub 快照和 Chrome 配置…'
        $remote = Get-FvdRemoteDocument $repo $selected
        if (-not $remote.Document) {
            $legacy = Get-FvdRemoteDocument $repo $selected -Legacy
            if (-not $legacy.Document) { throw "仓库里还没有 $($remote.Path)。请先在主电脑选中此配置，再点「拨号推送」。" }
            if (-not (Confirm-SyncAction "仓库里还没有 $($remote.Path)，但有旧版 $($legacy.Path)。旧版没有记录来源配置。`n`n如果你确认它属于 $selected，点确定查看差异。")) {
                Set-SyncStatus '已取消预览旧版快照。'
                return
            }
            $remote = $legacy
        }
        $local = Get-FvdLocalDocument $UserDataDir $selected
        $changes = @(Compare-FvdDocument $local.Document $remote.Document)
        $summary = Show-SyncChanges $changes "从 $($remote.Path) 拉取" $local.Omitted
        Save-SyncSettings $repo $selected
        if (-not $changes.Count) { Set-SyncStatus '当前 Chrome 配置已是最新。'; return }
        Set-SyncPreview @{Kind='Pull'; Profile=$selected; Repo=$repo; Remote=$remote; Local=$local; Summary=$summary}
    }
})

$cancelPreview.Add_Click({
    Clear-SyncPreview
    Set-SyncStatus '已取消预览。'
})

$apply.Add_Click({
    Invoke-UiAction {
        $action = $script:pendingAction
        if (-not $action) { return }
        $selected = $action.Profile
        if ($action.Kind -eq 'Publish') {
            if (-not (Confirm-SyncAction "推送 $($profile.SelectedItem.Label) 的拨号到 $($action.Repo)？`n`n$($action.Summary)")) { return }
            Set-SyncStatus '正在推送拨号快照…'
            $result = Publish-FvdRemoteDocument $action.Remote $action.Local.Document
            Clear-SyncPreview
            Set-SyncStatus "已推送 $($result.Path)  ·  提交 $($result.Commit.Substring(0,7))"
            return
        }
        if ($action.Kind -eq 'Restore') {
            if (-not (Confirm-SyncAction "恢复 $($profile.SelectedItem.Label) 的 $($action.BackupName)？`n`n$($action.Summary)`n`n恢复前会备份本机数据库。请先完全退出 Chrome，再按确定。")) { return }
            Set-SyncStatus '正在恢复本机备份…'
            $expectedLocal = if ($action.Local) { $action.Local.Document }
            $expectedBackupStamp = if ($action.Backup) { $action.Backup.SourceStamp }
            $null = Restore-FvdLocalBackup $UserDataDir $selected $action.BackupName -ExpectedLocal $expectedLocal -ExpectedBackupStamp $expectedBackupStamp
            Clear-SyncPreview
            Set-SyncStatus "已完成  ·  $($action.Summary)"
            return
        }
        if (-not (Confirm-SyncAction "把快照应用到 $($profile.SelectedItem.Label)？`n`n$($action.Summary)`n`n应用前会备份本机数据库。请先完全退出 Chrome，再按确定。")) { return }
        Set-SyncStatus '正在确认云端版本…'
        $latest = Get-FvdRemoteDocument $action.Repo $selected
        if ($action.Remote.IsLegacy -and -not $latest.Document -and $latest.Repo.Branch -ceq $action.Remote.Repo.Branch) {
            $latest = Get-FvdRemoteDocument $action.Repo $selected -Legacy
        }
        if ($latest.Path -cne $action.Remote.Path -or $latest.Sha -ne $action.Remote.Sha -or $latest.Repo.Branch -ne $action.Remote.Repo.Branch) {
            Clear-SyncPreview
            throw '云端快照在预览后已更新。请重新点击「拨号拉取」。'
        }
        Set-SyncStatus '正在创建本机备份并应用快照…'
        $backup = Apply-FvdLocalDocument $UserDataDir $selected $action.Remote.Document $action.Local.Document
        Clear-SyncPreview
        Set-SyncStatus "已拉取到 $selected  ·  本机备份 $(Split-Path -Leaf $backup)"
    }
})

$restore.Add_Click({
    Invoke-UiAction {
        Clear-SyncPreview
        $selected = Get-SelectedProfile
        $history = @(Get-FvdBackups $UserDataDir $selected)
        if (-not $history.Count) {
            if (Confirm-SyncAction "此配置没有可选的本机备份。`n`n如果上次导入中断，可以先完全退出 Chrome，再按确定修复。") {
                Repair-FvdLocalProfile $UserDataDir $selected
                Set-SyncStatus '已检查本机恢复日志。'
            }
            return
        }
        $picker = [FvdSync.MonitorDpiForm]::new()
        $picker.SuspendLayout()
        $picker.Text = '恢复本机备份'
        $picker.StartPosition = 'CenterParent'
        $picker.ClientSize = [Drawing.Size]::new(465,115)
        $list = [Windows.Forms.ComboBox]::new()
        $list.SetBounds(14,14,435,28)
        $list.DropDownStyle = 'DropDownList'
        foreach ($entry in $history) { $null = $list.Items.Add($entry.Name) }
        $list.SelectedIndex = 0
        $choose = [Windows.Forms.Button]::new()
        $choose.Text = '预览恢复'
        $choose.SetBounds(14,62,110,30)
        $choose.DialogResult = 'OK'
        $repair = [Windows.Forms.Button]::new()
        $repair.Text = '修复上次中断'
        $repair.SetBounds(132,62,126,30)
        $repair.DialogResult = 'Retry'
        $picker.Controls.AddRange([Windows.Forms.Control[]]@($list,$choose,$repair))
        $picker.ResumeLayout()
        try { $answer = $picker.ShowDialog($form); $name = $list.SelectedItem } finally { $picker.Dispose() }
        if ($answer -eq 'Retry' -and (Confirm-SyncAction '请先完全退出 Chrome，再按确定修复上次中断的导入。')) {
            Repair-FvdLocalProfile $UserDataDir $selected
            Set-SyncStatus '已检查本机恢复日志。'
        }
        if ($answer -ne 'OK') { return }

        Set-SyncStatus '正在读取本机数据和所选备份…'
        $local = $null
        $backup = $null
        try {
            $local = Get-FvdLocalDocument $UserDataDir $selected
            $backup = Get-FvdBackupDocument $UserDataDir $selected $name
        } catch {
            # Raw backups can also recover stores that cannot be read for a preview.
            $summary = '无法计算拨号差异。'
            Set-SyncStatus "$summary 可点「确定」继续恢复，或点「取消」。"
        }
        if ($local -and $backup) {
            $changes = @(Compare-FvdDocument $local.Document $backup.Document)
            $summary = Show-SyncChanges $changes "恢复 $selected" -DialCounts
        }
        Set-SyncPreview @{Kind='Restore'; Profile=$selected; BackupName=$name; Local=$local; Backup=$backup; Summary=$summary}
    }
})
$refresh.Add_Click({ Invoke-UiAction { Clear-SyncPreview; Update-ProfileList } })
$renameProfile.Add_Click({
    Invoke-UiAction {
        $selected = Get-SelectedProfile
        $editor = [FvdSync.MonitorDpiForm]::new()
        $editor.SuspendLayout()
        $editor.Text = '设置显示名称'
        $editor.StartPosition = 'CenterParent'
        $editor.FormBorderStyle = 'FixedDialog'
        $editor.ShowInTaskbar = $false
        $editor.MaximizeBox = $false
        $editor.MinimizeBox = $false
        $editor.ClientSize = [Drawing.Size]::new(410,120)

        $caption = [Windows.Forms.Label]::new()
        $caption.Text = "$selected（留空恢复 Chrome 原名称）"
        $caption.SetBounds(16,12,378,22)
        $nameField = [Windows.Forms.TextBox]::new()
        $nameField.AccessibleName = '显示名称'
        $nameField.SetBounds(16,40,378,24)
        $nameField.MaxLength = 64
        $nameField.Text = [string](Get-ProfileAlias $selected)

        $save = [Windows.Forms.Button]::new()
        $save.Text = '保存'
        $save.SetBounds(224,78,80,28)
        $save.DialogResult = 'OK'
        $cancel = [Windows.Forms.Button]::new()
        $cancel.Text = '取消'
        $cancel.SetBounds(314,78,80,28)
        $cancel.DialogResult = 'Cancel'
        $editor.Controls.AddRange([Windows.Forms.Control[]]@($caption,$nameField,$save,$cancel))
        $editor.AcceptButton = $save
        $editor.CancelButton = $cancel
        $editor.ActiveControl = $nameField
        $nameField.SelectAll()
        $editor.ResumeLayout()
        try { $answer = $editor.ShowDialog($form); $displayName = $nameField.Text.Trim() } finally { $editor.Dispose() }
        if ($answer -ne 'OK') { return }

        Save-ProfileAlias $selected $displayName
        Update-ProfileList
        if ($displayName) { Set-SyncStatus "已将 $selected 显示为 $displayName。" }
        else { Set-SyncStatus "$selected 已恢复 Chrome 原名称。" }
    }
})
$repository.Add_TextChanged({ Clear-SyncPreview })
$repository.Add_Leave({ Normalize-RepositoryField })
$profile.Add_SelectedIndexChanged({ Clear-SyncPreview })

Normalize-RepositoryField
try { Update-ProfileList }
catch { Set-SyncStatus $_.Exception.Message }
$form.ResumeLayout()
try {
    $null = $form.ShowDialog()
} finally {
    $githubLoginTimer.Dispose()
    if ($script:githubLoginProcess) { $script:githubLoginProcess.Dispose() }
    $form.Dispose()
    if ($script:emphasisFont) { $script:emphasisFont.Dispose() }
    if ($previousDpiContext -ne [IntPtr]::Zero) {
        $null = [FvdSync.MonitorDpiForm]::SetThreadDpiAwarenessContext($previousDpiContext)
    }
}
