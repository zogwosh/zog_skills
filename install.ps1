# Incremental installer for https://github.com/zogwosh/zog_skills
# Copies skills/<name>/ into the current project's .agents/skills/<name>/.
# Safe to re-run. Requires PowerShell and git only.
# Invoke from a project directory:
#   irm https://raw.githubusercontent.com/zogwosh/zog_skills/main/install.ps1 | iex
#   .\install.ps1 [-Target DIR] [-Cache DIR] [-Repo URL]
& {
    param(
        [Parameter(ValueFromRemainingArguments = $true)]
        [string[]]$Incoming
    )

    $ErrorActionPreference = "Stop"
    $ProgressPreference = "SilentlyContinue"
    # Keep git's stderr from becoming a terminating error in PowerShell 7.
    $PSNativeCommandUseErrorActionPreference = $false

    $DefaultRepo = "https://github.com/zogwosh/zog_skills.git"
    $ManifestName = ".zog-skills-manifest"
    $Header1 = "# Managed by zog-skills (https://github.com/zogwosh/zog_skills)."
    $Header2 = "# One skill name per line. Only these directories are updated or removed."

    function Test-FileInvocation {
        foreach ($arg in [Environment]::GetCommandLineArgs()) {
            if ($arg -eq "-File" -or $arg -eq "-f") {
                return $true
            }
        }
        return $false
    }

    function Stop-ZogSkills([string]$Message) {
        [Console]::Error.WriteLine("zog-skills: $Message")
        if (Test-FileInvocation) {
            exit 1
        }
        throw "zog-skills: $Message"
    }

    function Write-Info([string]$Message) {
        [Console]::Out.WriteLine("zog-skills: $Message")
    }

    function Show-Help {
        Write-Output @"
Usage: install.ps1 [-Target DIR] [-Cache DIR] [-Repo URL]

Run this inside the project that should receive the skills.
Each skills/<name>/ directory from the repo is copied to DIR/<name>
(default DIR: ./.agents/skills).

  -Target, --target DIR   Destination directory (overrides ZOG_SKILLS_TARGET)
  -Cache,  --cache DIR    Git cache directory (overrides ZOG_SKILLS_CACHE)
  -Repo,   --repo URL     Git remote to clone (overrides ZOG_SKILLS_REPO)

Environment:
  ZOG_SKILLS_TARGET   Destination directory
  ZOG_SKILLS_CACHE    Git cache (default: %LOCALAPPDATA%\zog-skills)
  ZOG_SKILLS_REPO     Git remote (default: the zog_skills GitHub repo)

Owned skill directories are recorded in DIR/.zog-skills-manifest.
Only those directories are replaced or removed. Other files under
.agents are left alone.
"@
    }

    function Test-SafeSkillName([string]$Name) {
        if ([string]::IsNullOrEmpty($Name)) { return $false }
        if ($Name -eq "." -or $Name -eq "..") { return $false }
        if ($Name.IndexOfAny([char[]]@('\', '/', ':', '*', '?', '"', '<', '>', '|')) -ge 0) {
            return $false
        }
        foreach ($ch in $Name.ToCharArray()) {
            if ([int]$ch -lt 32) { return $false }
        }
        return $true
    }

    function Normalize-RepoUrl([string]$Url) {
        $u = $Url.Trim().TrimEnd("/")
        if ($u.EndsWith(".git")) {
            $u = $u.Substring(0, $u.Length - 4)
        }
        return $u
    }

    function Expand-ZogPath([string]$Path) {
        if ([string]::IsNullOrEmpty($Path)) { return $Path }
        if ($Path -eq "~") { return $HOME }
        if ($Path.StartsWith("~/") -or $Path.StartsWith("~\")) {
            return (Join-Path $HOME $Path.Substring(2))
        }
        return $Path
    }

    function Test-IsLink($Item) {
        if ($Item.LinkType) { return $true }
        if (($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return $true }
        return $false
    }

    function Remove-LinkOnly([string]$Path) {
        $item = Get-Item -LiteralPath $Path -Force
        if (-not (Test-IsLink $item)) {
            Stop-ZogSkills "expected a link: $Path"
        }
        if ($item.PSIsContainer) {
            [System.IO.Directory]::Delete($item.FullName)
        } else {
            [System.IO.File]::Delete($item.FullName)
        }
    }

    function Resolve-SkillDir([string]$Path) {
        $current = $Path
        for ($i = 0; $i -lt 20; $i++) {
            if (-not (Test-Path -LiteralPath $current)) {
                Stop-ZogSkills "skill is not a directory: $Path"
            }
            $item = Get-Item -LiteralPath $current -Force
            if (-not (Test-IsLink $item)) {
                if (-not $item.PSIsContainer) {
                    Stop-ZogSkills "skill is not a directory: $Path"
                }
                return $item.FullName
            }
            $linkTarget = $item.Target
            if ($linkTarget -is [System.Array]) { $linkTarget = $linkTarget[0] }
            if ([string]::IsNullOrEmpty([string]$linkTarget)) {
                Stop-ZogSkills "cannot resolve link: $current"
            }
            $linkTarget = [string]$linkTarget
            if (-not [System.IO.Path]::IsPathRooted($linkTarget)) {
                $linkTarget = Join-Path (Split-Path -Parent $item.FullName) $linkTarget
            }
            $current = $linkTarget
        }
        Stop-ZogSkills "too many symlinks: $Path"
    }

    function Read-ManifestNames([string]$Path) {
        # Emit one string per name. Do not return a List: PowerShell unwraps it.
        if (-not (Test-Path -LiteralPath $Path)) { return }
        $item = Get-Item -LiteralPath $Path -Force
        if (Test-IsLink $item) {
            Stop-ZogSkills "manifest path is not a file: $Path"
        }
        if ($item.PSIsContainer) {
            Stop-ZogSkills "manifest path is a directory: $Path"
        }
        foreach ($line in [System.IO.File]::ReadAllLines($Path)) {
            $text = $line.TrimEnd("`r")
            if ($text.Length -eq 0 -or $text.StartsWith("#")) { continue }
            if (-not (Test-SafeSkillName $text)) {
                Stop-ZogSkills "unsafe skill name in manifest: $text"
            }
            Write-Output $text
        }
    }

    function Test-PathForce([string]$Path) {
        try {
            $null = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
            return $true
        } catch {
            return $false
        }
    }

    function Write-Manifest([string]$Path, [string[]]$Names) {
        $parent = Split-Path -Parent $Path
        if ($parent -and -not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        $unique = New-Object "System.Collections.Generic.HashSet[string]" ([StringComparer]::Ordinal)
        foreach ($name in $Names) {
            if (-not [string]::IsNullOrEmpty($name)) {
                [void]$unique.Add($name)
            }
        }
        $sorted = New-Object string[] $unique.Count
        $unique.CopyTo($sorted)
        [Array]::Sort($sorted, [StringComparer]::Ordinal)
        $nl = "`n"
        $text = $Header1 + $nl + $Header2 + $nl
        if ($sorted.Length -gt 0) {
            $text += ($sorted -join $nl) + $nl
        }
        $tmp = "$Path.tmp"
        $utf8 = New-Object System.Text.UTF8Encoding $false
        [System.IO.File]::WriteAllText($tmp, $text, $utf8)
        if (Test-Path -LiteralPath $Path) {
            $existing = Get-Item -LiteralPath $Path -Force
            if ($existing.PSIsContainer -and -not (Test-IsLink $existing)) {
                Stop-ZogSkills "manifest path is a directory: $Path"
            }
            if (Test-IsLink $existing) {
                Remove-LinkOnly $Path
            } else {
                Remove-Item -LiteralPath $Path -Force
            }
        }
        Move-Item -LiteralPath $tmp -Destination $Path
    }

    function Sync-OwnedSkill([string]$Source, [string]$Dest) {
        $stagingRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("zog-skills-" + [guid]::NewGuid().ToString("n"))
        New-Item -ItemType Directory -Path $stagingRoot | Out-Null
        try {
            $resolved = Resolve-SkillDir $Source
            $staged = Join-Path $stagingRoot "skill"
            Copy-Item -LiteralPath $resolved -Destination $staged -Recurse -Force
            $parent = Split-Path -Parent $Dest
            if ($parent -and -not (Test-Path -LiteralPath $parent)) {
                New-Item -ItemType Directory -Path $parent -Force | Out-Null
            }
            $removedLink = $false
            $backup = Join-Path $stagingRoot "old"
            if (Test-PathForce $Dest) {
                $existing = Get-Item -LiteralPath $Dest -Force
                if (Test-IsLink $existing) {
                    Remove-LinkOnly $Dest
                    $removedLink = $true
                } else {
                    Move-Item -LiteralPath $Dest -Destination $backup
                }
            }
            try {
                Move-Item -LiteralPath $staged -Destination $Dest
            } catch {
                if ((Test-Path -LiteralPath $backup) -and -not (Test-Path -LiteralPath $Dest)) {
                    Move-Item -LiteralPath $backup -Destination $Dest
                }
                if ($removedLink) {
                    Stop-ZogSkills "failed to install $Dest (the previous link was removed; its target was not)"
                }
                throw
            }
        } finally {
            if (Test-Path -LiteralPath $stagingRoot) {
                Remove-Item -LiteralPath $stagingRoot -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }

    if ($null -eq $Incoming) { $Incoming = @() }

    $TargetFlag = $null
    $CacheFlag = $null
    $RepoFlag = $null
    $Help = $false
    for ($i = 0; $i -lt $Incoming.Count; $i++) {
        $arg = [string]$Incoming[$i]
        $value = $null
        $flag = $null
        if ($arg -eq "-Target" -or $arg -eq "--target" -or $arg -eq "-Cache" -or $arg -eq "--cache" -or $arg -eq "-Repo" -or $arg -eq "--repo") {
            if ($i + 1 -ge $Incoming.Count) {
                Stop-ZogSkills "missing value for $arg"
            }
            $i++
            $flag = $arg
            $value = [string]$Incoming[$i]
        } elseif ($arg.StartsWith("--target=")) {
            $flag = "--target"
            $value = $arg.Substring(9)
        } elseif ($arg.StartsWith("-Target=")) {
            $flag = "-Target"
            $value = $arg.Substring(8)
        } elseif ($arg.StartsWith("--cache=")) {
            $flag = "--cache"
            $value = $arg.Substring(8)
        } elseif ($arg.StartsWith("-Cache=")) {
            $flag = "-Cache"
            $value = $arg.Substring(7)
        } elseif ($arg.StartsWith("--repo=")) {
            $flag = "--repo"
            $value = $arg.Substring(7)
        } elseif ($arg.StartsWith("-Repo=")) {
            $flag = "-Repo"
            $value = $arg.Substring(6)
        } elseif ($arg -eq "-Help" -or $arg -eq "--help" -or $arg -eq "-h" -or $arg -eq "-?") {
            $Help = $true
            continue
        } else {
            Stop-ZogSkills "unknown argument: $arg"
        }
        if ($flag -eq "-Target" -or $flag -eq "--target") { $TargetFlag = $value }
        elseif ($flag -eq "-Cache" -or $flag -eq "--cache") { $CacheFlag = $value }
        elseif ($flag -eq "-Repo" -or $flag -eq "--repo") { $RepoFlag = $value }
    }

    if ($Help) {
        Show-Help
        if (Test-FileInvocation) { exit 0 }
        return
    }

    $target = $TargetFlag
    if ([string]::IsNullOrEmpty($target)) { $target = $env:ZOG_SKILLS_TARGET }
    if ([string]::IsNullOrEmpty($target)) {
        $target = Join-Path (Get-Location).Path ".agents/skills"
    }
    $target = Expand-ZogPath $target

    $cache = $CacheFlag
    if ([string]::IsNullOrEmpty($cache)) { $cache = $env:ZOG_SKILLS_CACHE }
    if ([string]::IsNullOrEmpty($cache)) {
        if (-not [string]::IsNullOrEmpty($env:LOCALAPPDATA)) {
            $cache = Join-Path $env:LOCALAPPDATA "zog-skills"
        } elseif (-not [string]::IsNullOrEmpty($HOME)) {
            $cache = Join-Path (Join-Path $HOME ".cache") "zog-skills"
        } else {
            Stop-ZogSkills "LOCALAPPDATA and HOME are not set"
        }
    }
    $cache = Expand-ZogPath $cache

    $repo = $RepoFlag
    if ([string]::IsNullOrEmpty($repo)) { $repo = $env:ZOG_SKILLS_REPO }
    if ([string]::IsNullOrEmpty($repo)) { $repo = $DefaultRepo }

    if ([string]::IsNullOrEmpty($target)) { Stop-ZogSkills "target directory is empty" }
    if ([string]::IsNullOrEmpty($cache)) { Stop-ZogSkills "cache directory is empty" }
    if ([string]::IsNullOrEmpty($repo)) { Stop-ZogSkills "repo URL is empty" }

    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        Stop-ZogSkills "git is not installed"
    }

    $previousPrompt = $env:GIT_TERMINAL_PROMPT
    $env:GIT_TERMINAL_PROMPT = "0"
    try {
        $target = [System.IO.Path]::GetFullPath($target)
        $cache = [System.IO.Path]::GetFullPath($cache)

        if (Test-Path -LiteralPath $cache) {
            $isRepo = $false
            try {
                & git -C $cache rev-parse --is-inside-work-tree 1>$null 2>$null
                if ($LASTEXITCODE -eq 0) { $isRepo = $true }
            } catch {
                $isRepo = $false
            }
            if (-not $isRepo) {
                Stop-ZogSkills "cache exists but is not a git repository: $cache"
            }
            $actual = (& git -C $cache remote get-url origin)
            if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrEmpty($actual)) {
                Stop-ZogSkills "cache has no origin remote: $cache"
            }
            $actual = "$actual".Trim()
            if ((Normalize-RepoUrl $actual) -ne (Normalize-RepoUrl $repo)) {
                Stop-ZogSkills "cache at $cache tracks $actual, not $repo"
            }
            $dirty = & git -C $cache status --porcelain
            if ($LASTEXITCODE -ne 0) {
                Stop-ZogSkills "git status failed in $cache"
            }
            if ($dirty) {
                Stop-ZogSkills "cache has uncommitted changes: $cache"
            }
            Write-Info "updating $cache"
            & git -C $cache pull --ff-only --no-rebase --quiet
            if ($LASTEXITCODE -ne 0) {
                Stop-ZogSkills "git pull --ff-only failed in $cache"
            }
        } else {
            $cacheParent = Split-Path -Parent $cache
            if ($cacheParent -and -not (Test-Path -LiteralPath $cacheParent)) {
                New-Item -ItemType Directory -Path $cacheParent -Force | Out-Null
            }
            Write-Info "cloning into $cache"
            & git clone --quiet -- $repo $cache
            if ($LASTEXITCODE -ne 0) {
                Stop-ZogSkills "git clone failed: $repo"
            }
        }

        $skillsRoot = Join-Path $cache "skills"
        if (-not (Test-Path -LiteralPath $skillsRoot -PathType Container)) {
            Stop-ZogSkills "repository has no skills directory"
        }

        if (-not (Test-Path -LiteralPath $target)) {
            New-Item -ItemType Directory -Path $target -Force | Out-Null
        }
        $targetItem = Get-Item -LiteralPath $target -Force
        if (Test-IsLink $targetItem) {
            $target = (Resolve-SkillDir $target)
        } else {
            $target = $targetItem.FullName
        }
        $skillsFull = (Resolve-SkillDir $skillsRoot)
        if ($target -eq $skillsFull) {
            Stop-ZogSkills "target is the cache skills directory"
        }

        $manifestPath = Join-Path $target $ManifestName
        $oldNames = New-Object System.Collections.Generic.List[string]
        foreach ($found in @(Read-ManifestNames $manifestPath)) {
            if ($found -is [string] -and $found.Length -gt 0) {
                [void]$oldNames.Add($found)
            }
        }
        $oldSet = New-Object "System.Collections.Generic.HashSet[string]" ([StringComparer]::Ordinal)
        foreach ($oldName in $oldNames) { [void]$oldSet.Add($oldName) }

        $repoNames = New-Object System.Collections.Generic.List[string]
        foreach ($dir in @(Get-ChildItem -LiteralPath $skillsRoot -Force -Directory)) {
            if ($dir.Name.StartsWith(".")) { continue }
            if (-not (Test-SafeSkillName $dir.Name)) {
                Stop-ZogSkills "unsafe skill name: $($dir.Name)"
            }
            $repoNames.Add($dir.Name)
        }
        $repoSet = New-Object "System.Collections.Generic.HashSet[string]" ([StringComparer]::Ordinal)
        foreach ($repoName in $repoNames) { [void]$repoSet.Add($repoName) }

        $synced = New-Object System.Collections.Generic.List[string]
        foreach ($repoName in $repoNames) {
            $dest = Join-Path $target $repoName
            if (Test-PathForce $dest) {
                if (-not $oldSet.Contains($repoName)) {
                    [Console]::Error.WriteLine("zog-skills: skip $repoName (already exists and is not managed by this installer)")
                    continue
                }
            }
            Sync-OwnedSkill (Join-Path $skillsRoot $repoName) $dest
            $synced.Add($repoName)
            $combined = New-Object System.Collections.Generic.List[string]
            foreach ($kept in @($oldNames)) {
                if ($kept -is [string] -and $kept.Length -gt 0) {
                    [void]$combined.Add($kept)
                }
            }
            foreach ($done in $synced) {
                [void]$combined.Add($done)
            }
            Write-Manifest $manifestPath $combined.ToArray()
            Write-Info "synced $repoName"
        }

        foreach ($oldName in $oldNames) {
            if ([string]::IsNullOrEmpty($oldName)) { continue }
            if ($repoSet.Contains($oldName)) { continue }
            $dest = Join-Path $target $oldName
            if (-not (Test-PathForce $dest)) { continue }
            $existing = Get-Item -LiteralPath $dest -Force
            if (Test-IsLink $existing) {
                Remove-LinkOnly $dest
                Write-Info "removed $oldName"
            } elseif ($existing.PSIsContainer) {
                Remove-Item -LiteralPath $dest -Recurse -Force
                Write-Info "removed $oldName"
            } else {
                [Console]::Error.WriteLine("zog-skills: not removing $oldName (not a directory)")
            }
        }

        Write-Manifest $manifestPath $synced.ToArray()
        $finalNames = New-Object "System.Collections.Generic.HashSet[string]" ([StringComparer]::Ordinal)
        foreach ($done in $synced) { [void]$finalNames.Add($done) }
        Write-Info ("synced {0} skill(s) into {1}" -f $finalNames.Count, $target)
    } catch {
        $msg = $_.Exception.Message
        if ($msg -notlike "zog-skills:*") {
            [Console]::Error.WriteLine("zog-skills: $msg")
        }
        if (Test-FileInvocation) { exit 1 }
        throw
    } finally {
        if ($null -eq $previousPrompt) {
            Remove-Item Env:GIT_TERMINAL_PROMPT -ErrorAction SilentlyContinue
        } else {
            $env:GIT_TERMINAL_PROMPT = $previousPrompt
        }
    }

    if (Test-FileInvocation) { exit 0 }
} @args
