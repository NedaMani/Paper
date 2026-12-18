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
        $(if (${env:ProgramFiles(x86)}) { Join-Path ${env:ProgramFiles(x86)} "gs\*\bin" }),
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
    $outputLines = @()
    & winget @wingetArgs 2>&1 | Tee-Object -Variable outputLines | Out-Host
    $code = $LASTEXITCODE
    $outputText = ($outputLines | ForEach-Object { $_.ToString() }) -join "`n"

    # 0 = installed
    # -1978335189 (0x8A15002B) = already installed with no applicable upgrade
    # -1978335183 (0x8A150031) = package already installed
    if ($code -eq 0 -or $code -eq -1978335189 -or $code -eq -1978335183) {
        Refresh-SessionPath
        return
    }

    # -1978335212 (0x8A150014) = APPINSTALLER_CLI_ERROR_NO_APPLICATIONS_FOUND
    if ($code -eq -1978335212 -or $outputText -match 'No package found matching input criteria') {
        throw "WinGet package '$Id' ($DisplayName) was not found in the configured sources (exit code $code). Run 'winget source update' and 'winget search $DisplayName' to check if the package ID has changed."
    }

    # -1978335216 (0x8A150010) = ADMIN_REQUIRED, -1978335215 (0x8A150011) = USER_CANCELLED, 5 = ERROR_ACCESS_DENIED
    if ($code -in @(-1978335216, -1978335215, 5) -or $outputText -match 'Access is denied|requires elevation|Run as administrator') {
        throw "Permission denied or elevation required while installing $DisplayName ($Id) (exit code $code). Re-run PowerShell as Administrator and retry."
    }

    # -1978335226 (0x8A150006) = DOWNLOAD_FAILED, -1978335197 (0x8A150023) = SOURCE_DATA_INTEGRITY, -1978335177 (0x8A150037) = NO_INTERNET_CONNECTION
    if ($code -in @(-1978335226, -1978335197, -1978335177) -or $outputText -match 'no internet|network|timed out|connection|download failed|HTTP status') {
        throw "Network or download failure while installing $DisplayName ($Id) (exit code $code). Check your internet connection, proxy/firewall settings, or run 'winget source update' and retry."
    }

    throw "Installation of $DisplayName ($Id) failed with WinGet exit code $code. Check the setup log at '$LogFile' for details."
}

function Find-GhostscriptExecutable {
    foreach ($cmdName in @("gswin64c", "gswin32c", "gs")) {
        $cmd = Get-Command $cmdName -ErrorAction SilentlyContinue
        if ($cmd) {
            return $cmd.Source
        }
    }

    $candidateDirs = New-Object 'System.Collections.Generic.List[string]'
    $gsRootPatterns = @((Join-Path $env:ProgramFiles "gs\*\bin"))
    if (${env:ProgramFiles(x86)}) {
        $gsRootPatterns += (Join-Path ${env:ProgramFiles(x86)} "gs\*\bin")
    }
    foreach ($pattern in $gsRootPatterns) {
        Get-Item -Path $pattern -ErrorAction SilentlyContinue |
            Where-Object { $_.PSIsContainer } |
            Sort-Object FullName -Descending |
            ForEach-Object { $candidateDirs.Add($_.FullName) }
    }

    $regPaths = @(
        "HKLM:\SOFTWARE\Artifex\GPL Ghostscript\*",
        "HKLM:\SOFTWARE\GPL Ghostscript\*",
        "HKLM:\SOFTWARE\WOW6432Node\Artifex\GPL Ghostscript\*",
        "HKLM:\SOFTWARE\WOW6432Node\GPL Ghostscript\*",
        "HKCU:\SOFTWARE\Artifex\GPL Ghostscript\*",
        "HKCU:\SOFTWARE\GPL Ghostscript\*"
    )
    foreach ($regPattern in $regPaths) {
        Get-ItemProperty -Path $regPattern -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.GS_DLL) {
                $dllDir = Split-Path -Parent $_.GS_DLL
                if ($dllDir -and (Test-Path -LiteralPath $dllDir)) {
                    $candidateDirs.Add($dllDir)
                }
            }
        }
    }

    foreach ($dir in $candidateDirs) {
        foreach ($exeName in @("gswin64c.exe", "gswin32c.exe", "gs.exe")) {
            $exePath = Join-Path $dir $exeName
            if (Test-Path -LiteralPath $exePath) {
                Add-UserPathEntry -Dir $dir
                return $exePath
            }
        }
    }

    return $null
}

