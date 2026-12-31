#requires -Version 5.1
<#
  MacWSL - 在新机器上创建 macOS 虚拟机（给「什么都没有」的空白环境用）

  这个脚本只做一件事：把 config\macwsl.json 里的镜像设置，翻译成一条正确的
  reims-ctl create 命令，先做前置检查，默认只打印不执行；确认无误再加 -Execute。

  用法：
    # 看一眼会执行什么（默认，安全）
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\bootstrap-vm.ps1

    # 真的创建（会下载镜像 / 互式装 macOS）
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\bootstrap-vm.ps1 -Execute

    # 换一种镜像来源
    ... -Mode download                        # 从 Apple 拉恢复镜像（约 1 GB）
    ... -Mode offline                         # 从 Apple 拉离线完整安装包（13-20 GB）
    ... -Mode installer -Path D:\img\BaseSystem.dmg
    ... -Mode disk -Path D:\vms\old\disk.qcow2   # 已有装好 macOS 的磁盘

  可加 -Verify 对本地镜像做 SHA256 校验（20 GB 约 40 秒）。
#>
param(
    [ValidateSet('download', 'offline', 'installer', 'disk')][string]$Mode,
    [string]$Name,
    [string]$MacosVersion,
    [string]$Path,
    [int]$Cpus = 0,
    [string]$Memory = '',
    [string]$DiskSize = '',
    [int]$SshPort = 0,
    [string]$Graphics = '',
    [switch]$Verify,
    [switch]$NoStart,
    [switch]$Execute
)

$ErrorActionPreference = 'Stop'
$MacWSL = Split-Path -Parent $PSScriptRoot
$cfgPath = Join-Path $MacWSL 'config\macwsl.json'
function Head($m) { Write-Host ""; Write-Host "== $m" -ForegroundColor Cyan }
function Ok($m)   { Write-Host "   OK   $m" -ForegroundColor Green }
function Warn($m) { Write-Host "   WARN $m" -ForegroundColor Yellow }
function Stop-Here($m) { Write-Host "   FAIL $m" -ForegroundColor Red; Write-Host ""; Write-Host "已停止，未做任何修改。" -ForegroundColor Red; exit 1 }

if (-not (Test-Path $cfgPath)) { Stop-Here "找不到 $cfgPath" }
$cfg = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json

# ---- 参数与配置合并 ----
if (-not $Mode)          { $Mode = if ($cfg.image) { $cfg.image.mode } else { 'download' } }
if (-not $Name)          { $Name = $cfg.vmName }
if (-not $MacosVersion)  { $MacosVersion = if ($cfg.image) { $cfg.image.macosVersion } else { 'latest' } }
if (-not $Path)          { $Path = if ($cfg.image) { $cfg.image.path } else { '' } }
if ($Cpus -le 0)         { $Cpus = if ($cfg.create) { [int]$cfg.create.cpus } else { 6 } }
if (-not $Memory)        { $Memory = if ($cfg.create) { $cfg.create.memory } else { '4G' } }
if (-not $DiskSize)      { $DiskSize = if ($cfg.create) { $cfg.create.diskSize } else { '128G' } }
if ($SshPort -le 0)      { $SshPort = if ($cfg.create) { [int]$cfg.create.sshPort } else { 2222 } }
if (-not $Graphics)      { $Graphics = if ($cfg.create) { $cfg.create.graphics } else { 'vmware-svga' } }

$ctl = $cfg.ctlExe
if (-not (Test-Path $ctl)) {
    # 新机器上还没装运行时，ctlExe 指向的路径可能不存在：给出安装入口
    Stop-Here @"
reims-ctl.exe 不存在：$ctl

  空白机器请先装 VMM 栈（任选一条，两条都是官方渠道）：
    A) 官方脚本（自动装 MSYS2/Git、开启 Windows Hypervisor Platform、构建 QEMU）
       powershell -ExecutionPolicy Bypass -File scripts\install.ps1 -Yes
       （脚本在 https://github.com/reims-go/reims-vgpu 的 scripts\ 下）
    B) 预编译运行时（92 MB，带 SHA256SUMS.txt）
       https://github.com/reims-go/reims-vgpu/releases  → reims-runtime-win-x64-<commit>.tar.zst
       解压到 <数据目录>\runtimes\<commit>，再把 config\macwsl.json 的 ctlExe 指过去

  详见 docs-空白机器安装指南.md
