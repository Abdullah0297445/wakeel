#Requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$NoWinget
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$AwVersion = '0.14.4'
$AwSetupSha256 = 'EB1437B1876FBB72907EEC74ABC4383C22BA64127A1F9CEF422E0C0EC3A77CFA'
$WingetId = 'ActivityWatch.ActivityWatch'
$SetupUrl = "https://github.com/ActivityWatch/activitywatch/releases/download/v$AwVersion/activitywatch-v$AwVersion-windows-x86_64-setup.exe"
$UninstallKeyName = '{F226B8F4-3244-46E6-901D-0CE8035423E4}_is1'
$RunKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$RunValueName = 'ActivityWatch'
$AwProcessNames = @('aw-qt', 'aw-server', 'aw-server-rust', 'aw-watcher-afk', 'aw-watcher-window',
                    'aw-watcher-input', 'aw-notify', 'aw-sync')

function Write-Step([string]$Message) {
    Write-Host $Message
}

function Get-InstalledActivityWatch {
    $roots = @(
        @{ Scope = 'user';    Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall' },
        @{ Scope = 'machine'; Path = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall' },
        @{ Scope = 'machine'; Path = 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall' }
    )
    foreach ($root in $roots) {
        $key = Join-Path $root.Path $UninstallKeyName
        if (-not (Test-Path -LiteralPath $key)) { continue }
        $props = Get-ItemProperty -LiteralPath $key
        $version = $null
        $location = $null
        if ($props.PSObject.Properties['DisplayVersion']) { $version = [string]$props.DisplayVersion }
        if ($props.PSObject.Properties['InstallLocation']) { $location = [string]$props.InstallLocation }
        if (-not $location -and $props.PSObject.Properties['Inno Setup: App Path']) {
            $location = [string]$props.'Inno Setup: App Path'
        }
        return [pscustomobject]@{ Scope = $root.Scope; Version = $version; Location = $location }
    }
    return $null
}

function Compare-AwVersion([string]$A, [string]$B) {
    $va = $null
    $vb = $null
    if (-not [version]::TryParse($A, [ref]$va)) { return -1 }
    if (-not [version]::TryParse($B, [ref]$vb)) { return 1 }
    return $va.CompareTo($vb)
}

function Get-AwExe($Installed) {
    $location = $null
    if ($Installed) { $location = $Installed.Location }
    if (-not $location) { $location = Join-Path $env:LOCALAPPDATA 'Programs\ActivityWatch' }
    return Join-Path $location 'aw-qt.exe'
}

function Close-ActivityWatch {
    $running = @(Get-Process -Name $AwProcessNames -ErrorAction SilentlyContinue)
    if ($running.Count -gt 0) {
        Write-Step 'Stopping the running ActivityWatch so it can be replaced'
        $running | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
    }
}

function Install-WithWinget {
    $winget = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
    if (-not $winget) {
        Write-Step 'winget is not available; using the installer from GitHub'
        return $false
    }
    Write-Step "Installing ActivityWatch $AwVersion with winget ($WingetId)"
    & $winget.Source install --id $WingetId --exact --version $AwVersion --scope user --source winget `
        --silent --accept-package-agreements --accept-source-agreements
    $code = $LASTEXITCODE
    if ($code -ne 0) {
        Write-Step "winget stopped with exit code $code; using the installer from GitHub instead"
        return $false
    }
    return $true
}

function Install-FromGitHub {
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('activitywatch-install-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $dir | Out-Null
    try {
        $setup = Join-Path $dir "activitywatch-v$AwVersion-windows-x86_64-setup.exe"
        Write-Step "Downloading $SetupUrl"
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $SetupUrl -OutFile $setup -UseBasicParsing
        $actual = (Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash
        if ($actual -ne $AwSetupSha256) {
            throw "Checksum mismatch for the installer: expected $AwSetupSha256, got $actual. Nothing was installed."
        }
        Write-Step 'Running the installer for your account only'
        $arguments = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-', '/CURRENTUSER')
        $process = Start-Process -FilePath $setup -ArgumentList $arguments -Wait -PassThru
        if ($process.ExitCode -ne 0) {
            throw "The ActivityWatch installer stopped with exit code $($process.ExitCode)."
        }
    }
    finally {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($env:OS -ne 'Windows_NT') {
    throw 'This script is for Windows; see the README for macOS and Linux.'
}
if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') {
    Write-Step 'This PC has an ARM processor. ActivityWatch has no ARM build of this version, so Windows runs the x64 build under emulation.'
}

$changed = $false
$installed = Get-InstalledActivityWatch

if ($installed -and (Compare-AwVersion $installed.Version $AwVersion) -ge 0) {
    if ((Compare-AwVersion $installed.Version $AwVersion) -eq 0) {
        Write-Step "ActivityWatch $($installed.Version) is already installed"
    }
    else {
        Write-Step "ActivityWatch $($installed.Version) is installed, newer than the pinned $AwVersion; leaving it"
    }
}
elseif ($installed -and $installed.Scope -eq 'machine') {
    throw ("ActivityWatch $($installed.Version) is installed for all users of this PC, and only an " +
           'administrator can upgrade it. Ask one to upgrade or uninstall it, then run this again.')
}
else {
    if ($installed) { Close-ActivityWatch }

    $done = $false
    if (-not $NoWinget) {
        $done = Install-WithWinget
        if ($done) {
            $check = Get-InstalledActivityWatch
            if (-not $check -or (Compare-AwVersion $check.Version $AwVersion) -lt 0) {
                Write-Step "winget finished but ActivityWatch $AwVersion is not registered; using the installer from GitHub"
                $done = $false
            }
        }
    }
    if (-not $done) { Install-FromGitHub }

    $installed = Get-InstalledActivityWatch
    if (-not $installed -or (Compare-AwVersion $installed.Version $AwVersion) -lt 0) {
        throw "The installer finished, but Windows does not list ActivityWatch $AwVersion as installed."
    }
    $changed = $true
    Write-Step "Installed ActivityWatch $($installed.Version)"
}

$exe = Get-AwExe $installed
if (-not (Test-Path -LiteralPath $exe)) {
    throw "$exe is missing. Uninstall ActivityWatch from Settings, Apps, then run this again."
}

$shortcut = Join-Path ([Environment]::GetFolderPath('Startup')) 'ActivityWatch.lnk'
$runValue = Get-ItemProperty -LiteralPath $RunKey -Name $RunValueName -ErrorAction SilentlyContinue

if (Test-Path -LiteralPath $shortcut) {
    Write-Step "Start at login unchanged: $shortcut"
}
elseif ($runValue) {
    Write-Step "Start at login unchanged: $RunKey\$RunValueName"
}
else {
    if (-not (Test-Path -LiteralPath $RunKey)) { New-Item -Path $RunKey -Force | Out-Null }
    New-ItemProperty -LiteralPath $RunKey -Name $RunValueName -PropertyType String -Value ('"' + $exe + '"') -Force | Out-Null
    $changed = $true
    Write-Step "Start at login written: $RunKey\$RunValueName"
}

if (Get-Process -Name 'aw-qt' -ErrorAction SilentlyContinue) {
    Write-Step 'ActivityWatch is already running'
}
else {
    Start-Process -FilePath $exe
    Write-Step 'Started ActivityWatch'
}

Write-Step ''
if (-not $changed) {
    Write-Step "Nothing to change: ActivityWatch $AwVersion was already installed and set to start at login."
}
Write-Step 'Check it works: open http://localhost:5600 in a browser.'
