#Requires -Version 5.1
<#
.SYNOPSIS
    nexus_cli installer for Windows. Nothing is cloned.
.DESCRIPTION
    Installs the latest GitHub Release by default. -Main or -Branch build the latest commit of a
    branch with no release needed; -Release picks a tag.

    irm https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.ps1 | iex

    A piped script cannot take parameters. Use environment variables instead:
        $env:NEXUS_API_BRANCH = 'feat/mybranch'; irm <raw install.ps1 url> | iex
    or a script block:
        & ([scriptblock]::Create((irm <raw install.ps1 url>))) -m

    Short forms: -r (Release), -m (Main), -b (Branch), -p (Prefix), -u (Update), -c (Check),
    -x (Uninstall).

    Environment variables (used when the matching parameter is not given):
        NEXUS_API_BRANCH, NEXUS_API_RELEASE, NEXUS_API_PREFIX, NEXUS_API_UPDATE=1, NEXUS_API_CHECK=1,
        NEXUS_API_UNINSTALL=1, NEXUS_API_REPO (owner/name), GITHUB_TOKEN (API rate limits)
.PARAMETER Release
    Install this release tag, for example v0.0.5.
.PARAMETER Main
    Build the latest commit of main.
.PARAMETER Branch
    Build the latest commit of this branch, for example feat/mybranch.
.PARAMETER Prefix
    Install under <Prefix>\bin. Default: %LOCALAPPDATA%\nexus_cli.
.PARAMETER Update
    Install the latest release only when it is newer than what is installed.
.PARAMETER Check
    Show the installed and latest versions and change nothing: no installs, no removals, no UAC.
    Combines with -Prefix, -Release, -Main and -Branch, not with -Uninstall. Fails when the -Release
    tag does not exist. Piped:
    $env:NEXUS_API_CHECK = '1'
.PARAMETER Uninstall
    Remove every install found (this prefix, the .msi, Program Files, ~\.cargo, PATH) and the PATH
    entry. Data in %USERPROFILE%\.nexus_api is kept.
.NOTES
    Earlier installs are found and removed right before the new binary is placed. An .msi needs
    administrator rights: the installer asks for one UAC prompt when it is not elevated.
.EXAMPLE
    .\install.ps1 -Branch feat/mybranch
#>
[CmdletBinding()]
param(
    [Alias('r')][string]$Release,
    [Alias('m')][switch]$Main,
    [Alias('b')][string]$Branch,
    [Alias('p')][string]$Prefix,
    [Alias('u')][switch]$Update,
    [Alias('c')][switch]$Check,
    [Alias('x')][switch]$Uninstall
)

