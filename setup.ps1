#Requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$VerifyOnly,
    [switch]$NoElevate,
    [switch]$ElevatedChild,
    [string]$CallerWorkingDirectory = "",
    [string]$PreferredTeXLiveBinDir = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    throw "setup.ps1 is for Windows 11. On Linux/macOS, run ./setup.sh instead."
}

$CallerDir = if ($CallerWorkingDirectory -and (Test-Path -LiteralPath $CallerWorkingDirectory)) {
    $CallerWorkingDirectory
} else {
    (Get-Location).Path
}
$RepoRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$ScriptPath = if ($PSCommandPath) { $PSCommandPath } else { $MyInvocation.MyCommand.Path }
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

function Test-ZipArchiveValid {
    param(
        [string]$Path,
        [string]$RequiredEntrySuffix = ""
    )
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    if ((Get-Item -LiteralPath $Path).Length -le 0) { return $false }
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
        try {
            if ($zip.Entries.Count -eq 0) { return $false }
            if ($RequiredEntrySuffix) {
                $matched = $zip.Entries | Where-Object { $_.FullName -like "*$RequiredEntrySuffix" } | Select-Object -First 1
                if (-not $matched) { return $false }
            }
            return $true
        } finally {
            $zip.Dispose()
        }
    } catch {
        return $false
    }
}

function Normalize-TeXLiveTlnetUrl {
    param([string]$MirrorUrl)
    if (-not $MirrorUrl) { return $null }
    $trimmed = $MirrorUrl.Trim().TrimEnd('/')
    if (-not $trimmed) { return $null }
    if ($trimmed -notmatch '^https?://') {
        throw "Invalid CTAN mirror URL '$MirrorUrl'. Expected an http:// or https:// URL."
    }
    if ($trimmed -match '/tlnet$') {
        return $trimmed
    }
    return "$trimmed/systems/texlive/tlnet"
}

function Get-TeXLiveMirrorUrls {
    $rawMirrors = New-Object 'System.Collections.Generic.List[string]'
    foreach ($envName in @("CTAN_MIRROR", "TEXLIVE_MIRROR")) {
        $envVal = [Environment]::GetEnvironmentVariable($envName)
        if ($envVal -and $envVal.Trim()) {
            $rawMirrors.Add((Normalize-TeXLiveTlnetUrl -MirrorUrl $envVal))
        }
    }

    $defaults = @(
        "https://mirror.ctan.org/systems/texlive/tlnet",
        "https://mirrors.rit.edu/ctan/systems/texlive/tlnet",
        "https://mirrors.mit.edu/CTAN/systems/texlive/tlnet",
        "https://ctan.math.illinois.edu/systems/texlive/tlnet",
        "https://ftp.tu-chemnitz.de/pub/tex/systems/texlive/tlnet",
        "https://mirror.ox.ac.uk/sites/ctan.org/systems/texlive/tlnet"
    )
    foreach ($url in $defaults) {
        $rawMirrors.Add($url)
    }

    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $result = New-Object 'System.Collections.Generic.List[string]'
    foreach ($url in $rawMirrors) {
        if ($url -and $seen.Add($url)) {
            $result.Add($url)
        }
    }
    return @($result)
}

function Invoke-HttpClientDownloadAttempt {
    param(
        [string]$Url,
        [string]$PartPath,
        [int]$TimeoutSeconds,
        [hashtable]$Headers,
        [bool]$AllowResume
    )
    Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue
    $handler = New-Object System.Net.Http.HttpClientHandler
    $handler.AllowAutoRedirect = $true
    $client = New-Object System.Net.Http.HttpClient($handler)
    $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSeconds)
    try {
        foreach ($key in $Headers.Keys) {
            [void]$client.DefaultRequestHeaders.TryAddWithoutValidation($key, [string]$Headers[$key])
        }
        $existingLen = if ($AllowResume -and (Test-Path -LiteralPath $PartPath)) { (Get-Item -LiteralPath $PartPath).Length } else { 0L }
        $request = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, $Url)
        if ($existingLen -gt 0) {
            $request.Headers.Range = New-Object System.Net.Http.Headers.RangeHeaderValue($existingLen, $null)
        }
        $response = $client.SendAsync($request, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
        if ($response.StatusCode -eq [System.Net.HttpStatusCode]::RequestedRangeNotSatisfiable -and $existingLen -gt 0) {
            $response.Dispose()
            $request.Dispose()
            Remove-Item -LiteralPath $PartPath -Force -ErrorAction SilentlyContinue
            $request = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Get, $Url)
            $response = $client.SendAsync($request, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
            $existingLen = 0L
        }
        try {
            if (-not $response.IsSuccessStatusCode) {
                throw "HTTP $([int]$response.StatusCode) ($($response.ReasonPhrase))"
            }
            $fileMode = if ($existingLen -gt 0 -and $response.StatusCode -eq [System.Net.HttpStatusCode]::PartialContent) {
                [System.IO.FileMode]::Append
            } else {
                [System.IO.FileMode]::Create
            }
            $stream = $response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
            $fs = New-Object System.IO.FileStream($PartPath, $fileMode, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
            try {
                $buffer = New-Object byte[] 65536
                while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                    $fs.Write($buffer, 0, $read)
                }
            } finally {
                $fs.Dispose()
                $stream.Dispose()
            }
        } finally {
            $response.Dispose()
            $request.Dispose()
        }
    } finally {
        $client.Dispose()
        $handler.Dispose()
    }
}

