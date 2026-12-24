<#
.SYNOPSIS
    Runs a guided Windows maintenance and repair routine.

.DESCRIPTION
    Records a performance and startup baseline, runs Windows system-image and
    disk checks, performs low-disk cleanup, updates Microsoft Defender and
    installs applicable Windows updates. If the online disk check reports an
    issue, the script can offer to run a repair that may need a restart.
    At completion, the script offers to restart the computer, with a text report of the maintenance results saved under $env:ProgramData.

.EXAMPLE
    .\Custodian.ps1

    Runs the maintenance routine. Start PowerShell as Administrator first.

.NOTES
    Requires Windows PowerShell on Windows and an elevated PowerShell session.
    The script installs applicable Windows updates and may modify system files
    or schedule a disk repair. Review prompts before accepting a disk repair or
    restart. A transcript log is written under $env:ProgramData.
#>

& {
    if (-not ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw "Open PowerShell as Administrator, then run this command again."
    }

    $logPath = Join-Path $env:ProgramData ("SystemRepair-{0}.log" -f (Get-Date -Format "yyyyMMdd-HHmmss"))
    Start-Transcript -Path $logPath

    function Invoke-RepairCommand {
        param(
            [string]$Name,
            [string]$FilePath,
            [string[]]$Arguments,
            [switch]$HideWindow,
            [switch]$NoWait
        )

        Write-Host "`n=== $Name ===" -ForegroundColor Cyan
        try {
            if ($NoWait) {
                Start-Process -FilePath $FilePath -ArgumentList $Arguments -PassThru -WindowStyle Hidden | Out-Null
                Write-Host "$Name started in the background; continuing."
                return
            }
            elseif ($HideWindow) {
                $process = Start-Process -FilePath $FilePath -ArgumentList $Arguments -Wait -PassThru -WindowStyle Hidden
            }
            else {
                $process = Start-Process -FilePath $FilePath -ArgumentList $Arguments -Wait -PassThru -NoNewWindow
            }
            if ($process.ExitCode -ne 0) {
                Write-Warning "$Name exited with code $($process.ExitCode)."
            }
        }
        catch {
            Write-Warning "$Name failed: $_"
        }
    }

    function Invoke-DiskCheck {
        param([string[]]$Arguments)

        Write-Host "`n=== Online disk check ===" -ForegroundColor Cyan
        try {
            $process = Start-Process -FilePath "chkdsk.exe" -ArgumentList $Arguments -Wait -PassThru -NoNewWindow
            return $process.ExitCode
        }
        catch {
            Write-Warning "Online disk check failed: $_"
            return $null
        }
    }

    function Write-PerformanceBaseline {
        Write-Host "`n=== Performance baseline ===" -ForegroundColor Cyan

        try {
            $operatingSystem = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
            $totalMemoryGb = [math]::Round($operatingSystem.TotalVisibleMemorySize / 1MB, 1)
            $freeMemoryGb = [math]::Round($operatingSystem.FreePhysicalMemory / 1MB, 1)
            Write-Host ("Memory: {0} GB free of {1} GB" -f $freeMemoryGb, $totalMemoryGb)
        }
        catch {
            Write-Warning "Could not read memory information: $_"
        }

        try {
            $systemVolume = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'" -ErrorAction Stop
            if ($systemVolume) {
                $freeSpaceGb = [math]::Round($systemVolume.FreeSpace / 1GB, 1)
                $totalSpaceGb = [math]::Round($systemVolume.Size / 1GB, 1)
                Write-Host ("System drive {0}: {1} GB free of {2} GB" -f $env:SystemDrive, $freeSpaceGb, $totalSpaceGb)
            }
        }
        catch {
            Write-Warning "Could not read system drive space: $_"
        }

        try {
            $processorLoad = Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop |
                Measure-Object -Property LoadPercentage -Average
            Write-Host ("Current reported CPU load: {0:N0}%" -f $processorLoad.Average)
        }
        catch {
            Write-Warning "Could not read CPU load: $_"
        }

        try {
            $diskStats = Get-CimInstance -ClassName Win32_PerfFormattedData_PerfDisk_PhysicalDisk -ErrorAction Stop |
                Where-Object { $_.Name -eq "_Total" }
            if ($diskStats) {
                Write-Host ("Current reported disk activity: {0:N0}% busy; average queue {1:N2}" -f $diskStats.PercentDiskTime, $diskStats.AvgDiskQueueLength)
            }
        }
        catch {
            Write-Warning "Could not read disk activity: $_"
        }

        try {
            Write-Host "Drive health:"
            Get-PhysicalDisk -ErrorAction Stop |
                Select-Object FriendlyName, MediaType, HealthStatus, OperationalStatus |
                Format-Table -AutoSize |
                Out-Host
        }
        catch {
            Write-Warning "Drive health information is unavailable: $_"
        }

        try {
            Write-Host "Configured startup applications:"
            $startupCommands = Get-CimInstance -ClassName Win32_StartupCommand -ErrorAction Stop |
                Select-Object Name, User, Location
            if ($startupCommands) {
                $startupCommands | Format-Table -AutoSize | Out-Host
            }
            else {
                Write-Host "None reported."
            }
        }
        catch {
            Write-Warning "Could not read startup applications: $_"
        }
    }

    $rebootRequired = $false

    try {
        Write-PerformanceBaseline

        Invoke-RepairCommand "System File Checker" "sfc.exe" @("/scannow")
        Invoke-RepairCommand "DISM CheckHealth" "DISM.exe" @("/Online", "/Cleanup-Image", "/CheckHealth")
        Invoke-RepairCommand "DISM ScanHealth" "DISM.exe" @("/Online", "/Cleanup-Image", "/ScanHealth")
        Invoke-RepairCommand "DISM RestoreHealth" "DISM.exe" @("/Online", "/Cleanup-Image", "/RestoreHealth")

        $diskCheckExitCode = Invoke-DiskCheck @($env:SystemDrive, "/scan")
        if (($null -ne $diskCheckExitCode) -and ($diskCheckExitCode -ne 0)) {
            Write-Warning "The online disk check returned exit code $diskCheckExitCode."
            $repairDisk = Read-Host "Run chkdsk $env:SystemDrive /f? It may require scheduling a restart (Y/N)"
            if ($repairDisk -match '^(?i)y(es)?$') {
                Invoke-RepairCommand "Repair system drive ($env:SystemDrive)" "chkdsk.exe" @($env:SystemDrive, "/f")
            }
            else {
                Write-Host "Disk repair skipped."
            }
        }

        Invoke-RepairCommand "Disk Cleanup" "cleanmgr.exe" @("/verylowdisk") -HideWindow -NoWait

        Write-Host "`n=== Microsoft Defender quick scan ===" -ForegroundColor Cyan
        try {
            Update-MpSignature -ErrorAction Stop
            Start-MpScan -ScanType QuickScan -ErrorAction Stop
        }
        catch {
            Write-Warning "Microsoft Defender signature update or quick scan failed: $_"
        }

        Write-Host "`n=== Windows Updates ===" -ForegroundColor Cyan
        try {
            $session = New-Object -ComObject Microsoft.Update.Session
            $searcher = $session.CreateUpdateSearcher()

            for ($pass = 1; $pass -le 5; $pass++) {
                Write-Host "Update search pass $pass..."
                $searchResult = $searcher.Search("IsInstalled=0 and IsHidden=0")

                if ($searchResult.Updates.Count -eq 0) {
                    Write-Host "No more applicable updates found."
                    break
                }

                $updates = New-Object -ComObject Microsoft.Update.UpdateColl
                foreach ($update in $searchResult.Updates) {
                    if (-not $update.EulaAccepted) {
                        $update.AcceptEula()
                    }
                    [void]$updates.Add($update)
                }

                $downloader = $session.CreateUpdateDownloader()
                $downloader.Updates = $updates
                $downloadResult = $downloader.Download()
                if ($downloadResult.ResultCode -notin 2, 3) {
                    Write-Warning "Update download did not complete successfully (result $($downloadResult.ResultCode))."
                    break
                }

                $readyUpdates = New-Object -ComObject Microsoft.Update.UpdateColl
                foreach ($update in $updates) {
                    if ($update.IsDownloaded) {
                        [void]$readyUpdates.Add($update)
                    }
                }

                if ($readyUpdates.Count -eq 0) {
                    Write-Warning "No updates were downloaded successfully."
                    break
                }

                $installer = $session.CreateUpdateInstaller()
                $installer.Updates = $readyUpdates
                $installResult = $installer.Install()
                Write-Host "Update installation result: $($installResult.ResultCode)"
                $rebootRequired = $rebootRequired -or $installResult.RebootRequired

                if ($installResult.ResultCode -ge 4 -or $installResult.RebootRequired) {
                    break
                }
            }
        }
        catch {
            Write-Warning "Windows Update processing failed: $_"
        }

        if ($rebootRequired) {
            Write-Host "`nA restart is required to finish updates. No restart was started."
        }
    }
    finally {
        Stop-Transcript
        Write-Host "`nLog saved to: $logPath"
    }

    $restartMessage = if ($rebootRequired) {
        "Maintenance is complete. Windows Update reports that a restart is required. Restart this computer now?"
    }
    else {
        "Maintenance is complete. Restart this computer now?"
    }

    if ([Environment]::UserInteractive) {
        Add-Type -AssemblyName System.Windows.Forms
        $restartForm = New-Object System.Windows.Forms.Form
        $restartForm.Text = "Maintenance Complete"
        $restartForm.ClientSize = New-Object System.Drawing.Size(500, 170)
        $restartForm.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
        $restartForm.MaximizeBox = $false
        $restartForm.MinimizeBox = $false
        $restartForm.ControlBox = $false
        $restartForm.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
        $restartForm.ShowInTaskbar = $true

        $restartLabel = New-Object System.Windows.Forms.Label
        $restartLabel.Text = $restartMessage
        $restartLabel.Location = New-Object System.Drawing.Point(20, 20)
        $restartLabel.Size = New-Object System.Drawing.Size(460, 75)
        $restartForm.Controls.Add($restartLabel)

        $yesButton = New-Object System.Windows.Forms.Button
        $yesButton.Text = "Yes"
        $yesButton.DialogResult = [System.Windows.Forms.DialogResult]::Yes
        $yesButton.Location = New-Object System.Drawing.Point(300, 115)
        $yesButton.Size = New-Object System.Drawing.Size(85, 30)
        $restartForm.Controls.Add($yesButton)

        $noButton = New-Object System.Windows.Forms.Button
        $noButton.Text = "No"
        $noButton.DialogResult = [System.Windows.Forms.DialogResult]::No
        $noButton.Location = New-Object System.Drawing.Point(395, 115)
        $noButton.Size = New-Object System.Drawing.Size(85, 30)
        $restartForm.Controls.Add($noButton)

        $restartForm.AcceptButton = $yesButton
        $restartForm.CancelButton = $noButton
        $restartForm.Add_FormClosing({
            if ($this.DialogResult -notin @(
                [System.Windows.Forms.DialogResult]::Yes,
                [System.Windows.Forms.DialogResult]::No
            )) {
                $_.Cancel = $true
            }
        })

        $restartChoice = $restartForm.ShowDialog()
        $restartForm.Dispose()

        if ($restartChoice -eq [System.Windows.Forms.DialogResult]::Yes) {
            Restart-Computer
        }
    }
    else {
        Write-Warning "Maintenance is complete, but this session is non-interactive so no restart prompt was shown. Restart the computer manually."
    }
}