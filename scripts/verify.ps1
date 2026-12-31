#requires -Version 5.1
<#
  MacWSL - 验收矩阵：把任务书要求的检查项跑一遍，逐项给 PASS / FAIL。

  用法： powershell -NoProfile -ExecutionPolicy Bypass -File scripts\verify.ps1
#>
$ErrorActionPreference = 'Continue'
$MacWSL = Split-Path -Parent $PSScriptRoot
$BinDir = Join-Path $MacWSL 'bin'
$mac = Join-Path $BinDir 'mac.cmd'
$cfg = $null
$cfgPath = Join-Path $MacWSL 'config\macwsl.json'
if (Test-Path $cfgPath) { $cfg = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json }

$tmpDir = Join-Path $env:TEMP ('macwsl-verify-' + [guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

function Run($label, $commandLine, $expectRegex) {
    $f = Join-Path $tmpDir ([guid]::NewGuid().ToString('N') + '.txt')
    $sw = [Diagnostics.Stopwatch]::StartNew()
    cmd /c "$commandLine > `"$f`" 2>&1"
    $rc = $LASTEXITCODE
    $sw.Stop()
    $out = ''
    if (Test-Path $f) { $out = [IO.File]::ReadAllText($f) }
    $pass = $true
    $why = ''
    if ($expectRegex -eq '__exit0__') {
        if ($rc -ne 0) { $pass = $false; $why = "exit=$rc" }
    } elseif ($expectRegex) {
        if ($out -notmatch $expectRegex) { $pass = $false; $why = 'output 未匹配 ' + $expectRegex }
    }
    [pscustomobject]@{
        Item   = $label
        Result = if ($pass) { 'PASS' } else { 'FAIL' }
        Exit   = $rc
        Time   = [math]::Round($sw.Elapsed.TotalSeconds, 2).ToString() + 's'
        Output = (($out.Trim()) -replace "`r?`n", ' | ')
        Note   = $why
    }
}

$rows = @()
$rows += Run 'mac run sw_vers'      "`"$mac`" run sw_vers"                 'ProductVersion'
$rows += Run 'mac run uname -a'     "`"$mac`" run uname -a"                'Darwin'
$rows += Run 'mac --help'           "`"$mac`""                            'mac sh'
$rows += Run 'mac status'           "`"$mac`" status"                     'state'
$rows += Run 'mac sh（管道会话）'   "(echo echo SHELL-OK & echo exit) | `"$mac`" sh"  'SHELL-OK'
$rows += Run 'mac cp（上行）'       "`"$mac`" cp `"$env:WINDIR\win.ini`" /Users/reims/.macwsl-probe.ini"  '__exit0__'
$rows += Run 'git / clang / port'   "`"$mac`" run `"git --version; clang --version | head -1; port version`"" 'clang'

if ($cfg) {
    $sshExe = $null
    foreach ($c in @($cfg.sshClients)) { if ($c -and (Test-Path $c)) { $sshExe = $c; break } }
    if ($sshExe) {
        $rows += Run ('ssh ' + $cfg.ssh.hostAlias)  "`"$sshExe`" $($cfg.ssh.hostAlias) sw_vers"  'ProductVersion'
    }
}

Write-Host ""
$rows | Format-Table -AutoSize -Wrap Item,Result,Exit,Time,Output | Out-String -Width 200 | Write-Host

$pass = @($rows | Where-Object { $_.Result -eq 'PASS' }).Count
$fail = @($rows | Where-Object { $_.Result -eq 'FAIL' }).Count
Write-Host ("合计 " + $rows.Count + " 项：PASS " + $pass + " / FAIL " + $fail) -ForegroundColor $(if ($fail -eq 0) { 'Green' } else { 'Red' })

# 系统集成项（只看存在性）
Write-Host ""
Write-Host "系统集成："
$wt = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
$wtOk = $false
if (Test-Path $wt) { $wtOk = ((Get-Content $wt -Raw -Encoding UTF8) -match '"name":\s*"macOS"') }
Write-Host ("  Windows Terminal macOS 配置档 : " + $(if ($wtOk) { 'PASS' } else { 'FAIL' }))
$sshCfg = Join-Path $env:USERPROFILE '.ssh\config'
$sshOk = (Test-Path $sshCfg) -and ((Get-Content $sshCfg -Raw -Encoding UTF8) -match 'MacWSL')
Write-Host ("  ~\.ssh\config Host 别名       : " + $(if ($sshOk) { 'PASS' } else { 'FAIL' }))
$pathOk = ([Environment]::GetEnvironmentVariable('Path','User') -split ';') -contains $BinDir
Write-Host ("  用户 PATH 含 $BinDir : " + $(if ($pathOk) { 'PASS' } else { 'FAIL' }))
if ($cfg) {
    $t = Get-ScheduledTask -TaskName $cfg.startup.warmTaskName -ErrorAction SilentlyContinue
    Write-Host ("  登录自启任务 " + $cfg.startup.warmTaskName + " : " + $(if ($t) { 'PASS（状态 ' + $t.State + '）' } else { 'FAIL' }))
}
Write-Host ""
Write-Host ("临时输出目录：" + $tmpDir)
