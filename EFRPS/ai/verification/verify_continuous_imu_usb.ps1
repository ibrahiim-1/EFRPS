$ErrorActionPreference='Stop'
$tokens=$null; $errors=$null
$path=Join-Path $PSScriptRoot 'stream_mpu6500_usb.ps1'
$ast=[System.Management.Automation.Language.Parser]::ParseFile($path,[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw 'Continuous capture syntax error.' }
# Only reader functions are loaded. Never evaluate serial/preflight/main statements.
$definitions=$ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst]},$true)
foreach ($definition in $definitions) { Invoke-Expression $definition.Extent.Text }
Add-Type -TypeDefinition @'
public class EfrpsFakeContinuous {
    public string Id = new string('a',32);
    public string Mode = "good";
    public int Stage=0, Seq=0, Pings=0, Stops=0;
    public bool Stopped=false;
    public string ReadLine() {
        if (Stage++ == 0) return "#EFRPS_MPU6500_STREAM_V1 who=0x70 frame=chip acc=g gyro=rad_s rate=200 range_g=4 range_dps=500 session=" + (Mode=="stale" ? new string('b',32) : Id);
        if (Stage==2) return "seq,t_us,chip_acc_x_g,chip_acc_y_g,chip_acc_z_g,chip_gyro_x_rad_s,chip_gyro_y_rad_s,chip_gyro_z_rad_s";
        if (Stopped) return "#STOPPED session="+Id+" samples="+(Mode=="bad_stop" ? Seq+1 : Seq);
        if (Mode=="disconnect" && Seq==20) return null;
        System.Threading.Thread.Sleep(5);
        int value=(Mode=="reset" && Seq==20) ? 0 : Seq;
        string row=value+","+(Seq*5000)+",0.000000,1.000000,0.000000,0.009000,0.026000,0.017000";
        Seq++;
        return row;
    }
    public void WriteLine(string line) {
        if (line=="PING "+Id) Pings++;
        else if (line=="STOP "+Id) { Stops++; Stopped=true; }
        else throw new System.Exception("wrong command/session");
    }
}
'@
foreach ($mode in @('good','stale','reset','bad_stop','disconnect')) {
    $fake=[EfrpsFakeContinuous]::new(); $fake.Mode=$mode
    $writer=[IO.StringWriter]::new(); $failed=$false
    try { $rows=Receive-ContinuousStream $fake $fake $writer $fake.Id 1 } catch { $failed=$true }
    if ($mode -eq 'good') {
        if ($failed -or $rows -le 0 -or $fake.Pings -lt 1 -or $fake.Stops -ne 1 -or
            -not $writer.ToString().Contains("#STOPPED session=$($fake.Id) samples=$rows")) { throw 'Continuous START ownership/PING/STOP receive path failed.' }
    } elseif (-not $failed) { throw "Bad stream accepted: $mode" }
    $writer.Dispose()
}
Write-Output 'PASS continuous script syntax and five fake duplex-session/PING/STOP/error cases; no device opened'
