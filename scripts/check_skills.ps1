# Static consistency checks for bridge/skills/*/SKILL.md.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\check_skills.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\check_skills.ps1 -Strict
#
# The skills are prompt code: a renamed tool, a removed error code, or a
# missing skill is not caught by the integrity manifest. This script checks:
#   1. frontmatter: kebab-case name matching the directory, description present
#   2. every bma_* / matlab_status mentioned by a skill exists in
#      bridge/lib/tools.js
#   2b. every `references/xxx.md` pointer in SKILL.md resolves
#   3. every registered tool is mentioned by at least one skill (coverage)
#   4. every BMA_* code mentioned by a skill or reference exists in a MATLAB
#      error identifier, a MATLAB BMA_* literal, or a bridge error code
#   5. size warning when a SKILL.md or references/*.md exceeds the
#      prompt-pruner thresholdChars (the pruner keeps only head+tail)
#
# Exit code 0 = no hard failures; 1 = at least one hard failure. -Strict makes
# size warnings fatal; use it after the large skills are split into references.

param(
    [string]$ProjectRoot = '',
    [switch]$Strict
)

$ErrorActionPreference = 'Stop'
if ($ProjectRoot -eq '') { $ProjectRoot = Split-Path -Parent $PSScriptRoot }
$root = (Resolve-Path $ProjectRoot).Path

$fail = 0
$warn = 0

function Add-Fail([string]$Message) {
    Write-Output "[FAIL] $Message"
    $script:fail++
}
function Add-Warn([string]$Message) {
    Write-Output "[WARN] $Message"
    $script:warn++
}
function Add-Pass([string]$Message) {
    Write-Output "[PASS] $Message"
}

Write-Output '== check_skills =='
Write-Output "root: $root"

# --- skills ----------------------------------------------------------------
$skillsDir = Join-Path $root 'bridge\skills'
$skillFiles = @()
if (Test-Path $skillsDir) {
    foreach ($dir in (Get-ChildItem $skillsDir -Directory | Sort-Object Name)) {
        $path = Join-Path $dir.FullName 'SKILL.md'
        if (-not (Test-Path $path)) {
            Add-Fail "$($dir.Name): SKILL.md missing"
            continue
        }
        $skillFiles += [pscustomobject]@{
            Name = $dir.Name
            Path = $path
            Body = (Get-Content $path -Raw -Encoding UTF8)
        }
    }
}
if ($skillFiles.Count -eq 0) {
    Add-Fail "no SKILL.md under $skillsDir"
} else {
    Add-Pass "skills found: $($skillFiles.Count)"
}

# --- registered tools ------------------------------------------------------
$toolsJsPath = Join-Path $root 'bridge\lib\tools.js'
if (-not (Test-Path $toolsJsPath)) {
    Add-Fail 'bridge/lib/tools.js missing'
    $toolSet = @{}
} else {
    $toolsJs = Get-Content $toolsJsPath -Raw -Encoding UTF8
    $toolSet = @{}
    foreach ($m in [regex]::Matches($toolsJs, "name:\s*'(bma_[a-z0-9_]+|matlab_status)'")) {
        $toolSet[$m.Groups[1].Value] = $true
    }
    if ($toolSet.Count -eq 0) { Add-Fail 'no tool names parsed from bridge/lib/tools.js' }
    else { Add-Pass "registered tools parsed: $($toolSet.Count)" }
}

# --- implementation error codes -------------------------------------------
$implCodes = @{}
$matlabDir = Join-Path $root 'matlab'
if (Test-Path $matlabDir) {
    $matlabFiles = @(Get-ChildItem $matlabDir -Recurse -File -Filter *.m |
        Where-Object { $_.FullName -notmatch '\\tests\\' })
    $matlabText = ($matlabFiles | ForEach-Object { Get-Content $_.FullName -Raw -Encoding UTF8 }) -join "`n"
    foreach ($m in [regex]::Matches($matlabText, 'BMA_[A-Z][A-Z0-9_]+')) {
        $implCodes[$m.Value] = $true
    }
    # MATLAB error identifiers: bma:blind:sealed -> BMA_SEALED
    foreach ($m in [regex]::Matches($matlabText, 'bma:[A-Za-z0-9_:]+')) {
        $parts = $m.Value -split ':'
        $last = $parts[$parts.Count - 1]
        $code = 'BMA_' + ($last.ToUpperInvariant() -replace '[^A-Z0-9_]', '_')
        $implCodes[$code] = $true
    }
}
$bridgeLibDir = Join-Path $root 'bridge\lib'
if (Test-Path $bridgeLibDir) {
    $bridgeFiles = @(Get-ChildItem $bridgeLibDir -File -Filter *.js |
        Where-Object { $_.Name -ne 'tools.js' })
    $bridgeText = ($bridgeFiles | ForEach-Object { Get-Content $_.FullName -Raw -Encoding UTF8 }) -join "`n"
    foreach ($m in [regex]::Matches($bridgeText, 'BMA_[A-Z][A-Z0-9_]+')) {
        $implCodes[$m.Value] = $true
    }
}
# A trailing underscore is a family prefix, not a concrete code.
$partial = @($implCodes.Keys | Where-Object { $_ -match '_$' })
foreach ($key in $partial) { [void]$implCodes.Remove($key) }
if ($implCodes.Count -eq 0) { Add-Fail 'no BMA_* codes parsed from matlab/ or bridge/lib/' }
else { Add-Pass "implementation codes parsed: $($implCodes.Count)" }

