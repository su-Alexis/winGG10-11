#Checks how the script starts on a PC where nobody has touched the execution policy.
#Runs a small stand-in with the same awkward file name, never WindowsGG itself.
#It changes the execution policy of the machine, so it only runs on a CI machine.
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
"Policy with nothing set: $(& $ps -NoProfile -Command Get-ExecutionPolicy)"

$dir = Join-Path $env:RUNNER_TEMP "it's (1) & more"
[void](New-Item -ItemType Directory -Path $dir -Force)
$stub = Join-Path $dir 'winGG10&11.ps1'
$mark = Join-Path $env:RUNNER_TEMP 'started.txt'
Set-Content -LiteralPath $stub -Value "Set-Content -LiteralPath '$mark' -Value (Get-ExecutionPolicy); 'stand-in ran'; exit 1"

#Runs a command line exactly as Explorer would, with $Keys typed into it. Returns what it printed.
function Invoke-Line([string]$Line, [string]$Keys) {
    if ($Line -notmatch '^\s*(?:"([^"]+)"|(\S+))\s*(.*)$') { throw "cannot read: $Line" }
    $si = New-Object Diagnostics.ProcessStartInfo ($(if ($Matches[1]) { $Matches[1] } else { $Matches[2] })), $Matches[3]
    $si.UseShellExecute = $false; $si.RedirectStandardInput = $si.RedirectStandardOutput = $si.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($si)
    $p.StandardInput.WriteLine($Keys); $p.StandardInput.Close()
    $err = $p.StandardError.ReadToEndAsync(); $out = $p.StandardOutput.ReadToEnd()
    if (-not $p.WaitForExit(60000)) { $p.Kill(); throw 'timed out' }
    ($out + $err.Result).Trim()
}

'--- right-click, Run with PowerShell'
$verbs = foreach ($root in 'Microsoft.PowerShellScript.1\Shell', 'SystemFileAssociations\.ps1\Shell') {
    Get-ChildItem "Registry::HKEY_CLASSES_ROOT\$root" -ErrorAction SilentlyContinue | ForEach-Object {
        $c = (Get-ItemProperty -LiteralPath "$($_.PSPath)\Command" -ErrorAction SilentlyContinue).'(default)'
        [pscustomobject]@{ Key = "$root\$($_.PSChildName)"; Command = $c }
    }
}
$verbs | ForEach-Object { "  $($_.Key) = $($_.Command)" }
"  double-click opens: $((Get-ItemProperty 'Registry::HKEY_CLASSES_ROOT\Microsoft.PowerShellScript.1\Shell' -ErrorAction SilentlyContinue).'(default)')"
$run = @($verbs | Where-Object { $_.Command -match 'WindowsPowerShell\\v1\.0\\powershell\.exe' })
foreach ($web in $false, $true) {
    if ($web) { Set-Content -LiteralPath $stub -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3" }
    foreach ($v in $run) { foreach ($key in '', 'Y') {
        Remove-Item -LiteralPath $mark -ErrorAction SilentlyContinue
        #Windows 10's own command breaks on an apostrophe in the path, so this one has none.
        $plain = Join-Path $env:RUNNER_TEMP 'winGG10&11.ps1'
        [IO.File]::Copy($stub, $plain, $true)
        $out = Invoke-Line $v.Command.Replace('%1', $plain) $key
        "  downloaded=$web key='$key' started=$(Test-Path -LiteralPath $mark)"
        $out -split "`r?`n" | Select-Object -First 12 | ForEach-Object { "      | $_" }
    } }
}

'--- the restart as administrator'
Remove-Item -LiteralPath $mark -ErrorAction SilentlyContinue
$out = Invoke-Line ('"{0}" -NoProfile -NoExit -ExecutionPolicy Bypass -File "{1}"' -f $ps, $stub) "'still ' + 'open'"
Check 'starts with no policy set, from a folder with & and brackets in its name' ((Test-Path -LiteralPath $mark) -and (Get-Content -LiteralPath $mark) -eq 'Bypass')
Check 'the window stays open after exit 1' ($out -match 'still open')
Check 'the policy of the PC is still not set' ((Get-ExecutionPolicy -Scope LocalMachine) -eq 'Undefined')

'--- the banner colours'
$path = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\winGG10&11.ps1')).Path
$ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$null)
$fn = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'redundantColors' }, $true)
. ([scriptblock]::Create($fn.Extent.Text))
foreach ($vt in $false, $true) {
    $script:VTOK = $vt
    $w = New-Object IO.StringWriter; $old = [Console]::Out; [Console]::SetOut($w)
    try { redundantColors } finally { [Console]::SetOut($old) }
    Check "colour codes printed only where the window understands them (VT $vt)" (($w.ToString() -match '38;5;13m') -eq $vt)
}

'--- PROTOTYPE: the same script as one double-click file'
$head = @'
<# :
@echo off
setlocal DisableDelayedExpansion
set "NoDefaultCurrentDirectoryInExePath=1"
set "SELF=%~f0"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create([IO.File]::ReadAllText($env:SELF)))"
exit /b %errorlevel%
#>
'@ -replace "`r?`n", "`r`n"
$utf8 = New-Object Text.UTF8Encoding $false
$one = Join-Path $dir 'Win & GG.cmd'
[IO.File]::WriteAllText($one, $head + "`r`n" + [IO.File]::ReadAllText($stub), $utf8)
Remove-Item -LiteralPath $mark -ErrorAction SilentlyContinue
$out = Invoke-Line ('"{0}\System32\cmd.exe" /d /s /c ""{1}""' -f $env:SystemRoot, $one) ''
"  started=$(Test-Path -LiteralPath $mark)"; $out -split "`r?`n" | Select-Object -First 8 | ForEach-Object { "      | $_" }
$full = Join-Path $env:RUNNER_TEMP 'full.cmd'
[IO.File]::WriteAllText($full, $head + "`r`n" + [IO.File]::ReadAllText($path), $utf8)
$e = $null; [void][Management.Automation.Language.Parser]::ParseFile($full, [ref]$null, [ref]$e); "  full version: $($e.Count) parse errors, $((Get-Item $full).Length) bytes"
$mp = "$env:ProgramFiles\Windows Defender\MpCmdRun.exe"
foreach ($f in $path, $full) { & $mp -Scan -ScanType 3 -File $f -DisableRemediation | Select-Object -Last 2; "  exit $LASTEXITCODE" }
if ($bad) { exit 1 }
