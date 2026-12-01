#Requires -Version 5.1
# OpenCode plugin pack installer
# Windows PowerShell 5.1, user-folder only, no admin.
# Never creates or writes cli.json. Backups are renames, never deletes.

[CmdletBinding()]
param(
    [switch] $Offline,
    [switch] $DryRun,
    [switch] $SkipMemory,
    [switch] $SkipGit,
    [switch] $SkipCost,
    [switch] $IncludeLocalTokens,
    [string] $ConfigDir
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$PackRoot = $PSScriptRoot
if (-not $PackRoot) {
    $PackRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
}
$VendorDir = Join-Path $PackRoot "vendor"

function ConvertFrom-VendorBase64 {
    param([string] $SourceDir)
    if (-not (Test-Path -LiteralPath $SourceDir)) { return }
    $files = @(Get-ChildItem -LiteralPath $SourceDir -Filter "*.tgz.b64" -ErrorAction SilentlyContinue)
    foreach ($f in $files) {
        $destName = $f.Name
        if ($destName.EndsWith(".b64")) {
            $destName = $destName.Substring(0, $destName.Length - 4)
        }
        $dest = Join-Path $f.DirectoryName $destName
        if (Test-Path -LiteralPath $dest) { continue }
        if ($DryRun) {
            Write-Info ("DRYRUN: would decode " + $f.Name)
            continue
        }
        $raw = [System.IO.File]::ReadAllText($f.FullName)
        $raw = [regex]::Replace($raw, "\s+", "")
        $bytes = [System.Convert]::FromBase64String($raw)
        [System.IO.File]::WriteAllBytes($dest, $bytes)
        Write-Info ("Decoded " + $destName)
    }
}

ConvertFrom-VendorBase64 -SourceDir $VendorDir

function Write-Info {
    param([string] $Message)
    Write-Host $Message
}

function Get-OpenCodeConfigDir {
    if ($ConfigDir -and $ConfigDir.Trim().Length -gt 0) {
        return [System.IO.Path]::GetFullPath($ConfigDir)
    }
    if ($env:XDG_CONFIG_HOME -and $env:XDG_CONFIG_HOME.Trim().Length -gt 0) {
        return Join-Path $env:XDG_CONFIG_HOME "opencode"
    }
    return Join-Path $env:USERPROFILE ".config\opencode"
}

function Assert-UserFolderPath {
    param([string] $Path)
    $full = [System.IO.Path]::GetFullPath($Path)
    $userHome = [System.IO.Path]::GetFullPath($env:USERPROFILE)
    $xdg = $null
    if ($env:XDG_CONFIG_HOME -and $env:XDG_CONFIG_HOME.Trim().Length -gt 0) {
        $xdg = [System.IO.Path]::GetFullPath($env:XDG_CONFIG_HOME)
    }
    $ok = $full.StartsWith($userHome, [System.StringComparison]::OrdinalIgnoreCase)
    if (-not $ok -and $xdg) {
        $ok = $full.StartsWith($xdg, [System.StringComparison]::OrdinalIgnoreCase)
    }
    if (-not $ok) {
        throw "Refusing to write outside your user folder: $full"
    }
    return $full
}

function New-TimestampName {
    return (Get-Date).ToString("yyyyMMdd-HHmmss")
}

function Get-UniqueBackupPath {
    param([string] $OriginalPath)
    $stamp = New-TimestampName
    $backup = "$OriginalPath.bak-$stamp"
    $i = 2
    while (Test-Path -LiteralPath $backup) {
        $backup = "$OriginalPath.bak-$stamp-$i"
        $i++
    }
    return $backup
}

function Backup-ByRename {
    param([string] $Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        return $null
    }
    $backup = Get-UniqueBackupPath -OriginalPath $Path
    if ($DryRun) {
        Write-Info "DRYRUN: would rename `"$Path`" to `"$backup`""
        return $backup
    }
    Rename-Item -LiteralPath $Path -NewName (Split-Path -Leaf $backup)
    Write-Info "Backup: $backup"
    return $backup
}

function Get-OpenCodeVersion {
    $cmd = Get-Command opencode -ErrorAction SilentlyContinue
    if (-not $cmd) {
        return $null
    }
    try {
        $exe = $cmd.Path
        if (-not $exe) { $exe = [string]$cmd.Definition }
        $text = & $exe --version 2>&1 | Out-String
    } catch {
        return $null
    }
    if ($text -match '(\d+\.\d+\.\d+)') {
        return $Matches[1]
    }
    return $null
}

function Test-VersionAtLeast {
    param([string] $Current, [string] $Minimum)
    try {
        return ([Version]$Current -ge [Version]$Minimum)
    } catch {
        return $false
    }
}

function ConvertFrom-JsoncText {
    param([string] $Text)
    $chars = $Text.ToCharArray()
    $sb = New-Object System.Text.StringBuilder
    $i = 0
    $n = $chars.Length
    $inString = $false
    $escape = $false
    while ($i -lt $n) {
        $c = $chars[$i]
        if ($inString) {
            [void]$sb.Append($c)
            if ($escape) {
                $escape = $false
            } elseif ($c -eq [char]92) {
                $escape = $true
            } elseif ($c -eq [char]34) {
                $inString = $false
            }
            $i++
            continue
        }
        if ($c -eq [char]34) {
            $inString = $true
            [void]$sb.Append($c)
            $i++
            continue
        }
        if ($c -eq [char]47 -and ($i + 1) -lt $n -and $chars[$i + 1] -eq [char]47) {
            $i += 2
            while ($i -lt $n -and $chars[$i] -ne [char]10) { $i++ }
            continue
        }
        if ($c -eq [char]47 -and ($i + 1) -lt $n -and $chars[$i + 1] -eq [char]42) {
            $i += 2
            while ($i + 1 -lt $n -and -not ($chars[$i] -eq [char]42 -and $chars[$i + 1] -eq [char]47)) { $i++ }
            if ($i + 1 -lt $n) { $i += 2 } else { $i = $n }
            continue
        }
        [void]$sb.Append($c)
        $i++
    }
    $stripped = $sb.ToString()
    $stripped = [regex]::Replace($stripped, ",\s*([}\]])", '${1}')
    return ($stripped | ConvertFrom-Json)
}

function ConvertTo-PrettyJson {
    param($Value, [int] $Level = 0)
    $pad = "  " * $Level
    $padInner = "  " * ($Level + 1)

    if ($null -eq $Value) { return "null" }

    if ($Value -is [bool] -or $Value -is [System.Boolean]) {
        if ($Value) { return "true" } else { return "false" }
    }

    if ($Value -is [string]) {
        return (Escape-JsonString $Value)
    }

    if ($Value -is [byte] -or $Value -is [int] -or $Value -is [long] -or $Value -is [decimal] -or $Value -is [double] -or $Value -is [single] -or $Value -is [uint32] -or $Value -is [uint64] -or $Value -is [int16] -or $Value -is [uint16]) {
        return $Value.ToString([System.Globalization.CultureInfo]::InvariantCulture)
    }

    # Unwrap single-object PSCustomObject arrays later; first handle lists.
    $isList = $false
    if ($Value -is [System.Array]) { $isList = $true }
    elseif ($Value -is [System.Collections.IList] -and -not ($Value -is [string])) { $isList = $true }

    if ($isList) {
        $items = @()
        foreach ($item in $Value) {
            $items += (ConvertTo-PrettyJson -Value $item -Level ($Level + 1))
        }
        if ($items.Count -eq 0) { return "[]" }
        $joined = ($items | ForEach-Object { $padInner + $_ }) -join ",`r`n"
        return "[{0}{1}{0}{2}]" -f "`r`n", $joined, $pad
    }

    if ($Value -is [System.Management.Automation.PSCustomObject] -or $Value -is [System.Collections.IDictionary]) {
        $props = @()
        if ($Value -is [System.Collections.IDictionary]) {
            foreach ($key in $Value.Keys) {
                $props += @{ Name = [string]$key; Value = $Value[$key] }
            }
        } else {
            foreach ($p in $Value.PSObject.Properties) {
                if ($p.MemberType -eq "NoteProperty") {
                    $props += @{ Name = $p.Name; Value = $p.Value }
                }
            }
        }
        if ($props.Count -eq 0) { return "{}" }
        $parts = @()
        foreach ($p in $props) {
            $parts += ($padInner + (Escape-JsonString $p.Name) + ": " + (ConvertTo-PrettyJson -Value $p.Value -Level ($Level + 1)))
        }
        $joined = $parts -join ",`r`n"
        return "{{{0}{1}{0}{2}}}" -f "`r`n", $joined, $pad
    }

    return (Escape-JsonString ([string]$Value))
}

function Escape-JsonString {
    param([string] $Text)
    if ($null -eq $Text) { return '""' }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append([char]34)
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if ($ch -eq [char]34) { [void]$sb.Append("\`"") }
        elseif ($ch -eq [char]92) { [void]$sb.Append("\\") }
        elseif ($ch -eq [char]8) { [void]$sb.Append("\b") }
        elseif ($ch -eq [char]12) { [void]$sb.Append("\f") }
        elseif ($ch -eq [char]10) { [void]$sb.Append("\n") }
        elseif ($ch -eq [char]13) { [void]$sb.Append("\r") }
        elseif ($ch -eq [char]9) { [void]$sb.Append("\t") }
        elseif ($code -lt 32) { [void]$sb.AppendFormat("\u{0:x4}", $code) }
        else { [void]$sb.Append($ch) }
    }
    [void]$sb.Append([char]34)
    return $sb.ToString()
}

function Write-Utf8NoBom {
    param([string] $Path, [string] $Text)
    $enc = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

function Read-Utf8File {
    param([string] $Path)
    return [System.IO.File]::ReadAllText($Path)
}

function Get-PackageKey {
    param($Entry)
    $raw = $null
    if ($Entry -is [string]) {
        $raw = $Entry
    } elseif ($Entry -and ($Entry.PSObject.Properties.Name -contains "package")) {
        $raw = [string]$Entry.package
    }
    if (-not $raw) { return $null }
    $raw = $raw.Trim().TrimEnd("/\")
    if ($raw -match '^(file:|\./|\.\./|[A-Za-z]:[\\/]|/)') {
        $leaf = Split-Path -Leaf ($raw -replace '^file:///', '' -replace '^file://', '')
        return (Get-CanonicalPluginId $leaf)
    }
    if ($raw -match '^(@[^/]+/[^@/]+)(?:@.+)?$') {
        return (Get-CanonicalPluginId $Matches[1])
    }
    if ($raw -match '^([^@/]+)(?:@.+)?$') {
        return (Get-CanonicalPluginId $Matches[1])
    }
    return (Get-CanonicalPluginId $raw)
}

function Get-CanonicalPluginId {
    param([string] $Name)
    if (-not $Name) { return $Name }
    $n = $Name.Trim().TrimEnd("/\")
    switch -Regex ($n) {
        '^(operator-opencode-v2|@aerovato/operator-opencode-v2)$' { return "@aerovato/operator-opencode-v2" }
        '^(opencode-cost|@lidtop/opencode-cost)$' { return "@lidtop/opencode-cost" }
        '^(opencode-local-tokens|@nandoblanco/opencode-local-tokens)$' { return "@nandoblanco/opencode-local-tokens" }
        '^(opencode-git-plugin)$' { return "opencode-git-plugin" }
        default { return $n }
    }
}

function New-PluginList {
    param($Existing)
    $list = @()
    if ($null -eq $Existing) { return $list }
    if ($Existing -is [string]) {
        $list += $Existing
        return $list
    }
    if ($Existing -is [System.Array] -or ($Existing -is [System.Collections.IList] -and -not ($Existing -is [string]))) {
        foreach ($item in $Existing) { $list += $item }
        return $list
    }
    $list += $Existing
    return $list
}

function Test-PluginPresent {
    param($List, [string] $Key)
    $want = Get-CanonicalPluginId $Key
    foreach ($item in $List) {
        $have = Get-PackageKey -Entry $item
        if ($have -and [string]::Equals($have, $want, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Find-Tar {
    $tar = Get-Command tar -ErrorAction SilentlyContinue
    if ($tar) { return $tar.Source }
    $candidates = @(
        "$env:SystemRoot\System32\tar.exe",
        "$env:WinDir\System32\tar.exe"
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    throw "tar.exe was not found. Windows 11 includes it. Cannot unpack plugin tarballs."
}

function Expand-NpmTarball {
    param([string] $Tarball, [string] $Destination)
    if (-not (Test-Path -LiteralPath $Tarball)) {
        throw "Missing tarball: $Tarball"
    }
    $tar = Find-Tar
    $parent = Split-Path -Parent $Destination
    if (-not (Test-Path -LiteralPath $parent)) {
        if (-not $DryRun) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
    }
    if (Test-Path -LiteralPath $Destination) {
        Backup-ByRename -Path $Destination | Out-Null
    }
    if ($DryRun) {
        Write-Info "DRYRUN: would extract `"$Tarball`" to `"$Destination`""
        return
    }
    $stage = Join-Path $parent (".pack-extract-" + (New-TimestampName))
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    $extractOk = $false
    try {
        & $tar -xzf $Tarball -C $stage
        if ($LASTEXITCODE -ne 0) {
            throw "tar failed on $Tarball"
        }
        $pkg = Join-Path $stage "package"
        if (-not (Test-Path -LiteralPath $pkg)) {
            throw "Tarball did not contain a package/ folder: $Tarball"
        }
        New-Item -ItemType Directory -Path $Destination -Force | Out-Null
        Get-ChildItem -LiteralPath $pkg -Force | ForEach-Object {
            Move-Item -LiteralPath $_.FullName -Destination (Join-Path $Destination $_.Name)
        }
        $extractOk = $true
    } finally {
        if (Test-Path -LiteralPath $stage) {
            if ($extractOk) {
                Remove-Item -LiteralPath $stage -Recurse -Force
            } else {
                $failed = Get-UniqueBackupPath -OriginalPath ($stage + ".failed")
                Rename-Item -LiteralPath $stage -NewName (Split-Path -Leaf $failed)
                Write-Info "Left failed extract at $failed"
            }
        }
    }
}

function Get-ConfigFileToEdit {
    param([string] $Dir)
    $json = Join-Path $Dir "opencode.json"
    $jsonc = Join-Path $Dir "opencode.jsonc"
    $jsonExists = Test-Path -LiteralPath $json
    $jsoncExists = Test-Path -LiteralPath $jsonc
    if ($jsonExists -and -not $jsoncExists) { return $json }
    if ($jsoncExists -and -not $jsonExists) { return $jsonc }
    if ($jsonExists -and $jsoncExists) {
        # Prefer the file that already has a plugin list. If both or neither, prefer opencode.json.
        $jsonHas = $false
        $jsoncHas = $false
        try {
            $a = ConvertFrom-JsoncText (Read-Utf8File $json)
            if ($a.PSObject.Properties.Name -contains "plugins" -or $a.PSObject.Properties.Name -contains "plugin") { $jsonHas = $true }
        } catch { }
        try {
            $b = ConvertFrom-JsoncText (Read-Utf8File $jsonc)
            if ($b.PSObject.Properties.Name -contains "plugins" -or $b.PSObject.Properties.Name -contains "plugin") { $jsoncHas = $true }
        } catch { }
        if ($jsonHas -and -not $jsoncHas) { return $json }
        if ($jsoncHas -and -not $jsonHas) { return $jsonc }
        return $json
    }
    return $json
}

function Merge-PluginsIntoConfig {
    param(
        [string] $ConfigFile,
        [string[]] $ToAdd
    )
    if ($ToAdd.Count -eq 0) {
        Write-Info "No server/config plugins to add."
        return
    }

    $existingText = $null
    $obj = $null
    if (Test-Path -LiteralPath $ConfigFile) {
        $existingText = Read-Utf8File $ConfigFile
        try {
            $obj = ConvertFrom-JsoncText $existingText
        } catch {
            $hint = Join-Path (Split-Path $ConfigFile) ("plugin-pack-additions-" + (New-TimestampName) + ".json")
            $fragment = @{ plugins = $ToAdd }
            $fragText = ConvertTo-PrettyJson -Value ([pscustomobject]$fragment)
            if (-not $DryRun) {
                Write-Utf8NoBom -Path $hint -Text ($fragText + "`r`n")
            }
            Write-Info "Could not parse $ConfigFile as JSON/JSONC. Left it unchanged (no backup was made)."
            Write-Info "Wrote a merge fragment to $hint"
            Write-Info "Add those plugin entries by hand, then start OpenCode."
            return
        }
    } else {
        $obj = [pscustomobject]@{
            '$schema' = "https://opencode.ai/config.json"
        }
    }

    $propNames = @($obj.PSObject.Properties.Name)
    $listName = $null
    if ($propNames -contains "plugins") { $listName = "plugins" }
    elseif ($propNames -contains "plugin") { $listName = "plugin" }
    else { $listName = "plugins" }

    $current = @()
    if ($propNames -contains $listName) {
        $current = New-PluginList -Existing $obj.$listName
    }

    $added = @()
    foreach ($entry in $ToAdd) {
        $key = Get-PackageKey -Entry $entry
        if (Test-PluginPresent -List $current -Key $key) {
            Write-Info "Already present, leaving unchanged: $key"
            continue
        }
        $current += $entry
        $added += $entry
    }

    if ($added.Count -eq 0) {
        Write-Info "Config already has the requested plugins: $ConfigFile"
        return
    }

    if ($propNames -contains $listName) {
        $obj.$listName = $current
    } else {
        $obj | Add-Member -MemberType NoteProperty -Name $listName -Value $current
    }

    $newText = (ConvertTo-PrettyJson -Value $obj) + "`r`n"
    if ($DryRun) {
        Write-Info "DRYRUN: would merge into $ConfigFile :"
        foreach ($a in $added) { Write-Info "  + $a" }
        return
    }

    if (Test-Path -LiteralPath $ConfigFile) {
        Backup-ByRename -Path $ConfigFile | Out-Null
    }
    $parent = Split-Path -Parent $ConfigFile
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    Write-Utf8NoBom -Path $ConfigFile -Text $newText
    Write-Info "Updated $ConfigFile"
    foreach ($a in $added) { Write-Info "  + $a" }
}

# --- plan ---
$ConfigRoot = Assert-UserFolderPath (Get-OpenCodeConfigDir)
Write-Info "OpenCode config dir: $ConfigRoot"
if ($DryRun) { Write-Info "Mode: DRYRUN (no files will be changed)" }
if ($Offline) { Write-Info "Mode: Offline (use vendored tarballs and local paths)" }

$cliPath = Join-Path $ConfigRoot "cli.json"
if (Test-Path -LiteralPath $cliPath) {
    Write-Info "Found cli.json. It will not be read, written, renamed, or replaced."
} else {
    Write-Info "No cli.json present. This installer will not create one."
}

$ocVer = Get-OpenCodeVersion
if ($ocVer) {
    Write-Info "Detected OpenCode version: $ocVer"
} else {
    Write-Info "OpenCode was not found on PATH. Config will still be prepared."
}

$useCost = -not $SkipCost
$useTokens = [bool]$IncludeLocalTokens
if ($useCost -and $ocVer -and -not (Test-VersionAtLeast -Current $ocVer -Minimum "2.2.0")) {
    Write-Info "@lidtop/opencode-cost needs OpenCode 2.2.0+. This version is $ocVer, so /tokens will be used instead of /cost."
    $useCost = $false
    $useTokens = $true
}
if ($SkipCost) { $useCost = $false }

$configAdds = @()
if (-not $SkipMemory) {
    if ($Offline) {
        $configAdds += "./plugin-pack/vendor/operator-opencode-v2"
    } else {
        $configAdds += "@aerovato/operator-opencode-v2@2.5.0"
    }
}
if ($useCost) {
    if ($Offline) {
        $configAdds += "./plugin-pack/vendor/opencode-cost"
    } else {
        $configAdds += "@lidtop/opencode-cost@0.5.0"
    }
}
if ($useTokens) {
    if ($Offline) {
        $configAdds += "./plugin-pack/vendor/opencode-local-tokens"
    } else {
        $configAdds += "@nandoblanco/opencode-local-tokens@0.1.3"
    }
}

if (-not (Test-Path -LiteralPath $ConfigRoot)) {
    if ($DryRun) {
        Write-Info "DRYRUN: would create $ConfigRoot"
    } else {
        New-Item -ItemType Directory -Path $ConfigRoot -Force | Out-Null
        Write-Info "Created $ConfigRoot"
    }
}

$configFile = Get-ConfigFileToEdit -Dir $ConfigRoot
Merge-PluginsIntoConfig -ConfigFile $configFile -ToAdd $configAdds

# Offline vendor extracts for server plugins (paths referenced above)
if ($Offline) {
    $vendorDest = Join-Path $ConfigRoot "plugin-pack\vendor"
    Assert-UserFolderPath $vendorDest | Out-Null
    if (-not $SkipMemory) {
        Expand-NpmTarball -Tarball (Join-Path $VendorDir "aerovato-operator-opencode-v2-2.5.0.tgz") -Destination (Join-Path $vendorDest "operator-opencode-v2")
    }
    if ($useCost) {
        Expand-NpmTarball -Tarball (Join-Path $VendorDir "lidtop-opencode-cost-0.5.0.tgz") -Destination (Join-Path $vendorDest "opencode-cost")
    }
    if ($useTokens) {
        Expand-NpmTarball -Tarball (Join-Path $VendorDir "nandoblanco-opencode-local-tokens-0.1.3.tgz") -Destination (Join-Path $vendorDest "opencode-local-tokens")
    }
}

# Git panel: discoverable local plugin directory. Do not add to opencode.json or cli.json.
if (-not $SkipGit) {
    $pluginsDir = Join-Path $ConfigRoot "plugins"
    $gitDest = Join-Path $pluginsDir "opencode-git-plugin"
    Assert-UserFolderPath $gitDest | Out-Null
    Expand-NpmTarball -Tarball (Join-Path $VendorDir "opencode-git-plugin-0.3.0.tgz") -Destination $gitDest
    if (-not $DryRun) {
        $shim = Join-Path $gitDest "tui.js"
        if (-not (Test-Path -LiteralPath $shim)) {
            $shimText = "export { default } from `"./dist/tui.js`";`r`n"
            Write-Utf8NoBom -Path $shim -Text $shimText
        }
    }
    Write-Info "Git panel installed to $gitDest"
}

Write-Info ""
Write-Info "Done. Start OpenCode (fully quit first if it was running)."
Write-Info "Memory: run /operator:user-init once, then /operator:project-init in a project."
if (-not $SkipGit) {
    Write-Info "Git: in a repository, press Leader+G or use Git Panel: Focus List."
}
if ($useCost) {
    Write-Info "Tokens/cost: run /cost  (needs OpenCode 2.2.0+)."
}
if ($useTokens) {
    Write-Info "Tokens: run /tokens  (optional /handoff)."
}
Write-Info "Thinking level: press Ctrl+T to cycle reasoning variants, or pick #low/#medium/#high in /models."
Write-Info "cli.json was not changed."
