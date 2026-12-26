<#
.SYNOPSIS
  Read-only audit of Hyper-V/VBS-related Windows security features.

.DESCRIPTION
  Checks the running hypervisor, VBS, Windows Hello KeyGuard, Credential Guard,
  HVCI/Memory Integrity, LSA protection, kernel shadow stacks, BCD launch options,
  relevant Windows optional features, services, and processes.

  No setting is changed. Run in an elevated PowerShell window for complete BCD
  and optional-feature results.

.OUTPUTS
  Writes a formatted audit report to the host. ON and OFF represent detected
  state; UNKNOWN means the required data source could not be read reliably.

.EXAMPLE
  .\check-windows-virtualization-security.ps1

  Runs the read-only audit. Elevation is recommended but not required.
#>

#requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'SilentlyContinue'

function Test-IsAdministrator {
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  $principal = [Security.Principal.WindowsPrincipal]::new($identity)
  return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-RegValue {
  param([string]$Path, [string]$Name)
  try {
    $item = Get-ItemProperty -LiteralPath $Path -ErrorAction Stop
    return $item.$Name
  } catch {
    return $null
  }
}

function Write-Status {
  param(
    [string]$Name,
    [ValidateSet('ON', 'OFF', 'INFO', 'UNKNOWN')][string]$State,
    [string]$Detail,
    [string[]]$Reasons = @()
  )

  $color = switch ($State) {
    'ON'      { 'Yellow' }
    'OFF'     { 'Green' }
    'UNKNOWN' { 'DarkYellow' }
    default   { 'Cyan' }
  }

  Write-Host ("[{0,-7}] {1}" -f $State, $Name) -ForegroundColor $color
  if ($Detail) { Write-Host "          $Detail" }
  foreach ($reason in $Reasons | Where-Object { $_ }) {
    Write-Host "          Possible cause: $reason" -ForegroundColor DarkYellow
  }
}

function Get-BcdSetting {
  param([string[]]$Lines, [string]$Name)
  $line = $Lines | Where-Object { $_ -match "^\s*$([regex]::Escape($Name))\s+" } | Select-Object -First 1
  if ($line -match "^\s*\S+\s+(.+?)\s*$") { return $Matches[1] }
  return $null
}

$isAdmin = Test-IsAdministrator
$dgPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard'
$helloPath = "$dgPath\Scenarios\WindowsHello"
$hvciPath = "$dgPath\Scenarios\HypervisorEnforcedCodeIntegrity"
$shadowPath = "$dgPath\Scenarios\KernelShadowStacks"
$lsaPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa'
$policyDgPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeviceGuard'

Write-Host ''
Write-Host 'Windows virtualization security audit' -ForegroundColor Cyan
Write-Host "Time: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Write-Host "Elevated: $isAdmin"
if (-not $isAdmin) {
  Write-Host 'For complete BCD and optional-feature results, rerun PowerShell as Administrator.' -ForegroundColor Yellow
}
Write-Host ''

# Live VBS state
$computerInfo = Get-ComputerInfo -Property HyperVisorPresent
$hypervisorPresent = if ($null -ne $computerInfo) { [bool]$computerInfo.HyperVisorPresent } else { $null }
$deviceGuard = Get-CimInstance -Namespace 'root\Microsoft\Windows\DeviceGuard' -ClassName Win32_DeviceGuard
$vbsStatus = if ($null -ne $deviceGuard) { $deviceGuard.VirtualizationBasedSecurityStatus } else { $null }
$servicesRunning = if ($null -ne $deviceGuard) { @($deviceGuard.SecurityServicesRunning) } else { @() }
$servicesConfigured = if ($null -ne $deviceGuard) { @($deviceGuard.SecurityServicesConfigured) } else { @() }

# Registry configuration
$helloEnabled = Get-RegValue $helloPath 'Enabled'
$keyGuardEnabled = Get-RegValue "$dgPath\Scenarios\KeyGuard\Status" 'KeyGuardEnabled'
$secureKernelRunning = Get-RegValue "$dgPath\Scenarios\KeyGuard\Status" 'IsSecureKernelRunning'
$credGuardRuntime = Get-RegValue "$dgPath\Scenarios\KeyGuard\Status" 'CredGuardEnabled'
$hvciEnabled = Get-RegValue $hvciPath 'Enabled'
$shadowEnabled = Get-RegValue $shadowPath 'Enabled'
$vbsConfigured = Get-RegValue $dgPath 'EnableVirtualizationBasedSecurity'
$vbsPolicy = Get-RegValue $policyDgPath 'EnableVirtualizationBasedSecurity'
$lsaCfg = Get-RegValue $lsaPath 'LsaCfgFlags'
$lsaPolicy = Get-RegValue $policyDgPath 'LsaCfgFlags'
$runAsPpl = Get-RegValue $lsaPath 'RunAsPPL'
$runAsPplBoot = Get-RegValue $lsaPath 'RunAsPPLBoot'

# BCD
$bcdLines = @(& bcdedit.exe /enum '{current}' 2>$null)
$bcdExitCode = $LASTEXITCODE
$hypervisorLaunch = Get-BcdSetting $bcdLines 'hypervisorlaunchtype'
$vsmLaunch = Get-BcdSetting $bcdLines 'vsmlaunchtype'

# Processes and services
$lsaIso = Get-Process -Name LsaIso -ErrorAction SilentlyContinue
$secureSystem = Get-Process -Name SecureSystem -ErrorAction SilentlyContinue
$hvServices = @(Get-Service -Name vmcompute,vmms,hvhost,hvservice -ErrorAction SilentlyContinue |
  Where-Object Status -eq 'Running' | Select-Object -ExpandProperty Name)

$hypervisorReasons = @()
if ($vbsStatus -eq 2) { $hypervisorReasons += 'VBS is running.' }
if ($helloEnabled -eq 1 -or $keyGuardEnabled -eq 1) { $hypervisorReasons += 'Windows Hello VBS/KeyGuard is enabled.' }
if ($hvciEnabled -eq 1) { $hypervisorReasons += 'Memory Integrity/HVCI is enabled.' }
if ($lsaCfg -in 1,2 -or $lsaPolicy -in 1,2 -or $credGuardRuntime -eq 1) { $hypervisorReasons += 'Credential Guard is configured or running.' }
if ($hypervisorLaunch -and $hypervisorLaunch -notmatch '(?i)off') { $hypervisorReasons += "BCD hypervisorlaunchtype is $hypervisorLaunch." }
if ($vsmLaunch -and $vsmLaunch -notmatch '(?i)off') { $hypervisorReasons += "BCD vsmlaunchtype is $vsmLaunch." }
if ($hypervisorPresent -and $hvServices.Count) {
  $hypervisorReasons += "Related service(s) running: $($hvServices -join ', '). Note that a service alone is not proof that the hypervisor is active."
}

$hypervisorState = if ($null -eq $hypervisorPresent) { 'UNKNOWN' } elseif ($hypervisorPresent) { 'ON' } else { 'OFF' }
Write-Status 'Microsoft hypervisor' $hypervisorState `
  "HyperVisorPresent=$hypervisorPresent" $hypervisorReasons

$vbsLabel = switch ($vbsStatus) {
  0 { 'Not enabled' }
  1 { 'Enabled but not running' }
  2 { 'Running' }
  default { "Unknown value: $vbsStatus" }
}
$vbsReasons = @()
if ($vbsPolicy -eq 1 -or $vbsConfigured -eq 1) { $vbsReasons += 'VBS is enabled by registry configuration or policy.' }
if ($helloEnabled -eq 1) { $vbsReasons += 'Windows Hello VBS isolation scenario is enabled.' }
if ($hvciEnabled -eq 1) { $vbsReasons += 'HVCI/Memory Integrity requires VBS.' }
if ($lsaCfg -in 1,2 -or $lsaPolicy -in 1,2) { $vbsReasons += 'Credential Guard requires VBS.' }
$vbsState = if ($null -eq $vbsStatus) { 'UNKNOWN' } elseif ($vbsStatus -eq 2) { 'ON' } elseif ($vbsStatus -eq 0) { 'OFF' } else { 'INFO' }
Write-Status 'Virtualization-based Security (VBS)' $vbsState `
  "Status=$vbsStatus ($vbsLabel); Running=$($servicesRunning -join ','); Configured=$($servicesConfigured -join ',')" $vbsReasons

$helloOn = ($helloEnabled -eq 1 -or $keyGuardEnabled -eq 1 -or $secureKernelRunning -eq 1)
$helloReasons = @()
if ($helloEnabled -eq 1) { $helloReasons += 'DeviceGuard\Scenarios\WindowsHello\Enabled=1.' }
if ($keyGuardEnabled -eq 1) { $helloReasons += 'KeyGuard runtime status reports enabled.' }
Write-Status 'Windows Hello VBS / KeyGuard' $(if ($helloOn) {'ON'} else {'OFF'}) `
  "WindowsHello=$helloEnabled; KeyGuard=$keyGuardEnabled; SecureKernel=$secureKernelRunning" $helloReasons

$credentialGuardOn = ($credGuardRuntime -eq 1 -or $lsaCfg -in 1,2 -or $lsaPolicy -in 1,2 -or $servicesRunning -contains 1)
$credentialReasons = @()
if ($lsaCfg -in 1,2) { $credentialReasons += "LsaCfgFlags=$lsaCfg in the local registry." }
if ($lsaPolicy -in 1,2) { $credentialReasons += "Device Guard policy LsaCfgFlags=$lsaPolicy." }
if ($servicesRunning -contains 1) { $credentialReasons += 'Win32_DeviceGuard reports Credential Guard running (service ID 1).' }
Write-Status 'Credential Guard' $(if ($credentialGuardOn) {'ON'} else {'OFF'}) `
  "Runtime=$credGuardRuntime; LsaCfgFlags=$lsaCfg; Policy=$lsaPolicy" $credentialReasons

$hvciOn = ($hvciEnabled -eq 1 -or $servicesRunning -contains 2)
$hvciReasons = @()
if ($hvciEnabled -eq 1) { $hvciReasons += 'HypervisorEnforcedCodeIntegrity\Enabled=1.' }
if ($servicesRunning -contains 2) { $hvciReasons += 'Win32_DeviceGuard reports HVCI running (service ID 2).' }
Write-Status 'Memory Integrity / HVCI' $(if ($hvciOn) {'ON'} else {'OFF'}) `
  "Configured=$hvciEnabled; service ID 2 running=$($servicesRunning -contains 2)" $hvciReasons

$lsaProtectionOn = ($runAsPpl -in 1,2 -or $runAsPplBoot -in 1,2)
Write-Status 'LSA protection (RunAsPPL)' $(if ($lsaProtectionOn) {'ON'} else {'OFF'}) `
  "RunAsPPL=$runAsPpl; RunAsPPLBoot=$runAsPplBoot" `
  $(if ($lsaProtectionOn) {'LSASS protected-process configuration is enabled; this is separate from VBS unless Credential Guard is also active.'})

Write-Status 'Kernel-mode hardware stack protection' $(if ($shadowEnabled -eq 1) {'ON'} else {'OFF'}) `
  "KernelShadowStacks\Enabled=$shadowEnabled" `
  $(if ($shadowEnabled -eq 1) {'Kernel-mode hardware-enforced stack protection is enabled.'})

Write-Status 'Isolated processes' $(if ($lsaIso -or $secureSystem) {'ON'} else {'OFF'}) `
  "LsaIso=$([bool]$lsaIso); SecureSystem=$([bool]$secureSystem)" `
  $(if ($lsaIso -and -not $credentialGuardOn) {'LsaIso can also be launched by Windows Hello KeyGuard or another isolated trustlet; its presence alone does not prove Credential Guard.'})

$hypervisorLaunchDisplay = if ($null -eq $hypervisorLaunch) { '<not explicitly set or unavailable>' } else { $hypervisorLaunch }
$vsmLaunchDisplay = if ($null -eq $vsmLaunch) { '<not explicitly set or unavailable>' } else { $vsmLaunch }
$bcdState = if ($bcdExitCode -eq 0) { 'INFO' } else { 'UNKNOWN' }
Write-Status 'BCD launch configuration' $bcdState `
  "hypervisorlaunchtype=$hypervisorLaunchDisplay; vsmlaunchtype=$vsmLaunchDisplay"

# Optional features. DISM /English makes state parsing independent of display language.
Write-Host ''
Write-Host 'Windows optional features' -ForegroundColor Cyan
$featureNames = @(
  'Microsoft-Hyper-V-All',
  'Microsoft-Hyper-V-Hypervisor',
  'VirtualMachinePlatform',
  'HypervisorPlatform',
  'Containers-DisposableClientVM',
  'Microsoft-Windows-Subsystem-Linux',
  'Windows-Defender-ApplicationGuard',
  'Containers'
)

if ($isAdmin) {
  $dismOutput = @(& dism.exe /English /Online /Get-Features /Format:Table 2>$null)
  foreach ($feature in $featureNames) {
    $line = $dismOutput | Where-Object { $_ -match "^\s*$([regex]::Escape($feature))\s*\|\s*(.+?)\s*$" } | Select-Object -First 1
    if ($line -match '\|\s*(Enabled|Disabled|Enable Pending|Disable Pending)\s*$') {
      $state = $Matches[1]
      $on = $state -in 'Enabled','Enable Pending'
      Write-Status $feature $(if ($on) {'ON'} else {'OFF'}) "State=$state" `
        $(if ($on) {'This optional Windows component can require or expose Microsoft virtualization capabilities.'})
    } else {
      Write-Status $feature 'UNKNOWN' 'Feature not found or DISM did not return a parseable state.'
    }
  }
} else {
  foreach ($feature in $featureNames) {
    Write-Status $feature 'UNKNOWN' 'Run as Administrator to query optional-feature state.'
  }
}

Write-Host ''
Write-Host 'Interpretation' -ForegroundColor Cyan
if ($hypervisorPresent -eq $false -and $vbsStatus -eq 0 -and -not $lsaIso -and -not $secureSystem) {
  Write-Host 'PASS: Hypervisor, VBS, SecureSystem, and LsaIso are not running.' -ForegroundColor Green
} elseif ($hypervisorPresent -eq $true -or $vbsStatus -in 1, 2 -or $lsaIso -or $secureSystem) {
  Write-Host 'ATTENTION: One or more virtualization-security components are configured or active. Review the possible causes above.' -ForegroundColor Yellow
} else {
  Write-Host 'INCOMPLETE: No active component was confirmed, but one or more required data sources were unavailable.' -ForegroundColor DarkYellow
}
Write-Host 'Note: Task Manager may show CPU virtualization as Enabled when BIOS/UEFI virtualization is available; that alone does not mean Hyper-V or VBS is running.'
Write-Host 'Note: CBS (Component-Based Servicing) is Windows component maintenance infrastructure, not a VBS security feature.'
