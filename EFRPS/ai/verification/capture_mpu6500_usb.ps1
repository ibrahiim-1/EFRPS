[CmdletBinding(DefaultParameterSetName = 'Calibration')]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^COM[1-9][0-9]*$')][string]$Port,
    [Parameter(Mandatory = $true)][string]$Python,
    [string]$OutputDirectory = (Join-Path $env:LOCALAPPDATA 'EFRPS\imu-captures'),
    [Parameter(Mandatory = $true, ParameterSetName = 'Pose')]
    [Parameter(Mandatory = $true, ParameterSetName = 'Turn')]
    [string]$CalibrationFile,
    [Parameter(Mandatory = $true, ParameterSetName = 'Pose')]
    [ValidateSet('x-up', 'x-down', 'y-up', 'y-down', 'z-up', 'z-down')][string]$Pose,
    [Parameter(Mandatory = $true, ParameterSetName = 'Turn')]
    [ValidateSet('x-positive', 'x-negative', 'y-positive', 'y-negative', 'z-positive', 'z-negative')][string]$Turn
)

$ErrorActionPreference = 'Stop'

function Read-MpuLine($Connection, $Deadline) {
    $idle = [System.Diagnostics.Stopwatch]::StartNew()
    while ($Deadline.Elapsed.TotalSeconds -lt 45) {
        try {
            $rawLine = $Connection.ReadLine()
            if ($null -eq $rawLine) { throw 'Serial stream ended.' }
            $line = $rawLine.TrimEnd([char]13)
            if ($line.Length -gt 256) { throw 'Serial line too long.' }
            if ($line.StartsWith('#ERROR')) { throw "Board refused capture: $line" }
            return $line
        } catch [System.TimeoutException] {
            if ($idle.Elapsed.TotalSeconds -ge 3) { throw 'Serial idle for 3 seconds; stream stopped or connection interrupted.' }
            continue
        }
    }
    throw 'Capture overall deadline (45 seconds). Keep the partial file.'
}

function Receive-MpuCapture($Connection, $Writer, [string]$TurnSelection = '') {
    $meta = '#EFRPS_MPU6500_USB_V1 who=0x70 frame=chip acc=g gyro=rad_s rate=200 range_g=4 range_dps=500'
    $header = 'seq,t_us,chip_acc_x_g,chip_acc_y_g,chip_acc_z_g,chip_gyro_x_rad_s,chip_gyro_y_rad_s,chip_gyro_z_rad_s'
    $deadline = [System.Diagnostics.Stopwatch]::StartNew()
    $seen = $false
    $rows = 0
    try {
    for ($i = 0; $i -lt 100; $i++) {
        $line = Read-MpuLine $Connection $deadline
        if ($line -ceq $meta) { $seen = $true; break }
    }
    if (-not $seen) { throw 'Expected MPU6500 chip-frame firmware metadata not received.' }
    if ((Read-MpuLine $Connection $deadline) -cne $header) { throw 'Wrong capture header.' }
    $Writer.WriteLine($meta)
    $Writer.WriteLine($header)
    if ($TurnSelection) { Write-Host 'HOLD STILL: wait for TURN NOW (first 2 seconds).' }
    for ($rows = 0; $rows -lt 2400; $rows++) {
        if ($TurnSelection -and $rows -eq 400) { Write-Host "TURN NOW: $TurnSelection, one slow 90-degree turn; do not turn back." }
        if ($TurnSelection -and $rows -eq 1800) { Write-Host 'STOP: keep the final pose still until capture finishes.' }
        $line = Read-MpuLine $Connection $deadline
        if ($line -cnotmatch '^\d+,\d+(,-?\d+\.\d{6}){6}$') { throw 'Invalid or incomplete sample line.' }
        if ([long]($line.Split(',')[0]) -ne $rows) { throw 'Dropped, duplicated or reset sample sequence.' }
        $Writer.WriteLine($line)
    }
    if ((Read-MpuLine $Connection $deadline) -cne '#DONE samples=2400') { throw 'Missing capture completion marker.' }
    } catch {
        throw "Capture interrupted: received $rows/2400 complete samples. $($_.Exception.Message)"
    }
    return $rows
}

