# Builds the project for Windows and Linux into export/, as zip files, after
# bringing the fork's export templates up to date.
#
#   powershell -ExecutionPolicy Bypass -File Tools/build.ps1 [options]
#
# Steps, in order; any failure stops the run:
#   1. Templates. Each is rebuilt when it is missing or stale - older than the
#      fork's editor, or than the fork's last commit:
#        Linux    wsl bash <fork's folder>/linux-template/build.sh, which installs it
#        Windows  scons in the fork's worktree; installed from its bin/ here
#   2. Exports of the "Linux" and "Windows Desktop" presets (export_presets.cfg):
#        export/linux/    -> export/graphics-experiments-linux-x86_64.zip
#        export/windows/  -> export/graphics-experiments-windows-x86_64.zip
#      The Gaussian splat files the scenes name are copied beside the executable:
#      they are in a folder Godot ignores, which no export filter reaches.
#      Experiments/GaussianSplat/gaussian_splat.gd looks for them there.
#
# Options:
#   -Plan                 say what would be done, and stop
#   -SkipTemplates        rebuild no template; a stale one stops the run
#   -AllowStaleTemplates  rebuild no template, and export with a stale one
#   -NoSplats             leave the splat files out: about 500 MB less, unpacked, but
#                         the Gaussian splat scenes show no splats
#   -Godot <path>         the fork's editor console exe
#
# The Linux template's one-time setup (WSL clone, builder image) is described
# in its build.sh.
# It follows the Fast Food Factory project's tools/build.ps1.

param(
    [string]$Godot = "E:/Source/Repos/godot-custom/godot-local-development/bin/godot.windows.editor.x86_64.console.exe",
    [switch]$Plan,
    [switch]$SkipTemplates,
    [switch]$AllowStaleTemplates,
    [switch]$NoSplats
)

$ErrorActionPreference = "Stop"
$project = Split-Path -Parent $PSScriptRoot
$started = Get-Date

function Say([string]$message) { Write-Host "build: $message" -ForegroundColor Cyan }
function Warn([string]$message) { Write-Host "build: warning: $message" -ForegroundColor Yellow }
function Fail([string]$message) {
    Write-Host "build: $message" -ForegroundColor Red
    exit 1
}

if (-not (Test-Path $Godot)) {
    Fail "the fork's editor is not at $Godot (pass -Godot <path to its console exe>)."
}
$Godot = (Resolve-Path $Godot).Path
$bin = Split-Path -Parent $Godot
$fork = Split-Path -Parent $bin
$linuxBuild = Join-Path (Split-Path -Parent $fork) "linux-template/build.sh"

# Templates are installed per editor version, in a folder named like 4.9.dev:
# the version number and the status, which --version follows with the build's name.
$fullVersion = "$(& $Godot --headless --version | Select-Object -Last 1)".Trim()
if ($fullVersion -notmatch '^(\d+(?:\.\d+)+\.[a-z]+\d*)\.') {
    Fail "the editor's version could not be read from '$fullVersion'."
}
$version = $Matches[1]
$templates = Join-Path $env:APPDATA "Godot/export_templates/$version"

# --- 1. Templates ------------------------------------------------------------

# A template older than the editor lacks what the fork gained since, and the
# project's scripts may not even compile in it.
$reference = (Get-Item $Godot).LastWriteTime
$guiEditor = Join-Path $bin "godot.windows.editor.x86_64.exe"
if ((Test-Path $guiEditor) -and (Get-Item $guiEditor).LastWriteTime -gt $reference) {
    $reference = (Get-Item $guiEditor).LastWriteTime
}
if (Test-Path (Join-Path $fork ".git")) {
    $iso = & git -C $fork log -1 --format=%cI
    if ($LASTEXITCODE -ne 0 -or -not $iso) { Fail "the fork's last commit could not be read in $fork." }
    $commitTime = [datetime]::Parse($iso)
    if ($commitTime -gt $reference) {
        Warn "the fork has a commit newer than its editor, which may need a rebuild."
        $reference = $commitTime
    }
} else {
    Warn "$fork is not a git worktree, so templates are compared with the editor only."
}

