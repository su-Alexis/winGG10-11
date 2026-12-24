#Checks how the script starts on a PC where nobody has touched the execution policy.
#Uses the real launcher and the script's own restart, with a small stand-in for the script.
#WindowsGG itself is never run. This changes the machine's execution policy, so it is CI only.
if (-not $env:CI) { throw 'CI only: this test resets the execution policy of the machine.' }
$ErrorActionPreference = 'Stop'
$bad = 0
function Check($what, $ok) { "{0}  {1}" -f $(if ($ok) { 'PASS' } else { $script:bad++; 'FAIL' }), $what }

$os = Get-CimInstance Win32_OperatingSystem
"$($os.Caption) $($os.Version), Windows PowerShell $($PSVersionTable.PSVersion)"

#A fresh install has no policy set in any scope.
foreach ($s in 'CurrentUser', 'LocalMachine') { try { Set-ExecutionPolicy Undefined -Scope $s -Force } catch { "  $s : $($_.Exception.Message)" } }
Remove-Item Env:PSExecutionPolicyPreference -ErrorAction SilentlyContinue
$ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
Check 'a fresh policy refuses scripts' ((& $ps -NoProfile -Command Get-ExecutionPolicy) -eq 'Restricted')

$path = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\winGG10&11.ps1')).Path
$ast  = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
function Get-Fn($name) {
    $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }.GetNewClosure(), $true).Extent.Text
}

$dir  = Join-Path $env:RUNNER_TEMP "it's (1) & 100% more!"
[void](New-Item -ItemType Directory -Path $dir -Force)
$cmd  = Join-Path $dir 'Start-WindowsGG.cmd'
$ps1  = Join-Path $dir 'winGG10&11.ps1'
$mark = Join-Path $env:RUNNER_TEMP 'started.txt'
Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\Start-WindowsGG.cmd') -Destination $cmd

function Set-Stub([string]$Body, [string]$File = $ps1) {
    Get-ChildItem -LiteralPath $dir -Filter *.ps1 | Remove-Item
    Remove-Item -LiteralPath $mark -ErrorAction SilentlyContinue
    if (-not $Body) { return }
    [IO.File]::WriteAllText($File, $Body)
    foreach ($f in $cmd, $File) { Set-Content -LiteralPath $f -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3" }
}

#Starts a program with one line typed into it and returns what it printed. The default is a
#double-click on the launcher.
function Invoke-Line([string]$Exe = "$env:SystemRoot\System32\cmd.exe", [string]$Arguments = ('/d /s /c ""{0}""' -f $cmd), [string]$Typed = '') {
    $si = New-Object Diagnostics.ProcessStartInfo $Exe, $Arguments
    $si.UseShellExecute = $false; $si.RedirectStandardInput = $si.RedirectStandardOutput = $si.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($si)
    $p.StandardInput.WriteLine($Typed); $p.StandardInput.Close()
    $err = $p.StandardError.ReadToEndAsync(); $out = $p.StandardOutput.ReadToEnd()
    if (-not $p.WaitForExit(60000)) { $p.Kill(); throw 'timed out' }
    "$out$($err.Result)[exit $($p.ExitCode)]"
}
$body = "Set-Content -LiteralPath '$mark' -Value (Get-ExecutionPolicy), `$PSVersionTable.PSVersion.Major, `$PSCommandPath; "

'--- the launcher, with files marked as downloaded'
foreach ($name in 'winGG10&11.ps1', 'winGG10-11.ps1') {
    $file = Join-Path $dir $name
    Set-Stub ($body + 'exit 0') $file
    $out = Invoke-Line
    $got = @(if (Test-Path -LiteralPath $mark) { Get-Content -LiteralPath $mark })
    Check "starts $name with no policy set, in Windows PowerShell 5" ($got[0] -eq 'Bypass' -and $got[1] -eq '5' -and $got[2] -eq $file)
    Check 'a good run closes without waiting for a key' ($out -eq '[exit 0]')
}
Set-Stub "'reason'; exit 1"
$out = Invoke-Line
Check 'a run that stops early keeps the window open' ($out -match '(?s)^reason\s+\S.*\[exit 1\]$')
Set-Stub 'function Broken {'
$out = Invoke-Line
Check 'a script Windows cannot load keeps the window open' ($out -match 'Missing closing' -and $out -match 'Press any key' -and $out -match '\[exit 1\]$')
Set-Stub ''
$out = Invoke-Line
Check 'without the script beside it, it says so and waits' ($out -match 'not next to this file' -and $out -match 'Extract All' -and $out -match 'winGG10&11\.ps1' -and $out -match 'Press any key' -and $out -match '\[exit 1\]$')
"$out" -split "`r?`n" | ForEach-Object { "      | $_" }
Check 'the policy of the PC is still not set' ((Get-ExecutionPolicy -Scope LocalMachine) -eq 'Undefined')

'--- the restart as administrator'
$script:WinPSExe = $ps
$script:call = $null
function Start-Process($FilePath, $ArgumentList, $Verb, $ErrorAction) { $script:call = [pscustomobject]@{ Exe = $FilePath; Arguments = $ArgumentList; Verb = $Verb } }
#Run from a file at the awkward path, so that $PSCommandPath is that path.
Set-Stub ((Get-Fn 'Start-Elevated') + "`nStart-Elevated")
Unblock-File -LiteralPath $ps1
Set-ExecutionPolicy Bypass -Scope Process -Force
. $ps1
Remove-Item Function:\Start-Process
Check 'asks for administrator rights' ($call.Verb -eq 'RunAs')
Set-Stub ($body + 'exit 1')
Remove-Item Env:PSExecutionPolicyPreference -ErrorAction SilentlyContinue
$out = Invoke-Line $call.Exe $call.Arguments "'still ' + 'open'"
Check 'its command line starts the same file with no policy set' ((Test-Path -LiteralPath $mark) -and @(Get-Content -LiteralPath $mark)[0] -eq 'Bypass' -and @(Get-Content -LiteralPath $mark)[2] -eq $ps1)
Check 'that window stays open after a failure' ($out -match 'still open')

'--- the banner colours'
. ([scriptblock]::Create((Get-Fn 'redundantColors')))
foreach ($vt in $false, $true) {
    $script:VTOK = $vt
    $w = New-Object IO.StringWriter; $old = [Console]::Out; [Console]::SetOut($w)
    try { redundantColors } finally { [Console]::SetOut($old) }
    Check "colour codes are printed only where the window understands them (VT $vt)" (($w.ToString() -match '38;5;13m') -eq $vt)
}

'--- Defender (reports only: a CI machine is not a home PC)'
try { Set-MpPreference -DisableRealtimeMonitoring $false; Start-Sleep 3 } catch { "  $($_.Exception.Message)" }
try { $st = Get-MpComputerStatus; "  real-time protection: $($st.RealTimeProtectionEnabled), definitions $($st.AntivirusSignatureVersion)" } catch { "  $($_.Exception.Message)" }
foreach ($f in $path, $cmd) { & "$env:ProgramFiles\Windows Defender\MpCmdRun.exe" -Scan -ScanType 3 -File $f -DisableRemediation | Select-Object -Last 1 }
#The whole script with 'return' in front: Windows gets to scan all of it, and none of it runs.
$out = Invoke-Line $ps ('-NoProfile -ExecutionPolicy Bypass -Command ". ([scriptblock]::Create(''return;'' + [IO.File]::ReadAllText(''{0}''))); ''loaded''"' -f $path)
"  loading the whole script: $out"
if ($bad) { exit 1 }