function Invoke-ResilientDownload {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Urls,
        [Parameter(Mandatory = $true)]
        [string]$DestinationPath,
        [int]$MaxRetriesPerUrl = 3,
        [int]$InitialBackoffSeconds = 2,
        [int]$TimeoutSeconds = 300,
        [hashtable]$Headers = @{},
        [scriptblock]$Validator = $null,
        [bool]$AllowResume = $true,
        [string]$Description = "file"
    )

    Enable-Tls12
    $destDir = Split-Path -Parent $DestinationPath
    if ($destDir) {
        New-Item -ItemType Directory -Force -Path $destDir | Out-Null
    }

    if (Test-Path -LiteralPath $DestinationPath) {
        $cachedValid = if ($Validator) { & $Validator $DestinationPath } else { (Get-Item -LiteralPath $DestinationPath).Length -gt 0 }
        if ($cachedValid) {
            Write-Log "Using cached ${Description}: $DestinationPath"
            return $DestinationPath
        }
        Write-Log "Cached $Description at '$DestinationPath' failed validation; removing and re-downloading..."
        Remove-Item -LiteralPath $DestinationPath -Force -ErrorAction SilentlyContinue
    }

    $partPath = "$DestinationPath.part"
    $curlCmd = Get-Command curl.exe -CommandType Application -ErrorAction SilentlyContinue
    $failures = New-Object 'System.Collections.Generic.List[string]'

    foreach ($url in $Urls) {
        if (-not $url) { continue }
        # Reset partial bytes when switching to a different mirror/URL so files are never spliced across mirrors.
        if (Test-Path -LiteralPath $partPath) {
            Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue
        }

        for ($attempt = 1; $attempt -le $MaxRetriesPerUrl; $attempt++) {
            try {
                if ($attempt -gt 1) {
                    $delay = [int]($InitialBackoffSeconds * [math]::Pow(2, $attempt - 2))
                    Write-Log "Retrying $Description ($url) in ${delay}s (attempt $attempt/$MaxRetriesPerUrl)..."
                    Start-Sleep -Seconds $delay
                } else {
                    Write-Log "Downloading $Description from $url..."
                }

                if (-not $AllowResume -and (Test-Path -LiteralPath $partPath)) {
                    Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue
                }

                if ($curlCmd) {
                    $curlArgs = @(
                        "--fail", "--location", "--silent", "--show-error",
                        "--connect-timeout", "20",
                        "--speed-time", "30",
                        "--speed-limit", "1024",
                        "--max-time", "$TimeoutSeconds",
                        "--output", $partPath
                    )
                    if ($AllowResume -and (Test-Path -LiteralPath $partPath) -and ((Get-Item -LiteralPath $partPath).Length -gt 0)) {
                        $curlArgs += @("--continue-at", "-")
                    }
                    foreach ($key in $Headers.Keys) {
                        $curlArgs += @("--header", "${key}: $($Headers[$key])")
                    }
                    $curlArgs += $url
                    $curlOut = (& $curlCmd.Source @curlArgs 2>&1 | Out-String).Trim()
                    if ($LASTEXITCODE -ne 0) {
                        # Exit 33 = HTTP range error; reset .part and let next retry start from byte 0.
                        if ($LASTEXITCODE -eq 33) {
                            Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue
                        }
                        throw "curl.exe exited with code $LASTEXITCODE$(if ($curlOut) { ": $curlOut" })"
                    }
                } else {
                    Invoke-HttpClientDownloadAttempt -Url $url -PartPath $partPath -TimeoutSeconds $TimeoutSeconds -Headers $Headers -AllowResume $AllowResume
                }

                if (-not (Test-Path -LiteralPath $partPath) -or (Get-Item -LiteralPath $partPath).Length -le 0) {
                    Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue
                    throw "Downloaded file was empty (0 bytes)."
                }

                if ($Validator -and -not (& $Validator $partPath)) {
                    Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue
                    throw "Downloaded file failed integrity/archive validation."
                }

                Move-Item -LiteralPath $partPath -Destination $DestinationPath -Force
                return $DestinationPath
            } catch {
                $errMsg = $_.Exception.Message
                $failures.Add("$url [attempt $attempt/$MaxRetriesPerUrl]: $errMsg")
                Write-Warning "Download attempt failed for ${Description} ($url, attempt $attempt/$MaxRetriesPerUrl): $errMsg"
            }
        }
    }

    if (Test-Path -LiteralPath $partPath) {
        Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue
    }
    $diagLines = ($failures | ForEach-Object { "  - $_" }) -join "`n"
    throw "Failed to download $Description after exhausting all retries and mirrors:`n$diagLines`nCheck internet connectivity, proxy/firewall/TLS inspection settings, or set `$env:CTAN_MIRROR to a reachable CTAN mirror (for TeX Live) and re-run .\setup.ps1."
}