# What the Windows export takes from the fork's bin/, the template first. The
# D3D12 Agility SDK DLLs go beside it: the export copies them next to the executable.
$windowsFiles = @(
    @{ From = "godot.windows.template_release.x86_64.exe"; To = "windows_release_x86_64.exe" },
    @{ From = "godot.windows.template_release.x86_64.console.exe"; To = "windows_release_x86_64_console.exe" },
    @{ From = "D3D12Core.dll"; To = "D3D12Core.x86_64.dll" },
    @{ From = "d3d12SDKLayers.dll"; To = "d3d12SDKLayers.x86_64.dll" })

# Why the file cannot serve as a template, or an empty string if it can.
function Get-Problem([string]$path) {
    if (-not (Test-Path $path)) { return "missing" }
    $time = (Get-Item $path).LastWriteTime
    if ($time -lt $reference) {
        return "stale: built $($time.ToString('yyyy-MM-dd HH:mm')), the fork is from $($reference.ToString('yyyy-MM-dd HH:mm'))"
    }
    return ""
}

function Install-WindowsTemplate {
    New-Item -ItemType Directory -Force $templates | Out-Null
    foreach ($file in $windowsFiles) {
        $from = Join-Path $bin $file.From
        $to = Join-Path $templates $file.To
        if (-not (Test-Path $from)) { continue }
        if (-not (Test-Path $to) -or (Get-Item $from).LastWriteTime -gt (Get-Item $to).LastWriteTime) {
            Say "installing $($file.To) from the fork's bin/"
            Copy-Item $from $to -Force
        }
    }
}

$linuxTemplate = Join-Path $templates "linux_release.x86_64"
$windowsTemplate = Join-Path $templates "windows_release_x86_64.exe"
$windowsBuilt = Join-Path $bin $windowsFiles[0].From

$linuxProblem = Get-Problem $linuxTemplate
$windowsProblem = Get-Problem $windowsTemplate
# A current build in the fork's bin/ only has to be installed.
$installOnly = $windowsProblem -and -not (Get-Problem $windowsBuilt)

$rebuilds = -not ($SkipTemplates -or $AllowStaleTemplates)
$action = if ($rebuilds) { "to be rebuilt" } else { "not to be rebuilt" }
if ($linuxProblem) { Say "Linux template: $linuxProblem - $action" } else { Say "Linux template: up to date" }
if ($installOnly) { Say "Windows template: $windowsProblem - a current one is in the fork's bin/, to be installed" }
elseif ($windowsProblem) { Say "Windows template: $windowsProblem - $action" }
else { Say "Windows template: up to date" }

if ($Plan) {
    Say "then: export and zip Linux and Windows"
    exit 0
}