function Get-GhostscriptAssetPattern {
    $arch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture
    switch ($arch) {
        "X64"   { return @{ Pattern = '^gs\d+w64\.exe$'; Label = "Windows x64 (64-bit)" } }
        "Arm64" { return @{ Pattern = '^gs\d+w64\.exe$'; Label = "Windows ARM64 (via x64 installer)" } }
        "X86"   { return @{ Pattern = '^gs\d+w32\.exe$'; Label = "Windows x86 (32-bit)" } }
        default {
            if ([Environment]::Is64BitOperatingSystem) {
                return @{ Pattern = '^gs\d+w64\.exe$'; Label = "64-bit Windows ($arch)" }
            }
            return @{ Pattern = '^gs\d+w32\.exe$'; Label = "32-bit Windows ($arch)" }
        }
    }
}

function Install-GhostscriptWindows {
    $existingGs = Find-GhostscriptExecutable
    if ($existingGs) {
        $verOut = (& $existingGs --version 2>$null)
        if ($LASTEXITCODE -eq 0 -and $verOut) {
            Write-Log "Existing Ghostscript detected ($existingGs, version $($verOut.Trim()))."
            return
        }
        Write-Warning "Found Ghostscript at '$existingGs' but '--version' check failed (exit code $LASTEXITCODE); proceeding with installer."
    }

    Enable-Tls12
    $releaseApi = "https://api.github.com/repos/ArtifexSoftware/ghostpdl-downloads/releases/latest"
    Write-Log "Querying official Artifex Ghostscript releases ($releaseApi)..."
    try {
        $release = Invoke-RestMethod -Uri $releaseApi -Headers @{ "User-Agent" = "Paper-Bootstrap" }
    } catch {
        throw "Network failure querying Ghostscript releases at '$releaseApi': $($_.Exception.Message). Check your internet connection, proxy/firewall, or GitHub API rate limit and retry."
    }

    $archInfo = Get-GhostscriptAssetPattern
    $asset = $release.assets | Where-Object { $_.name -match $archInfo.Pattern } | Select-Object -First 1
    if (-not $asset) {
        throw "Could not find a Ghostscript installer matching '$($archInfo.Pattern)' for $($archInfo.Label) in release '$($release.tag_name)'."
    }

    $gsCacheDir = Join-Path $RepoRoot ".cache\ghostscript"
    New-Item -ItemType Directory -Force -Path $gsCacheDir | Out-Null
    $installerPath = Join-Path $gsCacheDir $asset.name
    $installerPart = "$installerPath.part"

    $expectedSha512 = $null
    $shaAsset = $release.assets | Where-Object { $_.name -eq "SHA512SUMS" } | Select-Object -First 1
    if ($shaAsset) {
        try {
            $shaRaw = Invoke-RestMethod -Uri $shaAsset.browser_download_url -Headers @{ "User-Agent" = "Paper-Bootstrap" }
            $shaText = if ($shaRaw -is [byte[]]) { [System.Text.Encoding]::UTF8.GetString($shaRaw) } else { [string]$shaRaw }
            foreach ($line in ($shaText -split "`r?`n")) {
                if ($line -match '^([0-9a-fA-F]{128})\s+\*?(.+)$' -and $Matches[2].Trim() -eq $asset.name) {
                    $expectedSha512 = $Matches[1].ToLowerInvariant()
                    break
                }
            }
        } catch {
            Write-Warning "Could not fetch SHA512SUMS for verification: $($_.Exception.Message)"
        }
    }

    if ((Test-Path -LiteralPath $installerPath) -and $expectedSha512) {
        $cachedHash = (Get-FileHash -LiteralPath $installerPath -Algorithm SHA512).Hash.ToLowerInvariant()
        if ($cachedHash -ne $expectedSha512) {
            Write-Log "Cached $($asset.name) failed SHA-512 check; re-downloading..."
            Remove-Item -LiteralPath $installerPath -Force -ErrorAction SilentlyContinue
        }
    }

    if (-not (Test-Path -LiteralPath $installerPath)) {
        Write-Log "Downloading Ghostscript $($release.tag_name) ($($asset.name)) for $($archInfo.Label)..."
        if (Test-Path -LiteralPath $installerPart) {
            Remove-Item -LiteralPath $installerPart -Force -ErrorAction SilentlyContinue
        }
        try {
            Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $installerPart -Headers @{ "User-Agent" = "Paper-Bootstrap" }
            Move-Item -LiteralPath $installerPart -Destination $installerPath -Force
        } catch {
            Remove-Item -LiteralPath $installerPart -Force -ErrorAction SilentlyContinue
            throw "Network failure downloading Ghostscript installer '$($asset.browser_download_url)': $($_.Exception.Message)"
        }

        if ($expectedSha512) {
            $actualHash = (Get-FileHash -LiteralPath $installerPath -Algorithm SHA512).Hash.ToLowerInvariant()
            if ($actualHash -ne $expectedSha512) {
                Remove-Item -LiteralPath $installerPath -Force -ErrorAction SilentlyContinue
                throw "SHA-512 checksum mismatch for '$($asset.name)' (expected $expectedSha512, got $actualHash). The corrupted file was removed; re-run .\setup.ps1 to retry."
            }
        }
    } else {
        Write-Log "Using cached Ghostscript installer: $installerPath"
    }

    # Artifex disabled silent (/S) installation in AGPL Ghostscript 10.01.0+ Windows installers.
    Write-Log "Launching official Ghostscript installer ($($asset.name))."
    Write-Log "Note: Artifex AGPL 10.01.0+ installers do not support silent (/S) mode; please complete the installer wizard."
    try {
        $proc = Start-Process -FilePath $installerPath -Wait -PassThru
    } catch [System.ComponentModel.Win32Exception] {
        $win32Code = $_.Exception.NativeErrorCode
        if ($win32Code -in @(1223, 5, 740)) {
            throw "Permission denied or UAC prompt cancelled while launching Ghostscript installer (Win32 error $win32Code). Re-run PowerShell as Administrator or accept the UAC prompt."
        }
        throw "Failed to launch Ghostscript installer '$installerPath' (Win32 error $win32Code): $($_.Exception.Message)"
    }

    if ($proc.ExitCode -ne 0) {
        throw "Ghostscript installer exited with code $($proc.ExitCode). If you cancelled the wizard, re-run .\setup.ps1 to resume without re-downloading."
    }

    Refresh-SessionPath
    $installedGs = Find-GhostscriptExecutable
    if (-not $installedGs) {
        throw "Ghostscript installation completed, but neither gswin64c.exe nor gswin32c.exe was found on PATH, in Program Files\gs, or in the Windows Registry. Add Ghostscript's bin directory to PATH and re-run .\setup.ps1."
    }

    $gsVer = (& $installedGs --version 2>$null)
    if ($LASTEXITCODE -ne 0 -or -not $gsVer) {
        throw "Ghostscript executable '$installedGs' failed verification ('--version' exited with code $LASTEXITCODE)."
    }
    Write-Log "Verified Ghostscript: $installedGs (version $($gsVer.Trim()))"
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
    Install-GhostscriptWindows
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