function Invoke-ResilientTextRequest {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Urls,
        [hashtable]$Headers = @{},
        [int]$MaxRetriesPerUrl = 3,
        [int]$TimeoutSeconds = 60,
        [string]$Description = "HTTP resource"
    )
    $tmpPath = Join-Path ([System.IO.Path]::GetTempPath()) ("paper-dl-" + [System.Guid]::NewGuid().ToString("N") + ".tmp")
    try {
        [void](Invoke-ResilientDownload -Urls $Urls -DestinationPath $tmpPath -MaxRetriesPerUrl $MaxRetriesPerUrl -TimeoutSeconds $TimeoutSeconds -Headers $Headers -AllowResume $false -Description $Description)
        return [System.IO.File]::ReadAllText($tmpPath, [System.Text.Encoding]::UTF8)
    } finally {
        Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-ResilientJsonRequest {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Urls,
        [hashtable]$Headers = @{},
        [int]$MaxRetriesPerUrl = 3,
        [int]$TimeoutSeconds = 60,
        [string]$Description = "JSON API"
    )
    $text = Invoke-ResilientTextRequest -Urls $Urls -Headers $Headers -MaxRetriesPerUrl $MaxRetriesPerUrl -TimeoutSeconds $TimeoutSeconds -Description $Description
    return ($text | ConvertFrom-Json)
}

function Send-EnvironmentChangeNotification {
    try {
        if (-not ("PaperWin32.NativeMethods" -as [type])) {
            Add-Type -Namespace "PaperWin32" -Name "NativeMethods" -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true, CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
public static extern System.IntPtr SendMessageTimeoutW(
    System.IntPtr hWnd,
    uint Msg,
    System.UIntPtr wParam,
    string lParam,
    uint fuFlags,
    uint uTimeout,
    out System.UIntPtr lpdwResult);
'@ -ErrorAction Stop
        }
        $result = [System.UIntPtr]::Zero
        [void][PaperWin32.NativeMethods]::SendMessageTimeoutW(
            [IntPtr]0xffff, 0x001A, [UIntPtr]::Zero, "Environment", 0x0002, 5000, [ref]$result
        )
    } catch {
        # Best-effort notification; registry persistence already succeeded.
    }
}

function Get-RegistryPathRaw {
    param(
        [ValidateSet("User", "Machine")]
        [string]$Scope
    )
    $hive = if ($Scope -eq "Machine") { [Microsoft.Win32.RegistryHive]::LocalMachine } else { [Microsoft.Win32.RegistryHive]::CurrentUser }
    $subKeyPath = if ($Scope -eq "Machine") { "SYSTEM\CurrentControlSet\Control\Session Manager\Environment" } else { "Environment" }
    $baseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive, [Microsoft.Win32.RegistryView]::Default)
    try {
        $subKey = $baseKey.OpenSubKey($subKeyPath, $false)
        if (-not $subKey) { return @{ Value = ""; Kind = [Microsoft.Win32.RegistryValueKind]::ExpandString } }
        try {
            $val = $subKey.GetValue("Path", "", [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            $kind = try { $subKey.GetValueKind("Path") } catch { [Microsoft.Win32.RegistryValueKind]::ExpandString }
            return @{ Value = [string]$val; Kind = $kind }
        } finally {
            $subKey.Dispose()
        }
    } finally {
        $baseKey.Dispose()
    }
}

function Set-RegistryPathRaw {
    param(
        [ValidateSet("User", "Machine")]
        [string]$Scope,
        [string]$Value,
        [Microsoft.Win32.RegistryValueKind]$Kind = [Microsoft.Win32.RegistryValueKind]::ExpandString
    )
    $hive = if ($Scope -eq "Machine") { [Microsoft.Win32.RegistryHive]::LocalMachine } else { [Microsoft.Win32.RegistryHive]::CurrentUser }
    $subKeyPath = if ($Scope -eq "Machine") { "SYSTEM\CurrentControlSet\Control\Session Manager\Environment" } else { "Environment" }
    $baseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive, [Microsoft.Win32.RegistryView]::Default)
    try {
        $subKey = $baseKey.OpenSubKey($subKeyPath, $true)
        if (-not $subKey) { throw "Could not open $Scope environment registry key for writing." }
        try {
            $targetKind = if ($Value -match '%[^%]+%' -or $Kind -eq [Microsoft.Win32.RegistryValueKind]::ExpandString) {
                [Microsoft.Win32.RegistryValueKind]::ExpandString
            } else {
                [Microsoft.Win32.RegistryValueKind]::String
            }
            $subKey.SetValue("Path", $Value, $targetKind)
        } finally {
            $subKey.Dispose()
        }
    } finally {
        $baseKey.Dispose()
    }
    Send-EnvironmentChangeNotification
}