if ($rebuilds -and $linuxProblem) {
    if (-not (Get-Command wsl -ErrorAction SilentlyContinue)) { Fail "wsl is not on PATH, needed for the Linux template." }
    if (-not (Test-Path $linuxBuild)) { Fail "the Linux template's build script is not at $linuxBuild." }
    Say "building the Linux template"
    $wslPath = "/mnt/" + $linuxBuild.Substring(0, 1).ToLower() + ($linuxBuild.Substring(2) -replace "\\", "/")
    & wsl bash $wslPath
    if ($LASTEXITCODE -ne 0) { Fail "the Linux template build failed (exit code $LASTEXITCODE)." }
}
if ($rebuilds -and $windowsProblem -and -not $installOnly) {
    if (-not (Get-Command scons -ErrorAction SilentlyContinue)) {
        Fail "scons is not on PATH (pip install scons), needed for the Windows template."
    }
    Say "building the Windows template"
    Push-Location $fork
    try {
        & scons platform=windows target=template_release arch=x86_64
        $sconsCode = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    if ($sconsCode -ne 0) { Fail "the Windows template build failed (exit code $sconsCode)." }
    # scons leaves the files untouched when nothing they are made of has
    # changed. It has just confirmed that they are current, so date them now.
    foreach ($file in $windowsFiles[0..1]) {
        $built = Join-Path $bin $file.From
        if (Test-Path $built) { (Get-Item $built).LastWriteTime = Get-Date }
    }
}
Install-WindowsTemplate

foreach ($template in @($linuxTemplate, $windowsTemplate)) {
    $problem = Get-Problem $template
    if (-not $problem) { continue }
    $name = Split-Path -Leaf $template
    if ($AllowStaleTemplates -and $problem -ne "missing") { Warn "exporting with $name, $problem" }
    else { Fail "the template $name is $problem. Run without -SkipTemplates or -AllowStaleTemplates to rebuild it." }
}

# --- 2. Exports --------------------------------------------------------------

# Runs the editor on the project. Its output goes to a log, as Windows
# PowerShell would make each line on stderr an error; the exit code decides.
function Invoke-Godot([string]$log, [string[]]$arguments) {
    $ErrorActionPreference = "Continue"
    & $Godot --headless --path $project @arguments *> $log
    return $LASTEXITCODE
}

# The splat files the scenes name, as paths from the project's folder.
function Get-SplatFiles {
    $found = @{}
    $scenes = Get-ChildItem (Join-Path $project "Scenes") -Recurse -Filter *.tscn
    foreach ($match in ($scenes | Select-String -Pattern '^source_path = "res://([^"]+)"')) {
        $path = $match.Matches[0].Groups[1].Value
        if ($found.ContainsKey($path)) { continue }
        $found[$path] = $true
        if (Test-Path -LiteralPath (Join-Path $project $path)) { $path }
        else { Warn "$path is missing, named by $($match.Path): its splats will not show" }
    }
}

function Export-Preset([string]$preset, [string]$folder, [string]$main, [string[]]$files) {
    $dir = Join-Path $project "export/$folder"
    $zip = "export/graphics-experiments-$folder-x86_64.zip"
    $zipPath = Join-Path $project $zip
    # A clean start, so that nothing of an older build is taken for this one's.
    if (Test-Path $dir) { Remove-Item -Recurse -Force $dir }
    if (Test-Path $zipPath) { Remove-Item -Force $zipPath }
    New-Item -ItemType Directory -Force $dir | Out-Null
    Say "exporting $preset ($version)"
    $log = Join-Path $project "export/$folder.log"
    $code = Invoke-Godot $log @("--export-release", $preset, (Join-Path $dir $main))
    if ($code -ne 0) { Fail "the $preset export failed (exit code $code); see export/$folder.log." }
    foreach ($file in $files) {
        if (-not (Test-Path (Join-Path $dir $file))) {
            Fail "the $preset export did not produce $file; see export/$folder.log."
        }
    }
    foreach ($file in $splats) {
        $to = Join-Path $dir $file
        New-Item -ItemType Directory -Force (Split-Path -Parent $to) | Out-Null
        Copy-Item -LiteralPath (Join-Path $project $file) $to
    }
    # Windows' own tar, as Compress-Archive can write the paths of subfolders with
    # backslashes, which unpack wrongly on Linux. By full path: Git Bash has another tar.
    Say "zipping $folder"
    $names = @(Get-ChildItem -Name $dir)
    & "$env:SystemRoot/System32/tar.exe" -a -c -f $zipPath -C $dir @names
    if ($LASTEXITCODE -ne 0) { Fail "$zip could not be written (exit code $LASTEXITCODE)." }
    Say "$zip ready"
}

$export = Join-Path $project "export"
New-Item -ItemType Directory -Force $export | Out-Null
# Keeps the editor from importing what is built there.
New-Item -ItemType File -Force (Join-Path $export ".gdignore") | Out-Null

$splats = @()
if (-not $NoSplats) {
    $splats = @(Get-SplatFiles)
    Say "$($splats.Count) splat files go with each build"
}

Say "importing the project"
$importCode = Invoke-Godot (Join-Path $export "import.log") @("--import")
if ($importCode -ne 0) { Fail "the import failed (exit code $importCode); see export/import.log." }

# One after the other: two editors on one project would share its .godot folder.
Export-Preset "Linux" "linux" "graphics-experiments.x86_64" `
    @("graphics-experiments.x86_64", "graphics-experiments.pck")
Export-Preset "Windows Desktop" "windows" "GraphicsExperiments.exe" `
    @("GraphicsExperiments.exe", "GraphicsExperiments.console.exe", "GraphicsExperiments.pck", "D3D12Core.dll")

Say ("all done ({0:mm\:ss})" -f ((Get-Date) - $started))
