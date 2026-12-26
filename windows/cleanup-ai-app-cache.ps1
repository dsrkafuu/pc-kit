<#
.SYNOPSIS
  Previews and removes rebuildable caches from supported AI applications.

.DESCRIPTION
  Scans desktop caches and diagnostics for ChatGPT (including Codex), plus
  VS Code with Copilot, Google Antigravity and OpenCode.
  All supported applications are selected by default. Use -App to limit the
  cleanup to one or more applications.

  The script always prints the candidate list before deletion and blocks actual
  cleanup while a selected application process is running. Conversation history,
  authentication data, configuration, active runtimes, state databases, browser
  storage, and workspaces are intentionally excluded. If a single cache file is
  locked or access-protected, the script records it and continues with the other
  files instead of aborting the whole cleanup.
  The ChatGPT profile never cleans CODEX_HOME, CLI logs, plugin staging or runtimes.
  App-container execution resolves the user's real Local AppData for previews,
  but actual cleanup requires a normal PowerShell window with desktop process
  visibility. Both packaged and unpackaged desktop locations are checked.

.PARAMETER App
  Selects ChatGPT, VSCode, Antigravity or OpenCode. Codex is an alias for
  ChatGPT. Accepts an array or a comma-separated string. All four are selected
  by default.

.PARAMETER Yes
  Skips the script's y/yes confirmation prompt. PowerShell -Confirm behavior is
  still honored.

.EXAMPLE
  .\cleanup-ai-app-cache.ps1 -WhatIf

  Displays candidates for all four application groups without deleting anything.

.EXAMPLE
  .\cleanup-ai-app-cache.ps1 -App ChatGPT,OpenCode -WhatIf

  Displays only ChatGPT and OpenCode cache candidates.

.EXAMPLE
  .\cleanup-ai-app-cache.ps1 -App VSCode -WhatIf

  Displays VS Code caches, Copilot embedding caches, diagnostic logs, and .copilot log files.

.EXAMPLE
  .\cleanup-ai-app-cache.ps1 -Yes

  Runs the standard cleanup without the y/yes prompt after selected applications
  are fully closed.

.NOTES
  AI application cache paths are implementation details and can change between
  releases. Review -WhatIf output after major application updates.
#>