function Expand-AndNormalizeDir {
    param([string]$Entry)
    if (-not $Entry) { return "" }
    $expanded = [Environment]::ExpandEnvironmentVariables($Entry.Trim().Trim('"')).Trim().TrimEnd('\')
    return $expanded
}

function Set-PathEntry {
    param(
        [string]$Dir,
        [ValidateSet("User", "Machine")]
        [string]$Scope = "User",
        [switch]$Prepend
    )
    if (-not (Test-Path -LiteralPath $Dir)) { return }
    $resolved = (Resolve-Path -LiteralPath $Dir).Path.TrimEnd('\')
    $regInfo = Get-RegistryPathRaw -Scope $Scope
    $currentScopePath = $regInfo.Value
    $parts = @()
    if ($currentScopePath) {
        $parts = @($currentScopePath -split ';' | Where-Object { $_ -and $_.Trim() -ne '' })
    }

    if ($Prepend) {
        $alreadyFirst = ($parts.Count -gt 0) -and ((Expand-AndNormalizeDir $parts[0]) -ieq $resolved)
        if (-not $alreadyFirst) {
            $filtered = @($parts | Where-Object { (Expand-AndNormalizeDir $_) -ine $resolved })
            $newScopePath = if ($filtered.Count -gt 0) { (@($resolved) + $filtered) -join ';' } else { $resolved }
            if ($newScopePath -ne $currentScopePath) {
                Set-RegistryPathRaw -Scope $Scope -Value $newScopePath -Kind $regInfo.Kind
            }
        }
        $sessionParts = @($env:PATH -split ';' | Where-Object { $_ -and $_.Trim() -ne '' -and (Expand-AndNormalizeDir $_) -ine $resolved })
        $env:PATH = (@($resolved) + $sessionParts) -join ';'
    } else {
        $exists = $false
        foreach ($p in $parts) {
            if ((Expand-AndNormalizeDir $p) -ieq $resolved) {
                $exists = $true
                break
            }
        }
        if (-not $exists) {
            $newScopePath = if ($parts.Count -gt 0) { ($parts + $resolved) -join ';' } else { $resolved }
            Set-RegistryPathRaw -Scope $Scope -Value $newScopePath -Kind $regInfo.Kind
        }
        $sessionParts = @($env:PATH -split ';' | Where-Object { $_ -and $_.Trim() -ne '' })
        $inSession = $false
        foreach ($p in $sessionParts) {
            if ((Expand-AndNormalizeDir $p) -ieq $resolved) {
                $inSession = $true
                break
            }
        }
        if (-not $inSession) {
            $env:PATH = "$resolved;$env:PATH"
        }
    }
}

function Add-UserPathEntry {
    param([string]$Dir)
    Set-PathEntry -Dir $Dir -Scope "User"
}

function Refresh-SessionPath {
    $machinePath = [Environment]::GetEnvironmentVariable("Path", "Machine")
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    $combined = @($machinePath, $userPath) -join ';'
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

    $releaseApi = "https://api.github.com/repos/ArtifexSoftware/ghostpdl-downloads/releases/latest"
    Write-Log "Querying official Artifex Ghostscript releases ($releaseApi)..."
    $release = Invoke-ResilientJsonRequest -Urls @($releaseApi) -Headers @{ "User-Agent" = "Paper-Bootstrap" } -Description "Ghostscript release metadata"

    $archInfo = Get-GhostscriptAssetPattern
    $asset = $release.assets | Where-Object { $_.name -match $archInfo.Pattern } | Select-Object -First 1
    if (-not $asset) {
        throw "Could not find a Ghostscript installer matching '$($archInfo.Pattern)' for $($archInfo.Label) in release '$($release.tag_name)'."
    }

    $gsCacheDir = Join-Path $RepoRoot ".cache\ghostscript"
    New-Item -ItemType Directory -Force -Path $gsCacheDir | Out-Null
    $installerPath = Join-Path $gsCacheDir $asset.name

    $expectedSha512 = $null
    $shaAsset = $release.assets | Where-Object { $_.name -eq "SHA512SUMS" } | Select-Object -First 1
    if ($shaAsset) {
        try {
            $shaText = Invoke-ResilientTextRequest -Urls @($shaAsset.browser_download_url) -Headers @{ "User-Agent" = "Paper-Bootstrap" } -Description "Ghostscript SHA512SUMS"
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

    $gsValidator = {
        param([string]$FilePath)
        if (-not (Test-Path -LiteralPath $FilePath) -or (Get-Item -LiteralPath $FilePath).Length -le 0) {
            return $false
        }
        if ($expectedSha512) {
            $hash = (Get-FileHash -LiteralPath $FilePath -Algorithm SHA512).Hash.ToLowerInvariant()
            return ($hash -eq $expectedSha512)
        }
        return $true
    }

    [void](Invoke-ResilientDownload `
        -Urls @($asset.browser_download_url) `
        -DestinationPath $installerPath `
        -Headers @{ "User-Agent" = "Paper-Bootstrap" } `
        -Validator $gsValidator `
        -TimeoutSeconds 600 `
        -Description "Ghostscript $($release.tag_name) ($($asset.name))")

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

function Get-TeXLiveBinCandidates {
    $candidates = New-Object 'System.Collections.Generic.List[string]'
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)

    if ($PreferredTeXLiveBinDir -and (Test-Path -LiteralPath $PreferredTeXLiveBinDir)) {
        $prefNorm = (Resolve-Path -LiteralPath $PreferredTeXLiveBinDir).Path.TrimEnd('\')
        if ($prefNorm -and $seen.Add($prefNorm)) {
            $candidates.Add($prefNorm)
        }
    }

    $xeCmd = Get-Command xelatex -ErrorAction SilentlyContinue
    if ($xeCmd -and $xeCmd.Source -and ($xeCmd.Source -notmatch '(?i)miktex')) {
        $xeDir = (Split-Path -Parent $xeCmd.Source).TrimEnd('\')
        if ($xeDir -and $seen.Add($xeDir)) {
            $candidates.Add($xeDir)
        }
    }

    $patterns = @(
        "C:\texlive\*\bin\windows",
        "C:\texlive\*\bin\win32",
        (Join-Path $env:LOCALAPPDATA "texlive\*\bin\windows"),
        (Join-Path $env:LOCALAPPDATA "texlive\*\bin\win32")
    )
    $found = foreach ($pattern in $patterns) {
        Get-Item -Path $pattern -ErrorAction SilentlyContinue | Where-Object { $_.PSIsContainer }
    }
    foreach ($dir in ($found | Sort-Object FullName -Descending)) {
        $norm = $dir.FullName.TrimEnd('\')
        if ($seen.Add($norm)) {
            $candidates.Add($norm)
        }
    }

    return $candidates
}

function Get-TeXLiveBinInfo {
    param([string]$BinDir)

    $info = [ordered]@{
        BinDir       = $BinDir.TrimEnd('\')
        IsTeXLive    = $false
        IsFullScheme = $false
        HasXepersian = $false
        TlmgrPath    = $null
        MissingTools = @()
    }

    if (-not (Test-Path -LiteralPath $info.BinDir)) {
        return [pscustomobject]$info
    }

    $requiredTools = @("xelatex.exe", "latexmk.exe", "kpsewhich.exe", "biber.exe", "bibtex.exe", "chktex.exe", "latexindent.exe")
    $missing = @()
    foreach ($tool in $requiredTools) {
        if (-not (Test-Path -LiteralPath (Join-Path $info.BinDir $tool))) {
            $missing += $tool
        }
    }
    $tlmgrBat = Join-Path $info.BinDir "tlmgr.bat"
    $tlmgrExe = Join-Path $info.BinDir "tlmgr.exe"
    if (Test-Path -LiteralPath $tlmgrBat) {
        $info.TlmgrPath = $tlmgrBat
    } elseif (Test-Path -LiteralPath $tlmgrExe) {
        $info.TlmgrPath = $tlmgrExe
    } else {
        $missing += "tlmgr.bat"
    }
    $info.MissingTools = $missing
    if ($missing.Count -gt 0) {
        return [pscustomobject]$info
    }

    $xeExe = Join-Path $info.BinDir "xelatex.exe"
    $xeVer = (& $xeExe --version 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0 -or $xeVer -match '(?i)MiKTeX' -or $xeVer -notmatch '(?i)TeX Live') {
        return [pscustomobject]$info
    }

    $tlVer = (& $info.TlmgrPath --version 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0 -or $tlVer -notmatch '(?i)TeX Live|tlmgr') {
        return [pscustomobject]$info
    }
    $info.IsTeXLive = $true

    $schemeOut = (& $info.TlmgrPath info --only-installed scheme-full 2>&1 | Out-String)
    if ($LASTEXITCODE -eq 0 -and $schemeOut -match '(?m)^installed:\s*Yes\b') {
        $info.IsFullScheme = $true
    }

    $kpseExe = Join-Path $info.BinDir "kpsewhich.exe"
    $xePkg = (& $kpseExe xepersian.sty 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -eq 0 -and $xePkg) {
        $info.HasXepersian = $true
    }

    return [pscustomobject]$info
}

function Get-MachinePathShadowingTeXDirs {
    param([string]$TargetTeXLiveBinDir = "")

    $targetNorm = if ($TargetTeXLiveBinDir -and (Test-Path -LiteralPath $TargetTeXLiveBinDir)) {
        (Resolve-Path -LiteralPath $TargetTeXLiveBinDir).Path.TrimEnd('\')
    } else {
        $TargetTeXLiveBinDir.TrimEnd('\')
    }

    $shadowDirs = New-Object 'System.Collections.Generic.List[string]'
    $regInfo = Get-RegistryPathRaw -Scope "Machine"
    if (-not $regInfo.Value) { return @() }

    foreach ($rawEntry in ($regInfo.Value -split ';')) {
        $expanded = Expand-AndNormalizeDir $rawEntry
        if (-not $expanded -or -not (Test-Path -LiteralPath $expanded)) { continue }
        $resolvedEntry = try { (Resolve-Path -LiteralPath $expanded).Path.TrimEnd('\') } catch { $expanded }

        if ($targetNorm -and ($resolvedEntry -ieq $targetNorm)) {
            # Target TeX Live directory appears in Machine PATH before any remaining entries.
            return @($shadowDirs)
        }

        $hasTeXExe = (Test-Path -LiteralPath (Join-Path $resolvedEntry "xelatex.exe")) -or
                     (Test-Path -LiteralPath (Join-Path $resolvedEntry "latexmk.exe"))
        if ($hasTeXExe) {
            $shadowDirs.Add($resolvedEntry)
        }
    }
    return @($shadowDirs)
}

function Test-MachinePathModificationNeeded {
    param([string]$TargetTeXLiveBinDir = "")
    $shadows = @(Get-MachinePathShadowingTeXDirs -TargetTeXLiveBinDir $TargetTeXLiveBinDir)
    return ($shadows.Count -gt 0)
}

function Get-PowerShellExecutablePath {
    try {
        $procPath = (Get-Process -Id $PID).Path
        if ($procPath -and (Test-Path -LiteralPath $procPath)) {
            return $procPath
        }
    } catch {}
    if ($PSVersionTable.PSVersion.Major -ge 6) {
        $pwsh = Get-Command pwsh.exe -ErrorAction SilentlyContinue
        if ($pwsh) { return $pwsh.Source }
    }
    $winPs = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
    if (Test-Path -LiteralPath $winPs) { return $winPs }
    return "powershell.exe"
}

function Invoke-SelfElevate {
    param(
        [string]$Reason,
        [string]$TargetTeXLiveBinDir = ""
    )
    if (Test-IsAdministrator) { return }
    if ($ElevatedChild) {
        throw "Elevation was attempted, but the elevated child process is still not running as Administrator."
    }
    if ($NoElevate) {
        throw "$Reason Re-run .\setup.ps1 without -NoElevate (or from an Administrator PowerShell terminal)."
    }

    $psExe = Get-PowerShellExecutablePath
    $scriptLit = $ScriptPath.Replace("'", "''")
    $wdLit = $CallerDir.Replace("'", "''")
    $childArgs = New-Object 'System.Collections.Generic.List[string]'
    $childArgs.Add("-ElevatedChild")
    $childArgs.Add("-CallerWorkingDirectory '$wdLit'")
    if ($VerifyOnly) { $childArgs.Add("-VerifyOnly") }
    if ($TargetTeXLiveBinDir) {
        $tlLit = $TargetTeXLiveBinDir.Replace("'", "''")
        $childArgs.Add("-PreferredTeXLiveBinDir '$tlLit'")
    }

    $cmdText = @"
`$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath '$wdLit'
try {
    & '$scriptLit' $($childArgs -join ' ')
    if (`$null -ne `$LASTEXITCODE) { exit [int]`$LASTEXITCODE } else { exit 0 }
} catch {
    Write-Error `$_.Exception.Message
    exit 1
}
"@
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($cmdText))

    Write-Log "$Reason"
    Write-Log "Requesting Administrator privileges via Windows UAC..."
    try {
        $proc = Start-Process -FilePath $psExe -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", $encoded) -Verb RunAs -WorkingDirectory $CallerDir -Wait -PassThru
    } catch [System.ComponentModel.Win32Exception] {
        $win32Code = $_.Exception.NativeErrorCode
        if ($win32Code -eq 1223) {
            Write-Host ""
            Write-Warning "UAC elevation was cancelled by the user (Win32 error 1223). System (Machine) PATH was not modified."
            Write-Host "Actionable next steps:"
            Write-Host "  1. Re-run .\setup.ps1 and accept the UAC prompt to place TeX Live ahead of MiKTeX in System PATH (without uninstalling MiKTeX), OR"
            Write-Host "  2. Manually move TeX Live's bin\windows directory above MiKTeX in System Environment Variables."
            if ($TranscriptStarted) {
                try { Stop-Transcript | Out-Null } catch {}
                $script:TranscriptStarted = $false
            }
            exit 1223
        }
        throw "Failed to launch elevated PowerShell process (Win32 error $win32Code): $($_.Exception.Message)"
    }

    $exitCode = if ($null -ne $proc.ExitCode) { [int]$proc.ExitCode } else { 0 }
    if ($exitCode -ne 0) {
        Write-Warning "Elevated setup process exited with code $exitCode. Check logs under '$LogDir' for details."
    } else {
        Write-Log "Elevated setup process completed successfully."
    }
    if ($TranscriptStarted) {
        try { Stop-Transcript | Out-Null } catch {}
        $script:TranscriptStarted = $false
    }
    exit $exitCode
}

function Set-TeXLivePathPrecedence {
    param([string]$BinDir)

    $resolved = (Resolve-Path -LiteralPath $BinDir).Path.TrimEnd('\')
    $shadows = @(Get-MachinePathShadowingTeXDirs -TargetTeXLiveBinDir $resolved)
    if ($shadows.Count -gt 0) {
        if (Test-IsAdministrator) {
            Write-Log "Placing TeX Live ('$resolved') ahead of conflicting System PATH TeX entries ($($shadows -join ', '))..."
            Set-PathEntry -Dir $resolved -Scope "Machine" -Prepend
        } else {
            Set-PathEntry -Dir $resolved -Scope "User" -Prepend
            Write-Warning "System (Machine) PATH contains conflicting TeX directory ($($shadows -join ', ')) ahead of TeX Live, which Windows evaluates before User PATH in new terminals. Re-run .\setup.ps1 and accept UAC elevation so TeX Live precedes it in System PATH without removing MiKTeX."
        }
    } else {
        Set-PathEntry -Dir $resolved -Scope "User" -Prepend
    }
}

function Test-TeXExecutableConsistency {
    param([string]$ExpectedBinDir)

    $expected = (Resolve-Path -LiteralPath $ExpectedBinDir).Path.TrimEnd('\')
    foreach ($tool in @("xelatex", "latexmk", "kpsewhich", "biber", "bibtex", "chktex", "latexindent", "tlmgr")) {
        $cmd = Get-Command $tool -ErrorAction SilentlyContinue
        if (-not $cmd -or -not $cmd.Source) {
            throw "Expected TeX executable '$tool' was not found on PATH after TeX Live setup."
        }
        $actualDir = (Split-Path -Parent $cmd.Source).TrimEnd('\')
        if ($actualDir -ine $expected) {
            throw "TeX executable '$tool' resolved to '$($cmd.Source)' instead of '$expected'. Resolve the PATH conflict and re-run .\setup.ps1."
        }
    }
}

function Install-FullTeXLiveWindows {
    $currentXe = Get-Command xelatex -ErrorAction SilentlyContinue
    if ($currentXe -and $currentXe.Source -match '(?i)miktex') {
        Write-Log "Existing MiKTeX detected ($($currentXe.Source)); keeping it untouched and ensuring full TeX Live is used instead."
    }

    foreach ($candidateDir in (Get-TeXLiveBinCandidates)) {
        $info = Get-TeXLiveBinInfo -BinDir $candidateDir
        if (-not $info.IsTeXLive) {
            continue
        }
        if (-not $info.IsFullScheme) {
            Write-Log "Existing TeX Live at '$($info.BinDir)' does not have scheme-full installed; upgrading via tlmgr..."
            & $info.TlmgrPath install scheme-full
            if ($LASTEXITCODE -ne 0) {
                throw "Failed to install scheme-full into existing TeX Live at '$($info.BinDir)' (tlmgr exited with code $LASTEXITCODE)."
            }
            $info = Get-TeXLiveBinInfo -BinDir $info.BinDir
        }
        if ($info.IsTeXLive -and $info.IsFullScheme -and $info.HasXepersian) {
            Write-Log "Existing full TeX Live detected ($($info.BinDir))."
            Set-TeXLivePathPrecedence -BinDir $info.BinDir
            Test-TeXExecutableConsistency -ExpectedBinDir $info.BinDir
            return
        }
    }

    Write-Log "Installing full TeX Live from CTAN (this may take significant time and disk space)..."
    $tlWorkDir = Join-Path $RepoRoot ".cache\install-tl"
    New-Item -ItemType Directory -Force -Path $tlWorkDir | Out-Null
    $zipPath = Join-Path $tlWorkDir "install-tl.zip"
    $extractDir = Join-Path $tlWorkDir "unpacked"

    $tlnetMirrors = Get-TeXLiveMirrorUrls
    $installTlUrls = @($tlnetMirrors | ForEach-Object { "$_/install-tl.zip" })
    $zipValidator = {
        param([string]$FilePath)
        Test-ZipArchiveValid -Path $FilePath -RequiredEntrySuffix "install-tl-windows.bat"
    }

    [void](Invoke-ResilientDownload `
        -Urls $installTlUrls `
        -DestinationPath $zipPath `
        -Validator $zipValidator `
        -TimeoutSeconds 600 `
        -Description "TeX Live installer (install-tl.zip)")

    if (Test-Path -LiteralPath $extractDir) {
        Remove-Item -LiteralPath $extractDir -Recurse -Force
    }
    Expand-Archive -LiteralPath $zipPath -DestinationPath $extractDir -Force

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

    $tlInstallSucceeded = $false
    $tlInstallErrors = New-Object 'System.Collections.Generic.List[string]'
    foreach ($mirrorUrl in $tlnetMirrors) {
        $existingTlmgr = @(
            (Join-Path $texDirNative "bin\windows\tlmgr.bat"),
            (Join-Path $texDirNative "bin\win32\tlmgr.bat")
        ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        $hasTlpdb = Test-Path -LiteralPath (Join-Path $texDirNative "tlpkg\texlive.tlpdb")

        if ($existingTlmgr -and $hasTlpdb) {
            Write-Log "Resuming interrupted TeX Live installation at '$texDirNative' using mirror $mirrorUrl..."
            & $existingTlmgr option repository $mirrorUrl
            if ($LASTEXITCODE -eq 0) {
                & $existingTlmgr install scheme-full
                if ($LASTEXITCODE -eq 0) {
                    $tlInstallSucceeded = $true
                    break
                }
            }
            $tlInstallErrors.Add("${mirrorUrl} (tlmgr resume exited with code $LASTEXITCODE)")
            Write-Warning "tlmgr resume failed against '$mirrorUrl' (exit code $LASTEXITCODE); trying next mirror..."
            continue
        }

        if ((Test-Path -LiteralPath $texDirNative) -and -not (Test-Path -LiteralPath (Join-Path $texDirNative "bin\windows\xelatex.exe")) -and -not (Test-Path -LiteralPath (Join-Path $texDirNative "bin\win32\xelatex.exe"))) {
            Write-Log "Cleaning incomplete previous TeX Live directory at $texDirNative..."
            Remove-Item -LiteralPath $texDirNative -Recurse -Force
        }

        Write-Log "Running TeX Live installer against repository: $mirrorUrl"
        Push-Location -LiteralPath $tlRoot
        try {
            & $batFile.FullName --no-gui --profile $profilePath -repository $mirrorUrl
            if ($LASTEXITCODE -eq 0) {
                $tlInstallSucceeded = $true
                break
            }
            $tlInstallErrors.Add("${mirrorUrl} (install-tl exited with code $LASTEXITCODE)")
            Write-Warning "TeX Live installer failed against '$mirrorUrl' (exit code $LASTEXITCODE); trying next fallback mirror..."
        } finally {
            Pop-Location
        }
    }

    if (-not $tlInstallSucceeded) {
        $detail = ($tlInstallErrors | ForEach-Object { "  - $_" }) -join "`n"
        throw "TeX Live unattended installation failed across all CTAN mirrors:`n$detail`nRe-run .\setup.ps1 to resume, or set `$env:CTAN_MIRROR to a working CTAN mirror URL."
    }

    $winBin = ($texDir -replace '/', '\') + "\bin\windows"
    $win32Bin = ($texDir -replace '/', '\') + "\bin\win32"
    $installedBin = if (Test-Path -LiteralPath $winBin) { $winBin } elseif (Test-Path -LiteralPath $win32Bin) { $win32Bin } else { $null }
    if (-not $installedBin) {
        throw "TeX Live installation completed, but neither '$winBin' nor '$win32Bin' was found."
    }

    Set-TeXLivePathPrecedence -BinDir $installedBin
    $installedInfo = Get-TeXLiveBinInfo -BinDir $installedBin
    if (-not $installedInfo.IsTeXLive -or -not $installedInfo.IsFullScheme -or -not $installedInfo.HasXepersian) {
        throw "TeX Live installation at '$installedBin' failed full-scheme verification (IsTeXLive=$($installedInfo.IsTeXLive), IsFullScheme=$($installedInfo.IsFullScheme), HasXepersian=$($installedInfo.HasXepersian), MissingTools=$($installedInfo.MissingTools -join ','))."
    }
    Test-TeXExecutableConsistency -ExpectedBinDir $installedBin
}

Push-Location -LiteralPath $RepoRoot
try {
    Write-Log "Starting Paper environment bootstrap (Windows / $([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture))"
    Write-Log "Repository root: $RepoRoot"
    Write-Log "Log file: $LogFile"

    Refresh-SessionPath

    if ($VerifyOnly) {
        Write-Log "Running in verification-only mode (no installations or downloads will be performed)."
        $verifyScript = Join-Path $RepoRoot "scripts\verify_env.py"
        if (Get-Command uv -ErrorAction SilentlyContinue) {
            & uv run --no-sync python $verifyScript --verify-only
        } elseif (Get-Command python -ErrorAction SilentlyContinue) {
            & python $verifyScript --verify-only
        } else {
            throw "Neither 'uv' nor 'python' is available on PATH to run '$verifyScript'."
        }
        $verifyExit = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 0 }
        if ($verifyExit -ne 0) {
            throw "Environment verification failed (exit code $verifyExit)."
        }
        Write-Log "Verification-only check passed!"
        return
    }

    # Detect existing TeX Live & conflicting TeX distributions early so we only elevate if Machine PATH needs updating.
    $detectedTeXLiveBin = ""
    foreach ($candidateDir in (Get-TeXLiveBinCandidates)) {
        $candInfo = Get-TeXLiveBinInfo -BinDir $candidateDir
        if ($candInfo.IsTeXLive) {
            $detectedTeXLiveBin = $candInfo.BinDir
            break
        }
    }
    if ((Test-MachinePathModificationNeeded -TargetTeXLiveBinDir $detectedTeXLiveBin) -and -not (Test-IsAdministrator)) {
        $shadows = @(Get-MachinePathShadowingTeXDirs -TargetTeXLiveBinDir $detectedTeXLiveBin)
        Invoke-SelfElevate `
            -Reason "System (Machine) PATH contains conflicting TeX distribution ($($shadows -join ', ')) that requires Administrator privileges to place TeX Live ahead of it without uninstalling MiKTeX." `
            -TargetTeXLiveBinDir $detectedTeXLiveBin
    }

    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        throw "git is required on PATH before running setup.ps1."
    }

    Ensure-WinGet

    if (-not (Get-Command uv -ErrorAction SilentlyContinue)) {
        try {
            Install-WingetPackage -Id "astral-sh.uv" -DisplayName "uv"
        } catch {
            Write-Log "winget uv install failed; falling back to official Astral installer..."
            $uvInstaller = Join-Path $RepoRoot ".cache\uv-install.ps1"
            [void](Invoke-ResilientDownload -Urls @("https://astral.sh/uv/install.ps1") -DestinationPath $uvInstaller -AllowResume $false -Description "uv installer script")
            & $uvInstaller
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