"@
}

Head "1. 前置检查"
Ok ("reims-ctl: " + $ctl)
$env:REIMS_CTL_CONFIG_DIR = if ($cfg.reimsHome) { Join-Path $cfg.reimsHome 'config\reims-ctl' } else { '' }
$env:REIMS_CTL_DATA_DIR   = $cfg.reimsHome

$doctor = & $ctl doctor 2>&1 | Out-String
$hyperOk = $doctor -match 'hypervisor platform:\s*on'
$vulkanOk = $doctor -match 'vulkan:.*(integrated|discrete|igvk|json)'
if ($hyperOk) { Ok 'hypervisor platform: on（WHPX 可用）' }
else {
    Warn 'hypervisor platform 未开启 —— 虚拟机起不来'
    Stop-Here @"
在管理员 PowerShell 里执行下面两条，然后重启 Windows：

  dism /online /enable-feature /featurename:HypervisorPlatform /all /norestart
  dism /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart

重启后 reims-ctl doctor 应显示 "hypervisor platform: on"。
"@
}
if ($vulkanOk) { Ok 'Vulkan 驱动可用（reims-vgpu 图形需要）' }
else { Warn '未探测到 Vulkan；使用 -Graphics vmware-svga 仍可运行（无 GPU 加速）' }

$drive = (Split-Path -Qualifier $cfg.reimsHome) + '\'
$free = [math]::Round((Get-PSDrive ($drive.Substring(0,1))).Free / 1GB, 1)
Ok ("数据目录所在盘 $drive 可用 $free GB")
if ($free -lt 40) { Stop-Here "可用空间不足 40 GB（当前 $free GB）：先清理磁盘再装" }
$diskGB = 0
if ($DiskSize -match '^(\d+)([GT])$') { $diskGB = if ($Matches[2] -eq 'T') { [int]$Matches[1] * 1024 } else { [int]$Matches[1] } }
if ($diskGB -gt 0 -and $free -lt $diskGB) {
    Warn "可用 $free GB 小于磁盘 $DiskSize；qcow2 是稀疏的，通常仍可创建，但装完会接近上限"
}

Head "2. 镜像来源（mode=$Mode）"
$createArgs = @('create', $Name, '--cpus', "$Cpus", '--memory', $Memory, '--disk-size', $DiskSize, '--graphics', $Graphics, '--ssh-port', "$SshPort")
if (-not $NoStart) { $createArgs += '--start' }

switch ($Mode) {
    'download' {
        $createArgs += @('--macos', $MacosVersion)
        Ok "让 reims-ctl 从 Apple 下载恢复镜像（约 1 GB），安装时再拉最新系统"
    }
    'offline' {
        $createArgs += @('--macos', $MacosVersion, '--offline', '--network', 'false')
        Ok "从 Apple 下载离线完整安装包（13–20 GB），装完不联网，避免安装期间拉更新"
    }
    'installer' {
        if (-not $Path) { Stop-Here '-Mode installer 需要 -Path <DMG 或 BaseSystem.img>' }
        if (-not (Test-Path $Path)) { Stop-Here "安装镜像不存在：$Path" }
        $createArgs += @('--installer', $Path)
        Ok ("使用本地安装镜像：" + $Path)
    }
    'disk' {
        if (-not $Path) { Stop-Here '-Mode disk 需要 -Path <已装好 macOS 的 qcow2/raw>' }
        if (-not (Test-Path $Path)) { Stop-Here "磁盘不存在：$Path" }
        $createArgs += @('--disk', $Path)
        Ok ("使用已装好 macOS 的磁盘：" + $Path)
        Warn '磁盘会被复制到新虚拟机目录（--disk-mode copy）；磁盘大时占用会翻倍'
    }
}

