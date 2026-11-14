[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][ValidatePattern('^COM[1-9][0-9]*$')][string]$Port,
    [Parameter(Mandatory=$true)][string]$Python,
    [Parameter(Mandatory=$true)][string]$CalibrationFile,
    [string]$MountFile,
    [ValidateRange(0,3600)][int]$Seconds = 20,
    [string]$OutputDirectory = (Join-Path $env:LOCALAPPDATA 'EFRPS\imu-captures'),
    [switch]$CheckSetup
)
$ErrorActionPreference = 'Stop'
$scriptPath = $PSCommandPath
if ([string]::IsNullOrWhiteSpace($scriptPath)) { $scriptPath = $MyInvocation.MyCommand.Path }
if ([string]::IsNullOrWhiteSpace($scriptPath)) { throw 'Run this script with powershell.exe -File.' }
$scriptDirectory = [IO.Path]::GetDirectoryName($scriptPath)
# Windows PowerShell can evaluate parameter defaults before PSScriptRoot exists.
# Resolve this only after parameter binding, anchored to the actual script file.
if ([string]::IsNullOrWhiteSpace($MountFile)) {
    $MountFile = [IO.Path]::GetFullPath((Join-Path $scriptDirectory '..\..\hardware\mounts\lower_back_belt_v1.json'))
}

function Read-ContinuousLine($Reader) {
    $idle = [System.Diagnostics.Stopwatch]::StartNew()
    while ($idle.Elapsed.TotalSeconds -lt 3) {
        try {
            $line = $Reader.ReadLine()
            if ($null -eq $line) { throw 'USB stream ended.' }
            if ($line.Length -gt 256) { throw 'USB stream line too long.' }
            if ($line.StartsWith('#ERROR')) { throw "Board error: $line" }
            return $line.TrimEnd([char]13)
        } catch [System.TimeoutException] { continue }
    }
    throw 'USB stream idle for 3 seconds; incomplete capture preserved.'
}

function Receive-ContinuousStream($Reader, $Connection, $Writer, [string]$Session, [int]$Duration) {
    $meta = '#EFRPS_MPU6500_STREAM_V1 who=0x70 frame=chip acc=g gyro=rad_s rate=200 range_g=4 range_dps=500 session=' + $Session
    $header = 'seq,t_us,chip_acc_x_g,chip_acc_y_g,chip_acc_z_g,chip_gyro_x_rad_s,chip_gyro_y_rad_s,chip_gyro_z_rad_s'
    if ((Read-ContinuousLine $Reader) -cne $meta) { throw 'Wrong or stale stream session/firmware metadata.' }
    if ((Read-ContinuousLine $Reader) -cne $header) { throw 'Wrong chip-frame stream header.' }
    $Writer.WriteLine($meta); $Writer.WriteLine($header)
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $lastPing = -1.0
    $stopRequested = $false
    $stopTime = 0.0
    [long]$rows = 0
    while ($true) {
        if (-not $stopRequested) {
            $stop = $Duration -gt 0 -and $clock.Elapsed.TotalSeconds -ge $Duration
            if ($Duration -eq 0 -and [Console]::KeyAvailable) {
                $key = [Console]::ReadKey($true).Key
                $stop = $key -eq [ConsoleKey]::Enter -or $key -eq [ConsoleKey]::Escape
            }
            if ($stop) {
                $Connection.WriteLine("STOP $Session")
                $stopRequested = $true; $stopTime = $clock.Elapsed.TotalSeconds
            } elseif ($clock.Elapsed.TotalSeconds - $lastPing -ge 1) {
                $Connection.WriteLine("PING $Session")
                $lastPing = $clock.Elapsed.TotalSeconds
            }
        } elseif ($clock.Elapsed.TotalSeconds - $stopTime -gt 3) {
            throw 'Missing STOP acknowledgement; capture remains partial.'
        }
        $line = Read-ContinuousLine $Reader
        if ($line.StartsWith('#STOPPED')) {
            if (-not $stopRequested -or $line -cne "#STOPPED session=$Session samples=$rows") { throw 'Wrong stream STOP count/session.' }
            $Writer.WriteLine($line)
            return $rows
        }
        if ($line -cnotmatch '^\d+,\d+(,-?\d+\.\d{6}){6}$') { throw 'Invalid continuous sample.' }
        if ([long]($line.Split(',')[0]) -ne $rows) { throw "Stream sequence reset/drop at row $rows." }
        $Writer.WriteLine($line)
        $rows++
    }
}

