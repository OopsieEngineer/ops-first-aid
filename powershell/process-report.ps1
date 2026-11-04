<#
.SYNOPSIS
    Prints a clean, readable report of all running processes.

.DESCRIPTION
    Shows a system summary (host, OS, uptime, memory usage), the top resource
    consumers, and a full table of every running process. Works with
    PowerShell 7+ on Linux, Windows and macOS.

.PARAMETER SortBy
    Column used to sort the full process table: Memory (default), CPU, Name, Id, Threads.

.PARAMETER Top
    Show only the first N processes in the full table. 0 = show all (default).

.PARAMETER Name
    Only include processes whose name matches this wildcard pattern (e.g. "*nginx*").

.PARAMETER ExportCsv
    Also write the full process list to this CSV file.

.PARAMETER NoColor
    Disable colored output (useful when piping to a file).

.EXAMPLE
    ./process-report.ps1
.EXAMPLE
    ./process-report.ps1 -SortBy CPU -Top 20
.EXAMPLE
    ./process-report.ps1 -Name "*docker*" -ExportCsv ./procs.csv
#>
[CmdletBinding()]
param(
    [ValidateSet('Memory', 'CPU', 'Name', 'Id', 'Threads')]
    [string]$SortBy = 'Memory',

    [ValidateRange(0, [int]::MaxValue)]
    [int]$Top = 0,

    [string]$Name = '*',

    [string]$ExportCsv,

    [switch]$NoColor
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:LineBuffer = ''

# ── Helpers ──────────────────────────────────────────────────────────────────

function Write-Line {
    param([string]$Text = '', [ConsoleColor]$Color = 'Gray', [switch]$NoNewline)
    if ($NoColor) {
        # Buffer partial segments so each report line is emitted whole; this keeps
        # lines intact when the output is redirected to a file.
        $script:LineBuffer += $Text
        if (-not $NoNewline) { Write-Host $script:LineBuffer; $script:LineBuffer = '' }
    }
    else { Write-Host $Text -ForegroundColor $Color -NoNewline:$NoNewline }
}

function Format-Bytes {
    param([double]$Bytes)
    switch ($Bytes) {
        { $_ -ge 1TB } { return '{0:N1} TB' -f ($Bytes / 1TB) }
        { $_ -ge 1GB } { return '{0:N1} GB' -f ($Bytes / 1GB) }
        { $_ -ge 1MB } { return '{0:N1} MB' -f ($Bytes / 1MB) }
        { $_ -ge 1KB } { return '{0:N0} KB' -f ($Bytes / 1KB) }
        default        { return '{0:N0} B'  -f $Bytes }
    }
}

function Format-Duration {
    param([TimeSpan]$Span)
    if ($Span.TotalDays -ge 1) { return '{0}d {1}h {2}m' -f [int][math]::Floor($Span.TotalDays), $Span.Hours, $Span.Minutes }
    if ($Span.TotalHours -ge 1) { return '{0}h {1}m' -f $Span.Hours, $Span.Minutes }
    return '{0}m {1}s' -f $Span.Minutes, $Span.Seconds
}

function Get-Bar {
    param([double]$Percent, [int]$Width = 10)
    $filled = [int][math]::Round([math]::Min(100, [math]::Max(0, $Percent)) / 100 * $Width)
    return ('█' * $filled) + ('░' * ($Width - $filled))
}

function Get-LoadColor {
    param([double]$Percent)
    if ($Percent -ge 80) { return 'Red' }
    if ($Percent -ge 50) { return 'Yellow' }
    return 'Green'
}

function Limit-Text {
    param([string]$Text, [int]$Max)
    if ([string]::IsNullOrEmpty($Text)) { return '-' }
    if ($Text.Length -le $Max) { return $Text }
    return $Text.Substring(0, $Max - 1) + '…'
}

function Write-Section {
    param([string]$Title)
    Write-Line
    Write-Line "  $Title" -Color Cyan
    Write-Line ('  ' + ('─' * ($script:Width - 2))) -Color DarkGray
}

# ── System information ───────────────────────────────────────────────────────

function Get-SystemInfo {
    $info = [ordered]@{
        Host     = [Environment]::MachineName
        OS       = [System.Runtime.InteropServices.RuntimeInformation]::OSDescription.Trim()
        Uptime   = $null
        MemTotal = $null
        MemUsed  = $null
    }

    try {
        if ($IsLinux) {
            $mem = @{}
            foreach ($line in Get-Content /proc/meminfo) {
                if ($line -match '^(\w+):\s+(\d+)') { $mem[$Matches[1]] = [double]$Matches[2] * 1KB }
            }
            $info.MemTotal = $mem['MemTotal']
            $info.MemUsed  = $mem['MemTotal'] - $mem['MemAvailable']
            $info.Uptime   = [TimeSpan]::FromSeconds([double]((Get-Content /proc/uptime -Raw).Split(' ')[0]))
            if (Test-Path /etc/os-release) {
                $pretty = Select-String -Path /etc/os-release -Pattern '^PRETTY_NAME="?([^"]+)"?' | Select-Object -First 1
                if ($pretty) { $info.OS = $pretty.Matches[0].Groups[1].Value }
            }
        }
        elseif ($IsWindows -or $PSVersionTable.PSEdition -eq 'Desktop') {
            $os = Get-CimInstance Win32_OperatingSystem
            $info.OS       = $os.Caption
            $info.MemTotal = [double]$os.TotalVisibleMemorySize * 1KB
            $info.MemUsed  = ([double]$os.TotalVisibleMemorySize - [double]$os.FreePhysicalMemory) * 1KB
            $info.Uptime   = (Get-Date) - $os.LastBootUpTime
        }
        elseif ($IsMacOS) {
            $info.MemTotal = [double](sysctl -n hw.memsize)
            $boot = [double]((sysctl -n kern.boottime) -replace '.*sec = (\d+).*', '$1')
            $info.Uptime = (Get-Date) - [DateTimeOffset]::FromUnixTimeSeconds($boot).LocalDateTime
        }
    }
    catch {
        Write-Verbose "Could not read full system info: $_"
    }

    [pscustomobject]$info
}

# ── Collect processes ────────────────────────────────────────────────────────

$sys = Get-SystemInfo

# -IncludeUserName needs elevation on Windows; fall back silently if denied.
try   { $raw = Get-Process -Name $Name -IncludeUserName -ErrorAction Stop }
catch { $raw = Get-Process -Name $Name -ErrorAction SilentlyContinue }

if (-not $raw) {
    Write-Line "No processes found matching '$Name'." -Color Yellow
    return
}

$now = Get-Date
$processes = foreach ($p in $raw) {
    $start = $null
    try { $start = $p.StartTime } catch { }

    $user = $null
    if ($p.PSObject.Properties['UserName']) { $user = $p.UserName }
    if ($user -and $user.Contains('\')) { $user = $user.Split('\')[-1] }

    $memPct = if ($sys.MemTotal) { $p.WorkingSet64 / $sys.MemTotal * 100 } else { 0 }

    [pscustomobject]@{
        Id        = $p.Id
        Name      = $p.ProcessName
        User      = $user
        CPU       = [math]::Round([double]($p.CPU ?? 0), 1)
        MemoryMB  = [math]::Round($p.WorkingSet64 / 1MB, 1)
        MemoryPct = [math]::Round($memPct, 1)
        Threads   = $p.Threads.Count
        Started   = $start
        Runtime   = if ($start) { $now - $start } else { $null }
    }
}

$sortProp = @{ Memory = 'MemoryMB'; CPU = 'CPU'; Name = 'Name'; Id = 'Id'; Threads = 'Threads' }[$SortBy]
$descending = $SortBy -in 'Memory', 'CPU', 'Threads'
$sorted = $processes | Sort-Object -Property $sortProp -Descending:$descending

# ── Render ───────────────────────────────────────────────────────────────────

$script:Width = 96

# Header
Write-Line
Write-Line ('  ╭' + ('─' * ($Width - 4)) + '╮') -Color DarkCyan
$title = 'PROCESS REPORT'
$stamp = $now.ToString('yyyy-MM-dd HH:mm:ss')
$pad = $Width - 6 - $title.Length - $stamp.Length
Write-Line '  │ ' -Color DarkCyan -NoNewline
Write-Line $title -Color White -NoNewline
Write-Line (' ' * $pad) -NoNewline
Write-Line $stamp -Color DarkGray -NoNewline
Write-Line ' │' -Color DarkCyan
Write-Line ('  ╰' + ('─' * ($Width - 4)) + '╯') -Color DarkCyan

# Summary
Write-Section 'SYSTEM'
$totalThreads = ($processes | Measure-Object -Property Threads -Sum).Sum
$summary = [ordered]@{
    'Host'      = $sys.Host
    'OS'        = $sys.OS
    'Uptime'    = if ($sys.Uptime) { Format-Duration $sys.Uptime } else { 'n/a' }
    'Processes' = '{0:N0}   ({1:N0} threads)' -f $processes.Count, $totalThreads
}
foreach ($k in $summary.Keys) {
    Write-Line ('  {0,-11}' -f $k) -Color DarkGray -NoNewline
    Write-Line $summary[$k] -Color White
}
if ($sys.MemTotal -and $sys.MemUsed) {
    $usedPct = $sys.MemUsed / $sys.MemTotal * 100
    Write-Line ('  {0,-11}' -f 'Memory') -Color DarkGray -NoNewline
    Write-Line (Get-Bar $usedPct 20) -Color (Get-LoadColor $usedPct) -NoNewline
    Write-Line ('  {0} / {1}  ({2:N0}%)' -f (Format-Bytes $sys.MemUsed), (Format-Bytes $sys.MemTotal), $usedPct) -Color White
}

# Top consumers
Write-Section 'TOP CONSUMERS'
$topMem = $processes | Sort-Object MemoryMB -Descending | Select-Object -First 5
$topCpu = $processes | Sort-Object CPU -Descending | Select-Object -First 5
Write-Line ('  {0,-44}{1}' -f 'By memory', 'By CPU time') -Color DarkGray
for ($i = 0; $i -lt 5; $i++) {
    $m = if ($i -lt @($topMem).Count) { @($topMem)[$i] } else { $null }
    $c = if ($i -lt @($topCpu).Count) { @($topCpu)[$i] } else { $null }
    $left  = if ($m) { '{0}. {1,-24} {2,10}' -f ($i + 1), (Limit-Text $m.Name 24), (Format-Bytes ($m.MemoryMB * 1MB)) } else { '' }
    $right = if ($c) { '{0}. {1,-24} {2,10}' -f ($i + 1), (Limit-Text $c.Name 24), ('{0:N1} s' -f $c.CPU) } else { '' }
    Write-Line ('  {0,-44}' -f $left) -Color White -NoNewline
    Write-Line $right -Color White
}

# Full table
$shown = if ($Top -gt 0) { $sorted | Select-Object -First $Top } else { $sorted }
$label = if ($Top -gt 0) { "TOP $Top PROCESSES" } else { 'ALL PROCESSES' }
Write-Section ("{0}  ·  sorted by {1}" -f $label, $SortBy.ToLower())

$fmt = '  {0,7}  {1,-26} {2,-12} {3,10} {4,10}  {5,-16} {6,4}  {7,-10}'
Write-Line ($fmt -f 'PID', 'NAME', 'USER', 'CPU (s)', 'MEMORY', 'MEM %', 'THR', 'RUNTIME') -Color DarkGray

# Bars are relative to the largest process shown; color reflects share of total RAM.
$maxMem = [math]::Max(1, ($shown | Measure-Object -Property MemoryMB -Maximum).Maximum)
$row = 0
foreach ($p in $shown) {
    $row++
    $base = if ($row % 2) { 'Gray' } else { 'White' }
    $memText = Format-Bytes ($p.MemoryMB * 1MB)
    $runtime = if ($p.Runtime) { Format-Duration $p.Runtime } else { '-' }

    Write-Line ('  {0,7}  {1,-26} {2,-12} {3,10} {4,10}  ' -f `
        $p.Id, (Limit-Text $p.Name 26), (Limit-Text $p.User 12), ('{0:N1}' -f $p.CPU), $memText) -Color $base -NoNewline
    $memColor = if ($p.MemoryPct -ge 10) { 'Red' } elseif ($p.MemoryPct -ge 3) { 'Yellow' } else { 'Green' }
    Write-Line (Get-Bar ($p.MemoryMB / $maxMem * 100) 10) -Color $memColor -NoNewline
    Write-Line (' {0,5:N1}' -f $p.MemoryPct) -Color $base -NoNewline
    Write-Line (' {0,4}  {1,-10}' -f $p.Threads, $runtime) -Color $base
}

# Footer
Write-Line ('  ' + ('─' * ($Width - 2))) -Color DarkGray
$totalMem = ($shown | Measure-Object -Property MemoryMB -Sum).Sum
Write-Line ('  {0:N0} of {1:N0} processes shown  ·  {2} working set total' -f @($shown).Count, $processes.Count, (Format-Bytes ($totalMem * 1MB))) -Color DarkGray

if ($ExportCsv) {
    $processes |
        Sort-Object -Property $sortProp -Descending:$descending |
        Select-Object Id, Name, User, CPU, MemoryMB, MemoryPct, Threads, Started |
        Export-Csv -Path $ExportCsv -NoTypeInformation -Encoding utf8
    Write-Line ("  CSV exported to {0}" -f (Resolve-Path $ExportCsv)) -Color Green
}
Write-Line