# --- per-skill checks ------------------------------------------------------
$mentionedTools = @{}
$mentionedCodes = @{}
foreach ($skill in $skillFiles) {
    $body = [string]$skill.Body
    $fm = [regex]::Match($body, '(?s)\A---\r?\n(.*?)\r?\n---')
    if (-not $fm.Success) {
        Add-Fail "$($skill.Name): missing YAML frontmatter"
    } else {
        $front = $fm.Groups[1].Value
        $nameMatch = [regex]::Match($front, '(?m)^name:\s*(.+?)\s*$')
        $descMatch = [regex]::Match($front, '(?m)^description:\s*(.+?)\s*$')
        if (-not $nameMatch.Success) {
            Add-Fail "$($skill.Name): frontmatter name missing"
        } else {
            $declared = $nameMatch.Groups[1].Value.Trim().Trim('"').Trim("'")
            if ($declared -notmatch '^[a-z0-9]+(-[a-z0-9]+)*$') {
                Add-Fail "$($skill.Name): name '$declared' is not kebab-case"
            } elseif ($declared -ne $skill.Name) {
                Add-Fail "$($skill.Name): frontmatter name '$declared' does not match directory"
            }
        }
        if (-not $descMatch.Success -or $descMatch.Groups[1].Value.Trim().Length -lt 20) {
            Add-Fail "$($skill.Name): description missing or shorter than 20 chars"
        }
    }

    # Every `references/xxx.md` pointer in SKILL.md must resolve.
    $skillDir = Split-Path $skill.Path -Parent
    foreach ($m in [regex]::Matches($body, 'references/[A-Za-z0-9_.-]+\.md')) {
        $rel = $m.Value
        $full = Join-Path $skillDir ($rel -replace '/', '\')
        if (-not (Test-Path $full)) {
            Add-Fail "$($skill.Name): referenced file '$rel' is missing"
        }
    }

    # Scan the skill body plus its references/ files for tool and code mentions.
    $scanTargets = @([pscustomobject]@{ Name = $skill.Name; Body = $body })
    $refDir = Join-Path (Split-Path $skill.Path -Parent) 'references'
    if (Test-Path $refDir) {
        foreach ($ref in (Get-ChildItem $refDir -File -Filter *.md | Sort-Object Name)) {
            $scanTargets += [pscustomobject]@{
                Name = "$($skill.Name)/references/$($ref.Name)"
                Body = (Get-Content $ref.FullName -Raw -Encoding UTF8)
            }
        }
    }
    foreach ($target in $scanTargets) {
        $text = [string]$target.Body
        foreach ($m in [regex]::Matches($text, '(?<![A-Za-z0-9_])bma_[a-z0-9_]+')) {
            $toolName = $m.Value
            if ($toolName -match '_$') { continue }
            $mentionedTools[$toolName] = $true
            if (-not $toolSet.ContainsKey($toolName)) {
                Add-Fail "$($target.Name): mentions unknown tool '$toolName'"
            }
        }
        foreach ($m in [regex]::Matches($text, '(?<![A-Za-z0-9_])matlab_status(?![A-Za-z0-9_])')) {
            $mentionedTools['matlab_status'] = $true
        }
        foreach ($m in [regex]::Matches($text, '(?<![A-Za-z0-9_])BMA_[A-Z][A-Z0-9_]+')) {
            $code = $m.Value
            if ($code -match '_$') { continue }
            $mentionedCodes[$code] = $true
            if (-not $implCodes.ContainsKey($code)) {
                Add-Fail "$($target.Name): mentions unknown error code '$code'"
            }
        }
    }
}

if ($toolSet.Count -gt 0) {
    foreach ($toolName in ($toolSet.Keys | Sort-Object)) {
        if (-not $mentionedTools.ContainsKey($toolName)) {
            Add-Fail "tool '$toolName' is not mentioned by any skill"
        }
    }
    Add-Pass "tools mentioned by skills: $($mentionedTools.Count)/$($toolSet.Count)"
}

# --- size budget (prompt-pruner threshold) --------------------------------
$threshold = 12000
$cordisPath = Join-Path $root 'bridge\cordis.patch.yml'
if (Test-Path $cordisPath) {
    $thresholdMatch = Select-String -Path $cordisPath -Pattern 'thresholdChars:\s*(\d+)' |
        Select-Object -First 1
    if ($thresholdMatch -and $thresholdMatch.Matches.Count -gt 0) {
        $threshold = [int]$thresholdMatch.Matches[0].Groups[1].Value
    }
}
foreach ($skill in $skillFiles) {
    $length = ([string]$skill.Body).Length
    if ($length -gt $threshold) {
        $message = "$($skill.Name): $length chars exceeds prompt-pruner threshold $threshold; split into references/ or raise thresholdChars"
        if ($Strict) { Add-Fail $message } else { Add-Warn $message }
    }
    $refDir = Join-Path (Split-Path $skill.Path -Parent) 'references'
    if (Test-Path $refDir) {
        foreach ($ref in (Get-ChildItem $refDir -File -Filter *.md | Sort-Object Name)) {
            $refLength = (Get-Content $ref.FullName -Raw -Encoding UTF8).Length
            if ($refLength -gt $threshold) {
                $message = "$($skill.Name)/references/$($ref.Name): $refLength chars exceeds prompt-pruner threshold $threshold; split the reference"
                if ($Strict) { Add-Fail $message } else { Add-Warn $message }
            }
        }
    }
}

# --- summary ---------------------------------------------------------------
Write-Output ''
Write-Output ("== {0} skill(s), fail={1}, warn={2} ==" -f $skillFiles.Count, $fail, $warn)
if ($fail -gt 0) { exit 1 }
exit 0
