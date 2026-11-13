param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^COM[1-9][0-9]*$')][string]$Port,
    [Parameter(Mandatory = $true)][string]$Python,
    [string]$OutputDirectory = (Join-Path $env:LOCALAPPDATA 'EFRPS\imu-captures')
)

$ErrorActionPreference = 'Stop'

function Read-MpuLine($Connection, $Deadline) {
    while ($Deadline.Elapsed.TotalSeconds -lt 25) {
        try {
            $line = $Connection.ReadLine().TrimEnd([char]13)
            if ($line.Length -gt 256) { throw 'Serial line too long.' }
            if ($line.StartsWith('#ERROR')) { throw "Board refused capture: $line" }
            return $line
        } catch [System.TimeoutException] {
            continue
        }
    }
    throw 'Capture timeout. Keep the partial file; check cable/firmware/port.'
}

function Receive-MpuCapture($Connection, $Writer) {
    $meta = '#EFRPS_MPU6500_USB_V1 who=0x70 frame=chip acc=g gyro=rad_s rate=200 range_g=4 range_dps=500'
    $header = 'seq,t_us,chip_acc_x_g,chip_acc_y_g,chip_acc_z_g,chip_gyro_x_rad_s,chip_gyro_y_rad_s,chip_gyro_z_rad_s'
    $deadline = [System.Diagnostics.Stopwatch]::StartNew()
    $seen = $false
    for ($i = 0; $i -lt 100; $i++) {
        $line = Read-MpuLine $Connection $deadline
        if ($line -ceq $meta) { $seen = $true; break }
    }
    if (-not $seen) { throw 'Expected MPU6500 chip-frame firmware metadata not received.' }
    if ((Read-MpuLine $Connection $deadline) -cne $header) { throw 'Wrong capture header.' }
    $Writer.WriteLine($meta)
    $Writer.WriteLine($header)
    for ($rows = 0; $rows -lt 2400; $rows++) {
        $line = Read-MpuLine $Connection $deadline
        if ($line -cnotmatch '^\d+,\d+(,-?\d+\.\d{6}){6}$') { throw 'Invalid or incomplete sample line.' }
        if ([long]($line.Split(',')[0]) -ne $rows) { throw 'Dropped, duplicated or reset sample sequence.' }
        $Writer.WriteLine($line)
    }
    if ((Read-MpuLine $Connection $deadline) -cne '#DONE samples=2400') { throw 'Missing capture completion marker.' }
    return $rows
}

# Explicit user-run acquisition only. Tests load the functions without executing this block.
$pythonPath = (Get-Item -LiteralPath $Python).FullName
if ([System.IO.Path]::GetExtension($pythonPath) -ine '.exe') { throw 'Supply the Python executable path.' }
$directory = [System.IO.Path]::GetFullPath($OutputDirectory)
[System.IO.Directory]::CreateDirectory($directory) | Out-Null
$name = 'mpu6500-' + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$rawPath = Join-Path $directory ($name + '.csv')
$partialPath = Join-Path $directory ($name + '.partial.csv')
$serial = [System.IO.Ports.SerialPort]::new($Port, 460800)
$serial.ReadTimeout = 250
$serial.WriteTimeout = 2000
$serial.ReadBufferSize = 65536
$serial.NewLine = "`n"
$writer = $null
try {
    $file = [System.IO.File]::Open($partialPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write)
    try { $writer = [System.IO.StreamWriter]::new($file) } catch { $file.Dispose(); throw }
    Write-Host 'Close Arduino Serial Monitor. Keep the board completely STILL for this whole capture.'
    $serial.Open()
    Start-Sleep -Milliseconds 2500
    $serial.DiscardInBuffer()
    Write-Host 'Capturing about 12 seconds: warm-up, gyro bias, then independent stillness check.'
    $serial.WriteLine('CAPTURE')
    $rows = Receive-MpuCapture $serial $writer
} catch {
    Write-Host "partial_capture=$partialPath"
    throw
} finally {
    try { if ($null -ne $writer) { $writer.Dispose() } } finally { $serial.Dispose() }
}
# .NET Move refuses an existing destination; never replace a saved capture.
[System.IO.File]::Move($partialPath, $rawPath)
Write-Host "capture_rows=$rows raw_capture=$rawPath"
Push-Location (Join-Path $PSScriptRoot '..\..')
try {
    & $pythonPath -m ai.verification.calibrate_mpu6500_capture $rawPath
    $analysisExit = $LASTEXITCODE
} finally { Pop-Location }
exit $analysisExit