# Everything runs inside this block so that, under `irm | iex`, no function, variable or
# $ErrorActionPreference leaks into the caller's session.
$nexusApiInstall = {
    param($Options)

    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is far slower with the progress bar
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}

    $RepoSlug = if ($env:NEXUS_API_REPO) { $env:NEXUS_API_REPO } else { 'mochapulse/nexus-API' }
    $Program = 'nexus_cli'
    $LogName = 'nexus_cli.install'
    $MinRust = [version]'1.87'
    $State = @{ Work = $null; Winget = $false; Dl = $null }

    # ── Logger (drbe-stack format) ─────────────────────────────────────
    # [YYYY-MM-DD HH:MM:SS.mmm] LEVEL name.func message
    # Colors use Write-Host -ForegroundColor, the one mechanism that works in Windows PowerShell 5.1
    # (conhost) and PowerShell 7 without enabling ANSI virtual terminal processing. NO_COLOR turns
    # them off; FORCE_COLOR keeps them on; a redirected host prints plain text by itself.
    $UseColor = -not $env:NO_COLOR
    $LogZone = $null
    foreach ($zoneId in 'America/Bogota', 'SA Pacific Standard Time') {
        try { $LogZone = [TimeZoneInfo]::FindSystemTimeZoneById($zoneId); break } catch {}
    }
    if (-not $LogZone) { $LogZone = [TimeZoneInfo]::Utc }

    function Write-Log([string]$Level, [string]$Color, [string]$Message) {
        $stamp = [TimeZoneInfo]::ConvertTime([DateTimeOffset]::UtcNow, $LogZone).ToString('yyyy-MM-dd HH:mm:ss.fff')
        $stack = Get-PSCallStack
        $func = if ($stack.Count -gt 2 -and $stack[2].FunctionName -and $stack[2].FunctionName -ne '<ScriptBlock>') { $stack[2].FunctionName } else { 'main' }
        if ($UseColor) {
            Write-Host "[$stamp] " -NoNewline
            Write-Host $Level -ForegroundColor $Color -NoNewline
            Write-Host " $LogName.$func" -ForegroundColor DarkGray -NoNewline
            Write-Host " $Message"
        } else {
            Write-Host "[$stamp] $Level $LogName.$func $Message"
        }
    }
    function Write-DebugLog([string]$Message) { if ($VerbosePreference -eq 'Continue') { Write-Log 'DEBUG' 'DarkGray' $Message } }
    function Write-InfoLog([string]$Message) { Write-Log 'INFO' 'Magenta' $Message }
    function Write-WarnLog([string]$Message) { Write-Log 'WARNING' 'Yellow' $Message }
    function Stop-Install([string]$Message) { Write-Log 'ERROR' 'Red' $Message; throw $Message }

    # ── Options ────────────────────────────────────────────────────────
    $mode = 'release'
    $ref = ''
    if ($Options.Main) { $mode = 'branch'; $ref = 'main' }
    elseif ($Options.Branch) { $mode = 'branch'; $ref = $Options.Branch }
    elseif ($env:NEXUS_API_BRANCH) { $mode = 'branch'; $ref = $env:NEXUS_API_BRANCH }
    if ($mode -eq 'release') {
        if ($Options.Release) { $ref = $Options.Release }
        elseif ($env:NEXUS_API_RELEASE) { $ref = $env:NEXUS_API_RELEASE }
    }
    $prefix = if ($Options.Prefix) { $Options.Prefix } elseif ($env:NEXUS_API_PREFIX) { $env:NEXUS_API_PREFIX } else { Join-Path $env:LOCALAPPDATA 'nexus_cli' }
    $binDir = Join-Path $prefix 'bin'
    $exePath = Join-Path $binDir "$Program.exe"
    $doUpdate = $Options.Update -or ($env:NEXUS_API_UPDATE -eq '1')
    $doCheck = $Options.Check -or ($env:NEXUS_API_CHECK -eq '1')
    $doUninstall = $Options.Uninstall -or ($env:NEXUS_API_UNINSTALL -eq '1')

    # ── Platform and tools ─────────────────────────────────────────────
    function Test-Command([string]$Name) { [bool](Get-Command $Name -ErrorAction SilentlyContinue) }

    function Update-SessionPath {
        $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
        $user = [Environment]::GetEnvironmentVariable('Path', 'User')
        $env:Path = (@($machine, $user, "$env:USERPROFILE\.cargo\bin") | Where-Object { $_ }) -join ';'
    }

    function Install-Winget {
        if (Test-Command 'winget') { $State.Winget = $true; Write-DebugLog 'winget found'; return $true }
        Write-WarnLog 'winget not found; trying to install App Installer'
        try {
            Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe'
        } catch {
            Write-WarnLog "Registering App Installer failed: $($_.Exception.Message)"
            try {
                $bundle = Join-Path $State.Work 'winget.msixbundle'
                Invoke-WebRequest -UseBasicParsing -Uri 'https://aka.ms/getwinget' -OutFile $bundle
                Add-AppxPackage -Path $bundle
            } catch {
                Write-WarnLog "Installing winget from aka.ms/getwinget failed: $($_.Exception.Message)"
            }
        }
        Update-SessionPath
        $env:Path += ";$env:LOCALAPPDATA\Microsoft\WindowsApps"
        $State.Winget = Test-Command 'winget'
        if ($State.Winget) { Write-InfoLog 'winget installed' } else { Write-WarnLog 'winget is not available (Windows Server needs it installed by hand)' }
        return $State.Winget
    }

    function Install-WithWinget([string]$Id, [string]$What, [string[]]$Extra = @()) {
        if (-not (Install-Winget)) { return $false }
        Write-InfoLog "Installing $What with winget ($Id)"
        & winget install --id $Id -e --silent --accept-package-agreements --accept-source-agreements @Extra
        $ok = ($LASTEXITCODE -eq 0)
        Update-SessionPath
        if (-not $ok) { Write-WarnLog "winget could not install $What (exit $LASTEXITCODE)" }
        return $ok
    }

    # curl.exe ships with Windows 10 1803+. `curl` and `wget` alone are PowerShell aliases of
    # Invoke-WebRequest in Windows PowerShell 5.1, so the real tools are looked up as .exe.
    function Initialize-Downloader {
        if (Test-Command 'curl.exe') { $State.Dl = 'curl'; Write-DebugLog 'curl.exe found'; return }
        if (Test-Command 'wget.exe') { $State.Dl = 'wget'; Write-DebugLog 'wget.exe found'; return }
        Write-WarnLog 'Neither curl.exe nor wget.exe found'
        if (Install-WithWinget 'cURL.cURL' 'curl') { if (Test-Command 'curl.exe') { $State.Dl = 'curl'; return } }
        if (Install-WithWinget 'JernejSimoncic.Wget' 'wget') { if (Test-Command 'wget.exe') { $State.Dl = 'wget'; return } }
        Write-WarnLog 'Using Invoke-WebRequest for downloads'
        $State.Dl = 'iwr'
    }

    function Get-Download([string]$Url, [string]$OutFile, [hashtable]$Headers = @{}) {
        Write-DebugLog "GET $Url"
        if ($env:GITHUB_TOKEN) { $Headers['Authorization'] = "Bearer $env:GITHUB_TOKEN" }
        switch ($State.Dl) {
            'curl' {
                $curlArgs = @('-fsSL', '--retry', '3', '-o', $OutFile)
                foreach ($key in $Headers.Keys) { $curlArgs += @('-H', "${key}: $($Headers[$key])") }
                & curl.exe @curlArgs $Url
                if ($LASTEXITCODE -ne 0) { throw "curl failed ($LASTEXITCODE) for $Url" }
            }
            'wget' {
                $wgetArgs = @('-q', '-O', $OutFile)
                foreach ($key in $Headers.Keys) { $wgetArgs += "--header=${key}: $($Headers[$key])" }
                & wget.exe @wgetArgs $Url
                if ($LASTEXITCODE -ne 0) { throw "wget failed ($LASTEXITCODE) for $Url" }
            }
            default { Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $OutFile -Headers $Headers }
        }
    }

    # Reads a small text file into memory, so nothing is written to disk and no tool is installed.
    function Get-Text([string]$Url, [hashtable]$Headers = @{}) {
        Write-DebugLog "GET $Url"
        if ($env:GITHUB_TOKEN) { $Headers['Authorization'] = "Bearer $env:GITHUB_TOKEN" }
        return [string](Invoke-WebRequest -UseBasicParsing -Uri $Url -Headers $Headers).Content
    }

    function Test-ReleaseAssetSupported {
        $arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
        return ($arch -eq 'AMD64')
    }

    # ── Rust toolchain and MSVC (source builds only) ───────────────────
    function Test-Msvc {
        $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
        if (-not (Test-Path $vswhere)) { return $false }
        $found = & $vswhere -products '*' -latest -requires 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64' -property installationPath
        return [bool]$found
    }

    function Test-RustOk {
        if (-not (Test-Command 'cargo') -or -not (Test-Command 'rustc')) { return $false }
        $text = (& rustc --version) -join ''
        if ($text -notmatch 'rustc (\d+\.\d+)') { return $false }
        return ([version]$Matches[1] -ge $MinRust)
    }

    function Initialize-Rust {
        Update-SessionPath
        if (-not (Test-Msvc)) {
            Write-WarnLog 'MSVC build tools not found (needed to link Rust programs)'
            $override = '--wait --quiet --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended'
            if (-not (Install-WithWinget 'Microsoft.VisualStudio.2022.BuildTools' 'Visual Studio Build Tools' @('--override', $override)) -or -not (Test-Msvc)) {
                Stop-Install 'Install the "Desktop development with C++" build tools from https://visualstudio.microsoft.com/downloads/ and run this script again (an administrator prompt may be needed)'
            }
        }
        if (Test-RustOk) { Write-InfoLog "Rust found: $((& rustc --version) -join '')"; return }
        if (Test-Command 'rustup') {
            Write-InfoLog "Updating Rust (need $MinRust or newer)"
            & rustup update stable
        } else {
            Write-InfoLog "Installing Rust with rustup (need $MinRust or newer)"
            $target = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'aarch64' } else { 'x86_64' }
            $init = Join-Path $State.Work 'rustup-init.exe'
            Get-Download "https://win.rustup.rs/$target" $init
            & $init -y --profile minimal --no-modify-path
            if ($LASTEXITCODE -ne 0) { Stop-Install "rustup-init failed (exit $LASTEXITCODE)" }
        }
        Update-SessionPath
        if (-not (Test-RustOk)) { Stop-Install "Rust $MinRust or newer is required to build from source" }
    }

    # ── Resolve, download, install ─────────────────────────────────────
    # The /releases/latest redirect needs no API call, so it is not subject to the API rate limit.
    # Releases older than this use the previous program names; there is no support for them.
    $MinRelease = [version]'0.0.5'

    function Get-TargetTag {
        $tag = if ($ref) { $ref } else { Get-LatestReleaseTag }
        $version = $null
        if ([version]::TryParse($tag.TrimStart('v'), [ref]$version) -and $version -lt $MinRelease) {
            Stop-Install "release $tag is not supported: use v$MinRelease or newer"
        }
        return $tag
    }

    function Get-LatestReleaseTag {
        $tag = ''
        try {
            $request = [Net.WebRequest]::Create("https://github.com/$RepoSlug/releases/latest")
            $request.AllowAutoRedirect = $false
            $response = $request.GetResponse()
            $location = $response.Headers['Location']
            $response.Close()
            if ($location -match '/releases/tag/([^/?#]+)$') { $tag = $Matches[1] }
        } catch { Write-DebugLog "no redirect from /releases/latest: $($_.Exception.Message)" }
        if (-not $tag) {
            try { $body = Get-Text "https://api.github.com/repos/$RepoSlug/releases/latest" }
            catch { Stop-Install "cannot read the latest release of $RepoSlug (is there a release? set GITHUB_TOKEN if rate limited)" }
            $tag = ($body | ConvertFrom-Json).tag_name
        }
        if (-not $tag) { Stop-Install "the latest release of $RepoSlug has no tag" }
        return $tag
    }

    # Status of a HEAD request after redirects, 0 when there is no answer. Writes no file.
    function Get-HttpStatus([string]$Url, [hashtable]$Headers = @{}) {
        Write-DebugLog "HEAD $Url"
        try { return [int](Invoke-WebRequest -UseBasicParsing -Method Head -Uri $Url -Headers $Headers).StatusCode }
        catch {
            if ($_.Exception.Response) { return [int]$_.Exception.Response.StatusCode }
            return 0
        }
    }

    # Fails unless the release exists. Its SHA256SUMS answers without the API and its rate limit; the
    # API is asked only when that fails.
    function Assert-Release([string]$Tag) {
        $missing = "release $Tag does not exist in $RepoSlug"
        if ($Tag.Contains('..')) { Stop-Install $missing }
        $path = [uri]::EscapeDataString($Tag).Replace('%2F', '/')
        $page = Get-HttpStatus "https://github.com/$RepoSlug/releases/download/$path/SHA256SUMS"
        if ($page -eq 200) { return }
        $headers = @{}
        if ($env:GITHUB_TOKEN) { $headers['Authorization'] = "Bearer $env:GITHUB_TOKEN" }
        $api = Get-HttpStatus "https://api.github.com/repos/$RepoSlug/releases/tags/$path" $headers
        if ($api -eq 200) { return }
        if ($page -eq 404 -or $api -eq 404) { Stop-Install $missing }
        Stop-Install "cannot check that release $Tag exists in $RepoSlug (HTTP $page); check the network"
    }

    function Get-BranchCommit([string]$Name) {
        try {
            $out = Join-Path $State.Work 'commit.txt'
            Get-Download "https://api.github.com/repos/$RepoSlug/commits/$Name" $out @{ Accept = 'application/vnd.github.sha' }
            return (Get-Content -Raw $out).Trim().Substring(0, 12)
        } catch { return '' }
    }

    # The version in that branch's VERSION file, its only source.
    function Get-BranchVersion([string]$Name) {
        try { $text = Get-Text "https://raw.githubusercontent.com/$RepoSlug/$Name/VERSION" }
        catch { Stop-Install "cannot read the VERSION file of branch $Name (does it exist?)" }
        $version = $text.Trim()
        if (-not $version) { Stop-Install "the VERSION file of branch $Name is empty" }
        return $version
    }

    # ── Earlier installs ───────────────────────────────────────────────
    $BinName = 'nexus-cli'   # what --version prints, and the .msi product name

    function Test-Admin {
        ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
    }

    function Get-BinaryVersion([string]$Path) {
        try {
            $out = [string](& $Path --version 2>$null | Select-Object -First 1)
            $words = $out.Trim() -split ' '
            if ($words[0] -eq $BinName) { return $words[-1] }
        } catch {}
        return $null
    }

    # Find-Installs returns objects with Kind (file, cargo, msi), Path, Version and Code (msi only).
    # The file at the target comes first, the .msi last.
    function Find-Installs {
        $msiDir = Join-Path $env:ProgramFiles 'nexus-cli'
        $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
                'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        $msi = @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -eq $BinName })
        $cands = @($exePath, (Join-Path $msiDir 'bin\nexus_cli.exe'), (Join-Path $env:USERPROFILE '.cargo\bin\nexus_cli.exe'))
        $cands += @(Get-Command $Program -All -CommandType Application -ErrorAction SilentlyContinue | ForEach-Object { $_.Source })
        $seen = @{}
        $found = @()
        foreach ($c in $cands) {
            if (-not $c -or -not (Test-Path -LiteralPath $c -PathType Leaf)) { continue }
            $full = [IO.Path]::GetFullPath($c)
            if ($seen.ContainsKey($full.ToLowerInvariant())) { continue }
            $seen[$full.ToLowerInvariant()] = $true
            # a file inside the .msi folder goes away with the .msi
            if ($msi.Count -and $full.StartsWith($msiDir, [StringComparison]::OrdinalIgnoreCase)) { continue }
            $ver = Get-BinaryVersion $full
            if (-not $ver) { Write-DebugLog "ignoring ${full}: not a $BinName binary"; continue }
            $kind = if ($full.StartsWith((Join-Path $env:USERPROFILE '.cargo\bin'), [StringComparison]::OrdinalIgnoreCase)) { 'cargo' } else { 'file' }
            $found += [pscustomobject]@{ Kind = $kind; Path = $full; Version = $ver; Code = $null }
        }
        foreach ($m in $msi) {
            $found += [pscustomobject]@{ Kind = 'msi'; Path = 'Apps & features'; Version = $m.DisplayVersion; Code = $m.PSChildName }
        }
        return $found
    }

    function Remove-Msi([string]$Code) {
        $argList = "/x $Code /qn /norestart"
        try {
            if (Test-Admin) { $p = Start-Process msiexec.exe -ArgumentList $argList -Wait -PassThru }
            else {
                Write-InfoLog 'Removing the .msi needs administrator rights; accept the UAC prompt'
                $p = Start-Process msiexec.exe -ArgumentList $argList -Wait -PassThru -Verb RunAs
            }
            if ($p.ExitCode -in 0, 3010) { Write-InfoLog 'Removed the .msi install' }
            else { Write-WarnLog "msiexec /x exited with $($p.ExitCode); remove $BinName in Apps & features, it may shadow the new binary" }
        } catch { Write-WarnLog "could not remove the .msi install: $($_.Exception.Message)" }
    }

    # Remove-Previous removes every earlier install except the file at the target, which is overwritten.
    # -KeepFirst also keeps the first one found, the copy whose version counts as installed: use it when
    # nothing is going to be installed.
    function Remove-Previous([switch]$Replace, [switch]$KeepFirst) {
        $target = [IO.Path]::GetFullPath($exePath)
        $all = @(Find-Installs)
        if ($KeepFirst) { $all = @($all | Select-Object -Skip 1) }
        foreach ($i in $all) {
            if ($i.Kind -eq 'file' -and $i.Path -ieq $target) {
                if ($Replace) { Write-InfoLog "Replacing $BinName $($i.Version) at $($i.Path)" }
                continue
            }
            Write-InfoLog "Removing earlier $BinName $($i.Version) ($($i.Kind)) at $($i.Path)"
            if ($i.Kind -eq 'msi') { Remove-Msi $i.Code; continue }
            $removed = $false
            if ($i.Kind -eq 'cargo' -and (Test-Command 'cargo')) {
                & cargo uninstall $BinName *> $null
                $removed = ($LASTEXITCODE -eq 0)
            }
            if (-not $removed) {
                try { Remove-Item -Force -LiteralPath $i.Path } catch { Write-WarnLog "could not remove $($i.Path): $($_.Exception.Message)" }
            }
            if (Test-Path -LiteralPath $i.Path) { Write-WarnLog "$($i.Path) is still there; remove it by hand, it may shadow the new binary" }
        }
    }

    function Install-Binary([string]$Source) {
        Remove-Previous -Replace
        New-Item -ItemType Directory -Force -Path $binDir | Out-Null
        Copy-Item -Force $Source $exePath
        Write-InfoLog "Installed $exePath"
    }

    function Install-ReleaseAsset([string]$Tag) {
        $version = $Tag.TrimStart('v')
        $name = "$Program-$version-x86_64-pc-windows-msvc.zip"
        $base = "https://github.com/$RepoSlug/releases/download/$Tag"
        $zip = Join-Path $State.Work $name
        Write-InfoLog "Downloading $name"
        try { Get-Download "$base/$name" $zip } catch { Stop-Install "release $Tag has no asset $name" }
        $sums = Join-Path $State.Work 'SHA256SUMS'
        try {
            Get-Download "$base/SHA256SUMS" $sums
            $line = Get-Content $sums | Where-Object { $_ -match " \*?$([regex]::Escape($name))$" } | Select-Object -First 1
            if (-not $line) { Stop-Install "SHA256SUMS has no entry for $name" }
            $want = ($line -split '\s+')[0].ToLowerInvariant()
            $got = (Get-FileHash -Algorithm SHA256 $zip).Hash.ToLowerInvariant()
            if ($want -ne $got) { Stop-Install "checksum mismatch for $name" }
            Write-InfoLog 'Checksum verified'
        } catch {
            if ($_.Exception.Message -match 'SHA256SUMS has no entry|checksum mismatch') { throw }
            Write-WarnLog "SHA256SUMS not found for $Tag; skipping verification"
        }
        $extract = Join-Path $State.Work 'release'
        Expand-Archive -Path $zip -DestinationPath $extract -Force
        Install-Binary (Join-Path $extract "$Program.exe")
    }

    function Install-FromSource([string]$Url, [string]$Label) {
        $zip = Join-Path $State.Work 'source.zip'
        Write-InfoLog "Downloading the source of $Label"
        try { Get-Download $Url $zip } catch { Stop-Install "cannot download the source of $Label (does it exist?)" }
        Initialize-Rust
        $src = Join-Path $State.Work 'src'
        Expand-Archive -Path $zip -DestinationPath $src -Force
        $root = Get-ChildItem -Directory $src | Select-Object -First 1
        if (-not $root -or -not (Test-Path (Join-Path $root.FullName 'Cargo.toml'))) {
            Stop-Install "$Label has no Cargo.toml: it is not the Rust version of the project"
        }
        Write-InfoLog "Building $Program (cargo build --release); this takes a few minutes"
        Push-Location $root.FullName
        try {
            & cargo build --release --locked --bin $Program
            if ($LASTEXITCODE -ne 0) { Stop-Install "cargo build failed (exit $LASTEXITCODE)" }
        } finally { Pop-Location }
        Install-Binary (Join-Path $root.FullName "target\release\$Program.exe")
    }

    # ── PATH entry ─────────────────────────────────────────────────────
    function Add-UserPath {
        $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
        $entries = @($userPath -split ';' | Where-Object { $_ })
        if ($entries -contains $binDir) { Write-DebugLog "$binDir is already on the user PATH" }
        else {
            [Environment]::SetEnvironmentVariable('Path', ((@($binDir) + $entries) -join ';'), 'User')
            Write-InfoLog "Added $binDir to the user PATH; open a new terminal to use it"
        }
        if (($env:Path -split ';') -notcontains $binDir) { $env:Path = "$binDir;$env:Path" }
    }

    function Remove-UserPath {
        $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
        $entries = @($userPath -split ';' | Where-Object { $_ })
        if ($entries -contains $binDir) {
            [Environment]::SetEnvironmentVariable('Path', (($entries | Where-Object { $_ -ne $binDir }) -join ';'), 'User')
            Write-InfoLog "Removed $binDir from the user PATH"
        }
    }

    # ── Actions ────────────────────────────────────────────────────────
    function Invoke-Install {
        Initialize-Downloader
        $tag = $null
        if ($doUpdate) {
            if ($mode -ne 'release') { Stop-Install '-Update works with releases; to rebuild a branch run again with -Main or -Branch <name>' }
            $tag = Get-TargetTag
            $want = $tag.TrimStart('v')
            $all = @(Find-Installs)
            $cur = if ($all.Count) { $all[0].Version } else { '' }
            if (-not $cur) { Write-InfoLog "$BinName is not installed; installing $tag" }
            elseif ($cur -eq $want) { Write-InfoLog "Already up to date ($cur)"; Remove-Previous -KeepFirst; return }
            else {
                $newer = $false
                try { $newer = ([version]$cur -gt [version]$want) } catch {}
                if ($newer) { Write-InfoLog "Installed $cur is newer than $tag; nothing to do (use -Release $tag to install it anyway)"; return }
                Write-InfoLog "Updating $cur -> $want"
            }
        }
        if ($mode -eq 'release') {
            if (-not $tag) { $tag = Get-TargetTag }
            Write-InfoLog "Installing release $tag on Windows ($env:PROCESSOR_ARCHITECTURE)"
            if (Test-ReleaseAssetSupported) { Install-ReleaseAsset $tag }
            else {
                Write-WarnLog "No prebuilt asset for $env:PROCESSOR_ARCHITECTURE; building $tag from source"
                Install-FromSource "https://github.com/$RepoSlug/archive/refs/tags/$tag.zip" $tag
            }
        } else {
            Write-InfoLog "Installing the latest commit of $ref on Windows ($env:PROCESSOR_ARCHITECTURE); no release needed"
            $sha = Get-BranchCommit $ref
            if ($sha) { Write-InfoLog "Commit $sha" }
            Install-FromSource "https://github.com/$RepoSlug/archive/refs/heads/$ref.zip" "branch $ref"
        }
        Add-UserPath
        $installed = (& $exePath --version) -join ''
        if ($LASTEXITCODE -ne 0) { Stop-Install 'the installed binary does not run' }
        Write-InfoLog "Verified: $installed"
        Write-InfoLog 'Ready. Data lives in %USERPROFILE%\.nexus_api (override with NEXUS_API_HOME)'
    }

    # Read-only: installs nothing, writes no file and never asks for UAC.
    function Invoke-Check {
        if ($mode -eq 'branch') {
            $label = "branch $ref"
            $latest = Get-BranchVersion $ref
        } else {
            $label = if ($ref) { "release $ref" } else { 'latest release' }
            $tag = Get-TargetTag
            if ($ref) { Assert-Release $tag }
            $latest = $tag.TrimStart('v')
        }
        $all = @(Find-Installs)
        $cur = if ($all.Count) { $all[0].Version } else { '' }
        Write-InfoLog "Installed: $(if ($cur) { $cur } else { 'none' })"
        Write-InfoLog "Available: $latest ($label)"
        if (-not $cur) { Write-InfoLog "$BinName is not installed" }
        elseif ($cur -eq $latest) { Write-InfoLog "Already up to date ($cur)" }
        else {
            $newer = $false
            try { $newer = ([version]$cur -gt [version]$latest) } catch {}
            if ($newer) { Write-InfoLog "Installed $cur is newer than $latest" }
            else { Write-InfoLog "Update available: $cur -> $latest" }
        }
    }

    function Invoke-Uninstall {
        if (Test-Path $exePath) { Remove-Item -Force $exePath; Write-InfoLog "Removed $exePath" }
        else { Write-InfoLog "$exePath not found" }
        Remove-UserPath
        Remove-Previous
        Write-InfoLog 'Done. %USERPROFILE%\.nexus_api was kept'
    }

    # ── Main ───────────────────────────────────────────────────────────
    # -Check wins over -Update, never runs an uninstall and needs no work directory.
    if ($doCheck) {
        if ($doUninstall) { Stop-Install '-Check cannot be combined with -Uninstall' }
        Write-DebugLog "mode=$mode ref=$(if ($ref) { $ref } else { 'latest' }) prefix=$prefix"
        Invoke-Check
        return
    }
    $State.Work = Join-Path ([IO.Path]::GetTempPath()) ("nexus_cli_install_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $State.Work | Out-Null
    try {
        Write-DebugLog "mode=$mode ref=$(if ($ref) { $ref } else { 'latest' }) prefix=$prefix"
        if ($doUninstall) { Invoke-Uninstall } else { Invoke-Install }
    } finally {
        Remove-Item -Recurse -Force $State.Work -ErrorAction SilentlyContinue
    }
}

# `exit` would close the caller's window under `irm | iex`, so only a real script file exits. A piped
# script rethrows instead: `powershell -Command` then exits non-zero and an interactive window stays open.
try {
    & $nexusApiInstall @{ Release = $Release; Main = [bool]$Main; Branch = $Branch; Prefix = $Prefix; Update = [bool]$Update; Check = [bool]$Check; Uninstall = [bool]$Uninstall }
} catch {
    if ($PSCommandPath) { exit 1 }
    throw
}
