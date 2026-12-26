<#
.SYNOPSIS
    Tests Network Scanner's demo mode: made-up devices, and not one packet sent.

.DESCRIPTION
    Starts the app (a release folder, or Source\src by default) with NETWORK_SCANNER_DEMO=1,
    APPDATA/LOCALAPPDATA/TEMP pointed at a throwaway folder, and a test hook that:
      - replaces every command that could reach the network or read this PC's network
        (Get-NetIPConfiguration, Get-NetNeighbor, Get-NetAdapter, netsh, Test-Connection,
        Resolve-DnsName, Start-Process) with a stand-in that only records that it was called,
      - checks the C# scanner refuses to start ([NsScan]::Blocked; Start() throws, tried with
        no addresses so even a broken guard couldn't send anything),
      - reads the list the window shows, then closes it.
    It also compares Windows' own count of ICMP echo requests sent (netstat -s) before and
    after; other programs on the PC can move that count, so a change there is a warning only.

.EXAMPLE
    powershell -NoProfile -File tools\Test-Demo.ps1 -Script "..\Builds\Network Scanner v1.04\Network-Scanner.ps1"
#>
param(
    [string]$Script = (Join-Path (Split-Path -Parent $PSScriptRoot) 'src\Network-Scanner.ps1'),
    [string]$WorkDir = (Join-Path ([IO.Path]::GetTempPath()) "ns-demo-test-$PID")
)
$ErrorActionPreference = 'Stop'

function Get-EchoSent {
    $line = netstat -s -p icmp | Select-String '^\s*Echos\s+(\d+)\s+(\d+)' | Select-Object -First 1
    if ($line) { return [int64]$line.Matches[0].Groups[2].Value }
    return -1
}

$null = New-Item -ItemType Directory -Force -Path $WorkDir, "$WorkDir\AppData", "$WorkDir\LocalAppData", "$WorkDir\Temp"
$result = Join-Path $WorkDir 'result.json'
$hook = Join-Path $WorkDir 'hook.ps1'
Set-Content -LiteralPath $hook -Encoding UTF8 -Value @"
`$script:TestCalls = New-Object System.Collections.ArrayList
foreach (`$n in 'Get-NetIPConfiguration', 'Get-NetNeighbor', 'Get-NetAdapter', 'netsh', 'Test-Connection', 'Resolve-DnsName', 'Start-Process') {
    Set-Item -Path "function:script:`$n" -Value ([scriptblock]::Create("[void]`$script:TestCalls.Add('`$n')"))
}
`$script:TestTimer = New-Object Windows.Threading.DispatcherTimer
`$script:TestTimer.Interval = [TimeSpan]::FromSeconds(4)
`$script:TestTimer.Add_Tick({
    `$script:TestTimer.Stop()
    `$refused = `$false
    try { [NsScan]::Start([string[]]@()) } catch { `$refused = `$true }
    `$r = [ordered]@{
        Demo      = `$script:Demo
        Blocked   = [NsScan]::Blocked
        Refused   = `$refused
        Calls     = @(`$script:TestCalls)
        Count     = `$script:Items.Count
        Devices   = @(`$script:Items | ForEach-Object { '{0}|{1}|{2}|{3}|{4}' -f `$_.Name, `$_.Ip, `$_.Mac, `$_.State, `$_.Tag })
        Summary   = `$script:UI.TxtSummary.Text
        Network   = `$script:UI.TxtNetwork.Text
        Status    = `$script:UI.TxtStatus.Text
    }
    `$r | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath '$result' -Encoding UTF8
    `$script:Window.Close()
})
`$script:TestTimer.Start()
"@

$before = Get-EchoSent
$psi = New-Object Diagnostics.ProcessStartInfo (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')
$psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$Script`""
$psi.UseShellExecute = $false
$psi.EnvironmentVariables['APPDATA'] = "$WorkDir\AppData"
$psi.EnvironmentVariables['LOCALAPPDATA'] = "$WorkDir\LocalAppData"
$psi.EnvironmentVariables['TEMP'] = "$WorkDir\Temp"
$psi.EnvironmentVariables['TMP'] = "$WorkDir\Temp"
$psi.EnvironmentVariables['NETWORK_SCANNER_DEMO'] = '1'
$psi.EnvironmentVariables['NETWORK_SCANNER_TEST_HOOK'] = $hook
$p = [Diagnostics.Process]::Start($psi)
if (-not $p.WaitForExit(60000)) { $p.Kill(); throw 'The app did not close within 60 s.' }
$after = Get-EchoSent

$fails = New-Object System.Collections.ArrayList
if (-not (Test-Path -LiteralPath $result)) { throw "No result: the hook didn't run (see $WorkDir\AppData\Network Scanner\Network Scanner.log)." }
$r = Get-Content -LiteralPath $result -Raw -Encoding UTF8 | ConvertFrom-Json
if (-not $r.Demo) { [void]$fails.Add('demo mode was not on') }
if (-not $r.Blocked) { [void]$fails.Add('[NsScan]::Blocked was not set') }
if (-not $r.Refused) { [void]$fails.Add('[NsScan]::Start did not refuse') }
if (@($r.Calls).Count) { [void]$fails.Add("network commands were called: $(@($r.Calls) -join ', ')") }
if ($r.Count -ne 10) { [void]$fails.Add("expected 10 made-up devices, got $($r.Count)") }
foreach ($d in $r.Devices) {
    $f = $d -split '\|'
    if ($f[1] -notlike '192.168.50.*') { [void]$fails.Add("not a demo address: $d") }
    if ($f[2] -notmatch '^[0-9A-F]{2}:00:5E:00:53:[0-9A-F]{2}$') { [void]$fails.Add("not a demo hardware address: $d") }
}
if (@($r.Devices | Where-Object { $_ -like '*|New' }).Count -ne 1) { [void]$fails.Add('expected exactly one New device') }
if ($r.Network -match [regex]::Escape($env:COMPUTERNAME) -or $r.Devices -match [regex]::Escape($env:COMPUTERNAME)) { [void]$fails.Add('the real PC name is shown') }
$settings = Join-Path $WorkDir 'AppData\Network Scanner\settings.json'
if ((Test-Path -LiteralPath $settings) -and ((Get-Content -LiteralPath $settings -Raw) -match '00:00:5E')) { [void]$fails.Add('demo devices were saved to settings.json') }

'Devices shown:'; $r.Devices | ForEach-Object { "  $_" }
"Status: $($r.Status)"
"ICMP echo requests sent by this PC (all programs): before $before, after $after"
if ($after -ne $before) { 'WARNING: the ICMP count moved; another program on this PC may have sent pings. The stand-ins above recorded no network calls from the app.' }
if ($fails.Count) { 'FAIL:'; $fails | ForEach-Object { "  $_" }; exit 1 }
'PASS: demo mode showed 10 made-up devices and reached no network command; the scanner refused to start.'
Remove-Item -LiteralPath $WorkDir -Recurse -Force -ErrorAction SilentlyContinue
