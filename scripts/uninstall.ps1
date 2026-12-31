#requires -Version 5.1
<#
  MacWSL - 撤销本工具包写入的系统集成。
  不会删除虚拟机、虚拟机磁盘或 C:\Data\reims-go 里的任何东西。

  用法： powershell -NoProfile -ExecutionPolicy Bypass -File scripts\uninstall.ps1
#>
$ErrorActionPreference = 'Continue'
$MacWSL = Split-Path -Parent $PSScriptRoot
$ConfigPath = Join-Path $MacWSL 'config\macwsl.json'
$BinDir = Join-Path $MacWSL 'bin'
function Step($n,$m){ Write-Host ""; Write-Host "[$n] $m" -ForegroundColor Cyan }
function Ok($m){ Write-Host "    OK   $m" -ForegroundColor Green }
function Warn($m){ Write-Host "    WARN $m" -ForegroundColor Yellow }

$cfg = $null
if (Test-Path $ConfigPath) { $cfg = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json }

Write-Host "MacWSL uninstall"

# 1. 用户 PATH
Step 1 '从用户 PATH 移除'
$old = [Environment]::GetEnvironmentVariable('Path','User')
if ($old) {
    $parts = @($old -split ';' | Where-Object { $_ -ne '' -and $_ -ne $BinDir })
    [Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), 'User')
    Ok '已移除（原值仍在 config\backup-path.txt）'
} else { Warn '用户 PATH 为空，跳过' }

# 2. Windows Terminal
Step 2 '还原 Windows Terminal 配置'
$wtSettings = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
$bak = Join-Path (Split-Path -Parent $wtSettings) 'settings.json.bak-macwsl'
if ((Test-Path $bak) -and (Test-Path $wtSettings)) {
    Copy-Item $bak $wtSettings -Force
    Ok '已用 settings.json.bak-macwsl 覆盖回去'
} else { Warn '没有备份，跳过（可手工删掉名为 macOS 的配置档）' }

# 3. ssh 别名
Step 3 '移除 ~\.ssh\config 的 MacWSL 段'
$sshCfg = Join-Path $env:USERPROFILE '.ssh\config'
if (Test-Path $sshCfg) {
    $cur = Get-Content $sshCfg -Raw -Encoding UTF8
    if ($null -eq $cur) { $cur = '' }   # 空文件时 Get-Content -Raw 返回 $null
    $begin = '# >>> MacWSL >>>'; $end = '# <<< MacWSL <<<'
    if ($cur -match [regex]::Escape($begin)) {
        $pattern = '(?s)\s*' + [regex]::Escape($begin) + '.*?' + [regex]::Escape($end)
        $new = [regex]::Replace($cur, $pattern, '')
        [IO.File]::WriteAllText($sshCfg, $new.Trim(), (New-Object System.Text.UTF8Encoding($false)))
        Ok '已移除（文件里其它 Host 段保留）'
    } else { Warn '没找到 MacWSL 段，跳过' }
} else { Warn '~\.ssh\config 不存在，跳过' }

# 4. 计划任务
Step 4 '登录自启计划任务'
if ($cfg -and $cfg.startup.warmTaskName) {
    $t = Get-ScheduledTask -TaskName $cfg.startup.warmTaskName -ErrorAction SilentlyContinue
    if ($t) {
        if (($t.Actions | ForEach-Object { $_.Arguments }) -join ' ' -match 'MacWSL') {
            Unregister-ScheduledTask -TaskName $cfg.startup.warmTaskName -Confirm:$false
            Ok ('已注销 ' + $cfg.startup.warmTaskName)
        } else { Warn '该任务不是本工具包登记的，保持不动' }
    } else { Warn '任务不存在，跳过' }
}

# 5. 私钥 ACL
Step 5 'SSH 私钥权限'
$aclBak = Join-Path $MacWSL 'config\reims_key.acl.bak'
if ((Test-Path $aclBak) -and $cfg) {
    Warn ('私钥 ACL 未自动还原。需要还原时按 ' + $aclBak + ' 里的记录手工 icacls；')
    Warn '注意：还原成过宽权限会让 mac 命令直接卡死。'
} else { Ok '无需处理' }

Write-Host ""
Write-Host "uninstall 完成。虚拟机与 C:\Data\reims-go 未改动。" -ForegroundColor Cyan
