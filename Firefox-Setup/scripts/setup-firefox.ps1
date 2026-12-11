[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Workspace
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$sourceArchive = Join-Path $Workspace 'Firefox\Firefox.zip'

if (-not (Test-Path -LiteralPath $sourceArchive -PathType Leaf)) {
    throw "Firefox profile archive was not found: $sourceArchive"
}

$archiveHeader = Get-Content -LiteralPath $sourceArchive -TotalCount 1 -ErrorAction Stop
if ($archiveHeader -match '^version https://git-lfs.github.com/spec/') {
    throw 'Firefox.zip is a Git LFS pointer instead of the real archive.'
}

# Ensure TLS 1.2+ when downloading the installer on Windows PowerShell 5.1.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# --- Step 1: Uninstall existing Firefox & clear old profile data ---

Write-Host "Uninstalling any existing Firefox..."
$uninstallPaths = @(
    Join-Path $env:ProgramFiles 'Mozilla Firefox\uninstall\helper.exe'
)
if (${env:ProgramFiles(x86)}) {
    $uninstallPaths += Join-Path ${env:ProgramFiles(x86)} 'Mozilla Firefox\uninstall\helper.exe'
}

foreach ($helper in $uninstallPaths) {
    if (Test-Path -LiteralPath $helper) {
        Write-Host "Running uninstaller silently: $helper"
        Start-Process -FilePath $helper -ArgumentList '/S' -Wait -NoNewWindow
    }
}

$roamingDirectory = [Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)
$mozillaDirectory = Join-Path $roamingDirectory 'Mozilla'

if (Test-Path -LiteralPath $mozillaDirectory) {
    Write-Host "Deleting old Mozilla data at $mozillaDirectory"
    Remove-Item -LiteralPath $mozillaDirectory -Recurse -Force -ErrorAction SilentlyContinue
}

# --- Step 2: Fresh Install Firefox 162.0 ---

$targetVersion = '162.0'
$installerUrl = "https://download.mozilla.org/?product=firefox-$targetVersion-SSL&os=win64&lang=en-US"
$installerPath = Join-Path ([System.IO.Path]::GetTempPath()) "Firefox-Setup-$targetVersion.exe"

Write-Host "Downloading Firefox $targetVersion installer from Mozilla..."
try {
    $previousProgressPreference = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        Invoke-WebRequest -Uri $installerUrl -OutFile $installerPath -UseBasicParsing
    }
    finally {
        $ProgressPreference = $previousProgressPreference
    }

    if (-not (Test-Path -LiteralPath $installerPath -PathType Leaf)) {
        throw "Downloaded Firefox installer was not found: $installerPath"
    }

    Write-Host "Installing Firefox $targetVersion silently..."
    $process = Start-Process `
        -FilePath $installerPath `
        -ArgumentList '/S' `
        -NoNewWindow `
        -Wait `
        -PassThru

    if ($process.ExitCode -ne 0) {
        throw "Firefox installation failed with installer exit code $($process.ExitCode)."
    }
}
finally {
    if (Test-Path -LiteralPath $installerPath -PathType Leaf) {
        Remove-Item -LiteralPath $installerPath -Force -ErrorAction SilentlyContinue
    }
}

$firefoxCandidates = @(
    (Join-Path $env:ProgramFiles 'Mozilla Firefox\firefox.exe')
)

if (${env:ProgramFiles(x86)}) {
    $firefoxCandidates += Join-Path ${env:ProgramFiles(x86)} 'Mozilla Firefox\firefox.exe'
}

$firefoxExecutable = $firefoxCandidates |
    Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
    Select-Object -First 1

if (-not $firefoxExecutable) {
    throw 'Firefox executable was not found after install.'
}

$firefoxVersion = (Get-Item -LiteralPath $firefoxExecutable).VersionInfo.ProductVersion
Write-Host "Firefox executable: $firefoxExecutable"
Write-Host "Firefox version: $firefoxVersion"

# --- Step 3: Extract the backed-up profile ---

New-Item -ItemType Directory -Path $mozillaDirectory -Force | Out-Null

Write-Host "Extracting Firefox profile archive to $mozillaDirectory"
Expand-Archive -LiteralPath $sourceArchive -DestinationPath $mozillaDirectory -Force

$expectedProfilesIni = Join-Path $mozillaDirectory 'Firefox\profiles.ini'
if (-not (Test-Path -LiteralPath $expectedProfilesIni -PathType Leaf)) {
    throw "Expected profiles.ini was not found after extraction: $expectedProfilesIni"
}

Write-Host 'Firefox profile restored successfully.'

if ($env:GITHUB_OUTPUT) {
    "firefox_executable=$firefoxExecutable" |
        Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
    "firefox_version=$firefoxVersion" |
        Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
}
