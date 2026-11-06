param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^COM[1-9][0-9]*$')]
    [string]$Port,
    [Parameter(Mandatory = $true)]
    [ValidateRange(1200, 4000000)]
    [int]$Baud,
    [Parameter(Mandatory = $true)]
    [string]$OutputPath,
    [ValidateRange(3, 30)]
    [int]$Seconds = 5
)

$ErrorActionPreference = 'Stop'
$expectedHeader = 'seq,t_us,acc_x_g,acc_y_g,acc_z_g,gyro_x_rad_s,gyro_y_rad_s,gyro_z_rad_s'
$capturePath = [System.IO.Path]::GetFullPath($OutputPath)
if (Test-Path -LiteralPath $capturePath) { throw 'Capture file already exists. Choose a new path.' }

$serial = [System.IO.Ports.SerialPort]::new($Port, $Baud)
$serial.ReadTimeout = 250
$serial.NewLine = "`n"
$writer = $null
try {
    $serial.Open()
    Write-Host 'Waiting for the IMU CSV header. Keep the sensor still.'
    $wait = [System.Diagnostics.Stopwatch]::StartNew()
    $headerSeen = $false
    while ($wait.Elapsed.TotalSeconds -lt 15) {
        try {
            $line = $serial.ReadLine().TrimEnd([char]13)
        } catch [System.TimeoutException] {
            continue
        }
        if ($line -ceq $expectedHeader) {
            $headerSeen = $true
            break
        }
    }
    if (-not $headerSeen) { throw 'IMU CSV header not received. Check firmware format and baud.' }

    $output = [System.IO.File]::Open(
        $capturePath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write
    )
    try {
        $writer = [System.IO.StreamWriter]::new($output)
    } catch {
        $output.Dispose()
        throw
    }
    $writer.WriteLine($expectedHeader)
    Write-Host "Capturing for $Seconds seconds."
    $capture = [System.Diagnostics.Stopwatch]::StartNew()
    $rows = 0
    while ($capture.Elapsed.TotalSeconds -lt $Seconds) {
        try {
            $line = $serial.ReadLine().TrimEnd([char]13)
        } catch [System.TimeoutException] {
            continue
        }
        $writer.WriteLine($line)
        $rows++
    }
    Write-Host "capture_rows=$rows path=$capturePath"
} finally {
    try {
        if ($null -ne $writer) { $writer.Dispose() }
    } finally {
        $serial.Dispose()
    }
}
