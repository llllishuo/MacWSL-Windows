# mac - 在 Windows 命令行里使用 macOS（类似 wsl.exe）
# 由 mac.cmd 调用；兼容 Windows PowerShell 5.1
param(
    [Parameter(Position = 0)][string]$Command = 'help',
    [Parameter(Position = 1, ValueFromRemainingArguments = $true)][string[]]$Rest
)

$ErrorActionPreference = 'Continue'

# ---- 配置加载：config\macwsl.json 是唯一配置源，缺失时用内置默认值 ----
$ConfigPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'config\macwsl.json'
$Cfg = $null
if (Test-Path $ConfigPath) {
    try { $Cfg = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $Cfg = $null }
}
if ($Cfg) {
    $ReimsHome  = $Cfg.reimsHome
    $Ctl        = $Cfg.ctlExe
    $Vm         = $Cfg.vmName
    $Key        = $Cfg.ssh.identityFile
    $SshHost    = $Cfg.ssh.host
    $SshPort    = [int]$Cfg.ssh.port
    $SshUser    = $Cfg.ssh.user
    $ClientList = @($Cfg.sshClients)
} else {
    $ReimsHome  = 'C:\Data\reims-go'
    $Ctl        = Join-Path $ReimsHome 'runtimes\c3f4008\bin\reims-ctl.exe'
    $Vm         = 'macos_develop'
    $Key        = Join-Path $ReimsHome 'tmp\reims_key'
    $SshHost    = '127.0.0.1'
    $SshPort    = 2222
    $SshUser    = 'reims'
    $ClientList = @('C:\Program Files\Git\usr\bin\ssh.exe')
}
$env:REIMS_CTL_CONFIG_DIR = Join-Path $ReimsHome 'config\reims-ctl'
$env:REIMS_CTL_DATA_DIR   = $ReimsHome

$SshBase = @('-i', $Key, '-o', 'StrictHostKeyChecking=no', '-o', 'BatchMode=yes', '-o', 'LogLevel=ERROR', '-p', "$SshPort", "$SshUser@$SshHost")

# 配置里 sshClients 按顺序尝，第一个存在的生效；都没有则回落到 PATH 上的 ssh。
$Ssh = 'ssh'
$Scp = 'scp'
foreach ($cand in $ClientList) {
    if ($cand -and (Test-Path $cand)) {
        $Ssh = $cand
        $scpCand = Join-Path (Split-Path -Parent $cand) 'scp.exe'
        if (Test-Path $scpCand) { $Scp = $scpCand }
        break
    }
}

# Git's MSYS ssh/scp would otherwise rewrite /-prefixed arguments into Windows
# paths, breaking `mac cp ... /Users/reims/` and `mac run /bin/date`.
$env:MSYS2_ARG_CONV_EXCL = '*'
$env:MSYS_NO_PATHCONV   = '1'

function Test-Ssh {
    $args = @('-i', $Key, '-o', 'StrictHostKeyChecking=no', '-o', 'BatchMode=yes',
              '-o', 'ConnectTimeout=5', '-o', 'LogLevel=ERROR', '-p', "$SshPort", "$SshUser@$SshHost", 'true')
    & $Ssh @args 2>&1 | Out-Null
    return ($LASTEXITCODE -eq 0)
}

function Start-Mac {
    if (Test-Ssh) {
        Write-Host 'macOS 已在运行。'
        return $true
    }
    $limit = 240          # 240 x 5s = 20 分钟
    $elapsed = 0
    $lastStart = -1000
    Write-Host -NoNewline '等待 SSH 就绪'
    for ($i = 0; $i -lt $limit; $i++) {
        if (Test-Ssh) {
            Write-Host ''
            Write-Host "macOS 就绪（约 $elapsed 秒）：ssh -p $SshPort $SshUser@$SshHost"
            return $true
        }
        if (-not (Get-Process qemu-system-x86_64 -ErrorAction SilentlyContinue)) {
            if (($elapsed - $lastStart) -ge 30) {
                if ($elapsed -gt 0) { Write-Host '' }
                Write-Host '虚拟机未在运行，正在启动...'
                & $Ctl start --headless $Vm 2>&1 | Out-Null
                $lastStart = $elapsed
                Write-Host -NoNewline '等待 SSH 就绪'
            }
        }
        Write-Host -NoNewline '.'
        Start-Sleep -Seconds 5
        $elapsed += 5
        if ($elapsed % 60 -eq 0) { Write-Host -NoNewline " ${elapsed}s" }
    }
    Write-Host ''
    Write-Host "等待超时（$elapsed 秒）。诊断："
    Write-Host "  reims-ctl 状态: "
    & $Ctl show $Vm 2>&1 | Out-Host
    Write-Host "  日志: C:\Data\reims-go\data\reims-ctl\vms\$Vm\logs\qemu.log"
    return $false
}

