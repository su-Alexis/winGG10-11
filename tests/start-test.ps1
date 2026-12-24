#Checks how the script starts on a PC where nobody has touched the execution policy.
#Uses the script's own first lines and its own restart, with a small stand-in after them.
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

$path = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\winGG10-11.cmd')).Path
$text = [IO.File]::ReadAllText($path)
$head = $text.Substring(0, $text.IndexOf("#>`r`n") + 4)
$ast  = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
function Get-Fn($name) {
    $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }.GetNewClosure(), $true).Extent.Text
}

$dir  = Join-Path $env:RUNNER_TEMP "it's (1) & 100% more!"
[void](New-Item -ItemType Directory -Path $dir -Force)
$cmd  = Join-Path $dir 'winGG10-11.cmd'
$mark = Join-Path $env:RUNNER_TEMP 'started.txt'
$utf8 = New-Object Text.UTF8Encoding $false

#Puts the stand-in after the real first lines, starts the file, returns what it printed.
function Invoke-Stub([string]$Body, [string]$Exe = "$env:SystemRoot\System32\cmd.exe", [string]$Arguments = ('/d /s /c ""{0}""' -f $cmd)) {
    [IO.File]::WriteAllText($cmd, $head + $Body, $utf8)
    Set-Content -LiteralPath $cmd -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3"
    Remove-Item -LiteralPath $mark -ErrorAction SilentlyContinue
    $si = New-Object Diagnostics.ProcessStartInfo $Exe, $Arguments
    $si.UseShellExecute = $false; $si.RedirectStandardInput = $si.RedirectStandardOutput = $si.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($si)
    $p.StandardInput.WriteLine(''); $p.StandardInput.Close()
    $err = $p.StandardError.ReadToEndAsync(); $out = $p.StandardOutput.ReadToEnd()
    if (-not $p.WaitForExit(60000)) { $p.Kill(); throw 'timed out' }
    "$out$($err.Result)[exit $($p.ExitCode)]"
}

'--- double-click, as a downloaded file'
#$plain and $script:plain are the same variable in a normal script, and WindowsGG relies on it.
$out = Invoke-Stub "`$plain = 'same'; function Get-Plain { `$script:plain }; Set-Content -LiteralPath '$mark' -Value (Get-ExecutionPolicy), `$PSVersionTable.PSVersion.Major, (Get-Plain), `$env:WINGG_SELF; exit 0"
$got = @(if (Test-Path -LiteralPath $mark) { Get-Content -LiteralPath $mark })
"  printed: $out"
Check 'starts with no policy set, in Windows PowerShell 5' ($got[0] -eq 'Bypass' -and $got[1] -eq '5')
Check 'script-wide variables work as they do in a .ps1' ($got[2] -eq 'same')
Check 'knows its own path, with & ( ) % and ! in the folder name' ($got[3] -eq $cmd)
Check 'a good run closes without waiting for a key' ($out -eq '[exit 0]')
$out = Invoke-Stub "'reason'; exit 1"
Check 'a run that stops early keeps the window open' ($out -match '(?s)^reason\s+\S.*\[exit 1\]$')
"  printed: $out"
$out = Invoke-Stub "function Broken {"
Check 'a script Windows cannot load keeps the window open' ($out -match 'Missing closing' -and $out -match 'Press any key' -and $out -match '\[exit 1\]$')
"  printed: $out"
Check 'the policy of the PC is still not set' ((Get-ExecutionPolicy -Scope LocalMachine) -eq 'Undefined')

'--- the restart as administrator'
$script:CmdExe = "$env:SystemRoot\System32\cmd.exe"; $script:WinPSExe = $ps
$script:call = $null
function Start-Process($FilePath, $ArgumentList, $Verb, $ErrorAction) { $script:call = [pscustomobject]@{ Exe = $FilePath; Arguments = $ArgumentList; Verb = $Verb } }
$env:WINGG_SELF = $cmd
#As text, so that $PSCommandPath is empty, as it is in the .cmd.
. ([scriptblock]::Create((Get-Fn 'Start-Elevated') + "`nStart-Elevated"))
Remove-Item Function:\Start-Process
Check 'asks for administrator rights' ($call.Verb -eq 'RunAs')
$out = Invoke-Stub "Set-Content -LiteralPath '$mark' -Value `$env:WINGG_SELF; exit 0" $call.Exe $call.Arguments
Check 'its command line starts the same file' ((Test-Path -LiteralPath $mark) -and (Get-Content -LiteralPath $mark) -eq $cmd)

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
& "$env:ProgramFiles\Windows Defender\MpCmdRun.exe" -Scan -ScanType 3 -File $path -DisableRemediation | Select-Object -Last 1
#The whole script with 'return' in front: Windows gets to scan all of it, and none of it runs.
$out = Invoke-Stub "" $ps ('-NoProfile -ExecutionPolicy Bypass -Command ". ([scriptblock]::Create(''return;'' + [IO.File]::ReadAllText(''{0}''))); ''loaded''"' -f $path)
"  loading the whole script: $out"
if ($bad) { exit 1 }
