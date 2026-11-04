<#
    0-shell control panel. Started by start-0shell.bat (double-click it).

    0-shell is Unix-only (std::os::unix, libc), so it is built and run inside
    WSL (Ubuntu). Every Linux-side action goes through tools/wsl.sh, called
    with "wsl.exe -e" so no shell code is ever quoted here.

    Menu: setup (dependencies, .env), build and run (0-shell and real bash
    side by side in a demo sandbox), quality (tests, clippy, fmt, the
    automatic audit and an audit walkthrough), debug, presenter mode for the
    auditor, git, and the Bahraini explanation video by chapter.

    -Run '1','5','Q'  runs menu choices without a keyboard (used for testing).
    -NoBrowser        never opens windows, editors or browsers (testing).
#>
param(
    [string[]]$Run = @(),
    [switch]$NoBrowser,
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$MoreRun = @()
)

# "powershell -File" does not parse @('1','2'): accept "-Run 1,2,Q" and
# "-Run 1 2 Q" too.
$Run = @(@($Run) + @($MoreRun) | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim(" '`"@()") } | Where-Object { $_ -ne '' })

$ErrorActionPreference = 'Continue'
$Root       = Split-Path -Parent $PSScriptRoot
$EnvFile    = Join-Path $Root '.env'
$EnvExample = Join-Path $Root '.env.example'
$MenuDir    = Join-Path $Root 'target\menu'     # gitignored scratch files
$Queue      = New-Object System.Collections.Queue
foreach ($r in $Run) { $Queue.Enqueue($r) }

$Host.UI.RawUI.WindowTitle = '0-shell Control Panel'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$OutputEncoding = [Text.Encoding]::UTF8

# Titles of the windows we open; Stop-Window finds them by these.
$ShellTitle = '0-shell'
$BashTitle  = '0-shell - real bash'
$DebugTitle = '0-shell - debug run'

# ------------------------------------------------------------------ output helpers
function Write-Info([string]$m) { Write-Host "  $m" }
function Write-Ok([string]$m)   { Write-Host "  $m" -ForegroundColor Green }
function Write-Warn([string]$m) { Write-Host "  $m" -ForegroundColor Yellow }
function Write-Err([string]$m)  { Write-Host "  $m" -ForegroundColor Red }
function Write-Cmd([string]$m)  { Write-Host "  > $m" -ForegroundColor DarkCyan }
function Write-Title([string]$m) { Write-Host ''; Write-Host "  ---------- $m ----------" -ForegroundColor Cyan }

# Next menu answer: from -Run, else the keyboard. $null means input ended.
function Get-Input([string]$Prompt) {
    if ($Queue.Count -gt 0) {
        $v = [string]$Queue.Dequeue()
        Write-Host "  $Prompt`: $v"
        return $v
    }
    if ($Run.Count -gt 0) { return $null }          # scripted run finished
    if ([Console]::IsInputRedirected) {
        Write-Host "  $Prompt`: " -NoNewline
        $line = [Console]::In.ReadLine()
        if ($null -ne $line) { Write-Host $line }
        return $line
    }
    return Read-Host "  $Prompt"
}

# ------------------------------------------------------------------ .env
function Get-EnvValue([string]$Key) {
    if (-not (Test-Path $EnvFile)) { return '' }
    foreach ($line in [IO.File]::ReadAllLines($EnvFile)) {
        if ($line -match ('^\s*' + [regex]::Escape($Key) + '\s*=(.*)$')) { return $Matches[1].Trim() }
    }
    return ''
}

function Set-EnvValue([string]$Key, [string]$Value) {
    $lines = @()
    if (Test-Path $EnvFile) { $lines = @([IO.File]::ReadAllLines($EnvFile)) }
    $found = $false
    $out = foreach ($line in $lines) {
        if ($line -match ('^\s*' + [regex]::Escape($Key) + '\s*=')) { $found = $true; "$Key=$Value" } else { $line }
    }
    $out = @($out)
    if (-not $found) { $out += "$Key=$Value" }
    [IO.File]::WriteAllLines($EnvFile, [string[]]$out, (New-Object Text.UTF8Encoding $false))
}

function Get-Distro {
    $d = Get-EnvValue 'WSL_DISTRO'
    if (-not $d) { $d = 'Ubuntu' }
    return $d
}

function Get-TraceOn { return ((Get-EnvValue 'ZERO_SHELL_DEBUG') -match '^(1|true|yes|on)$') }

function Get-VideoDir {
    $d = Get-EnvValue 'VIDEO_DIR'
    if (-not $d) { $d = Join-Path (Split-Path $Root -Parent) '0-shell-video' }
    return $d
}

function Show-Config {
    Write-Title 'Configuration (.env)'
    if (-not (Test-Path $EnvFile)) { Write-Warn ".env not found. Option 3 creates it from .env.example."; return }
    foreach ($line in [IO.File]::ReadAllLines($EnvFile)) {
        if ($line -match '^\s*#' -or -not $line.Trim()) { continue }
        if ($line -match '^\s*([A-Z_]+)\s*=(.*)$') {
            $key = $Matches[1]; $val = $Matches[2].Trim()
            if ($key -match 'TOKEN|KEY|SECRET|PASSWORD' -and $val) {
                $shown = $val.Substring(0, [Math]::Min(4, $val.Length)) + ('*' * 8) + ' (' + $val.Length + ' chars)'
            } elseif (-not $val) { $shown = '(empty)' } else { $shown = $val }
            Write-Host ('   {0,-22} {1}' -f $key, $shown)
        }
    }
}

function Open-EnvFile {
    if (-not (Test-Path $EnvFile)) {
        Copy-Item $EnvExample $EnvFile
        Write-Ok 'Created .env from .env.example - fill in the values.'
    }
    Open-Code '.env'
}

# ------------------------------------------------------------------ WSL bridge
# Runs "bash tools/wsl.sh <args>" in the repo inside WSL. stdin is an empty
# pipe so the child never eats the menu's input.
function Invoke-Wsl([string[]]$WslArgs, [switch]$Capture, [switch]$AsRoot) {
    $a = @('-d', (Get-Distro))
    if ($AsRoot) { $a += @('-u', 'root') }
    $a += @('--cd', $Root, '-e', 'bash', 'tools/wsl.sh') + $WslArgs
    if ($Capture) { return @('' | & wsl.exe @a 2>&1 | ForEach-Object { "$_" }) }
    '' | & wsl.exe @a | Out-Host
}

function Get-WslDistros {
    # wsl.exe -l prints UTF-16; strip the NULs PowerShell leaves behind.
    $raw = & wsl.exe -l -q 2>$null
    return @($raw | ForEach-Object { ($_ -replace "`0", '').Trim() } | Where-Object { $_ })
}

function Test-DistroReady { return ((Get-WslDistros) -contains (Get-Distro)) }

function Assert-Distro {
    if (Test-DistroReady) { return $true }
    Write-Err ("WSL distro '" + (Get-Distro) + "' is not installed. Use option 2 (Install missing dependencies).")
    return $false
}

# A new console window with a fixed title (stopped later by that title).
function Start-Window([string]$Title, [string]$Command) {
    # Only single quotes inside $inner, so the whole thing can be wrapped in double quotes.
    $inner = "`$host.UI.RawUI.WindowTitle='$Title'; $Command"
    if ($NoBrowser) { Write-Info "(test mode: not opening the '$Title' window)"; return }
    Start-Process powershell -ArgumentList "-NoExit -NoProfile -ExecutionPolicy Bypass -Command `"$inner`"" | Out-Null
}

function Stop-Window([string]$Title) {
    $procs = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
        Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like "*WindowTitle='$Title'*" }
    foreach ($p in $procs) { & taskkill.exe /PID $p.ProcessId /T /F 2>$null | Out-Null }
    return @($procs).Count
}

function Get-WslWindowCommand([string[]]$WslArgs) {
    $a = ($WslArgs | ForEach-Object { "'$_'" }) -join ' '
    return "& wsl.exe -d '" + (Get-Distro) + "' --cd '$Root' -e bash tools/wsl.sh $a"
}

# ------------------------------------------------------------------ dependencies
$DepRows = New-Object System.Collections.ArrayList

function Add-Dep([string]$Side, [string]$Tool, [string]$Required, [string]$Found, [bool]$Ok, [switch]$Optional) {
    $status = 'OK'
    if (-not $Ok) { if ($Optional) { $status = 'optional' } else { $status = 'MISSING' } }
    if (-not $Found) { $Found = '-' }
    [void]$DepRows.Add([pscustomobject]@{ Side = $Side; Tool = $Tool; Required = $Required; Found = $Found; Status = $status })
}

function Get-FirstLine([scriptblock]$Block) {
    try { $o = & $Block 2>$null | Select-Object -First 1; if ($o) { return ([string]$o).Trim() } } catch { }
    return ''
}

function Get-ChromePath {
    return @("$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
             "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe") | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
}

function Get-VlcPath {
    return @("$env:ProgramFiles\VideoLAN\VLC\vlc.exe", "${env:ProgramFiles(x86)}\VideoLAN\VLC\vlc.exe") |
        Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
}

function Get-VideoPython {
    $venv = Join-Path (Get-VideoDir) '.venv\Scripts\python.exe'
    if (Test-Path $venv) { return $venv }
    $py = Get-Command python -ErrorAction SilentlyContinue
    if ($py) { return $py.Source }
    return $null
}

function Test-Dependencies([switch]$Quiet) {
    $DepRows.Clear()
    # Windows side
    $v = Get-FirstLine { cargo --version };              Add-Dep 'Windows' 'cargo' '1.70+' $v ([bool]$v)
    $v = Get-FirstLine { rustc --version };              Add-Dep 'Windows' 'rustc' '1.70+' $v ([bool]$v)
    $v = Get-FirstLine { rustfmt --version };            Add-Dep 'Windows' 'rustfmt' 'any' $v ([bool]$v)
    $v = Get-FirstLine { cargo clippy --version };       Add-Dep 'Windows' 'clippy' 'any' $v ([bool]$v)
    $v = Get-FirstLine { git --version };                Add-Dep 'Windows' 'git' '2.x' $v ([bool]$v)
    $py = Get-VideoPython
    $v = ''; if ($py) { $v = Get-FirstLine { & $py --version } }
    Add-Dep 'Windows' 'python (video tools)' '3.10+' $v ([bool]$v)
    foreach ($m in @('numpy', 'playwright', 'imageio_ffmpeg', 'pygments')) {
        $v = ''
        if ($py) { $v = Get-FirstLine { & $py -c "import importlib.metadata as m; print(m.version('$($m.Replace('_','-'))'))" } }
        Add-Dep 'Windows' "  python: $m" 'any' $v ([bool]$v)
    }
    $v = Get-ChromePath;                                  Add-Dep 'Windows' 'Google Chrome' 'any' $v ([bool]$v)
    $code = Get-CodeEditor
    $v = ''; if ($code) { $v = 'VS Code ' + (Get-FirstLine { & $code --version }) }
    Add-Dep 'Windows' 'VS Code (code CLI)' 'any' $v ([bool]$code)
    $v = (Get-Command wt.exe -ErrorAction SilentlyContinue).Source; Add-Dep 'Windows' 'Windows Terminal' 'any' $v ([bool]$v) -Optional
    $v = Get-VlcPath;                                     Add-Dep 'Windows' 'VLC (video chapters)' 'any' $v ([bool]$v) -Optional
    # WSL side
    $wsl = Get-Command wsl.exe -ErrorAction SilentlyContinue
    Add-Dep 'WSL' 'wsl.exe' 'WSL 2' $(if ($wsl) { $wsl.Source } else { '' }) ([bool]$wsl)
    $ready = $wsl -and (Test-DistroReady)
    Add-Dep 'WSL' ('distro ' + (Get-Distro)) 'Ubuntu' $(if ($ready) { 'installed' } else { '' }) ([bool]$ready)
    $info = @{}
    if ($ready) {
        foreach ($l in (Invoke-Wsl @('probe') -Capture)) {
            $k, $val = $l -split '\|', 2
            if ($k) { $info[$k] = $val }
        }
    }
    $checks = @(
        @('gcc', 'build-essential (gcc)', 'any'), @('make', 'make', 'any'), @('curl', 'curl', 'any'),
        @('rustup', 'rustup', 'any'), @('cargo', 'cargo', '1.70+'), @('clippy', 'clippy', 'any'), @('rustfmt', 'rustfmt', 'any'),
        @('python3', 'python3 (audit pty tests)', '3.x'), @('bash', 'bash', '4+'),
        @('gnu_coreutils', 'GNU coreutils (comparisons)', '8+'), @('locale_en_US', 'locale en_US.UTF-8', 'any')
    )
    foreach ($c in $checks) {
        $val = [string]$info[$c[0]]
        Add-Dep 'WSL' $c[1] $c[2] $val ([bool]$val.Trim())
    }
    $bin = [string]$info['binary_release']
    Add-Dep 'WSL' '0-shell release build' 'built' $bin ([bool]$bin.Trim()) -Optional
    if (-not $Quiet) { Show-DepTable }
}

function Show-DepTable {
    Write-Title 'Dependencies'
    Write-Host ('   {0,-8} {1,-30} {2,-9} {3,-8} {4}' -f 'Side', 'Tool', 'Required', 'Status', 'Found')
    foreach ($r in $DepRows) {
        $color = 'Green'
        if ($r.Status -eq 'MISSING') { $color = 'Red' } elseif ($r.Status -eq 'optional') { $color = 'Yellow' }
        $found = $r.Found
        if ($found.Length -gt 60) { $found = $found.Substring(0, 57) + '...' }
        Write-Host ('   {0,-8} {1,-30} {2,-9} {3,-8} {4}' -f $r.Side, $r.Tool, $r.Required, $r.Status, $found) -ForegroundColor $color
    }
    $missing = @($DepRows | Where-Object { $_.Status -eq 'MISSING' }).Count
    if ($missing) { Write-Warn "$missing missing - option 2 installs them." } else { Write-Ok 'Everything required is installed.' }
}

function Install-Distro {
    $distro = Get-Distro
    Write-Info "Installing WSL distro $distro (this downloads about 1 GB) ..."
    Write-Cmd "wsl --install -d $distro --no-launch"
    '' | & wsl.exe --install -d $distro --no-launch
    $user = (Get-EnvValue 'REPO_USER')
    if (-not $user -or $user.Length -gt 32 -or $user -notmatch '^[a-z_][a-z0-9_-]*$') { $user = ($env:USERNAME.ToLower() -replace '[^a-z0-9_-]', '') }
    if (-not $user) { $user = 'dev' }
    Write-Info "Creating the default Linux user '$user' (passwordless sudo) ..."
    '' | & wsl.exe -d $distro -u root -e useradd -m -s /bin/bash -G sudo $user 2>$null
    $sudoers = Join-Path $MenuDir 'sudoers'
    $conf = Join-Path $MenuDir 'wsl.conf'
    New-Item -ItemType Directory -Force $MenuDir | Out-Null
    [IO.File]::WriteAllText($sudoers, "$user ALL=(ALL) NOPASSWD:ALL`n")
    [IO.File]::WriteAllText($conf, "[user]`ndefault=$user`n")
    '' | & wsl.exe -d $distro -u root --cd $MenuDir -e install -m 440 sudoers /etc/sudoers.d/$user
    '' | & wsl.exe -d $distro -u root --cd $MenuDir -e install -m 644 wsl.conf /etc/wsl.conf
    & wsl.exe --terminate $distro | Out-Null
}

function Install-Dependencies {
    Test-Dependencies -Quiet
    $missing = @($DepRows | Where-Object { $_.Status -eq 'MISSING' })
    if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
        Write-Err 'WSL itself is missing. In an administrator PowerShell run:  wsl --install   then reboot and run this option again.'
        return
    }
    if (-not (Test-DistroReady)) { Install-Distro }
    if (Test-DistroReady) {
        Write-Info 'Installing the Linux packages, Rust, GNU coreutils and the en_US locale (idempotent) ...'
        $user = (Invoke-Wsl @('probe') -Capture | Where-Object { $_ -like 'user|*' }) -replace '^user\|', ''
        Invoke-Wsl @('setup', [string]$user) -AsRoot
    }
    $py = Get-VideoPython
    if ($missing | Where-Object { $_.Tool -like '*python:*' }) {
        if ($py) {
            Write-Cmd "$py -m pip install numpy playwright imageio-ffmpeg pygments"
            & $py -m pip install -q numpy playwright imageio-ffmpeg pygments
        } else { Write-Err 'Python is missing: winget install Python.Python.3.12' }
    }
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    $wingetIds = @{ 'Google Chrome' = 'Google.Chrome'; 'VS Code (code CLI)' = 'Microsoft.VisualStudioCode'; 'git' = 'Git.Git'; 'cargo' = 'Rustlang.Rustup' }
    foreach ($m in $missing) {
        if ($wingetIds.ContainsKey($m.Tool)) {
            if ($winget) {
                Write-Cmd ('winget install -e --id ' + $wingetIds[$m.Tool])
                & winget.exe install -e --id $wingetIds[$m.Tool] --accept-package-agreements --accept-source-agreements
            } else { Write-Warn ('Install ' + $m.Tool + ' manually (winget id ' + $wingetIds[$m.Tool] + ').') }
        }
    }
    $opt = Get-Input 'Also install the optional VLC player (opens the video at a chapter)? (Y/N)'
    if ($opt -match '^[Yy]') {
        if ($winget) { & winget.exe install -e --id VideoLAN.VLC --accept-package-agreements --accept-source-agreements }
        else { Write-Warn 'winget not found: get VLC from videolan.org' }
    }
    Test-Dependencies
}

# ------------------------------------------------------------------ build and run
function Invoke-Build([string]$Profile = 'release') {
    if (-not (Assert-Distro)) { return }
    Write-Cmd "cargo build $(if ($Profile -eq 'release') { '--release' })   (inside WSL, target ~/0shell-target)"
    Invoke-Wsl @('build', $Profile)
    if ($LASTEXITCODE -eq 0) { Write-Ok "Build ($Profile) OK." } else { Write-Err "Build ($Profile) failed." }
}

function Invoke-Clean {
    if (-not (Assert-Distro)) { return }
    Write-Cmd 'cargo clean'
    Invoke-Wsl @('clean')
}

function Start-Shell([string]$Profile = 'release') {
    if (-not (Assert-Distro)) { return }
    $wargs = @('shell', $Profile)
    if (Get-TraceOn) { $wargs += 'trace' }
    $title = $ShellTitle
    if ($Profile -eq 'debug') { $title = $DebugTitle }
    Write-Info "Opening '$title' in a new window (demo sandbox ~/0shell-demo) ..."
    Start-Window $title (Get-WslWindowCommand $wargs)
}

function Start-Bash {
    if (-not (Assert-Distro)) { return }
    Write-Info "Opening '$BashTitle' in a new window (same sandbox, GNU coreutils) ..."
    Start-Window $BashTitle (Get-WslWindowCommand @('bash'))
}

function Reset-Sandbox {
    if (-not (Assert-Distro)) { return }
    Invoke-Wsl @('sandbox', 'reset')
    Write-Info 'Contents (GNU ls -laF):'
    Invoke-Wsl @('listing')
}

function Stop-All {
    $n = 0
    foreach ($t in @($ShellTitle, $BashTitle, $DebugTitle)) { $n += Stop-Window $t }
    Write-Info "Closed $n window(s)."
}

# ------------------------------------------------------------------ quality
function Invoke-Quality([string]$What) {
    if (-not (Assert-Distro)) { return }
    $shown = @{ 'test' = 'cargo test'; 'clippy' = 'cargo clippy -- -D warnings'; 'fmt' = 'cargo fmt --check' }
    Write-Cmd $shown[$What]
    Invoke-Wsl @($What)
    if ($LASTEXITCODE -eq 0) { Write-Ok "$($shown[$What]): OK" } else { Write-Err "$($shown[$What]): FAILED" }
}

function Invoke-Audit {
    if (-not (Assert-Distro)) { return }
    Write-Cmd 'tools/audit-run.sh   (inside WSL, every audit question in a fresh sandbox)'
    $out = Invoke-Wsl @('audit') -Capture
    foreach ($l in $out) {
        if ($l -match '^\[(PASS|FAIL|INFO)\] (\S+) (.*)$') {
            $color = @{ 'PASS' = 'Green'; 'FAIL' = 'Red'; 'INFO' = 'Yellow' }[$Matches[1]]
            Write-Host ('   [{0}] {1}  {2}' -f $Matches[1], $Matches[2], $Matches[3]) -ForegroundColor $color
        } elseif ($l -match 'SUMMARY|failed:') { Write-Host "   $l" -ForegroundColor Cyan }
    }
    $log = Join-Path $MenuDir 'last-audit.txt'
    New-Item -ItemType Directory -Force $MenuDir | Out-Null
    [IO.File]::WriteAllLines($log, [string[]]$out, (New-Object Text.UTF8Encoding $false))
    Write-Info "Full output (expected vs actual): $log"
}

function Show-AuditWalkthrough {
    if (-not (Assert-Distro)) { return }
    $items = @(Invoke-Wsl @('audit', '--list') -Capture | Where-Object { $_ -match "^[A-Z]\d\d`t" } |
        ForEach-Object { $p = $_ -split "`t", 2; , @($p[0], $p[1]) })
    while ($true) {
        Write-Title 'Audit walkthrough (docs/AUDIT.md)'
        for ($i = 0; $i -lt $items.Count; $i++) {
            Write-Host ('   {0,2}) {1}  {2}' -f ($i + 1), $items[$i][0], $items[$i][1]) -ForegroundColor Gray
        }
        Write-Host '   B) Back'
        $c = Get-Input 'Choose a question'
        if ($null -eq $c) { return }
        $c = $c.Trim().ToUpper()
        if ($c -eq 'B') { return }
        $n = 0
        if (-not ([int]::TryParse($c, [ref]$n) -and $n -ge 1 -and $n -le $items.Count)) { Write-Warn "Unknown option '$c'."; continue }
        $id = $items[$n - 1][0]
        Write-Host ''
        Invoke-Wsl @('audit', '--show', $id) -Capture | ForEach-Object { Write-Host "   $_" }
        $ans = Get-Input 'Run it automatically now? (Y/N)'
        if ($ans -match '^[Yy]') { Invoke-Wsl @('audit', '--only', $id) }
    }
}

# ------------------------------------------------------------------ debug
function Switch-Trace {
    if (Get-TraceOn) { Set-EnvValue 'ZERO_SHELL_DEBUG' 'false'; Write-Info 'ZERO_SHELL_DEBUG is now OFF.' }
    else {
        Set-EnvValue 'ZERO_SHELL_DEBUG' 'true'
        Write-Info 'ZERO_SHELL_DEBUG is now ON: 0-shell windows opened from here print, on stderr, the parsed tokens'
        Write-Info 'and the function that handles each command (e.g. src/builtins/ls.rs::run). Normal output is unchanged.'
    }
}

function Start-DebugRun {
    Invoke-Build 'debug'
    Write-Info 'Debug build with RUST_BACKTRACE=full (a panic prints the full backtrace).'
    Start-Shell 'debug'
}

# ------------------------------------------------------------------ presenter mode
function Get-CodeEditor {
    $c = Get-Command code -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    $p = Join-Path $env:LOCALAPPDATA 'Programs\Microsoft VS Code\bin\code.cmd'
    if (Test-Path $p) { return $p }
    return $null
}

function Open-Code([string]$Path, [string]$Pattern = '') {
    if (-not [IO.Path]::IsPathRooted($Path)) { $Path = Join-Path $Root $Path }
    if (-not (Test-Path $Path)) { Write-Err "File not found: $Path"; return }
    $line = 1
    if ($Pattern) {
        $hit = Select-String -LiteralPath $Path -Pattern $Pattern -SimpleMatch | Select-Object -First 1
        if ($hit) { $line = $hit.LineNumber } else { Write-Warn "'$Pattern' not found - opening at the top." }
    }
    $rel = $Path
    if ($Path.StartsWith($Root)) { $rel = $Path.Substring($Root.Length).TrimStart('\') }
    Write-Info "Opening $rel at line $line"
    if ($NoBrowser) { return }
    $editor = Get-CodeEditor
    if ($editor) { & $editor -g "$($Path):$line" } else { Start-Process notepad.exe -ArgumentList "`"$Path`"" }
}

$FileInfo = [ordered]@{
    'Cargo.toml'               = 'Crate manifest: binary 0-shell, only dependency libc'
    'Cargo.lock'               = 'Exact dependency versions'
    'README.md'                = 'Documentation: build, commands, Windows quick start, menu'
    '.env.example'             = 'Template for .env (repo URL/token, Gemini key, WSL distro, debug)'
    '.gitattributes'           = 'Line endings: LF for .sh/.rs (WSL), CRLF for .ps1/.bat'
    '.gitignore'               = 'Ignores target/ and .env'
    'start-0shell.bat'         = 'Double-click launcher (runs tools/0shell-menu.ps1)'
    'src/main.rs'              = 'ENTRY POINT: the read-eval loop, prompt, Ctrl+C/Ctrl+D, SIGPIPE'
    'src/input.rs'             = 'SIGINT handler + read(2) of stdin, so Ctrl+C interrupts a read'
    'src/parser.rs'            = 'Tokenizer (quotes, escapes) and ; splitting, with unit tests'
    'src/builtins/mod.rs'      = 'Dispatch by name, Command not found, exit, help, strerror, debug trace'
    'src/builtins/echo.rs'     = 'echo [-n]'
    'src/builtins/cd.rs'       = 'cd [dir]: chdir, $HOME default, ~ expansion'
    'src/builtins/pwd.rs'      = 'pwd: getcwd'
    'src/builtins/cat.rs'      = 'cat [files]: files or stdin (Ctrl+C aware)'
    'src/builtins/cp.rs'       = 'cp: files into a file or directory, refuses copying onto itself'
    'src/builtins/mv.rs'       = 'mv: rename(2), copy+delete across devices, refuses moving into itself'
    'src/builtins/rm.rs'       = 'rm [-r]: unlink / remove_dir_all, refuses . .. /'
    'src/builtins/mkdir.rs'    = 'mkdir [-p]'
    'src/builtins/ls.rs'       = 'ls [-l -a -F]: long format, owners, dates, devices, colors, columns'
    'docs/SUBJECT.md'          = 'The official subject (verbatim)'
    'docs/AUDIT.md'            = 'The official audit questions (verbatim)'
    'docs/AUDIT_CHECKLIST.md'  = 'Every audit question: commands, expected, actual, PASS/FAIL, answers'
    'tools/0shell-menu.ps1'    = 'This control panel'
    'tools/wsl.sh'             = 'Linux side of the menu: probe, setup, build, sandbox, shell, bash'
    'tools/audit-run.sh'       = 'Automatic audit: every question vs real bash, PASS/FAIL'
}

function Show-Structure {
    Write-Title 'Project structure - what every file does'
    $lastDir = ''
    foreach ($key in $FileInfo.Keys) {
        $dir = (Split-Path $key -Parent).Replace('\', '/')
        if ($dir -and $dir -ne $lastDir) { Write-Host ('  ' + $dir + '/') -ForegroundColor Yellow; $lastDir = $dir }
        $label = '    ' + (Split-Path $key -Leaf)
        if (-not $dir) { $label = '  ' + $key }
        $color = 'Gray'
        if ($key -eq 'src/main.rs') { $color = 'Green' }
        if (-not (Test-Path (Join-Path $Root $key))) { $color = 'DarkGray' }
        Write-Host ($label.PadRight(30) + $FileInfo[$key]) -ForegroundColor $color
    }
}

# Feature -> file + a search pattern (no hard-coded line numbers).
$Features = @(
    @('Main loop (read, run, repeat)', 'src/main.rs', 'loop {'),
    @('Prompt with the current directory', 'src/main.rs', 'fn prompt()'),
    @('Ctrl+D / EOF: leave the shell', 'src/main.rs', 'Ok(Line::Eof)'),
    @('Ctrl+C: SIGINT handler (sigaction)', 'src/input.rs', 'pub fn handle_sigint'),
    @('Ctrl+C: read(2) returns EINTR', 'src/input.rs', 'pub fn read('),
    @('Reading one line', 'src/input.rs', 'pub fn read_line'),
    @('SIGPIPE: quiet exit on a closed pipe', 'src/main.rs', 'SIGPIPE'),
    @('Parser: quotes and escapes', 'src/parser.rs', 'pub fn tokenize'),
    @('Parser: ; chaining', 'src/parser.rs', 'pub fn split_commands'),
    @('Parser: unit tests', 'src/parser.rs', '#[cfg(test)]'),
    @('Dispatch: name -> builtin', 'src/builtins/mod.rs', 'pub fn run('),
    @("Command '<name>' not found", 'src/builtins/mod.rs', "not found"),
    @('Error messages: strerror(errno)', 'src/builtins/mod.rs', 'pub fn error_message'),
    @('Debug trace (ZERO_SHELL_DEBUG)', 'src/builtins/mod.rs', 'fn trace('),
    @('exit [code]', 'src/builtins/mod.rs', 'fn exit('),
    @('help', 'src/builtins/mod.rs', 'fn help()'),
    @('echo [-n]', 'src/builtins/echo.rs', 'pub fn run'),
    @('cd: $HOME default and ~', 'src/builtins/cd.rs', 'pub fn run'),
    @('pwd', 'src/builtins/pwd.rs', 'pub fn run'),
    @('cat: files', 'src/builtins/cat.rs', 'pub fn run'),
    @('cat: stdin until Ctrl+D / Ctrl+C', 'src/builtins/cat.rs', 'fn copy_stdin'),
    @('mkdir [-p]', 'src/builtins/mkdir.rs', 'pub fn run'),
    @('cp: copy into a file or directory', 'src/builtins/cp.rs', 'fn copy_one'),
    @('cp: same-file check', 'src/builtins/cp.rs', 'fn same_file'),
    @('mv: rename + EXDEV fallback', 'src/builtins/mv.rs', 'libc::EXDEV'),
    @('mv: refuse moving a dir into itself', 'src/builtins/mv.rs', 'fn inside('),
    @('rm [-r]', 'src/builtins/rm.rs', 'pub fn run'),
    @('rm: refuse . .. /', 'src/builtins/rm.rs', 'fn is_dot_or_root'),
    @('ls: flags -l -a -F', 'src/builtins/ls.rs', "'l' => flags.long"),
    @('ls: files first, then directories', 'src/builtins/ls.rs', 'fn argument_metadata'),
    @('ls: reading a directory (+ . and ..)', 'src/builtins/ls.rs', 'fn list_dir'),
    @('ls: sort order', 'src/builtins/ls.rs', 'fn sort_key'),
    @('ls: columns on a terminal', 'src/builtins/ls.rs', 'fn column_layout'),
    @('ls -l: the long line', 'src/builtins/ls.rs', 'fn print_long'),
    @('ls -l: permissions + setuid/sticky', 'src/builtins/ls.rs', 'fn mode_string'),
    @('ls -l: owner/group (getpwuid/getgrgid)', 'src/builtins/ls.rs', 'fn user_name'),
    @('ls -l: date (localtime_r)', 'src/builtins/ls.rs', 'fn time_field'),
    @('ls -l: device major, minor', 'src/builtins/ls.rs', 'fn dev_major'),
    @('ls: colors + isatty', 'src/builtins/ls.rs', 'fn decorated_name'),
    @('ls -F: indicators / * @ | =', 'src/builtins/ls.rs', 'fn indicator'),
    @('ls: unit tests', 'src/builtins/ls.rs', '#[cfg(test)]'),
    @('Automatic audit scenarios', 'tools/audit-run.sh', 'SCENARIOS=(')
)

function Show-PresenterMenu {
    while ($true) {
        Write-Title 'Presenter mode (for the auditor)'
        Write-Host '   R) README.md       S) docs/SUBJECT.md     A) docs/AUDIT.md     C) docs/AUDIT_CHECKLIST.md'
        Write-Host '   T) Project structure (what every file does)'
        Write-Host '   M) Open src/main.rs (entry point)'
        Write-Host '   Open the code of a feature in VS Code at the exact line:'
        for ($i = 0; $i -lt $Features.Count; $i++) {
            Write-Host ('   {0,2}) {1,-42} {2}' -f ($i + 1), $Features[$i][0], $Features[$i][1]) -ForegroundColor Gray
        }
        Write-Host '   B) Back to the main menu'
        $c = Get-Input 'Choose'
        if ($null -eq $c) { return }
        $c = $c.Trim().ToUpper()
        $n = 0
        if ([int]::TryParse($c, [ref]$n) -and $n -ge 1 -and $n -le $Features.Count) {
            $f = $Features[$n - 1]
            Write-Info ('Feature: ' + $f[0])
            Open-Code $f[1] $f[2]
            continue
        }
        switch ($c) {
            'R' { Open-Code 'README.md' }
            'S' { Open-Code 'docs/SUBJECT.md' }
            'A' { Open-Code 'docs/AUDIT.md' }
            'C' { Open-Code 'docs/AUDIT_CHECKLIST.md' }
            'T' { Show-Structure }
            'M' { Open-Code 'src/main.rs' 'fn main()' }
            'B' { return }
            default { Write-Warn "Unknown option '$c'." }
        }
    }
}

# ------------------------------------------------------------------ git
function Invoke-Git([string[]]$GitArgs) {
    Write-Cmd ('git ' + ($GitArgs -join ' '))
    Push-Location $Root
    & git.exe @GitArgs | Out-Host
    $code = $LASTEXITCODE
    Pop-Location
    return $code
}

# Push with the normal remote; if it needs credentials, use REPO_TOKEN from .env (never printed).
function Invoke-Push {
    $code = Invoke-Git @('push', 'origin', 'HEAD')
    if ($code -eq 0) { return }
    $token = Get-EnvValue 'REPO_TOKEN'
    $url = Get-EnvValue 'REPO_URL'
    if (-not ($token -and $url)) { Write-Err 'Push failed and REPO_TOKEN / REPO_URL are not set in .env.'; return }
    $authUrl = $url -replace '^https://', ('https://' + $token + '@')
    Write-Cmd "git push https://***@$($url -replace '^https://', '') HEAD"
    Push-Location $Root
    & git.exe push $authUrl HEAD 2>&1 | ForEach-Object { ("$_").Replace($token, '***') } | Out-Host
    Pop-Location
}

function Invoke-CommitPush {
    Invoke-Git @('status', '--short') | Out-Null
    $msg = Get-Input 'Commit message (empty = cancel)'
    if (-not $msg) { Write-Warn 'Cancelled.'; return }
    if ($msg -match 'Co-Authored-By') { Write-Err 'Commit messages must not carry a Co-Authored-By line.'; return }
    Invoke-Git @('add', '-A') | Out-Null
    $code = Invoke-Git @('commit', '-m', $msg)
    if ($code -ne 0) { Write-Warn 'Nothing committed.'; return }
    Invoke-Push
}

function Show-GitMenu {
    while ($true) {
        Write-Title 'Git'
        Write-Host '   1) Status and recent commits'
        Write-Host '   2) Pull (fast-forward only)'
        Write-Host '   3) Commit everything and push'
        Write-Host '   4) Push'
        Write-Host '   5) Open the repository page in the browser'
        Write-Host '   B) Back'
        $c = Get-Input 'Choose'
        if ($null -eq $c) { return }
        switch ($c.Trim().ToUpper()) {
            '1' { Invoke-Git @('status', '-sb') | Out-Null; Invoke-Git @('log', '--oneline', '-8') | Out-Null }
            '2' { Invoke-Git @('pull', '--ff-only') | Out-Null }
            '3' { Invoke-CommitPush }
            '4' { Invoke-Push }
            '5' {
                $url = Get-EnvValue 'REPO_URL'
                if (-not $url) { Write-Err 'REPO_URL is not set in .env.' }
                else { Write-Info "Opening $url"; if (-not $NoBrowser) { Start-Process $url } }
            }
            'B' { return }
            default { Write-Warn "Unknown option '$c'." }
        }
    }
}

# ------------------------------------------------------------------ explanation video (chapters)
# Copy of 0-shell-video/out/chapters.json (34 min video), used when that file is missing.
$DefaultChapters = @(
    @(0, 'Welcome: what 0-shell is'),
    @(124, 'The subject: requirements'),
    @(238, 'Setup: why WSL'),
    @(313, 'Setup: the .bat launcher'),
    @(384, 'Building'),
    @(411, 'Demo: echo, pwd, unknown command'),
    @(460, 'Demo: cd'),
    @(490, 'Demo: ls, ls -a, ls -F'),
    @(556, 'Demo: ls -laF vs real bash'),
    @(609, 'Demo: mkdir, cp, cat, mv, rm -r'),
    @(683, 'Demo: errors and stability'),
    @(734, 'Demo: Ctrl+C, Ctrl+D, ; chaining'),
    @(793, 'Project structure'),
    @(891, 'Code: main.rs (the loop)'),
    @(956, 'Code: input.rs (Ctrl+C, read(2))'),
    @(1021, 'Code: parser.rs (quotes, ;)'),
    @(1087, 'Code: builtins/mod.rs (dispatch, errors)'),
    @(1158, 'Code: echo, cd, pwd, cat, mkdir'),
    @(1241, 'Code: cp, mv, rm (and the fixes)'),
    @(1340, 'Code: ls.rs (flags, files, directories)'),
    @(1407, 'Code: ls.rs (columns, colors, isatty)'),
    @(1451, 'Code: ls.rs (-l: permissions, owners, dates, devices)'),
    @(1544, 'Concepts: shell, REPL, builtins vs fork/exec'),
    @(1612, 'Concepts: metadata, inode, permissions'),
    @(1645, 'Concepts: signals, EOF, streams, errno'),
    @(1704, 'Testing: cargo test, clippy, fmt'),
    @(1734, 'Testing: the automatic audit script'),
    @(1784, 'Audit questions: general'),
    @(1813, 'Audit questions: functional'),
    @(1910, 'Audit questions: bonus'),
    @(1957, 'Debug trace'),
    @(1977, 'Lessons learned and goodbye')
)

# Copy of 0-shell-video/auditor/out/chapters.json (18 min auditor session), used when that file is missing.
$SessionChapters = @(
    @(0, 'Hello: what is 0-shell?'),
    @(130, 'The launcher and why WSL'),
    @(209, 'Running it next to real bash'),
    @(307, "Question: why don't the commands work outside the shell?"),
    @(453, 'Code: main.rs (the loop)'),
    @(538, 'Code: input.rs (Ctrl+C and Ctrl+D)'),
    @(630, 'Question: why not split_whitespace?'),
    @(765, 'Code: dispatch and the proof of no spawning'),
    @(820, 'Code: cd, cp, mv, rm'),
    @(893, 'Code: ls.rs in depth'),
    @(1019, 'Tests, the audit, and goodbye')
)

# Copy of 0-shell-video/anime/out/chapters.json (20 min anime episode), used when that file is missing.
$AnimeChapters = @(
    @(0, 'Opening'),
    @(13, 'The night everything changed'),
    @(78, 'What is a shell? The REPL'),
    @(172, 'Forkzilla, the clone master'),
    @(253, 'The law of the subject'),
    @(336, 'The WSL portal'),
    @(411, 'The heart of the loop: main.rs'),
    @(477, 'The signal storm (Ctrl+C attack)'),
    @(523, 'Inside input.rs: EINTR and Ctrl+D'),
    @(612, 'The split_whitespace blade'),
    @(685, 'Forging tokenize: parser.rs'),
    @(757, 'The hall of commands'),
    @(851, 'The file towers: cd, cp, mv, rm'),
    @(929, 'The kingdom of ls'),
    @(1027, 'The trial: the Auditor'),
    @(1121, "Forkzilla's defeat"),
    @(1155, 'Goodbye, Shel'),
    @(1210, 'Credits')
)

# The three videos: the explanation (slides), the auditor session (a real screen recording of this
# launcher and VS Code, as a dialogue between the student and the auditor) and the anime episode.
$Videos = @{
    'explain' = @{ Title = 'Bahraini explanation video'; File = 'out\0shell_bahraini.mp4'
                   Json = 'out\chapters.json'; Default = $DefaultChapters }
    'session' = @{ Title = 'Auditor session video (screen recording)'; File = 'auditor\out\0shell_auditor_session.mp4'
                   Json = 'auditor\out\chapters.json'; Default = $SessionChapters }
    'anime'   = @{ Title = 'Anime episode (animated story)'; File = 'anime\out\0shell_anime.mp4'
                   Json = 'anime\out\chapters.json'; Default = $AnimeChapters }
}

function Get-VideoPath([string]$Video = 'explain') {
    $info = $Videos[$Video]
    $path = Join-Path (Get-VideoDir) $info.File
    if (Test-Path $path) { return $path }
    Write-Err ("The " + $info.Title + " was not found at $path")
    return $null
}

function Get-Chapters([string]$Video = 'explain') {
    $info = $Videos[$Video]
    $json = Join-Path (Get-VideoDir) $info.Json
    if (Test-Path $json) {
        try {
            $list = [IO.File]::ReadAllText($json, [Text.Encoding]::UTF8) | ConvertFrom-Json
            return @($list | ForEach-Object { , @([int]$_.start, [string]$_.title) })
        } catch { Write-Warn "Could not read $json - using the built-in chapter list." }
    }
    return $info.Default
}

function Format-Clock([int]$s) { return ('{0:00}:{1:00}' -f [math]::Floor($s / 60), ($s % 60)) }

function Open-VideoAt([int]$Seconds, [string]$Video = 'explain') {
    $title = $Videos[$Video].Title
    # (PowerShell names are case-insensitive: the file path must not be called $video.)
    $file = Get-VideoPath $Video
    if (-not $file) { return }
    $vlc = Get-VlcPath
    Write-Info ('Opening the video at ' + (Format-Clock $Seconds))
    if ($vlc) {
        if (-not $NoBrowser) { Start-Process $vlc -ArgumentList "--start-time=$Seconds `"$file`"" }
        return
    }
    # No VLC: a small HTML player in the browser starts at the chosen second and lists every chapter.
    $items = ((Get-Chapters $Video) | ForEach-Object { '{t:' + $_[0] + ',l:"' + $_[1].Replace('"', "'") + '"}' }) -join ','
    $src = ([Uri]$file).AbsoluteUri
    $page = @'
<!doctype html><html><head><meta charset="utf-8"><title>0-shell: __TITLE__</title>
<style>body{margin:0;background:#0b1530;color:#e8eef9;font-family:Segoe UI,Arial,sans-serif;display:flex;height:100vh}
#v{flex:1;min-width:0;background:#000}#side{width:380px;overflow:auto;border-left:1px solid #22336b}
h1{font-size:17px;margin:14px 16px}button{display:block;width:100%;text-align:left;background:none;border:0;color:#cfd9f1;
padding:8px 16px;font-size:14px;cursor:pointer}button:hover,button.on{background:#1b3470;color:#fff}b{color:#2dd4bf;margin-right:8px}</style>
</head><body><video id="v" src="__SRC__" controls></video><div id="side"><h1>Chapters</h1><div id="list"></div></div>
<script>const ch=[__CH__];const v=document.getElementById('v'),list=document.getElementById('list');
const fmt=s=>String(Math.floor(s/60)).padStart(2,'0')+':'+String(s%60).padStart(2,'0');
ch.forEach(c=>{const b=document.createElement('button');b.innerHTML='<b>'+fmt(c.t)+'</b>'+c.l;b.onclick=()=>{v.currentTime=c.t;v.play()};c.el=b;list.appendChild(b)});
v.addEventListener('loadedmetadata',()=>{v.currentTime=__START__;v.play().catch(()=>{})});
v.addEventListener('timeupdate',()=>{let cur=null;ch.forEach(c=>{if(v.currentTime>=c.t)cur=c});ch.forEach(c=>c.el.classList.toggle('on',c===cur))});
</script></body></html>
'@
    $page = $page.Replace('__SRC__', $src).Replace('__CH__', $items).Replace('__START__', [string]$Seconds).Replace('__TITLE__', $title)
    New-Item -ItemType Directory -Force $MenuDir | Out-Null
    $html = Join-Path $MenuDir 'video-player.html'
    [IO.File]::WriteAllText($html, $page, (New-Object Text.UTF8Encoding $false))
    Write-Info "Player page: $html"
    if (-not $NoBrowser) { Start-Process $html }
}

function Show-VideoMenu([string]$Video = 'explain') {
    while ($true) {
        $chapters = Get-Chapters $Video
        Write-Title ($Videos[$Video].Title + ': chapters')
        for ($i = 0; $i -lt $chapters.Count; $i++) {
            Write-Host ('   {0,2}) {1}  {2}' -f ($i + 1), (Format-Clock $chapters[$i][0]), $chapters[$i][1]) -ForegroundColor Gray
        }
        Write-Host '   T) Jump to a time you type (mm:ss)'
        Write-Host '   F) Play the full video in the default player'
        Write-Host '   B) Back to the main menu'
        $c = Get-Input 'Choose'
        if ($null -eq $c) { return }
        $c = $c.Trim().ToUpper()
        $n = 0
        if ([int]::TryParse($c, [ref]$n) -and $n -ge 1 -and $n -le $chapters.Count) {
            Write-Info ('Chapter: ' + $chapters[$n - 1][1])
            Open-VideoAt $chapters[$n - 1][0] $Video
            continue
        }
        switch ($c) {
            'T' {
                $t = Get-Input 'Time (mm:ss)'
                if ($t -match '^(\d{1,3}):(\d{2})$') { Open-VideoAt ([int]$Matches[1] * 60 + [int]$Matches[2]) $Video }
                else { Write-Warn 'Use the format mm:ss, for example 12:30.' }
            }
            'F' { $v = Get-VideoPath $Video; if ($v) { Write-Info "Playing $v"; if (-not $NoBrowser) { Start-Process $v } } }
            'B' { return }
            default { Write-Warn "Unknown option '$c'." }
        }
    }
}

# ------------------------------------------------------------------ main
if (-not (Test-Path $EnvFile)) { Write-Warn '.env not found - option 3 creates it from .env.example.' }

while ($true) {
    $trace = 'OFF'; if (Get-TraceOn) { $trace = 'ON' }
    Write-Host ''
    Write-Host '  ========================== 0-shell ==========================' -ForegroundColor Cyan
    Write-Host ('   WSL distro: ' + (Get-Distro) + '   |   ZERO_SHELL_DEBUG: ' + $trace) -ForegroundColor DarkGray
    Write-Host '   SETUP'
    Write-Host '     1) Check dependencies (Windows + WSL)'
    Write-Host '     2) Install missing dependencies'
    Write-Host '     3) Open .env in the editor        4) Show the config (secrets masked)'
    Write-Host '   BUILD & RUN (inside WSL)'
    Write-Host '     5) Build release     6) Build debug     7) Clean'
    Write-Host '     8) Run 0-shell in a new window (demo sandbox)'
    Write-Host '     9) Run real bash side by side (same sandbox)'
    Write-Host '    10) Rebuild + run    11) Reset the demo sandbox'
    Write-Host '   QUALITY'
    Write-Host '     T) cargo test        C) cargo clippy    F) cargo fmt --check'
    Write-Host '     A) Run the automatic audit (PASS/FAIL summary)'
    Write-Host '     W) Audit walkthrough: each question, what to type, what to answer'
    Write-Host '   DEBUG'
    Write-Host '     D) Debug run (debug build + RUST_BACKTRACE=full)'
    Write-Host '     Z) ZERO_SHELL_DEBUG trace on/off (tokens + handling function on stderr)'
    Write-Host '   PRESENT'
    Write-Host '     P) Presenter mode: README, subject, audit, checklist, structure, code by feature'
    Write-Host '   GIT'
    Write-Host '     G) Git: status, pull, commit + push, open the repo page'
    Write-Host '   VIDEO'
    Write-Host '     V) Bahraini explanation video by chapter    X) Play the full video'
    Write-Host '     S) Auditor session video by chapter (18 min screen recording: launcher + VS Code)'
    Write-Host '     N) Anime episode by chapter (20 min animated story: Ali, Shel and Forkzilla)'
    Write-Host '   0) Close the 0-shell windows and exit      Q) Exit'
    Write-Host '  =============================================================' -ForegroundColor Cyan
    $choice = Get-Input 'Choose an option'
    if ($null -eq $choice) { break }
    switch ($choice.Trim().ToUpper()) {
        '1'  { Test-Dependencies }
        '2'  { Install-Dependencies }
        '3'  { Open-EnvFile }
        '4'  { Show-Config }
        '5'  { Invoke-Build 'release' }
        '6'  { Invoke-Build 'debug' }
        '7'  { Invoke-Clean }
        '8'  { Start-Shell 'release' }
        '9'  { Start-Bash }
        '10' { Invoke-Build 'release'; Start-Shell 'release' }
        '11' { Reset-Sandbox }
        'T'  { Invoke-Quality 'test' }
        'C'  { Invoke-Quality 'clippy' }
        'F'  { Invoke-Quality 'fmt' }
        'A'  { Invoke-Audit }
        'W'  { Show-AuditWalkthrough }
        'D'  { Start-DebugRun }
        'Z'  { Switch-Trace }
        'P'  { Show-PresenterMenu }
        'G'  { Show-GitMenu }
        'V'  { Show-VideoMenu 'explain' }
        'S'  { Show-VideoMenu 'session' }
        'N'  { Show-VideoMenu 'anime' }
        'X'  { $v = Get-VideoPath; if ($v) { Write-Info "Playing $v"; if (-not $NoBrowser) { Start-Process $v } } }
        '0'  { Stop-All; exit 0 }
        'Q'  { exit 0 }
        ''   { }
        default { Write-Warn "Unknown option '$choice'." }
    }
}
exit 0