if ($Verify -and $Mode -in @('installer', 'disk', 'offline')) {
    if (-not $Path -or -not (Test-Path $Path)) { Warn '没有本地文件可校验，跳过' }
    else {
        $img = Get-Item $Path
        Head "3. SHA256 校验"
        Write-Output ("   计算中（{0:N1} GB）..." -f ($img.Length / 1GB))
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $h = (Get-FileHash $img.FullName -Algorithm SHA256).Hash.ToLower()
        $sw.Stop()
        $expect = $null
        $side = $img.FullName + '.sha256'
        if (Test-Path $side) { $expect = ((Get-Content $side -Raw) -split '\s+')[0].ToLower() }
        elseif ($cfg.image -and $cfg.image.sha256 -and $cfg.image.path -eq $img.FullName) { $expect = $cfg.image.sha256.ToLower() }
        Write-Output ("   实际 SHA256 : $h   (" + [math]::Round($sw.Elapsed.TotalSeconds,1) + " s)")
        if ($expect) {
            Write-Output ("   期望 SHA256 : $expect")
            if ($h -eq $expect) { Ok '校验通过' }
            else {
                Write-Output ("   生成校验文件：$side")
                Stop-Here 'SHA256 不匹配：镜像可能损坏或被替换，已停止，未做任何修改'
            }
        } else {
            Warn "没有可对照的期望值；已算出 $h，建议写入 $side 或 config\macwsl.json 的 image.sha256"
        }
    }
}

Head "4. 将要执行的命令"
$cmdLine = '"' + $ctl + '" ' + ($createArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
Write-Host ""
Write-Host ("  " + $cmdLine) -ForegroundColor White
Write-Host ""

if (-not $Execute) {
    Write-Host "这是预演（没有执行）。确认无误后加 -Execute 真正创建。" -ForegroundColor Yellow
} else {
    Head "5. 执行"
    & $ctl @createArgs
    if ($LASTEXITCODE -ne 0) { Stop-Here "reims-ctl create 失败，退出码 $LASTEXITCODE" }
    Ok '虚拟机已创建'
}

Head "6. 创建之后必须做的事（**这几步是交互的，无法自动化**）"
Write-Host @"
   1) 虚拟机窗口里会进入 macOS 安装器 / 恢复环境：
      语言 → 磁盘工具抹掉新磁盘（APFS）→ 安装 macOS（约 20–40 分钟）
   2) Setup Assistant 里创建用户：reims（MacWSL 默认用这个名字；换名字就改 config\macwsl.json）
   3) 系统设置 → 通用 → 共享 → 打开「远程登录」(Remote Login)。若 sshd 不自启，
      用 launchctl 手动装载：
        sudo launchctl load -w /System/Library/LaunchDaemons/ssh.plist
   4) 免密 sudo（mac down 需要）：
        sudo sh -c 'echo "reims ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/reims'
        sudo chmod 440 /etc/sudoers.d/reims
   5) 装公钥（MacWSL 用 C:\Data\reims-go\tmp\reims_key 登录）：
        把 reims_key.pub 的内容追加到 /Users/reims/.ssh/authorized_keys，
        并 chmod 700 ~/.ssh && chmod 600 ~/.ssh/authorized_keys
   6) 装完后把安装器弹出并常驻无窗口：
        reims-ctl eject $Name
        D:\Work\MacWSL\scripts\start-mac.cmd
   7) 回到 Windows 收尾：
        powershell -NoProfile -ExecutionPolicy Bypass -File D:\Work\MacWSL\scripts\install.ps1
        powershell -NoProfile -ExecutionPolicy Bypass -File D:\Work\MacWSL\scripts\verify.ps1
"@
