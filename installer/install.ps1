# Goblin Ledger installer 0.4.2
# Cleans up every stray copy, then installs to ONE fixed place: C:\GoblinLedger
# Writes a log to the Desktop and never closes without showing you why.

$Here = $PSScriptRoot
if (-not $Here) { $Here = Split-Path -Parent $MyInvocation.MyCommand.Path }

$Desktop = [Environment]::GetFolderPath("Desktop")
$LogFile = Join-Path $Desktop "GoblinLedger-install-log.txt"
try { Start-Transcript -Path $LogFile -Force | Out-Null } catch { }

function Say($msg, $color = "Cyan") { Write-Host $msg -ForegroundColor $color }
function Done($msg) { Write-Host $msg -ForegroundColor Green }
function Warn($msg) { Write-Host $msg -ForegroundColor Yellow }

$script:Problem = $null

try {
    Say "== Goblin Ledger installer 0.4.2 ==" "Green"
    Say "A log of everything is being saved to your Desktop as GoblinLedger-install-log.txt"
    Write-Host ""

    # ---------- 1. Python ----------
    Say "[1/6] Finding Python..."

    function Test-RealPython($exe) {
        if (-not $exe) { return $false }
        if (-not (Test-Path $exe)) { return $false }
        if ($exe -like "*WindowsApps*") { return $false }
        try {
            $v = & $exe -c "import sys; print(sys.version_info[0]*100+sys.version_info[1])" 2>$null
            return ([int]$v -ge 309)
        } catch { return $false }
    }

    function Find-Python {
        $cands = @()
        # Every known install layout, including the newer AppData\Local\Python\pythoncore-* one
        $bases = @(
            "$env:LOCALAPPDATA\Python",
            "$env:LOCALAPPDATA\Programs\Python",
            "$env:ProgramFiles",
            "${env:ProgramFiles(x86)}",
            "C:\"
        )
        foreach ($base in $bases) {
            if ($base -and (Test-Path $base)) {
                $cands += Get-ChildItem -Path $base -Directory -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -match '^(Python3|pythoncore-3)' } |
                    Sort-Object Name -Descending |
                    ForEach-Object { Join-Path $_.FullName "python.exe" }
            }
        }
        # Anything the launcher or PATH knows about
        foreach ($probe in @(,@("py","-3")) + @(,@("python")) + @(,@("python3"))) {
            try {
                $exe = $probe[0]
                $pre = @()
                if ($probe.Length -gt 1) { $pre = $probe[1..($probe.Length - 1)] }
                $out = & $exe @($pre + @("-c", "import sys; print(sys.executable)")) 2>$null
                if ($out) { $cands += ($out | Select-Object -Last 1).ToString().Trim() }
            } catch { }
        }
        foreach ($c in $cands) { if (Test-RealPython $c) { return $c } }
        return $null
    }

    $Python = Find-Python
    if (-not $Python) {
        Warn "Python not found. Installing it now. This takes a minute or two."
        $winget = Get-Command winget -ErrorAction SilentlyContinue
        if ($winget) {
            & winget install --id Python.Python.3.12 -e --scope user --accept-package-agreements --accept-source-agreements --silent | Out-Host
        } else {
            $url = "https://www.python.org/ftp/python/3.12.8/python-3.12.8-amd64.exe"
            $tmp = Join-Path $env:TEMP "python-installer.exe"
            Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing
            Start-Process -FilePath $tmp -ArgumentList "/quiet InstallAllUsers=0 PrependPath=1 Include_launcher=1" -Wait
        }
        $Python = Find-Python
    }
    if (-not $Python) { throw "Python still isn't found after trying to install it." }
    Done "Python: $Python"

    # ---------- 2. WoW Forever ----------
    Say "`n[2/6] Finding WoW Forever..."
    function Find-Forever {
        $roots = @()
        foreach ($d in (Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
            $r = $d.Root
            $roots += @(
                "${r}Program Files (x86)\World of Warcraft",
                "${r}Program Files\World of Warcraft",
                "${r}World of Warcraft",
                "${r}Games\World of Warcraft",
                "${r}Battle.net\World of Warcraft",
                "${r}Blizzard\World of Warcraft"
            )
        }
        foreach ($r in $roots) {
            $f = Join-Path $r "_forever_"
            if (Test-Path $f) { return $f }
        }
        return $null
    }
    $Forever = Find-Forever
    if (-not $Forever) {
        Warn "Couldn't find it. A folder picker will open: choose your  World of Warcraft\_forever_  folder."
        Add-Type -AssemblyName System.Windows.Forms
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = "Pick your World of Warcraft\_forever_ folder"
        if ($dlg.ShowDialog() -ne "OK") { throw "No WoW folder was picked." }
        $Forever = $dlg.SelectedPath
        if ((Split-Path -Leaf $Forever) -ne "_forever_" -and (Test-Path (Join-Path $Forever "_forever_"))) {
            $Forever = Join-Path $Forever "_forever_"
        }
    }
    Done "WoW Forever: $Forever"
    $AddOns = Join-Path $Forever "Interface\AddOns"
    New-Item -ItemType Directory -Force -Path $AddOns | Out-Null

    # ---------- 3. Clean up every stray copy ----------
    Say "`n[3/6] Cleaning up copies in the wrong places..."
    $AppRoot = "C:\GoblinLedger"
    try {
        New-Item -ItemType Directory -Force -Path $AppRoot -ErrorAction Stop | Out-Null
    } catch {
        $AppRoot = Join-Path $env:LOCALAPPDATA "GoblinLedger"
        New-Item -ItemType Directory -Force -Path $AppRoot | Out-Null
        Warn "  Couldn't use C:\GoblinLedger, using $AppRoot instead."
    }
    $oldSpots = @(
        (Join-Path $AddOns "GoblinLedger\companion"),
        (Join-Path $AddOns "GoblinLedger\GoblinLedger"),
        (Join-Path $AddOns "GoblinLedger\GoblinLedger_Data"),
        (Join-Path $AddOns "GoblinLedger\tools"),
        (Join-Path $AddOns "GoblinLedger-Installer"),
        (Join-Path $AddOns "GoblinLedger-AddOns"),
        (Join-Path ([Environment]::GetFolderPath("MyDocuments")) "GoblinLedger"),
        (Join-Path "$env:USERPROFILE\Documents" "GoblinLedger"),
        (Join-Path "$env:USERPROFILE\OneDrive\Documents" "GoblinLedger"),
        (Join-Path "$env:USERPROFILE\Downloads" "GoblinLedger")
    )
    # Unpacked installer folders and loose addon copies left in Downloads or on the Desktop.
    foreach ($dir in @("$env:USERPROFILE\Downloads", $Desktop)) {
        if (Test-Path $dir) {
            $oldSpots += Get-ChildItem -Path $dir -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match '^GoblinLedger' } |
                ForEach-Object { $_.FullName }
        }
    }
    # Never delete the folder this installer is running from.
    $oldSpots = $oldSpots | Where-Object {
        $_ -and ($Here -notlike "$_*")
    } | Select-Object -Unique

    # Rescue an existing price database / config before deleting anything
    foreach ($spot in $oldSpots) {
        if ($spot -eq $AppRoot) { continue }
        if (-not (Test-Path $spot)) { continue }
        foreach ($keep in @("goblin.sqlite", "config.json")) {
            $src = Join-Path $spot $keep
            $dst = Join-Path $AppRoot $keep
            if ((Test-Path $src) -and -not (Test-Path $dst)) {
                Copy-Item -Force $src $dst
                Done "  Kept your existing $keep from $spot"
            }
        }
        try {
            Remove-Item -Recurse -Force $spot -ErrorAction Stop
            Done "  Removed $spot"
        } catch {
            Warn "  Couldn't remove $spot - close any window using it and delete it by hand."
        }
    }
    $startupOld = Join-Path ([Environment]::GetFolderPath("Startup")) "Goblin Ledger Sync.lnk"
    if (Test-Path $startupOld) { Remove-Item -Force $startupOld -ErrorAction SilentlyContinue }
    Done "Cleanup finished."

    # ---------- 4. Addon ----------
    Say "`n[4/6] Installing the addon..."
    $dstAddon = Join-Path $AddOns "GoblinLedger"
    if (Test-Path $dstAddon) { Remove-Item -Recurse -Force $dstAddon }
    Copy-Item -Recurse -Force (Join-Path $Here "GoblinLedger") $dstAddon
    $dstData = Join-Path $AddOns "GoblinLedger_Data"
    if (-not (Test-Path $dstData)) {
        Copy-Item -Recurse -Force (Join-Path $Here "GoblinLedger_Data") $dstData
    } else {
        Done "  Kept your existing price data."
    }
    if (-not (Test-Path (Join-Path $dstAddon "GoblinLedger.toc"))) { throw "The addon didn't land right: $dstAddon\GoblinLedger.toc is missing." }
    Done "Addon: $dstAddon"
    Done "Data:  $dstData"

    # ---------- 5. Sync app ----------
    Say "`n[5/6] Installing the sync app to $AppRoot ..."
    Copy-Item -Force (Join-Path $Here "companion\goblin_sync.py") $AppRoot
    Copy-Item -Force (Join-Path $Here "companion\config.example.json") $AppRoot

    $cfgPath = Join-Path $AppRoot "config.json"
    if (Test-Path $cfgPath) {
        $cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json
    } else {
        $cfg = Get-Content (Join-Path $AppRoot "config.example.json") -Raw | ConvertFrom-Json
    }
    $cfg.addon_data_dir = $dstData
    if (-not $cfg.client_id) { $cfg.client_id = "37c5071184dd46da85bcfd4648752d6d" }
    # WriteAllText with UTF8Encoding($false) = no byte-order mark. Set-Content -Encoding UTF8
    # adds one in Windows PowerShell 5.1, and Python's json refuses to read it.
    [System.IO.File]::WriteAllText($cfgPath, ($cfg | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding $false))

    # Launchers use the full path to python.exe, so PATH never matters again
    "@echo off`r`ntitle Goblin Ledger Setup`r`ncd /d `"%~dp0`"`r`n`"$Python`" goblin_sync.py setup`r`necho.`r`npause`r`n" |
        Set-Content -Encoding ASCII (Join-Path $AppRoot "setup.bat")
    "@echo off`r`ntitle Goblin Ledger Sync`r`ncd /d `"%~dp0`"`r`n`"$Python`" goblin_sync.py run`r`necho.`r`necho The sync stopped. Read the lines above.`r`npause`r`n" |
        Set-Content -Encoding ASCII (Join-Path $AppRoot "start_sync.bat")

    "@echo off`r`ntitle Goblin Ledger Probe`r`ncd /d `"%~dp0`"`r`n`"$Python`" goblin_sync.py probe`r`necho.`r`npause`r`n" |
        Set-Content -Encoding ASCII (Join-Path $AppRoot "probe.bat")

    $ws = New-Object -ComObject WScript.Shell
    foreach ($place in @($Desktop, [Environment]::GetFolderPath("Startup"))) {
        $sc = $ws.CreateShortcut((Join-Path $place "Goblin Ledger Sync.lnk"))
        $sc.TargetPath = Join-Path $AppRoot "start_sync.bat"
        $sc.WorkingDirectory = $AppRoot
        $sc.Save()
    }
    Done "Sync app: $AppRoot"
    Done "Shortcut 'Goblin Ledger Sync' is on your Desktop and starts with Windows."

    # ---------- 6. First-time setup ----------
    Say "`n[6/6] Setup" "Green"
    Push-Location $AppRoot
    if ($cfg.client_secret) {
        Say "Your keys are already saved, so this runs on its own. Nothing to type."
        Write-Host ""
        & $Python goblin_sync.py autosetup
    } else {
        Warn "One thing is needed: your Blizzard Client Secret."
        Warn "Paste it at the prompt. Press Enter at every other question."
        Write-Host ""
        & $Python goblin_sync.py setup
    }
    $setupCode = $LASTEXITCODE
    Pop-Location
    if ($setupCode -ne 0) { throw "Setup didn't finish cleanly (exit code $setupCode). The lines above say why." }

    Write-Host ""
    Done "ALL DONE."
    Done "Starting the price sync now in its own window. Leave that window open while you play."
    Start-Process -FilePath (Join-Path $AppRoot "start_sync.bat") -WorkingDirectory $AppRoot
    Write-Host ""
    Say "In game: open your bags, bank, mailbox and profession windows once on each character, then type /gl"
    Say "To load fresh prices while playing, type /reload"
}
catch {
    $script:Problem = $_
    Write-Host ""
    Write-Host "PROBLEM: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "$($_.ScriptStackTrace)" -ForegroundColor DarkGray
    Write-Host ""
    Write-Host "Nothing is broken. Send Claude the log file on your Desktop:" -ForegroundColor Yellow
    Write-Host "  $LogFile" -ForegroundColor Yellow
}
finally {
    try { Stop-Transcript | Out-Null } catch { }
    Write-Host ""
    Read-Host "Press Enter to close this window"
}