# Explicit user-run acquisition only. Tests load the functions without executing this block.
$pythonPath = (Get-Item -LiteralPath $Python).FullName
if ([System.IO.Path]::GetExtension($pythonPath) -ine '.exe') { throw 'Supply the Python executable path.' }
$mode = $PSCmdlet.ParameterSetName
if ($mode -eq 'Pose') { $Pose = $Pose.ToLowerInvariant() }
if ($mode -eq 'Turn') { $Turn = $Turn.ToLowerInvariant() }
if ($mode -ne 'Calibration') {
    # Fail before serial construction/open if the stationary source is invalid.
    $CalibrationFile = (Get-Item -LiteralPath $CalibrationFile).FullName
    Push-Location (Join-Path $PSScriptRoot '..\..')
    try {
        $preflight = & $pythonPath -m ai.verification.check_mpu6500_pose_turn --calibration $CalibrationFile --validate-calibration
        if ($LASTEXITCODE -ne 0) { throw 'Stationary calibration preflight failed; no capture started.' }
    } finally { Pop-Location }
    $fixedSource = $preflight | ConvertFrom-Json
}
$directory = [System.IO.Path]::GetFullPath($OutputDirectory)
[System.IO.Directory]::CreateDirectory($directory) | Out-Null
$name = 'mpu6500-' + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
if ($mode -ne 'Calibration') { $name += '-' + ($Pose + $Turn) }
$rawPath = Join-Path $directory ($name + '.csv')
$partialPath = Join-Path $directory ($name + '.partial.csv')
$serial = [System.IO.Ports.SerialPort]::new($Port, 460800)
$serial.ReadTimeout = 250
$serial.WriteTimeout = 2000
$serial.ReadBufferSize = 65536
$serial.NewLine = "`n"
$writer = $null
$reader = $null
try {
    $file = [System.IO.File]::Open($partialPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write)
    try { $writer = [System.IO.StreamWriter]::new($file) } catch { $file.Dispose(); throw }
    if ($mode -eq 'Turn') {
        Write-Host "Close Serial Monitor. Same physical sensor, fixed saved bias; selected turn: $Turn"
    } else {
        Write-Host 'Close Arduino Serial Monitor. Keep the board completely STILL for this whole capture.'
    }
    $serial.Open()
    Start-Sleep -Milliseconds 2500
    $serial.DiscardInBuffer()
    # StreamReader batches BaseStream reads instead of SerialPort.ReadLine's
    # per-character path. Leave the port open until the enclosing finally.
    $serial.BaseStream.ReadTimeout = 250
    $reader = [System.IO.StreamReader]::new($serial.BaseStream, [System.Text.Encoding]::ASCII, $false, 4096, $true)
    if ($mode -eq 'Calibration') {
        Write-Host 'Capturing about 12 seconds: warm-up, gyro bias, then independent stillness check.'
    } else {
        Write-Host "Capturing about 12 seconds: $mode chip-frame check; saved bias only, no movement refit."
    }
    $serial.WriteLine('CAPTURE')
    $rows = Receive-MpuCapture $reader $writer $Turn
} catch {
    Write-Host "partial_capture=$partialPath"
    throw
} finally {
    try { if ($null -ne $writer) { $writer.Dispose() } } finally {
        try { if ($null -ne $reader) { $reader.Dispose() } } finally { $serial.Dispose() }
    }
}
# .NET Move refuses an existing destination; never replace a saved capture.
[System.IO.File]::Move($partialPath, $rawPath)
Write-Host "capture_rows=$rows raw_capture=$rawPath"
Push-Location (Join-Path $PSScriptRoot '..\..')
try {
    if ($mode -eq 'Calibration') {
        & $pythonPath -m ai.verification.calibrate_mpu6500_capture $rawPath
    } else {
        $selection = @('--pose', $Pose)
        if ($mode -eq 'Turn') { $selection = @('--turn', $Turn) }
        & $pythonPath -m ai.verification.check_mpu6500_pose_turn --capture $rawPath --calibration $CalibrationFile --expected-report-sha $fixedSource.report_sha256 --expected-raw-sha $fixedSource.raw_sha256 @selection
    }
    $analysisExit = $LASTEXITCODE
} finally { Pop-Location }
exit $analysisExit
