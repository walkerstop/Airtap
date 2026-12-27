# Entry point for the "Airtap" scheduled task. Runs Start-Airtap.ps1 with settings from
# airtap.config.json and appends all output to logs\airtap.log. Not meant to be run by hand.
$logDir = Join-Path $PSScriptRoot 'logs'
New-Item -ItemType Directory -Force $logDir | Out-Null
$log = Join-Path $logDir 'airtap.log'
if ((Test-Path $log) -and (Get-Item $log).Length -gt 10MB) { Move-Item $log "$log.old" -Force }

"$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') service starting as $env:USERNAME" | Out-File $log -Append -Encoding utf8
$code = 0
try {
    & (Join-Path $PSScriptRoot 'Start-Airtap.ps1') -StatsSeconds 60 *>&1 | Out-File $log -Append -Encoding utf8
}
catch {
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') FAILED: $($_.Exception.Message)" | Out-File $log -Append -Encoding utf8
    $code = 1
}
exit $code    # non-zero makes Task Scheduler retry after a minute
