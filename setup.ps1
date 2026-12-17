#Requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    throw "setup.ps1 is for Windows 11. On Linux/macOS, run ./setup.sh instead."
}

$RepoRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$LogDir = Join-Path $RepoRoot ".cache\logs"
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$Timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$LogFile = Join-Path $LogDir "setup-$Timestamp.log"

$TranscriptStarted = $false
try {
    Start-Transcript -LiteralPath $LogFile -Append | Out-Null
    $TranscriptStarted = $true
} catch {
    Write-Warning "Could not start transcript logging at '$LogFile': $($_.Exception.Message)"
}

function Write-Log {
    param([string]$Message)
    Write-Host "[setup] $Message"
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Enable-Tls12 {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    }
}

function Add-UserPathEntry {
    param([string]$Dir)
    if (-not (Test-Path -LiteralPath $Dir)) { return }
    $resolved = (Resolve-Path -LiteralPath $Dir).Path.TrimEnd('\')
    $currentUserPath = [Environment]::GetEnvironmentVariable("Path", "User")
    $parts = @()
    if ($currentUserPath) {
        $parts = $currentUserPath -split ';' | Where-Object { $_ -and $_.Trim() -ne '' }
    }
    $exists = $false
    foreach ($p in $parts) {
        if ($p.TrimEnd('\') -ieq $resolved) {
            $exists = $true
            break
        }
    }
    if (-not $exists) {
        $newUserPath = if ($parts.Count -gt 0) { ($parts + $resolved) -join ';' } else { $resolved }
        [Environment]::SetEnvironmentVariable("Path", $newUserPath, "User")
    }
    $sessionParts = $env:PATH -split ';' | Where-Object { $_ -and $_.Trim() -ne '' }
    $inSession = $false
    foreach ($p in $sessionParts) {
        if ($p.TrimEnd('\') -ieq $resolved) {
            $inSession = $true
            break
        }
    }
    if (-not $inSession) {
        $env:PATH = "$resolved;$env:PATH"
    }
}

function Refresh-SessionPath {
    $machinePath = [Environment]::GetEnvironmentVariable("Path", "Machine")
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    $combined = @($userPath, $machinePath) -join ';'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $clean = New-Object 'System.Collections.Generic.List[string]'
    foreach ($entry in ($combined -split ';')) {
        $trimmed = $entry.Trim()
        if ($trimmed -and $seen.Add($trimmed)) {
            $clean.Add($trimmed)
        }
    }
    $env:PATH = $clean -join ';'

    $probePatterns = @(
        (Join-Path $env:USERPROFILE ".local\bin"),
        (Join-Path $env:LOCALAPPDATA "Programs\uv"),
        (Join-Path $env:ProgramFiles "nodejs"),
        "C:\Strawberry\perl\bin",
        "C:\Strawberry\c\bin",
        (Join-Path $env:ProgramFiles "Pandoc"),
        (Join-Path $env:ProgramFiles "Inkscape\bin"),
        (Join-Path $env:ProgramFiles "gs\*\bin"),
        "C:\texlive\*\bin\windows",
        "C:\texlive\*\bin\win32",
        (Join-Path $env:LOCALAPPDATA "texlive\*\bin\windows"),
        (Join-Path $env:LOCALAPPDATA "texlive\*\bin\win32"),
        (Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Packages\oschwartz10612.Poppler*\*\Library\bin"),
        (Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links")
    )
    foreach ($pattern in $probePatterns) {
        $foundDirs = Get-Item -Path $pattern -ErrorAction SilentlyContinue
        foreach ($m in $foundDirs) {
            if ($m.PSIsContainer) {
                Add-UserPathEntry -Dir $m.FullName
            }
        }
    }
}

function Test-NodeMinVersion {
    $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
    if (-not $nodeCmd) { return $false }
    try {
        $verRaw = (& $nodeCmd.Source --version).Trim().TrimStart('v')
        $parts = ($verRaw -split '-')[0] -split '\.'
        $major = [int]$parts[0]
        $minor = [int]$parts[1]
        return ($major -gt 22) -or ($major -eq 22 -and $minor -ge 20)
    } catch {
        return $false
    }
}

function Ensure-WinGet {
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        return
    }
    Write-Log "winget not found; attempting official Microsoft.WinGet.Client bootstrap..."
    Enable-Tls12
    try {
        if (-not (Get-PackageProvider -Name NuGet -ErrorAction SilentlyContinue)) {
            Install-PackageProvider -Name NuGet -Force -Scope CurrentUser | Out-Null
        }
        if (-not (Get-Module -ListAvailable -Name Microsoft.WinGet.Client)) {
            Install-Module -Name Microsoft.WinGet.Client -Force -Repository PSGallery -Scope CurrentUser | Out-Null
        }
        Import-Module -Name Microsoft.WinGet.Client
        Repair-WinGetPackageManager | Out-Null
        Refresh-SessionPath
    } catch {
        Write-Warning "Microsoft.WinGet.Client repair failed: $($_.Exception.Message)"
    }

    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        throw "winget is unavailable and automatic bootstrap failed. Install 'App Installer' from Microsoft Store or run PowerShell as Administrator and retry."
    }
}

function Install-WingetPackage {
    param(
        [string]$Id,
        [string]$DisplayName
    )
    Write-Log "Installing $DisplayName ($Id) via winget..."
    $wingetArgs = @(
        "install", "-e", "--id", $Id,
        "--accept-package-agreements", "--accept-source-agreements",
        "--silent", "--disable-interactivity"
    )
    & winget @wingetArgs
    $code = $LASTEXITCODE
    # 0 = installed, -1978335189 (0x8A15002B) = already installed with no upgrade
    if ($code -ne 0 -and $code -ne -1978335189) {
        throw "winget failed installing $DisplayName ($Id) with exit code $code. If elevation is required, rerun PowerShell as Administrator."
    }
    Refresh-SessionPath
}

function Install-FullTeXLiveWindows {
    $hasAll = (Get-Command xelatex -ErrorAction SilentlyContinue) -and
              (Get-Command latexmk -ErrorAction SilentlyContinue) -and
              (Get-Command biber -ErrorAction SilentlyContinue) -and
              (Get-Command bibtex -ErrorAction SilentlyContinue) -and
              (Get-Command chktex -ErrorAction SilentlyContinue) -and
              (Get-Command latexindent -ErrorAction SilentlyContinue)
    if ($hasAll) {
        $xeCheck = & kpsewhich xepersian.sty 2>$null
        if ($LASTEXITCODE -eq 0 -and $xeCheck) {
            Write-Log "Existing full TeX Live detected ($((Get-Command xelatex).Source))."
            return
        }
    }

    Write-Log "Installing full TeX Live from CTAN (this may take significant time and disk space)..."
    Enable-Tls12
    $tlWorkDir = Join-Path $RepoRoot ".cache\install-tl"
    New-Item -ItemType Directory -Force -Path $tlWorkDir | Out-Null
    $zipPath = Join-Path $tlWorkDir "install-tl.zip"
    $extractDir = Join-Path $tlWorkDir "unpacked"

    $zipPartPath = "$zipPath.part"
    if (-not (Test-Path -LiteralPath $zipPath)) {
        if (Test-Path -LiteralPath $zipPartPath) { Remove-Item -LiteralPath $zipPartPath -Force }
        Invoke-WebRequest -Uri "https://mirror.ctan.org/systems/texlive/tlnet/install-tl.zip" -OutFile $zipPartPath
        Move-Item -LiteralPath $zipPartPath -Destination $zipPath -Force
    }
    if (Test-Path -LiteralPath $extractDir) {
        Remove-Item -LiteralPath $extractDir -Recurse -Force
    }
    try {
        Expand-Archive -LiteralPath $zipPath -DestinationPath $extractDir -Force
    } catch {
        Write-Log "Cached install-tl.zip failed extraction; re-downloading..."
        Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
        Invoke-WebRequest -Uri "https://mirror.ctan.org/systems/texlive/tlnet/install-tl.zip" -OutFile $zipPartPath
        Move-Item -LiteralPath $zipPartPath -Destination $zipPath -Force
        Expand-Archive -LiteralPath $zipPath -DestinationPath $extractDir -Force
    }

    $batFile = Get-ChildItem -LiteralPath $extractDir -Recurse -Filter "install-tl-windows.bat" | Select-Object -First 1
    if (-not $batFile) {
        throw "Could not find install-tl-windows.bat inside extracted install-tl.zip."
    }

    $tlRoot = $batFile.Directory.FullName
    $releaseYear = (Get-Date).Year.ToString()
    $tlConfig = Join-Path $tlRoot "tlpkg\TeXLive\TLConfig.pm"
    if (Test-Path -LiteralPath $tlConfig) {
        $cfgText = Get-Content -LiteralPath $tlConfig -Raw
        if ($cfgText -match 'ReleaseYear\s*=\s*(\d{4})') {
            $releaseYear = $Matches[1]
        }
    }

    $isAdmin = Test-IsAdministrator
    $texBase = if ($isAdmin) { "C:/texlive" } else { ($env:LOCALAPPDATA -replace '\\', '/') + "/texlive" }
    $texDir = "$texBase/$releaseYear"
    $texDirNative = $texDir -replace '/', '\'
    if ((Test-Path -LiteralPath $texDirNative) -and -not (Test-Path -LiteralPath (Join-Path $texDirNative "bin\windows\xelatex.exe")) -and -not (Test-Path -LiteralPath (Join-Path $texDirNative "bin\win32\xelatex.exe"))) {
        Write-Log "Cleaning incomplete previous TeX Live directory at $texDirNative..."
        Remove-Item -LiteralPath $texDirNative -Recurse -Force
    }
    $multiUser = if ($isAdmin) { "1" } else { "0" }
    $profilePath = Join-Path $tlWorkDir "texlive.profile"

    $profileLines = @(
        "selected_scheme scheme-full",
        "TEXDIR $texDir",
        "TEXMFLOCAL $texBase/texmf-local",
        "TEXMFSYSVAR $texDir/texmf-var",
        "TEXMFSYSCONFIG $texDir/texmf-config",
        "TEXMFVAR ~/.texlive$releaseYear/texmf-var",
        "TEXMFCONFIG ~/.texlive$releaseYear/texmf-config",
        "TEXMFHOME ~/texmf",
        "binary_win32 1",
        "option_adjustrepo 1",
        "option_autobackup 0",
        "option_desktop_integration 0",
        "option_file_assocs 0",
        "option_fmt 1",
        "option_menu_integration 0",
        "option_path 1",
        "option_w32_multi_user $multiUser"
    ) -join "`n"
    [System.IO.File]::WriteAllText($profilePath, "$profileLines`n", (New-Object System.Text.UTF8Encoding $false))

    Push-Location -LiteralPath $tlRoot
    try {
        & $batFile.FullName --no-gui --profile $profilePath
        if ($LASTEXITCODE -ne 0) {
            throw "TeX Live unattended installer failed with exit code $LASTEXITCODE."
        }
    } finally {
        Pop-Location
    }

    Refresh-SessionPath
    $winBin = ($texDir -replace '/', '\') + "\bin\windows"
    $win32Bin = ($texDir -replace '/', '\') + "\bin\win32"
    if (Test-Path -LiteralPath $winBin) { Add-UserPathEntry -Dir $winBin }
    elseif (Test-Path -LiteralPath $win32Bin) { Add-UserPathEntry -Dir $win32Bin }
}

Push-Location -LiteralPath $RepoRoot
try {
    Write-Log "Starting Paper environment bootstrap (Windows / $([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture))"
    Write-Log "Repository root: $RepoRoot"
    Write-Log "Log file: $LogFile"

    Refresh-SessionPath

    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        throw "git is required on PATH before running setup.ps1."
    }

    Ensure-WinGet

    if (-not (Get-Command uv -ErrorAction SilentlyContinue)) {
        try {
            Install-WingetPackage -Id "astral-sh.uv" -DisplayName "uv"
        } catch {
            Write-Log "winget uv install failed; falling back to official Astral installer..."
            Enable-Tls12
            Invoke-RestMethod -Uri "https://astral.sh/uv/install.ps1" | Invoke-Expression
            Refresh-SessionPath
        }
    }
    if (-not (Get-Command uv -ErrorAction SilentlyContinue)) {
        throw "uv installation failed or is not on PATH."
    }

    if (-not (Test-NodeMinVersion) -or -not (Get-Command npm.cmd -ErrorAction SilentlyContinue) -or -not (Get-Command npx.cmd -ErrorAction SilentlyContinue)) {
        Install-WingetPackage -Id "OpenJS.NodeJS.LTS" -DisplayName "Node.js LTS"
    }

    if (-not (Get-Command perl -ErrorAction SilentlyContinue)) {
        Install-WingetPackage -Id "StrawberryPerl.StrawberryPerl" -DisplayName "Strawberry Perl"
    }
    if (-not (Get-Command pandoc -ErrorAction SilentlyContinue)) {
        Install-WingetPackage -Id "JohnMacFarlane.Pandoc" -DisplayName "Pandoc"
    }
    if (-not (Get-Command pdfinfo -ErrorAction SilentlyContinue)) {
        Install-WingetPackage -Id "oschwartz10612.Poppler" -DisplayName "Poppler"
    }
    if (-not (Get-Command gswin64c -ErrorAction SilentlyContinue) -and -not (Get-Command gswin32c -ErrorAction SilentlyContinue) -and -not (Get-Command gs -ErrorAction SilentlyContinue)) {
        Install-WingetPackage -Id "ArtifexSoftware.GhostScript" -DisplayName "Ghostscript"
    }
    if (-not (Get-Command inkscape -ErrorAction SilentlyContinue)) {
        Install-WingetPackage -Id "Inkscape.Inkscape" -DisplayName "Inkscape"
    }
    if (-not (Get-Command rg -ErrorAction SilentlyContinue)) {
        Install-WingetPackage -Id "BurntSushi.ripgrep.MSVC" -DisplayName "ripgrep"
    }

    Install-FullTeXLiveWindows

    $pyVerFile = Join-Path $RepoRoot ".python-version"
    if (-not (Test-Path -LiteralPath $pyVerFile)) {
        throw "Missing .python-version in repository root."
    }
    $pyVersion = (Get-Content -LiteralPath $pyVerFile -Raw).Trim()
    Write-Log "Ensuring Python $pyVersion via uv..."
    & uv python install $pyVersion
    if ($LASTEXITCODE -ne 0) { throw "uv python install $pyVersion failed." }

    Write-Log "Syncing Python environment from uv.lock (group: pdf)..."
    & uv sync --frozen --group pdf
    if ($LASTEXITCODE -ne 0) { throw "uv sync --frozen --group pdf failed." }

    Write-Log "Initializing Marker PDF models (CPU fallback compatible)..."
    $markerInit = @"
from marker.ocr.indra import IndraRecognitionPredictor
from marker.models import create_model_dict

indra = IndraRecognitionPredictor(math=True)
_ = indra.engine
models = create_model_dict(load_indra=True, no_server=True)
print("Initialized Marker Indra ONNX models cleanly.")
"@
    & uv run --no-sync python -c $markerInit
    if ($LASTEXITCODE -ne 0) { throw "Marker model initialization failed." }

    Write-Log "Restoring agent skills from skills-lock.json..."
    & npx.cmd --yes skills install --frozen-lockfile
    if ($LASTEXITCODE -ne 0) { throw "npx skills install --frozen-lockfile failed." }
    & npx.cmd --yes skills install --frozen-lockfile -a claude-code
    if ($LASTEXITCODE -ne 0) { throw "npx skills install --frozen-lockfile -a claude-code failed." }

    Write-Log "Running environment verification..."
    & uv run --no-sync python (Join-Path $RepoRoot "scripts\verify_env.py")
    if ($LASTEXITCODE -ne 0) { throw "Environment verification failed." }

    Write-Log "Bootstrap complete!"
    Write-Host ""
    Write-Host "Summary:"
    Write-Host "  - TeX engine: $((Get-Command xelatex).Source)"
    Write-Host "  - Latexmk:    $((Get-Command latexmk).Source)"
    Write-Host "  - uv:         $((Get-Command uv).Source)"
    Write-Host "  - Node.js:    $((Get-Command node).Source) ($(& node --version))"
    Write-Host "  - Python env: $(Join-Path $RepoRoot '.venv')"
    Write-Host "  - PDF output: $(Join-Path $RepoRoot 'build\main.pdf')"
    Write-Host "  - Setup log:  $LogFile"
    Write-Host ""
    Write-Host "Next steps:"
    Write-Host "  - Build paper: latexmk"
    Write-Host "  - Open your preferred AI agent harness in this directory."
} finally {
    if ($TranscriptStarted) {
        try { Stop-Transcript | Out-Null } catch {}
    }
    Pop-Location
}
