<#
.SYNOPSIS
  Finds and optionally removes empty HKLM registry class keys duplicated in HKCU.

.DESCRIPTION
  Compares top-level key names below HKCU:\Software\Classes and
  HKLM:\SOFTWARE\Classes. A machine-level key becomes a deletion candidate only
  when a user-level key has the same name and the machine-level key has no
  subkeys or values.

  Despite the legacy file name, this script does not change text encodings. It is
  a narrow registry cleanup tool that was originally created while diagnosing a
  context-menu display problem.

  Actual deletion requires an elevated PowerShell session. By default, both
  registry class roots are exported to timestamped .reg files on the desktop
  before any key is removed.

.PARAMETER SkipBackup
  Allows deletion without exporting registry backups. Use only when equivalent
  backups already exist.

.PARAMETER Yes
  Skips the typed YES confirmation. PowerShell -Confirm behavior is still honored.

.EXAMPLE
  .\context-menu-encoding-fix.ps1 -WhatIf

  Lists deletion candidates without backing up or modifying the registry.

.EXAMPLE
  .\context-menu-encoding-fix.ps1

  Scans, asks for YES, exports backups, and removes keys that are still empty.

.NOTES
  Registry changes are difficult to recover without a backup. Review every
  candidate and prefer -WhatIf before actual deletion.
#>

#requires -Version 5.1
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
  [switch]$SkipBackup,
  [switch]$Yes
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Test-IsAdministrator {
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  $principal = [Security.Principal.WindowsPrincipal]::new($identity)
  return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-RegistryKeyEmpty {
  param([Parameter(Mandatory)][string]$LiteralPath)

  $key = $null
  try {
    $key = Get-Item -LiteralPath $LiteralPath -ErrorAction Stop
    return $key.GetSubKeyNames().Count -eq 0 -and $key.GetValueNames().Count -eq 0
  } catch {
    Write-Verbose ('Unable to inspect {0}: {1}' -f $LiteralPath, $_.Exception.Message)
    return $false
  } finally {
    if ($null -ne $key) {
      $key.Close()
    }
  }
}

function Export-RegistryBackup {
  param(
    [Parameter(Mandatory)][string]$RegistryPath,
    [Parameter(Mandatory)][string]$Destination
  )

  $output = @(& reg.exe export $RegistryPath $Destination /y 2>&1)
  if ($LASTEXITCODE -ne 0) {
    throw ('Registry export failed for {0}: {1}' -f $RegistryPath, ($output -join ' '))
  }
}

$hkcuPath = 'HKCU:\Software\Classes'
$hklmPath = 'HKLM:\SOFTWARE\Classes'
$isAdmin = Test-IsAdministrator

if (-not $isAdmin -and -not $WhatIfPreference) {
  throw 'Actual registry cleanup requires an elevated PowerShell session. Rerun as Administrator or use -WhatIf.'
}
if (-not $isAdmin) {
  Write-Warning 'Running a read-only preview without elevation. Some registry keys may be inaccessible.'
}

Write-Host ''
Write-Host 'Duplicate empty registry class cleanup' -ForegroundColor Cyan
Write-Host '======================================'
Write-Host "User classes:    $hkcuPath"
Write-Host "Machine classes: $hklmPath"
Write-Host ''

$hklmNames = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($key in Get-ChildItem -LiteralPath $hklmPath -ErrorAction Stop) {
  [void]$hklmNames.Add($key.PSChildName)
}

$candidates = @(foreach ($userKey in Get-ChildItem -LiteralPath $hkcuPath -ErrorAction Stop) {
    if (-not $hklmNames.Contains($userKey.PSChildName)) { continue }

    $machinePath = Join-Path $hklmPath $userKey.PSChildName
    if (Test-RegistryKeyEmpty -LiteralPath $machinePath) {
      [pscustomobject]@{
        Name = $userKey.PSChildName
        Path = $machinePath
      }
    }
  })

if ($candidates.Count -eq 0) {
  Write-Host 'No duplicated empty machine-level class keys were found.' -ForegroundColor Green
  exit 0
}

$candidates | Sort-Object Name | Format-Table Name, Path -AutoSize -Wrap
Write-Host ("Found {0} deletion candidate(s)." -f $candidates.Count) -ForegroundColor Yellow

if ($WhatIfPreference) {
  Write-Host 'WhatIf completed. No backup was created and no registry key was removed.'
  exit 0
}

if (-not $Yes) {
  $confirmation = Read-Host 'Type YES to back up the registry and continue with deletion'
  if (-not $confirmation.Equals('YES', [StringComparison]::OrdinalIgnoreCase)) {
    Write-Host 'Cleanup cancelled; no registry key was removed.'
    exit 0
  }
}

if ($SkipBackup) {
  Write-Warning 'Registry backup was explicitly skipped. Deleted keys cannot be restored by this script.'
} else {
  $desktop = [Environment]::GetFolderPath('Desktop')
  $timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $hkcuBackup = Join-Path $desktop "HKCU-Classes-$timestamp.reg"
  $hklmBackup = Join-Path $desktop "HKLM-Classes-$timestamp.reg"

  Write-Host 'Exporting registry backups...' -ForegroundColor Cyan
  Export-RegistryBackup -RegistryPath 'HKCU\Software\Classes' -Destination $hkcuBackup
  Export-RegistryBackup -RegistryPath 'HKLM\SOFTWARE\Classes' -Destination $hklmBackup
  Write-Host "Backup: $hkcuBackup" -ForegroundColor Green
  Write-Host "Backup: $hklmBackup" -ForegroundColor Green
}

$removedCount = 0
$skippedCount = 0
$failedCount = 0

foreach ($candidate in $candidates | Sort-Object Name) {
  # Recheck immediately before deletion in case another process populated the key
  # after the initial scan.
  if (-not (Test-RegistryKeyEmpty -LiteralPath $candidate.Path)) {
    Write-Warning "Skipped because the key is no longer empty or accessible: $($candidate.Path)"
    $skippedCount++
    continue
  }

  if (-not $PSCmdlet.ShouldProcess($candidate.Path, 'Remove duplicated empty machine-level registry class key')) {
    $skippedCount++
    continue
  }

  try {
    Remove-Item -LiteralPath $candidate.Path -Force -ErrorAction Stop
    Write-Host "Removed: $($candidate.Path)" -ForegroundColor Green
    $removedCount++
  } catch {
    Write-Warning "Failed to remove $($candidate.Path): $($_.Exception.Message)"
    $failedCount++
  }
}

Write-Host ''
Write-Host ("Completed. Removed={0}; Skipped={1}; Failed={2}." -f $removedCount, $skippedCount, $failedCount)
if ($removedCount -gt 0) {
  Write-Host 'Restart File Explorer only if the original shell behavior remains stale.'
}
if ($failedCount -gt 0) {
  exit 1
}
