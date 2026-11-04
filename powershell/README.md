# powershell

Cross-platform PowerShell helpers for quick host inspection.

## process-report.ps1

Prints a colored, readable report of every running process: a system summary,
the top memory and CPU consumers, and a full process table. Read-only; it never
stops or changes any process.

### Requirements

- PowerShell 7+ (`pwsh`) on Linux, Windows or macOS
- Run as Administrator on Windows to populate the `USER` column

### Usage

```powershell
./process-report.ps1 [-SortBy <Column>] [-Top <N>] [-Name <Pattern>] [-ExportCsv <Path>] [-NoColor]
```

On Linux/macOS you can also call it from any shell:

```bash
pwsh ./process-report.ps1 -Top 20
```

### Parameters

| Parameter | Description |
| --- | --- |
| `-SortBy` | Sort column for the process table: `Memory` (default), `CPU`, `Name`, `Id`, `Threads`. |
| `-Top N` | Show only the first `N` processes in the table. `0` (default) shows all. |
| `-Name PATTERN` | Only include processes whose name matches the wildcard pattern. |
| `-ExportCsv PATH` | Also write the full process list to a CSV file. |
| `-NoColor` | Disable colors, e.g. when redirecting output to a file. |

### Report sections

| Section | Content |
| --- | --- |
| Header | Report title and timestamp |
| System | Host, OS, uptime, process/thread count, RAM usage bar |
| Top consumers | Five largest processes by memory and by CPU time, side by side |
| Process table | PID, name, user, CPU seconds, memory, memory bar + %, threads, runtime |
| Footer | Processes shown vs. total, combined working set |

Color coding:

- System memory bar: green < 50%, yellow 50–80%, red ≥ 80%
- Per-process memory bar: length is relative to the largest process shown;
  color is green < 3%, yellow 3–10%, red ≥ 10% of total RAM

### Examples

Full report, sorted by memory:

```powershell
./process-report.ps1
```

Top 20 processes by CPU time:

```powershell
./process-report.ps1 -SortBy CPU -Top 20
```

Only Docker-related processes:

```powershell
./process-report.ps1 -Name '*docker*'
```

Save a plain-text report and a CSV for later comparison:

```powershell
./process-report.ps1 -NoColor -ExportCsv ./procs.csv *> ./process-report.txt
```

The report is written with `Write-Host`, so use `*>` (all streams) rather than
`>` when redirecting.

### Sample output

```text
  ╭────────────────────────────────────────────────────────────────────────────────────────────╮
  │ PROCESS REPORT                                                         2026-11-04 14:34:46 │
  ╰────────────────────────────────────────────────────────────────────────────────────────────╯

  SYSTEM
  ──────────────────────────────────────────────────────────────────────────────────────────────
  Host       wheeljack
  OS         Ubuntu 26.04.1 LTS
  Uptime     5d 6h 50m
  Processes  346   (1,637 threads)
  Memory     ███████████░░░░░░░░░  7.9 GB / 15.0 GB  (53%)

  TOP CONSUMERS
  ──────────────────────────────────────────────────────────────────────────────────────────────
  By memory                                   By CPU time
  1. brave                      523.1 MB      1. brave                     4,569.8 s
  2. claude-desktop             459.4 MB      2. gnome-shell                 921.7 s

  TOP 3 PROCESSES  ·  sorted by memory
  ──────────────────────────────────────────────────────────────────────────────────────────────
      PID  NAME                       USER            CPU (s)     MEMORY  MEM %             THR  RUNTIME
    22317  brave                      mikko           4,569.8   523.2 MB  ██████████   3.4   19  1d 18h 56m
    28788  claude-desktop             mikko              89.6   459.4 MB  █████████░   3.0   15  20h 1m
     3962  gnome-shell                mikko             921.7   336.0 MB  ██████░░░░   2.2   27  5d 6h 20m
  ──────────────────────────────────────────────────────────────────────────────────────────────
  3 of 346 processes shown  ·  1.3 GB working set total
```

### Notes

- `CPU (s)` is total processor time since the process started, not a live
  percentage.
- `MEMORY` is the working set (resident memory), so shared pages are counted
  for each process.
- Processes the current user cannot inspect show `-` for user and runtime.