switch ($Command.ToLower()) {
    'up' {
        if (-not (Start-Mac)) { exit 1 }
        exit 0
    }
    'down' {
        if (Test-Ssh) {
            Write-Host '正在关闭 macOS（干净关机）...'
            & $Ssh @SshBase 'sudo shutdown -h now' 2>&1 | Out-Null
            for ($i = 0; $i -lt 90; $i++) {
                if (-not (Get-Process qemu-system-x86_64 -ErrorAction SilentlyContinue)) {
                    Write-Host '已关闭。'
                    exit 0
                }
                Start-Sleep -Seconds 2
            }
            Write-Host '客户机未按时关机，改用强制断电。'
        }
        & $Ctl stop --timeout 10 $Vm 2>&1 | Out-Host
        exit $LASTEXITCODE
    }
    'status' {
        & $Ctl show $Vm 2>&1 | Select-String -Pattern 'state|cpus|memory|graphics|network|installer'
        if (Test-Ssh) { Write-Host 'SSH     127.0.0.1:2222 已连通' } else { Write-Host 'SSH     未连通' }
        exit 0
    }
    { $_ -in 'sh', 'shell', 'ssh' } {
        if (-not (Test-Ssh)) { if (-not (Start-Mac)) { exit 1 } }
        & $Ssh @SshBase
        exit $LASTEXITCODE
    }
    'run' {
        if (-not $Rest -or $Rest.Count -eq 0) { Write-Host '用法: mac run <命令>'; exit 2 }
        if (-not (Test-Ssh)) { if (-not (Start-Mac)) { exit 1 } }
        $remote = ($Rest -join ' ')
        & $Ssh @SshBase $remote
        exit $LASTEXITCODE
    }
    'gui' {
        if (Get-Process qemu-system-x86_64 -ErrorAction SilentlyContinue) {
            Write-Host '虚拟机已在运行（可能是无窗口模式）。'
            Write-Host '要看画面：mac view      要切到窗口模式：先 mac down，再 mac gui'
            exit 0
        }
        Write-Host '正在以窗口方式启动 macOS（QEMU 窗口，无 GPU 加速）...'
        & $Ctl start $Vm 2>&1 | Out-Host
        exit $LASTEXITCODE
    }
    'view' {
        if (-not (Get-Process qemu-system-x86_64 -ErrorAction SilentlyContinue)) { if (-not (Start-Mac)) { exit 1 } }
        & $Ctl view $Vm
        exit $LASTEXITCODE
    }
    'cp' {
        if (-not $Rest -or $Rest.Count -lt 2) {
            Write-Host '用法: mac cp <源> <目标>'
            Write-Host '  Windows 到 macOS: mac cp C:\path\file /Users/reims/'
            Write-Host '  macOS 到 Windows: mac cp /Users/reims/file C:\path\'
            exit 2
        }
        if (-not (Test-Ssh)) { if (-not (Start-Mac)) { exit 1 } }
        $src = $Rest[0]; $dst = $Rest[1]
        $scpBase = @('-i', $Key, '-o', 'StrictHostKeyChecking=no', '-o', 'BatchMode=yes', '-o', 'LogLevel=ERROR', '-P', "$SshPort")
        if ($src -match '^[A-Za-z]:') {
            & $Scp @scpBase $src "$SshUser@${SshHost}:$dst"
        } else {
            & $Scp @scpBase "$SshUser@${SshHost}:$src" $dst
        }
        exit $LASTEXITCODE
    }
    default {
        Write-Host 'mac - 在 Windows 命令行里使用 macOS'
        Write-Host ''
        Write-Host '  mac up              启动虚拟机（无窗口）并等待就绪'
        Write-Host '  mac down            关闭虚拟机'
        Write-Host '  mac status          查看状态'
        Write-Host '  mac sh              进入交互式 shell'
        Write-Host '  mac run <命令>      执行一条命令，例如: mac run "swift --version"'
        Write-Host '  mac cp <源> <目标>  在 Windows 和 macOS 之间复制文件'
        Write-Host '  mac view            在终端里显示 macOS 画面'
        Write-Host '  mac gui             以窗口方式启动（需要 GUI 时用）'
        exit 1
    }
}
