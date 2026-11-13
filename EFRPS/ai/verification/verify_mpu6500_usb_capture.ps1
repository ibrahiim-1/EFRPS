$ErrorActionPreference = 'Stop'
$scriptPath = Join-Path $PSScriptRoot 'capture_mpu6500_usb.ps1'
$tokens = $null
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'Capture script syntax errors.' }
# Exercise the actual parameter declarations and mode-normalization statements.
# Deliberately exclude all filesystem, Python, serial construction/open and capture code.
$attributes = ($ast.ParamBlock.Attributes | ForEach-Object { $_.Extent.Text }) -join "`n"
$modeStatements = ($ast.EndBlock.Statements | Where-Object {
    $_.Extent.Text -match '^\$mode\s*=|ToLowerInvariant'
} | ForEach-Object { $_.Extent.Text }) -join "`n"
$probe = [scriptblock]::Create($attributes + "`n" + $ast.ParamBlock.Extent.Text + "`n" + $modeStatements + @'

[pscustomobject]@{ Mode = $mode; Pose = $Pose; Turn = $Turn }
'@)
foreach ($case in @(
    @{ Mode='Pose'; Pose='z-up'; Turn='' },
    @{ Mode='Turn'; Pose=''; Turn='z-positive' },
    @{ Mode='Calibration'; Pose=''; Turn='' },
    @{ Mode='Pose'; Pose='Z-UP'; Turn='' },
    @{ Mode='Turn'; Pose=''; Turn='Z-POSITIVE' }
)) {
    $arguments = @{ Port='COM13'; Python='not-opened.exe' }
    if ($case.Mode -eq 'Pose') { $arguments.Pose=$case.Pose; $arguments.CalibrationFile='not-read.json' }
    if ($case.Mode -eq 'Turn') { $arguments.Turn=$case.Turn; $arguments.CalibrationFile='not-read.json' }
    $result = & $probe @arguments
    if ($result.Mode -cne $case.Mode -or "$($result.Pose)" -cne $case.Pose.ToLowerInvariant() -or
        "$($result.Turn)" -cne $case.Turn.ToLowerInvariant()) { throw 'Mode binding/normalization mismatch.' }
}
# Evaluate only the two reviewed reader functions, never the serial/open/main block.
$definitions = $ast.FindAll({param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst]}, $true)
foreach ($definition in $definitions) { Invoke-Expression $definition.Extent.Text }
$meta = '#EFRPS_MPU6500_USB_V1 who=0x70 frame=chip acc=g gyro=rad_s rate=200 range_g=4 range_dps=500'
$header = 'seq,t_us,chip_acc_x_g,chip_acc_y_g,chip_acc_z_g,chip_gyro_x_rad_s,chip_gyro_y_rad_s,chip_gyro_z_rad_s'

foreach ($scenario in @('success', 'turn_cues', 'reset_sequence', 'board_error', 'missing_done', 'wrong_header')) {
    $lines = [System.Collections.Generic.Queue[string]]::new()
    $lines.Enqueue($meta)
    if ($scenario -eq 'wrong_header') { $lines.Enqueue('wrong') } else { $lines.Enqueue($header) }
    for ($i = 0; $i -lt 2400; $i++) {
        $seq = $i
        if ($scenario -eq 'reset_sequence' -and $i -eq 30) { $seq = 0 }
        $lines.Enqueue("$seq,$($i * 5000),0.000000,0.000000,1.000000,0.010000,0.020000,0.030000")
    }
    if ($scenario -eq 'missing_done') { $lines.Enqueue('#WRONG') }
    else { $lines.Enqueue('#DONE samples=2400') }
    if ($scenario -eq 'board_error') { $lines.Clear(); $lines.Enqueue('#ERROR sample_read') }
    $connection = [pscustomobject]@{ Lines = $lines }
    $connection | Add-Member -MemberType ScriptMethod -Name ReadLine -Value {
        if ($this.Lines.Count -eq 0) { throw 'Fake input exhausted.' }
        return $this.Lines.Dequeue()
    }
    $writer = [System.IO.StringWriter]::new()
    $failed = $false
    try {
        if ($scenario -eq 'turn_cues') {
            $withCues = @(Receive-MpuCapture $connection $writer 'z-positive' 6>&1)
            $rows = $withCues[-1]
            if ($withCues.Count -ne 4 -or "$($withCues[0])" -notlike 'HOLD STILL*' -or
                "$($withCues[1])" -notlike 'TURN NOW*' -or "$($withCues[2])" -notlike 'STOP*') { throw 'Turn cues missing/out of order.' }
        } else { $rows = Receive-MpuCapture $connection $writer }
    } catch { $failed = $true }
    if ($scenario -in @('success', 'turn_cues')) {
        if ($failed -or $rows -ne 2400 -or -not $writer.ToString().StartsWith($meta)) { throw 'Valid capture failed.' }
    } elseif (-not $failed) { throw "Invalid capture accepted: $scenario" }
    $writer.Dispose()
}
# Actual buffered .NET reader, but a memory stream instead of any serial port.
foreach ($count in @(2400, 1710)) {
    $text = [System.Text.StringBuilder]::new()
    [void]$text.AppendLine($meta)
    [void]$text.AppendLine($header)
    for ($i = 0; $i -lt $count; $i++) {
        [void]$text.AppendLine("$i,$($i * 5000),0.000000,0.000000,1.000000,0.010000,0.020000,0.030000")
    }
    if ($count -eq 2400) { [void]$text.AppendLine('#DONE samples=2400') }
    $memory = [System.IO.MemoryStream]::new([System.Text.Encoding]::ASCII.GetBytes($text.ToString()))
    $reader = [System.IO.StreamReader]::new($memory, [System.Text.Encoding]::ASCII, $false, 4096, $true)
    $writer = [System.IO.StringWriter]::new()
    $caught = ''
    try { $rows = Receive-MpuCapture $reader $writer } catch { $caught = $_.Exception.Message }
    if ($count -eq 2400 -and ($caught -or $rows -ne 2400)) { throw 'Buffered complete capture failed.' }
    if ($count -eq 1710 -and $caught -notlike '*received 1710/2400 complete samples*Serial stream ended*') { throw 'Truncated capture/progress not diagnosed.' }
    $writer.Dispose(); $reader.Dispose(); $memory.Dispose()
}
$expired = [pscustomobject]@{ Elapsed = [pscustomobject]@{ TotalSeconds = 46 } }
$caught = ''
try { Read-MpuLine $null $expired } catch { $caught = $_.Exception.Message }
if ($caught -notlike '*overall deadline*') { throw 'Overall deadline not enforced.' }
Add-Type -TypeDefinition @'
public class EfrpsIdleReader {
    public string ReadLine() {
        System.Threading.Thread.Sleep(20);
        throw new System.TimeoutException("fake idle serial");
    }
}
'@
$timeoutConnection = [EfrpsIdleReader]::new()
$caught = ''
try { Read-MpuLine $timeoutConnection ([System.Diagnostics.Stopwatch]::StartNew()) } catch { $caught = $_.Exception.Message }
if ($caught -notlike '*Serial idle for 3 seconds*') { throw "Idle timeout not enforced: $caught" }
Write-Output 'PASS five mode-binding, six fake protocol/cue, two buffered stream and two timeout cases; no device opened'