#requires -Version 5.1
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
  [string[]]$App = @('ChatGPT', 'VSCode', 'Antigravity', 'OpenCode'),
  [switch]$Yes
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-AiAppHome {
  param(
    [Parameter(Mandatory)][string]$EnvironmentVariable,
    [Parameter(Mandatory)][string]$DefaultPath
  )

  $override = [Environment]::GetEnvironmentVariable($EnvironmentVariable)
  $candidate = if ([string]::IsNullOrWhiteSpace($override)) {
    $DefaultPath
  }
  else {
    [Environment]::ExpandEnvironmentVariables($override)
  }

  # IsPathRooted also accepts drive-relative C:foo and root-relative \foo.
  if ($candidate -notmatch '^(?:[A-Za-z]:[\\/]|\\\\[^\\/?\.][^\\/]*[\\/][^\\/]+(?:[\\/]|$))') {
    throw "$EnvironmentVariable must be an absolute path: $candidate"
  }

  $fullPath = [IO.Path]::GetFullPath($candidate).TrimEnd('\')
  $pathRoot = [IO.Path]::GetPathRoot($fullPath).TrimEnd('\')
  if ($fullPath -eq $pathRoot) {
    throw "$EnvironmentVariable must not point to a filesystem root: $fullPath"
  }

  return $fullPath
}

function Assert-NoReparsePoint {
  param([Parameter(Mandatory)][string]$LiteralPath)

  $current = [IO.Path]::GetFullPath($LiteralPath)
  while ($current) {
    $item = Get-Item -LiteralPath $current -Force -ErrorAction Stop
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
      throw "Refusing to traverse a reparse point: $current"
    }
    $current = [IO.Path]::GetDirectoryName($current)
  }
}

function Get-LocalAppDataRoot {
  # MSIX app-container children can inherit a sandbox-local LOCALAPPDATA.
  # Resolve only that known redirection through the user's registered folder;
  # ordinary environment overrides (including isolated test profiles) still win.
  $candidate = $env:LOCALAPPDATA
  $script:IsAppContainer = $candidate -match '(?i)[\\/]Packages[\\/][^\\/]+[\\/]AC(?:[\\/]|$)'
  if ($script:IsAppContainer) {
    $folders = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction Stop
    $candidate = $folders.'Local AppData'
    if ([string]::IsNullOrWhiteSpace($candidate)) {
      throw 'Unable to resolve the user Local AppData folder outside the app container.'
    }
    $candidate = [Environment]::ExpandEnvironmentVariables($candidate)
  }
  if ($candidate -notmatch '^(?:[A-Za-z]:[\\/]|\\\\[^\\/?\.][^\\/]*[\\/][^\\/]+(?:[\\/]|$))') {
    throw "Local AppData must be an absolute path: $candidate"
  }
  $fullPath = [IO.Path]::GetFullPath($candidate).TrimEnd('\')
  if ($fullPath -eq [IO.Path]::GetPathRoot($fullPath).TrimEnd('\') -or
    $fullPath -match '(?i)[\\/]Packages[\\/][^\\/]+[\\/]AC(?:[\\/]|$)') {
    throw "Unable to resolve a safe user Local AppData folder: $fullPath"
  }
  return $fullPath
}

function Get-CodexSqliteRoots {
  # Protect every declared location, including inactive profiles. This is a
  # conservative scalar reader, not a replacement for Codex's TOML parser.
  $sqliteOverride = [Environment]::GetEnvironmentVariable('CODEX_SQLITE_HOME')
  if (-not [string]::IsNullOrWhiteSpace($sqliteOverride)) {
    Get-AiAppHome -EnvironmentVariable 'CODEX_SQLITE_HOME' -DefaultPath $sqliteOverride
  }

  $configs = @(Get-ChildItem -LiteralPath $script:CodexHome -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -eq 'config.toml' -or $_.Name -like '*.config.toml' })
  foreach ($config in $configs) {
    Assert-NoReparsePoint -LiteralPath $config.FullName
    foreach ($line in Get-Content -LiteralPath $config.FullName -Encoding utf8) {
      if ($line -match '^\s*#') { continue }
      if ($line -notmatch '^\s*(?:sqlite_home|"sqlite_home"|''sqlite_home'')\s*=\s*(?<scalar>.*)$') {
        if ($line -match '\bsqlite_home\b["'']?\s*=') {
          throw "Unsupported sqlite_home syntax in $($config.FullName); refusing cleanup."
        }
        continue
      }
      $scalar = $Matches.scalar
      if ($scalar -match '^''(?<path>[^'']*)''\s*(?:#.*)?$') {
        $path = $Matches.path
      }
      elseif ($scalar -match '^(?<json>"(?:[^"\\]|\\.)*")\s*(?:#.*)?$') {
        $path = ConvertFrom-Json -InputObject $Matches.json -ErrorAction Stop
      }
      else {
        throw "Unsupported sqlite_home string in $($config.FullName); refusing cleanup."
      }
      if ($path -match '^~[\\/]') { $path = Join-Path $env:USERPROFILE $path.Substring(2) }
      if ($path -notmatch '^(?:[A-Za-z]:[\\/]|\\\\[^\\/?\.][^\\/]*[\\/][^\\/]+(?:[\\/]|$))') {
        throw "sqlite_home must be absolute for safe cleanup: $($config.FullName)"
      }
      $fullPath = [IO.Path]::GetFullPath($path).TrimEnd('\')
      if ($fullPath -eq [IO.Path]::GetPathRoot($fullPath).TrimEnd('\')) {
        throw "sqlite_home must not point to a filesystem root: $($config.FullName)"
      }
      $fullPath
    }
  }
}

function Get-CodexPackageRoots {
  # Runtime framework packages have different family names and are not caches.
  $packagesRoot = Join-Path $script:LocalAppDataRoot 'Packages'
  Get-ChildItem -LiteralPath $packagesRoot -Directory -Filter 'OpenAI.Codex_*' -ErrorAction SilentlyContinue |
    ForEach-Object { $_.FullName }
}

function Get-RunningAiProcess {
  param([Parameter(Mandatory)][string[]]$SelectedApp)

  $allProcesses = @(Get-Process -ErrorAction Stop)
  @(foreach ($process in $allProcesses) {
      $isMatch = $false
      $processPath = $null

      try {
        $processPath = $process.Path
      }
      catch {
        # Some protected processes do not expose their executable path.
      }

      if ($SelectedApp -contains 'ChatGPT') {
        # The current ChatGPT executable is installed in the OpenAI.Codex package.
        # Older clients used Codex.exe. A standalone CLI does not own desktop caches.
        $isMatch = $process.ProcessName -match '^ChatGPT(?:$|[ -])' -or (
          $process.ProcessName -ieq 'Codex' -and (
            -not $processPath -or $processPath -match '\\(?:app|Codex)\\Codex\.exe$'))
      }
      if ($SelectedApp -contains 'Antigravity' -and (
          $process.ProcessName -match '^(?:agy$|antigravity(?:$|[ -]))' -or
          $processPath -match '\\(?:\.gemini\\antigravity(?:-cli)?|Antigravity(?: IDE)?)\\')) {
        $isMatch = $true
      }
      if ($SelectedApp -contains 'OpenCode' -and (
          $process.ProcessName -match '^opencode(?:$|[ -])' -or
          $processPath -match '\\ai\.opencode\.desktop\\')) {
        $isMatch = $true
      }

      if ($SelectedApp -contains 'VSCode') {
        # Shared .copilot logs may also be written by a standalone CLI or Insiders.
        if ($process.ProcessName -match '^(Code(?: - Insiders)?|copilot(?:-.*)?|github-copilot.*)$') {
          $isMatch = $true
        }
        elseif ($processPath -and $processPath.StartsWith($script:VSCodeInstallRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
          $isMatch = $true
        }
      }

      if ($isMatch) {
        $process
      }
    })
}

function Format-ProcessList {
  param([Parameter(Mandatory)][object[]]$Process)

  return ($Process | Sort-Object ProcessName, Id | ForEach-Object {
      '{0} (PID {1})' -f $_.ProcessName, $_.Id
    }) -join ', '
}

function Get-ItemBytes {
  param([Parameter(Mandatory)][string]$LiteralPath)

  $item = Get-Item -LiteralPath $LiteralPath -Force -ErrorAction Stop
  if (-not $item.PSIsContainer) {
    return [int64]$item.Length
  }

  $files = @(Get-SafeTreeItems -LiteralPath $LiteralPath | Where-Object { -not $_.PSIsContainer })
  if ($files.Count -eq 0) { return 0L }
  return [int64](($files | Measure-Object -Property Length -Sum).Sum)
}

function Assert-SafeTarget {
  param(
    [Parameter(Mandatory)][string]$LiteralPath,
    [switch]$TreeEntry
  )

  $candidate = [IO.Path]::GetFullPath($LiteralPath).TrimEnd('\')
  foreach ($protected in $script:ProtectedRoots) {
    if ($candidate -ieq $protected -or
      $candidate.StartsWith($protected + '\', [StringComparison]::OrdinalIgnoreCase) -or
      $protected.StartsWith($candidate + '\', [StringComparison]::OrdinalIgnoreCase)) {
      throw "Refusing to remove a path overlapping protected state: $candidate ($protected)"
    }
  }
  $gpuCache = $candidate -match '\\GPUPersistentCache\\(?:GPUCache|GraphiteDawnCache|DawnGraphiteCache|DawnWebGPUCache|GrShaderCache)\\[^\\]+\\cache\.db(?:-(?:wal|shm|journal))?$'
  if (-not $gpuCache -and [IO.Path]::GetFileName($candidate) -match '\.(?:db|sqlite\d*|vscdb)(?:[.-].*)?$') {
    throw "Refusing to remove a state database: $candidate"
  }

  foreach ($root in $script:ApprovedRoots) {
    if ($candidate.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) {
      if (-not $TreeEntry) { Assert-NoReparsePoint -LiteralPath $candidate }
      return
    }
  }

  throw "Refusing to remove a path outside approved cache roots: $candidate"
}

function Get-SafeTreeItems {
  param([Parameter(Mandatory)][string]$LiteralPath)

  # Enumerate one level at a time so PS 5.1 never follows junctions implicitly.
  # Buffer the tree: a protected entry rejects the whole target before deletion.
  $pending = [Collections.Generic.Stack[string]]::new()
  $items = [Collections.Generic.List[object]]::new()
  $pending.Push($LiteralPath)
  while ($pending.Count -gt 0) {
    $directory = $pending.Pop()
    Assert-SafeTarget -LiteralPath $directory
    foreach ($child in Get-ChildItem -LiteralPath $directory -Force -ErrorAction Stop) {
      if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "Refusing to traverse a reparse point: $($child.FullName)"
      }
      # The parent has just been checked; do not restat every ancestor for every
      # file during the read-only scan. Deletion always does the full check.
      Assert-SafeTarget -LiteralPath $child.FullName -TreeEntry
      $items.Add($child)
      if ($child.PSIsContainer) { $pending.Push($child.FullName) }
    }
  }
  return $items.ToArray()
}

function Get-BrowserCacheTargets {
  param([string]$Application, [string]$Root)

  foreach ($name in @('Cache', 'Code Cache', 'GPUCache', 'DawnGraphiteCache',
      'DawnWebGPUCache', 'GraphiteDawnCache', 'GrShaderCache', 'ShaderCache', 'GPUPersistentCache')) {
    @{ App = $Application; Path = (Join-Path $Root $name); Label = "browser $name" }
  }
}

function Get-DesktopCacheTargets {
  param([string]$Application, [string]$Root)

  Get-BrowserCacheTargets -Application $Application -Root $Root
  foreach ($name in @('Crashpad', 'sentry')) {
    @{ App = $Application; Path = (Join-Path $Root $name); Label = 'crash diagnostics' }
  }
  $partitions = Join-Path $Root 'Partitions'
  foreach ($profile in Get-ChildItem -LiteralPath $partitions -Directory -Force -ErrorAction SilentlyContinue) {
    Get-BrowserCacheTargets -Application $Application -Root $profile.FullName
  }
}

function Write-CleanupLog {
  param([Parameter(Mandatory)][string]$Message)

  Write-Host $Message
  if ($script:LogPath) {
    Add-Content -LiteralPath $script:LogPath -Value $Message -Encoding utf8
  }
}

function Remove-CleanupTarget {
  param([Parameter(Mandatory)][pscustomobject]$Target)

  if (-not (Test-Path -LiteralPath $Target.Path)) { return }

  Assert-SafeTarget -LiteralPath $Target.Path
  if (-not $scriptCmdlet.ShouldProcess($Target.Path, "Remove $($Target.App) $($Target.Label) ($($Target.MB) MB)")) {
    return
  }
  Assert-SafeTarget -LiteralPath $Target.Path
  $removedBytes = 0L
  $removedFiles = 0
  $failureDetails = [Collections.Generic.List[string]]::new()
  $item = $null

  try {
    $item = Get-Item -LiteralPath $Target.Path -Force -ErrorAction Stop
  }
  catch {
    $null = $failureDetails.Add(('{0}: {1}' -f $Target.Path, $_.Exception.Message))
  }

  if ($item -and $item.PSIsContainer -and $Target.FileOnly) {
    throw "Expected a regular file: $($Target.Path)"
  }
  if ($item -and $item.PSIsContainer) {
    $files = @()
    $treeItems = @()
    try {
      $treeItems = @(Get-SafeTreeItems -LiteralPath $Target.Path)
      $files = @($treeItems | Where-Object { -not $_.PSIsContainer })
    }
    catch {
      $null = $failureDetails.Add(('{0}: unable to enumerate files: {1}' -f $Target.Path, $_.Exception.Message))
      # Never fall back to unchecked recursion after an unsafe/partial scan.
    }

    foreach ($file in $files) {
      $fileBytes = 0L
      try {
        $fileBytes = [int64]$file.Length
        Assert-SafeTarget -LiteralPath $file.FullName
        Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
        $removedBytes += $fileBytes
        $removedFiles++
      }
      catch {
        $null = $failureDetails.Add(('{0}: {1}' -f $file.FullName, $_.Exception.Message))
      }
    }

    # Remove directories only after their files have been attempted. A directory
    # containing a locked file is left in place and reported through that file.
    $directories = @()
    try {
      $directories = @($treeItems | Where-Object { $_.PSIsContainer } |
        Sort-Object -Property FullName -Descending)
    }
    catch {
      # File failures are more actionable than a secondary directory enumeration error.
    }

    foreach ($directory in $directories) {
      try {
        $child = @(Get-ChildItem -LiteralPath $directory.FullName -Force -ErrorAction Stop |
          Select-Object -First 1)
        if ($child.Count -eq 0) {
          Assert-SafeTarget -LiteralPath $directory.FullName
          Remove-Item -LiteralPath $directory.FullName -Force -ErrorAction Stop
        }
      }
      catch {
        # Keep directories that still contain a failed or newly-created entry.
      }
    }

    try {
      if (Test-Path -LiteralPath $Target.Path) {
        $remaining = @(Get-ChildItem -LiteralPath $Target.Path -Force -ErrorAction Stop |
          Select-Object -First 1)
        if ($remaining.Count -eq 0) {
          Assert-SafeTarget -LiteralPath $Target.Path
          Remove-Item -LiteralPath $Target.Path -Force -ErrorAction Stop
        }
      }
    }
    catch {
      if (Test-Path -LiteralPath $Target.Path) {
        $null = $failureDetails.Add(('{0}: {1}' -f $Target.Path, $_.Exception.Message))
      }
    }
  }
  elseif ($item) {
    try {
      $removedBytes = [int64]$item.Length
      Assert-SafeTarget -LiteralPath $Target.Path
      Remove-Item -LiteralPath $Target.Path -Force -ErrorAction Stop
      $removedFiles = 1
    }
    catch {
      $null = $failureDetails.Add(('{0}: {1}' -f $Target.Path, $_.Exception.Message))
    }
  }

  $targetRemoved = -not (Test-Path -LiteralPath $Target.Path)
  if ($removedFiles -gt 0 -or $targetRemoved) {
    $script:RemovedBytes += $removedBytes
    $script:RemovedItems++
    $actualMb = [math]::Round($removedBytes / 1MB, 2)
    $resultVerb = if ($targetRemoved) { 'Removed' } else { 'Partially removed' }
    Write-CleanupLog "$resultVerb [$($Target.App): $($Target.Label)] $($Target.Path) ($actualMb MB; $removedFiles files)"
  }

  if ($failureDetails.Count -gt 0) {
    $script:FailedItems++
    $script:FailedFiles += $failureDetails.Count
    $failureSummary = "Skipped [$($Target.App): $($Target.Label)] $($Target.Path) ($($failureDetails.Count) paths could not be removed)"
    Write-Warning $failureSummary
    Write-CleanupLog $failureSummary

    $maxDetails = 10
    for ($index = 0; $index -lt $failureDetails.Count -and $index -lt $maxDetails; $index++) {
      Write-CleanupLog "  $($failureDetails[$index])"
    }
    if ($failureDetails.Count -gt $maxDetails) {
      Write-CleanupLog "  ... and $($failureDetails.Count - $maxDetails) additional paths were skipped."
    }
  }
}

$supportedApps = @('ChatGPT', 'VSCode', 'Antigravity', 'OpenCode')
$aliases = @{ Codex = 'ChatGPT'; copilot = 'VSCode'; VSCodeCopilot = 'VSCode'; agy = 'Antigravity' }
$requestedApps = @($App | ForEach-Object { $_ -split ',' } | ForEach-Object {
    $name = $_.Trim()
    if ($aliases.ContainsKey($name)) { $aliases[$name] } elseif ($name) { $name }
  })
$unsupportedApps = @($requestedApps | Where-Object { $supportedApps -notcontains $_ } | Select-Object -Unique)
if ($unsupportedApps.Count -gt 0) {
  throw "Unsupported application profile: $($unsupportedApps -join ', '). Supported values: $($supportedApps -join ', ')."
}

$selectedApps = @($supportedApps | Where-Object { $requestedApps -contains $_ })
if ($selectedApps.Count -eq 0) {
  throw "At least one application profile is required. Supported values: $($supportedApps -join ', ')."
}
$script:LocalAppDataRoot = Get-LocalAppDataRoot
# Process enumeration in an app container cannot see all desktop applications.
# It is useful for previews, but cannot establish that deletion is safe.
if ($script:IsAppContainer -and -not $WhatIfPreference) {
  throw 'Actual cleanup must run in a normal PowerShell window outside the app container. Use -WhatIf here.'
}
$script:CodexHome = if ($selectedApps -contains 'ChatGPT') {
  Get-AiAppHome -EnvironmentVariable 'CODEX_HOME' -DefaultPath (Join-Path $env:USERPROFILE '.codex')
}
else { $null }
$script:CodexSqliteRoots = @(if ($selectedApps -contains 'ChatGPT') { Get-CodexSqliteRoots })
$chatRoots = @(if ($selectedApps -contains 'ChatGPT') {
    Join-Path $env:APPDATA 'ChatGPT'
    $packages = Join-Path $script:LocalAppDataRoot 'Packages'
    Get-ChildItem -LiteralPath $packages -Directory -Filter 'OpenAI.ChatGPT-Desktop_*' -ErrorAction SilentlyContinue |
      ForEach-Object { Join-Path $_.FullName 'LocalCache\Roaming\ChatGPT' }
  })
$codeRoots = @(if ($selectedApps -contains 'VSCode') {
    Join-Path $env:APPDATA 'Code'
    Join-Path $env:APPDATA 'Code - Insiders'
  })
$copilotCache = if ($selectedApps -contains 'VSCode') {
  Get-AiAppHome 'COPILOT_CACHE_HOME' (Join-Path $script:LocalAppDataRoot 'copilot')
}
$agyRoots = @(if ($selectedApps -contains 'Antigravity') {
    Join-Path $env:APPDATA 'Antigravity'
    Join-Path $env:APPDATA 'Antigravity IDE'
  })
$agyHome = Join-Path $env:USERPROFILE '.gemini\antigravity'
$agyCliHome = Join-Path $env:USERPROFILE '.gemini\antigravity-cli'
$openDesktop = Join-Path $env:APPDATA 'ai.opencode.desktop'
if ($selectedApps -contains 'OpenCode') {
  $openCache = Join-Path (Get-AiAppHome 'XDG_CACHE_HOME' (Join-Path $env:USERPROFILE '.cache')) 'opencode'
  $openData = Join-Path (Get-AiAppHome 'XDG_DATA_HOME' (Join-Path $env:USERPROFILE '.local\share')) 'opencode'
}
$script:VSCodeInstallRoot = if ($selectedApps -contains 'VSCode') {
  Join-Path $script:LocalAppDataRoot 'Programs\Microsoft VS Code'
}
else { $null }
$script:CopilotHome = if ($selectedApps -contains 'VSCode') {
  Get-AiAppHome -EnvironmentVariable 'COPILOT_HOME' -DefaultPath (Join-Path $env:USERPROFILE '.copilot')
}
else { $null }
$script:CodexPackageRoots = @(if ($selectedApps -contains 'ChatGPT') { Get-CodexPackageRoots })
$script:CodexWebRoots = @(if ($selectedApps -contains 'ChatGPT') {
  foreach ($packageRoot in $script:CodexPackageRoots) {
    Join-Path $packageRoot 'LocalCache\Roaming\Codex\web\Codex'
  }
  Join-Path $env:APPDATA 'Codex\web\Codex'
})
$script:CodexAppLogsRoots = @(if ($selectedApps -contains 'ChatGPT') {
  foreach ($packageRoot in $script:CodexPackageRoots) {
    Join-Path $packageRoot 'LocalCache\Local\Codex\Logs'
  }
  Join-Path $script:LocalAppDataRoot 'Codex\Logs'
})
$script:ApprovedRoots = @(
  $script:CodexWebRoots
  $($script:CodexAppLogsRoots | ForEach-Object { Split-Path $_ -Parent })
  $chatRoots
  $codeRoots
  $copilotCache
  $agyRoots
  $(if ($selectedApps -contains 'Antigravity') { $agyHome; $agyCliHome })
  $(if ($selectedApps -contains 'OpenCode') { $openDesktop; $openCache; $openData })
  $script:CopilotHome
) | Where-Object { $_ } | ForEach-Object { [IO.Path]::GetFullPath($_).TrimEnd('\') }
$script:ProtectedRoots = @(
  $script:CodexSqliteRoots
  $(foreach ($name in @('brain', 'conversations', 'annotations', 'media_cas', 'plugin_data', 'bin')) {
      Join-Path $agyHome $name
    })
  $(if ($selectedApps -contains 'OpenCode') {
      foreach ($name in @('storage', 'snapshot', 'auth.json', 'opencode.db', 'bin')) {
        Join-Path $openData $name
      }
    })
  $script:CodexHome
  Join-Path $env:USERPROFILE '.codex'
  Join-Path $env:USERPROFILE '.cache\codex-runtimes'
  $(foreach ($webRoot in $script:CodexWebRoots) {
      foreach ($name in @('artifact-sessions', 'executor-plugins', 'storage-cache', 'windows-msix-updater')) {
        Join-Path $webRoot $name
      }
    })
  $(if ($script:CopilotHome) {
      foreach ($name in @('session-state', 'command-history-state', 'worktrees',
          'ide', 'installed-plugins', 'plugin-data', 'skills', 'agents', 'extensions',
          'hooks', 'instructions', 'mcp-oauth-config', 'mcp-secrets')) {
        Join-Path $script:CopilotHome $name
      }
    })
  $(foreach ($codeRoot in $codeRoots) {
      foreach ($name in @('agent-host', 'agentSessionData', 'User\workspaceStorage', 'User\History',
          'User\globalStorage\emptyWindowChatSessions', 'Backups')) {
        Join-Path $codeRoot $name
      }
    })
) | Where-Object { $_ } | ForEach-Object { [IO.Path]::GetFullPath($_).TrimEnd('\') }
$logRoot = Join-Path $PSScriptRoot 'maintenance-logs'
$scriptCmdlet = $PSCmdlet
$script:RemovedBytes = 0L
$script:RemovedItems = 0
$script:FailedItems = 0
$script:FailedFiles = 0
$script:LogPath = $null
$targetDefinitions = @()

if ($selectedApps -contains 'ChatGPT') {
  foreach ($logsRoot in $script:CodexAppLogsRoots) {
    $targetDefinitions += @{ App = 'ChatGPT'; Path = $logsRoot; Label = 'app logs' }
  }
  foreach ($webRoot in $script:CodexWebRoots) {
    $targetDefinitions += @(Get-BrowserCacheTargets -Application 'ChatGPT' -Root $webRoot)
    foreach ($name in @('DeferredBrowserMetrics', 'component_crx_cache', 'extensions_crx_cache', 'Crashpad', 'sentry')) {
      $targetDefinitions += @{ App = 'ChatGPT'; Path = (Join-Path $webRoot $name); Label = "browser $name" }
    }
    $browserProfiles = @((Join-Path $webRoot 'Default'), (Join-Path $webRoot 'codex-browser-app'))
    $partitionRoot = Join-Path $webRoot 'Default\Partitions'
    $browserProfiles += @(Get-ChildItem -LiteralPath $partitionRoot -Directory -Force -Filter 'codex-*' -ErrorAction SilentlyContinue |
      ForEach-Object { $_.FullName })
    foreach ($profile in $browserProfiles) {
      $targetDefinitions += @(Get-BrowserCacheTargets -Application 'ChatGPT' -Root $profile)
    }
  }
}

foreach ($root in $chatRoots) {
  $targetDefinitions += @(Get-DesktopCacheTargets 'ChatGPT' $root)
}

if ($selectedApps -contains 'Antigravity') {
  foreach ($root in $agyRoots) {
    $targetDefinitions += @(Get-DesktopCacheTargets 'Antigravity' $root)
    $targetDefinitions += @{ App = 'Antigravity'; Path = (Join-Path $root 'logs'); Label = 'application logs' }
  }
  foreach ($name in @('cache\marketplaces', 'crashes')) {
    $targetDefinitions += @{ App = 'Antigravity'; Path = (Join-Path $agyHome $name); Label = $name }
  }
  $targetDefinitions += @{ App = 'Antigravity'; Path = (Join-Path $agyCliHome 'cache\CHANGELOG.md'); Label = 'CLI changelog'; FileOnly = $true }
}

if ($selectedApps -contains 'OpenCode') {
  $targetDefinitions += @(Get-DesktopCacheTargets 'OpenCode' $openDesktop)
  $targetDefinitions += @(Get-ChildItem -LiteralPath $openCache -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '^models\.json(?:\.\d+\.\d+\.tmp)?$' } |
    ForEach-Object { @{ App = 'OpenCode'; Path = $_.FullName; Label = 'model catalog cache'; FileOnly = $true } })
  $targetDefinitions += @(Get-ChildItem -LiteralPath (Join-Path $openData 'log') -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '\.log(?:\.\d+)?$' } |
    ForEach-Object { @{ App = 'OpenCode'; Path = $_.FullName; Label = 'diagnostic log'; FileOnly = $true } })
}

if ($selectedApps -contains 'VSCode') {
  # Never remove .copilot itself: it also owns history, worktrees, IDE locks,
  # installed plugins, credentials, and user configuration.
  $copilotLogRoot = Join-Path $script:CopilotHome 'logs'
  $targetDefinitions += @(Get-ChildItem -LiteralPath $copilotLogRoot -File -Force -Filter '*.log' -ErrorAction SilentlyContinue |
    ForEach-Object { @{ App = 'VSCode'; Path = $_.FullName; Label = 'shared .copilot diagnostic log' } })
  $targetDefinitions += @{ App = 'VSCode'; Path = (Join-Path $copilotLogRoot 'extensions'); Label = 'Copilot extension diagnostic logs' }

  foreach ($name in @('marketplaces', 'mcp-tools')) {
    $targetDefinitions += @{ App = 'VSCode'; Path = (Join-Path $copilotCache $name); Label = 'Copilot cache' }
  }
}

foreach ($codeRoot in $codeRoots) {
  $targetDefinitions += @(Get-DesktopCacheTargets 'VSCode' $codeRoot)
  foreach ($name in @('CachedData', 'CachedExtensionVSIXs')) {
    $targetDefinitions += @{ App = 'VSCode'; Path = (Join-Path $codeRoot $name); Label = $name }
  }
  $storageRoots = @((Join-Path $codeRoot 'User\globalStorage\github.copilot-chat'))
  $profileRoot = Join-Path $codeRoot 'User\profiles'
  $storageRoots += @(Get-ChildItem -LiteralPath $profileRoot -Directory -Force -ErrorAction SilentlyContinue |
    ForEach-Object { Join-Path $_.FullName 'globalStorage\github.copilot-chat' })
  foreach ($storageRoot in $storageRoots) {
    $targetDefinitions += @(Get-ChildItem -LiteralPath $storageRoot -File -Force -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -match '^(?:command|setting)Embeddings-[A-Za-z0-9_.-]+\.json$' } |
      ForEach-Object { @{ App = 'VSCode'; Path = $_.FullName; Label = 'Copilot embedding cache' } })
    $targetDefinitions += @{ App = 'VSCode'; Path = (Join-Path $storageRoot 'debug-logs'); Label = 'Copilot agent diagnostic logs' }
  }

  $codeLogRoot = Join-Path $codeRoot 'logs'
  # Use a fixed layout instead of recursive wildcard discovery across user data.
  foreach ($logSession in Get-ChildItem -LiteralPath $codeLogRoot -Directory -Force -ErrorAction SilentlyContinue) {
    # The new core Agent Host owns diagnostic logs alongside extension logs.
    # Its state, installed SDKs and endpoint metadata live elsewhere and stay put.
    foreach ($name in @('agenthost.log', 'agentHostTelemetry.log')) {
      $targetDefinitions += @{ App = 'VSCode'; Path = (Join-Path $logSession.FullName $name); Label = 'VS Code Agent Host diagnostic log' }
    }
    foreach ($window in Get-ChildItem -LiteralPath $logSession.FullName -Directory -Filter 'window*' -Force -ErrorAction SilentlyContinue) {
      $targetDefinitions += @{ App = 'VSCode'; Path = (Join-Path $window.FullName 'exthost\GitHub.copilot-chat'); Label = 'VS Code Copilot diagnostic logs' }
      $targetDefinitions += @{ App = 'VSCode'; Path = (Join-Path $window.FullName 'exthost\GitHub.copilot'); Label = 'VS Code Copilot completion logs' }
    }
  }
}

$seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$targets = @(foreach ($definition in $targetDefinitions) {
    if (-not (Test-Path -LiteralPath $definition.Path)) { continue }

    try {
      Assert-SafeTarget -LiteralPath $definition.Path
      if ($definition.ContainsKey('FileOnly') -and -not (Test-Path -LiteralPath $definition.Path -PathType Leaf)) { continue }
      $fullPath = [IO.Path]::GetFullPath($definition.Path)
      if (-not $seen.Add($fullPath)) { continue }
      $bytes = Get-ItemBytes -LiteralPath $fullPath
    }
    catch {
      $script:FailedItems++
      Write-Warning "Skipping unsafe or unreadable cache target: $($_.Exception.Message)"
      continue
    }
    [pscustomobject]@{
      App = $definition.App
      Label = $definition.Label
      MB = [math]::Round($bytes / 1MB, 2)
      Bytes = $bytes
      Path = $fullPath
      FileOnly = $definition.ContainsKey('FileOnly')
    }
  })

Write-Host ''
Write-Host 'AI app cache cleanup preview'
Write-Host '============================'
Write-Host "Selected apps: $($selectedApps -join ', ')"
if ($selectedApps -contains 'ChatGPT') {
  Write-Host 'ChatGPT includes Codex desktop caches and logs. CLI data and runtimes are excluded.'
}
if ($script:IsAppContainer) {
  Write-Host "App-container preview: using user Local AppData at $($script:LocalAppDataRoot). Run actual cleanup in a normal PowerShell window."
}
if ($selectedApps -contains 'VSCode') { Write-Host "Copilot home (logs only): $($script:CopilotHome)" }
Write-Host ''

if ($targets.Count -eq 0) {
  Write-Host 'No matching cache items were found. Nothing to remove.'
  exit 0
}

$targets | Sort-Object Bytes -Descending | Select-Object App, Label, MB, Path | Format-Table -AutoSize -Wrap
$totalBytes = [int64](($targets | Measure-Object -Property Bytes -Sum).Sum)
Write-Host ("Total reclaimable space: {0:N2} MB across {1} items." -f ($totalBytes / 1MB), $targets.Count)
Write-Host 'Conversation history, login state, configuration, current runtimes, state databases, and workspaces are excluded.'
$running = @(Get-RunningAiProcess -SelectedApp $selectedApps)
if ($running.Count -gt 0) {
  $details = Format-ProcessList -Process $running
  Write-Warning "Selected AI applications are currently running: $details. Actual cleanup will be blocked until they are fully exited."
  if (-not $WhatIfPreference) {
    throw "Fully exit the selected AI applications and run this script again."
  }
}

if ($WhatIfPreference) {
  Write-Host 'WhatIf completed. No files were removed and no confirmation was requested.'
  exit 0
}

if (-not $Yes) {
  $answer = Read-Host 'Proceed with actual cleanup? Type y to continue [y/N]'
  if ($answer.Trim().ToLowerInvariant() -notin @('y', 'yes')) {
    Write-Host 'Preview completed. Cleanup cancelled; no files were removed.'
    exit 0
  }
}

$running = @(Get-RunningAiProcess -SelectedApp $selectedApps)
if ($running.Count -gt 0) {
  $details = Format-ProcessList -Process $running
  throw "Selected AI applications are still running: $details. Fully exit them and run this script again."
}

New-Item -ItemType Directory -Path $logRoot -Force | Out-Null
$script:LogPath = Join-Path $logRoot ("ai-app-cache-cleanup-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
Write-CleanupLog "AI app cache cleanup started at $(Get-Date -Format o)"
Write-CleanupLog "Selected apps: $($selectedApps -join ', ')"

foreach ($target in $targets) {
  Remove-CleanupTarget -Target $target
}

$removed = '{0:N2} MB' -f ($script:RemovedBytes / 1MB)
if ($script:FailedItems -gt 0) {
  Write-CleanupLog "Completed with warnings. Removed $($script:RemovedItems) cache items totaling $removed; skipped $($script:FailedItems) cache targets ($($script:FailedFiles) paths)."
  Write-CleanupLog 'Locked cache files may be retried after their owner exits naturally.'
}
else {
  Write-CleanupLog "Completed. Removed $($script:RemovedItems) cache items totaling $removed."
}
Write-CleanupLog "Log: $($script:LogPath)"