$pythonPath = (Get-Item -LiteralPath $Python).FullName
$CalibrationFile = (Get-Item -LiteralPath $CalibrationFile).FullName
$MountFile = (Get-Item -LiteralPath $MountFile).FullName
if ($Seconds -gt 0 -and $Seconds -lt 5) { throw 'Choose at least 5 seconds, or 0 for manual Enter-to-stop.' }
if (-not $CheckSetup -and $Seconds -eq 0 -and [Console]::IsInputRedirected) { throw 'Manual mode requires an interactive CMD console.' }
Push-Location (Join-Path $scriptDirectory '..\..')
try {
    $identity = & $pythonPath -m ai.verification.check_mounted_imu_stream --calibration $CalibrationFile --mount $MountFile --preflight
    if ($LASTEXITCODE -ne 0) { throw 'Mount/calibration preflight failed; no port opened.' }
} finally { Pop-Location }
if ($CheckSetup) {
    Write-Output 'stream_setup=passed no_serial_access'
    Write-Output $identity
    exit 0
}
$directory = [IO.Path]::GetFullPath($OutputDirectory)
[void][IO.Directory]::CreateDirectory($directory)
$session = [guid]::NewGuid().ToString('N')
$name = 'mpu6500-stream-' + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss') + '-' + $session.Substring(0,8)
$raw = Join-Path $directory ($name + '.csv')
$partial = Join-Path $directory ($name + '.partial.csv')
$config = Join-Path $directory ($name + '.configuration.json')
if (Test-Path -LiteralPath $config) { throw 'Configuration output exists.' }
# Unique file, no overwrite; used to pin the same profile/bias through acquisition.
$identityWriter = [IO.StreamWriter]::new([IO.File]::Open($config,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write))
try { $identityWriter.Write($identity) } finally { $identityWriter.Dispose() }
$serial = [IO.Ports.SerialPort]::new($Port,460800)
$serial.ReadTimeout=250; $serial.WriteTimeout=2000; $serial.ReadBufferSize=65536
$serial.NewLine="`n"
$reader=$null; $writer=$null; $started=$false; $completed=$false
try {
    $writer=[IO.StreamWriter]::new([IO.File]::Open($partial,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write))
    Write-Host 'Continuous USB PREVIEW only; close Serial Monitor. Do not wear an exposed breadboard.'
    $serial.Open()
    # A previously killed host's heartbeat expires before this fresh explicit START.
    Start-Sleep -Milliseconds 4000
    $serial.DiscardInBuffer()
    $serial.BaseStream.ReadTimeout=250
    $reader=[IO.StreamReader]::new($serial.BaseStream,[Text.Encoding]::ASCII,$false,4096,$true)
    $serial.WriteLine("START $session"); $started=$true
    Write-Host "stream_started session=$session duration_seconds=$Seconds"
    if ($Seconds -eq 0) { Write-Host 'Press Enter to STOP cleanly. Ctrl+C may leave a partial capture.' }
    $rows=Receive-ContinuousStream $reader $serial $writer $session $Seconds
    $completed=$true
} catch {
    Write-Host "partial_stream=$partial"
    throw
} finally {
    if ($started -and -not $completed -and $serial.IsOpen) {
        try { $serial.WriteLine("STOP $session") } catch { }
    }
    try { if ($null -ne $writer) { $writer.Dispose() } } finally {
        try { if ($null -ne $reader) { $reader.Dispose() } } finally { $serial.Dispose() }
    }
}
[IO.File]::Move($partial,$raw)
Write-Host "stream_stopped samples=$rows raw_stream=$raw"
Push-Location (Join-Path $scriptDirectory '..\..')
try {
    & $pythonPath -m ai.verification.check_mounted_imu_stream --capture $raw --calibration $CalibrationFile --mount $MountFile --expected-identity $config
    $analysisExit=$LASTEXITCODE
} finally { Pop-Location }
exit $analysisExit
