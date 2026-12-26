#Requires -Version 7.0
param([string]$Dotnet = 'dotnet', [string]$Archive)
$ErrorActionPreference = 'Stop'
$zipHash = 'D72F0B76732F46969073000570620E7E06FD72E7360817AFAE90183E438BE92D'
$dllHash = '7C8124C76E00494C8960B21F88FA55387E9677A0FEE90FD36895363A09C5BE28'
$source = 'https://github.com/kuladun404/Call-to-Arms-Gates-of-hell-4K-UI-Fix-AI/releases/download/v2.0/GoH-UI4K-2.0-2026.11.20-491f4a9.zip'
$vendor = New-Item -ItemType Directory -Force -Path (Join-Path $PSScriptRoot 'vendor')
$module = Join-Path $vendor.FullName 'ui4k.bin'
if ($Archive -or !(Test-Path -LiteralPath $module) -or (Get-FileHash -LiteralPath $module).Hash -ne $dllHash) {
    if (!$Archive) {
        $tempDir = New-Item -ItemType Directory -Force -Path (Join-Path $PSScriptRoot '../../../.temp/gem-kit')
        $Archive = Join-Path $tempDir.FullName 'ui4k-v2.0.zip'
        Invoke-WebRequest -Uri $source -OutFile $Archive
    }
    if ((Get-FileHash -LiteralPath $Archive).Hash -ne $zipHash) { throw 'UI4K 压缩包校验失败' }
    $zip = [IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $Archive).Path)
    try {
        $entry = $zip.GetEntry('binaries/x64/d3d11.dll')
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $module, $true)
    } finally { $zip.Dispose() }
}
if ((Get-FileHash -LiteralPath $module).Hash -ne $dllHash) { throw 'UI4K 组件校验失败' }
& $Dotnet publish (Join-Path $PSScriptRoot 'GemKit.csproj') -c Release -o (Join-Path $PSScriptRoot 'dist') --nologo
if ($LASTEXITCODE) { throw '发布失败' }
