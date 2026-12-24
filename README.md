# Custodian

A guided Windows maintenance and repair script: performance baseline, system
file and image repairs, disk checks, cleanup, Defender scan, and Windows
Updates — with a transcript log of everything it did.

## What it does

1. **Performance baseline** — memory, disk space, CPU load, disk activity,
   physical-drive health, and configured startup apps, printed to console.
2. **Repairs** — `sfc /scannow`, then DISM `CheckHealth` → `ScanHealth` →
   `RestoreHealth`.
3. **Disk check** — online `chkdsk C: /scan`; if it reports problems, offers
   to schedule/run a fixing pass (may require a restart).
4. **Cleanup** — `cleanmgr /verylowdisk` in the background.
5. **Defender** — updates signatures and runs a quick scan.
6. **Windows Update** — searches, downloads, and installs applicable updates,
   up to 5 passes; tracks whether a reboot is required.
7. **Restart prompt** — offers a restart when finished; writes a transcript
   log to `%ProgramData%\SystemRepair-<timestamp>.log`.

## Requirements

- Windows, with an **elevated (Administrator)** PowerShell session
- Windows PowerShell 5.1 (uses the COM-based Windows Update Agent API)
- No external modules

## Usage

```powershell
# Full interactive run
.\Custodian.ps1

# Everything except Windows Updates
.\Custodian.ps1 -SkipUpdates

# Unattended (Task Scheduler / RMM): no prompts, no auto-restart
.\Custodian.ps1 -NoPrompts

# Unattended and restart automatically if updates require it
.\Custodian.ps1 -NoPrompts -AutoRestart
```

### Parameters

| Parameter        | Description                                                                    |
|------------------|--------------------------------------------------------------------------------|
| `-SkipUpdates`   | Skips the Windows Update phase entirely.                                       |
| `-SkipDefender`  | Skips signature update and quick scan.                                         |
| `-NoPrompts`     | Answers "no" to the disk-repair offer and suppresses the restart prompt. Implied automatically in non-interactive sessions. |
| `-AutoRestart`   | With `-NoPrompts`: schedules an automatic restart (60-second delay) only when Windows Update requires one. |

## ⚠️ Things to know before running

- **This script changes the system.** It installs Windows updates, runs
  filesystem repairs, and (if accepted) schedules disk checks. Read the
  prompts — don't run it blind on a machine you can't afford to interrupt.
- `sfc` and the DISM passes can take **30–90 minutes combined** on a sick
  machine. Budget accordingly.
- `-AutoRestart` uses a 60-second delayed shutdown — cancel it any time with
  `shutdown /a`.
- The transcript log lands in `%ProgramData%`; delete old logs periodically
  if disk space matters.

## Design notes

- Deliberately uses the **COM Windows Update Agent API** rather than the
  PSWindowsUpdate module, so there are zero third-party dependencies.
- Non-interactive sessions (scheduled tasks) are detected and treated as
  `-NoPrompts`, preventing a hang on `Read-Host`.
- Exit codes of child tools are surfaced as warnings but don't abort the run;
  each phase is independent and failures are logged, not fatal.

## License

MIT — see [LICENSE](LICENSE).
