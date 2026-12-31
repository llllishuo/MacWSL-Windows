# 空白机器安装指南：从「什么都没有」到 `mac sw_vers`

适用场景：一台全新的 Windows 10/11 x64 电脑，**没有虚拟机、没有 QEMU、没有 reims-ctl、
没有 macOS 镜像，也没有 Git**。本文是从零到可用的完整链路。

> 合规声明：本方案在非 Apple 硬件上运行 macOS，可能与 Apple 的软件许可条款不一致。
> 请确认你了解相关风险，并自行评估合规性。本流程仅作技术验证用途。
>
> 本文所有命令都来自**实测**（本机 2026-12-31）或**官方仓库实查**（`reims-go/reims-vgpu`
> 的 `scripts/install.ps1` 头部说明与 release 资产）。标注「估算」的是没有实测的耗时。

---

## 0. 全景：五件事，两个必然交互的环节

```text
① 宿主机准备        虚拟化 / WHPX / Vulkan / 磁盘          ← 管理员 + 重启
② 装 VMM 栈        reims-ctl + QEMU                       ← 官方脚本或预编译包
③ 拿 macOS 镜像     Apple 下载 / 自带镜像 / 自带磁盘        ← 需要联网或自备文件
④ 建虚拟机 + 装系统  reims-ctl create → 图形界面装 macOS    ← ★ 必然交互
⑤ 装 MacWSL         install.ps1 → start-mac → verify       ← 回到纯命令行
```

两个**无法自动化**的环节，只有这两个：

- **④ 里 macOS 安装器本身**（语言、抹盘、安装、Setup Assistant 建用户）
- **④ 里客户机内的 SSH / sudoers / 公钥配置**（第一次必须从虚拟机窗口里做，因为还没有 SSH）

除此之外全部可脚本化。

体积与时间预算：

| 项目 | 体积 | 耗时 | 来源 |
|---|---|---|---|
| reims-ctl 预编译运行时 | 92.4 MB | 分钟级（估算） | 官方 release 资产（本次实查） |
| 官方脚本从源码构建（备选路径） | 数 GB（MSYS2 + 工具链） | 20–60 分钟（估算，未实跑） | 官方脚本说明 |
| macOS 恢复镜像（`--macos`） | 约 1 GB | 分钟级 | `reims-ctl create --help` |
| macOS 离线完整包（`--offline`） | 13–20 GB | 视带宽 | `--help` |
| 虚拟机磁盘（qcow2，稀疏） | 上限 128 GB | 装完约 12–20 GB | 实测（客户机 `/` 用了 12 GB） |
| macOS 安装 | — | 20–40 分钟（估算） | — |
| Xcode CLT（可选，装 git/clang） | 920 MB | 约 9 分钟 | 实测 |
| MacPorts ports 树（可选） | 219 MB | 约 4 分钟 | 实测 |

---

## 1. 宿主机要求与检查

| 项 | 要求 | 检查命令 |
|---|---|---|
| 系统 | Windows 10 1809+ / 11，x64 | `[Environment]::Is64BitOperatingSystem` |
| CPU | Intel VT-x / AMD SVM | `(Get-CimInstance Win32_Processor).VirtualizationFirmwareEnabled` |
| 内存 | ≥ 8 GB，建议 ≥ 16 GB（客户机给 4 GB） | `[math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory/1GB,1)` |
| 磁盘 | ≥ 100 GB 空闲（128G 稀疏磁盘 + 镜像） | `Get-PSDrive C` |
| 显卡 | Vulkan 驱动（`reims-vgpu` 需要） | `Get-CimInstance Win32_VideoController`；或跑 `reims-ctl doctor` 看 `vulkan:` 行 |
| 网络 | 可访问 Apple 与 GitHub | `curl -sS -o NUL -w "%{http_code}" https://swcdn.apple.com` |

一次性检查（粘进 PowerShell 即可）：

```powershell
$cs = Get-CimInstance Win32_ComputerSystem; $cpu = Get-CimInstance Win32_Processor
"系统      : {0} {1} {2}" -f $cs.Caption, [Environment]::Is64BitOperatingSystem, $env:PROCESSOR_ARCHITECTURE
"虚拟化    : HypervisorPresent={0}  VMMonitorModeExtensions={1}" -f $cs.HypervisorPresent, $cpu.VMMonitorModeExtensions
"内存      : {0} GB" -f [math]::Round($cs.TotalPhysicalMemory/1GB,1)
"磁盘 C:   : 可用 {0} GB" -f [math]::Round((Get-PSDrive C).Free/1GB,1)
"显卡      : {0}" -f (Get-CimInstance Win32_VideoController | Select-Object -ExpandProperty Name) -join ', '
```

> 说明：`HypervisorPresent=True` 时 `VirtualizationFirmwareEnabled` 常显示 `False`，
> 这是 Hyper-V 已接管的正常现象，不是没开虚拟化。以第 2 步的 WHPX 检查为准。

---

## 2. 开启 Windows Hypervisor Platform

虚拟机跑在 WHPX 上。**必须管理员权限，且必须重启**：

```powershell
# 管理员 PowerShell
dism /online /enable-feature /featurename:HypervisorPlatform /all /norestart
dism /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart
# 重启
Restart-Computer
```

重启后验证（`reims-ctl` 装好后才有）：

```powershell
reims-ctl doctor | Select-String 'hypervisor platform'
# 期望：ok hypervisor platform: on, with a hypervisor running
```

> 本机实测：`HypervisorPlatform` 功能在 DISM 里显示「已禁用」，但 WHPX 实际可用
> （QEMU 硬性 `-accel whpx` 启动成功，日志有 WHPX 初始化）。判定以 `doctor` 的
> `hypervisor platform: on` 与能否启动 VM 为准，不要只看功能项状态。

---

## 3. 安装 VMM 栈：`reims-ctl` + QEMU

装在两处：**`reims-ctl.exe`（管理面）** 与 **QEMU（运行面）**。两条官方路径，选一条。

### 路径 A：官方安装脚本（省心，但要从源码构建）

仓库：<https://github.com/reims-go/reims-vgpu>（上游 <https://github.com/steelbrain/reims-vgpu>）

按脚本头部的说明，它会：

1. 用 winget 装 **MSYS2**（`C:\msys64`）与 **Git for Windows**（VM 里要用 Git 的 git）；
2. 打开 **Windows Hypervisor Platform**（这一步要管理员，Windows 会弹确认），并提示重启；
3. 把仓库 clone 到 `%USERPROFILE%\reims-vgpu`；
4. 在 MSYS2 CLANG64 shell 里跑 `scripts/install-ctl.sh`：装 CLANG64 包与 rustup，
   **构建库和 QEMU**，然后把 QEMU、`reims-ctl`、`reims-util` 装进你的用户目录。

```powershell
# 已是 checkout：
powershell -ExecutionPolicy Bypass -File scripts\install.ps1 -Yes
# 还没有 checkout：
irm https://raw.githubusercontent.com/steelbrain/reims-vgpu/master/scripts/install.ps1 | iex
```

先干跑一遍看它想做什么：

```powershell
powershell -ExecutionPolicy Bypass -File scripts\install.ps1 -DryRun
```

参数：`-Yes`（不再逐项询问）、`-DryRun`（只说不动）、`-Checkout DIR`、`-Channel stable|development`。

> 这一步会构建 QEMU，**耗时以十分钟计、占数 GB 磁盘**（估算，本次未实跑）。

### 路径 B：预编译运行时（快，本机就是这种方式）

上游每个 runtime 都发预编译包，本机这套正是 `runtime-c3f4008`：

```text
https://github.com/reims-go/reims-vgpu/releases/tag/runtime-c3f4008
  reims-runtime-win-x64-c3f4008.tar.zst            92.4 MB
  reims-runtime-win-x64-c3f4008.tar.zst.sha256
  SHA256SUMS.txt
```

官方校验值（实测取自上面 release）：

```text
0fe99ea5a6232547e9897442fa9457e1c79897bf14a16b6c601bb4f9bde52872  reims-runtime-win-x64-c3f4008.tar.zst
```

下载并**先校验再解压**：

```powershell
$u = 'https://github.com/reims-go/reims-vgpu/releases/download/runtime-c3f4008'
$f = "$env:USERPROFILE\Downloads\reims-runtime-win-x64-c3f4008.tar.zst"
curl.exe -L -o $f "$u/reims-runtime-win-x64-c3f4008.tar.zst"
curl.exe -L -o "$f.sha256" "$u/SHA256SUMS.txt"

$expect = ((Get-Content "$f.sha256" | Select-String 'win-x64').Line -split '\s+')[0].ToLower()
$got    = (Get-FileHash $f -Algorithm SHA256).Hash.ToLower()
if ($expect -ne $got) { throw "SHA256 不匹配：$got != $expect（停止，不要解压）" }
"SHA256 校验通过：$got"

# 解压到数据目录的 runtimes\<commit>（本机布局：C:\Data\reims-go\runtimes\c3f4008）
$home = 'C:\Data\reims-go'
New-Item -ItemType Directory -Force "$home\runtimes" | Out-Null
tar -xf $f -C "$home\runtimes"
# 让 reims-ctl 找到它
[Environment]::SetEnvironmentVariable('REIMS_CTL_DATA_DIR',   $home, 'User')
[Environment]::SetEnvironmentVariable('REIMS_CTL_CONFIG_DIR', "$home\config\reims-ctl", 'User')
```

`tar.zst` 若 `tar` 不认 zstd，用 7-Zip 或 <https://github.com/mhx/dwarfs/releases> 之外的
`zstd.exe -d` 先解出 tar 再解。

### 验收（两条路径都要过）

```powershell
C:\Data\reims-go\runtimes\c3f4008\bin\reims-ctl.exe doctor
```

应当看到（本机真实输出，节选）：

```text
ok  host: Windows on x86-64, runs q35-x86_64 and vmapple-arm64 VMs
ok  cpu: 13th Gen Intel(R) Core(TM) i5-13420H, with AVX2
ok  qemu: ...\qemu-system-x86_64.exe (QEMU emulator version 11.1.90 [reims-win32-native-aio])
ok  hypervisor platform: on, with a hypervisor running
ok  vulkan: Intel(R) UHD Graphics (integrated, igvk64.json)
ok  desktop: a signed-in desktop, where a VM's window opens
FAIL qemu for vmapple-arm64 VMs: ...        ← 只影响 arm64 虚拟机，本方案用 x86-64，可忽略
FAIL checkout: no install record ...        ← 只影响 `reims-ctl update`（路径 B 必然有这条）
```

---

## 4. macOS 镜像：四条路

`reims-ctl create` 的 `--help` 写明了四种来源，按「有没有镜像」分：

| 你有什么 | 用法 | 镜像从哪来 | 网络 |
|---|---|---|---|
| 什么都没有 | `--macos tahoe` | **reims-ctl 从 Apple 下载恢复镜像（约 1 GB）**，安装时再拉最新系统 | 需要 |
| 什么都没有，但想要固定版本、安装期不联网 | `--macos 26.7.5 --offline --network false` | 从 Apple 下载离线完整安装包（13–20 GB） | 需要 |
| 已有安装镜像（DMG / BaseSystem.img） | `--installer <路径>` | 你自己的文件（DMG 会转成 raw 放进虚拟机目录） | 不需要 |
| 已有装好 macOS 的磁盘 | `--disk <路径>`（可加 `--opencore`） | 你自己的 qcow2/raw/VDI/VMDK/VHD | 不需要 |

补充：

- 给已有虚拟机换安装器：`reims-ctl insert <NAME> <PATH>`，下次启动生效；
  装完 `reims-ctl eject <NAME>` 弹出（运行中也能弹，下次启动生效）。
- 镜像缓存位置：`<数据目录>\data\reims-ctl\installers\`；
  `reims-ctl downloads` 看占了多少，`reims-ctl downloads delete <名字>` 删掉。
- **本机现有镜像**：`macOS-Tahoe-26.7.5-25G450-offline-installer.img`，18.34 GB，
  实测 SHA256 `c16636ef78e765017073cf9ea4cdffcd610a4693a7603ea091ba10b4fc3f7530`
  （已写在旁边的 `.sha256` 文件里）。这个值是**本机记录的**，只用于校验拷贝/传输完整性，
  不是 Apple 公布的对照值。

### 校验怎么做（诚实版）

- reims 自己的运行时：有官方 `SHA256SUMS.txt`，**必须校验**（见第 3 节）。
- macOS 镜像：Apple 不对外发布整包 SHA256。走 `--macos` 时由 `reims-ctl` 从 Apple 拉取，
  分块完整性由工具的下载逻辑负责，我们这边能做的是**校验落盘文件的哈希并留档**：

```powershell
$img = 'C:\Data\reims-go\data\reims-ctl\installers\macOS-Tahoe-26.7.5-25G450-offline-installer.img'
$h = (Get-FileHash $img -Algorithm SHA256).Hash.ToLower()
"$h  $(Split-Path -Leaf $img)" | Set-Content "$img.sha256" -Encoding ASCII
```

之后每次用之前核对：

```powershell
$img = '...'; $expect = ((Get-Content "$img.sha256" -Raw) -split '\s+')[0]
if ((Get-FileHash $img -Algorithm SHA256).Hash.ToLower() -ne $expect) { throw '镜像被改动或损坏，停止' }
```

`scripts\bootstrap-vm.ps1 -Verify` 会自动做这件事（有 `.sha256` 或配置里 `image.sha256` 就比对）。

---

## 5. 创建虚拟机

与本机一致的规格（6 vCPU / 4 GB / 128 GB / vmware-svga / SSH 转发 2222）：

```powershell
$ctl = 'C:\Data\reims-go\runtimes\c3f4008\bin\reims-ctl.exe'
& $ctl create macos_develop --macos tahoe `
      --cpus 6 --memory 4G --disk-size 128G `
      --graphics vmware-svga --ssh-port 2222 --start
```

要点：

- `--start` 会为每个显示器开一个窗口；**装系统必须在窗口里做**。
- `--graphics reims-vgpu`（默认）需要 Vulkan；`vmware-svga` 是软件光栅、不要 Vulkan，
  但桌面会卡——纯命令行场景无所谓。
- `--ssh-port 2222` 把 `127.0.0.1:2222` 转到客户机 22，正是 MacWSL 默认用的端口。
- `--prev-lang zh-Hans:252` 可以让安装器直接以中文界面启动（本机 VM 用的是 `zh-Hans:0`）。
- 想先看参数：`& $ctl create --help`（很详细，含各场景示例）。

用脚本生成这条命令（默认只打印，加 `-Execute` 才执行）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File D:\Work\MacWSL\scripts\bootstrap-vm.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File D:\Work\MacWSL\scripts\bootstrap-vm.ps1 -Execute
```

---

## 6. 装 macOS（★ 必须交互，无法自动化）

窗口里跟着走：

1. **语言** → 继续
2. **磁盘工具** → 选中新磁盘 → 抹掉 → 格式 `APFS`、方案 `GUID 分区图`
3. 关掉磁盘工具 → **安装 macOS** → 选刚抹的盘 → 等 20–40 分钟（估算）
4. **Setup Assistant**：建用户 **`reims`**（MacWSL 默认用户名；换名字要改 `config\macwsl.json`）
5. 进桌面后开 **远程登录**：
   系统设置 → 通用 → 共享 → 远程登录
   若 sshd 不自启（本机实测就是这种情况），手动装载：
   ```bash
   sudo launchctl load -w /System/Library/LaunchDaemons/ssh.plist
   ```
6. 免密 sudo（`mac down` 依赖它）：
   ```bash
   sudo sh -c 'echo "reims ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/reims'
   sudo chmod 440 /etc/sudoers.d/reims
   sudo -n true && echo OK
   ```
7. 装公钥（MacWSL 用 `C:\Data\reims-go\tmp\reims_key` 登录）：

   在 Windows 侧生成密钥（若还没有）：
   ```powershell
   ssh-keygen -t ed25519 -f C:\Data\reims-go\tmp\reims_key -N '""'
   ```
   把 `reims_key.pub` 的内容写进客户机（先在窗口里手工粘贴，或从共享目录拿）：
   ```bash
   mkdir -p ~/.ssh && chmod 700 ~/.ssh
   echo 'ssh-ed25519 AAAA... your-key' >> ~/.ssh/authorized_keys
   chmod 600 ~/.ssh/authorized_keys
   ```
8. 弹出安装器并转无窗口常驻：
   ```powershell
   & $ctl eject macos_develop
   & $ctl stop macos_develop
   & $ctl start --headless macos_develop
   ```

> 本机实测：不装完这些，MacWSL 的 `install.ps1` 第 8 步自检会 WARN「连不上」，
> 这是正常的——它就是在提示「虚拟机还没起来 / SSH 还没通」。

---

## 7. 装 MacWSL 本体

```powershell
# 1) 集成（PATH / Windows Terminal / ssh 别名 / 登录自启）+ 自检
powershell -NoProfile -ExecutionPolicy Bypass -File D:\Work\MacWSL\scripts\install.ps1

# 2) 启动并等到 SSH 就绪
D:\Work\MacWSL\scripts\start-mac.cmd

# 3) 验收
powershell -NoProfile -ExecutionPolicy Bypass -File D:\Work\MacWSL\scripts\verify.ps1
```

**硬依赖：Git for Windows 自带的 OpenSSH 10.x。** 空白机器上如果只装了 Windows 自带的
`C:\Windows\System32\OpenSSH\ssh.exe`（9.5p1），会出现「命令执行了、退出码也对、但输出是空的」。
第 3 节路径 A 的官方脚本会用 winget 装 Git；只走路径 B 的话自己补一条：

```powershell
winget install --id Git.Git -e
```

---

## 8. 时间线参考（本机实测）

```text
清空宿主配置后从零跑一遍：
  install.ps1            全部 8 步，含自动收紧私钥 ACL、新建 Terminal 配置档、登记自启任务
  start-mac.cmd          冷启动到 SSH 就绪 27.4 s（客户机 uptime 16 s）
  verify.ps1             验收 8 项全 PASS，集成 4 项全 PASS
  mac run sw_vers        0.98 s（热路径 0.5 s 左右）
```

---

## 9. 失败处置

| 症状 | 原因 | 处置 |
|---|---|---|
| `reims-ctl doctor` 显示 `hypervisor platform: off` | WHPX 没开 / 没重启 | 第 2 节的 DISM 两条 + 重启 |
| 虚拟机启动即退出，日志有 `WHPX` 报错 | 同上，或 BIOS 里 VT-x 关闭 | BIOS 打开 VT-x/SVM；确认 `HypervisorPresent=True` |
| `create` 报 Vulkan / GPU 相关错误 | 用 `--graphics reims-vgpu` 但没 Vulkan 驱动 | 装显卡驱动，或改 `--graphics vmware-svga` |
| `SHA256 不匹配` | 下载损坏或被替换 | 删掉文件重下；仍不匹配就换镜像源，**不要解压/安装** |
| 磁盘不足 | 128G 稀疏盘 + 20 GB 镜像 | 换盘或 `--disk-size` 调小 |
| 窗口里装完但 `mac run` 超时 | SSH 没开 / 没公钥 / sudoers 没配 | 回到第 6 节 5–7 步 |
| `mac run` 有退出码但**没有输出** | 用了 Windows 自带 ssh 9.5p1 | 装 Git for Windows（见第 7 节），MacWSL 会自动选它 |
| `reims-ctl update` 报 `no install record` | 走的是路径 B（预编译包） | 只影响自更新；要自更新就按路径 A 走一次官方脚本 |

---

## 10. 如果你已经有虚拟机（不需要第 3–6 节）

只改配置，然后重装集成：

```jsonc
// config\macwsl.json
"reimsHome": "C:\\Data\\reims-go",                                   // 虚拟机数据目录
"ctlExe":    "C:\\Data\\reims-go\\runtimes\\c3f4008\\bin\\reims-ctl.exe",
"vmName":    "macos_develop",                                        // reims-ctl list 里的名字
"ssh": { "host": "127.0.0.1", "port": 2222, "user": "reims",
         "identityFile": "C:\\Data\\reims-go\\tmp\\reims_key", "hostAlias": "macos" }
```

```powershell
& $ctl list                                    # 确认名字与状态
powershell -NoProfile -ExecutionPolicy Bypass -File D:\Work\MacWSL\scripts\install.ps1
```

换虚拟机不用动任何脚本——`mac.ps1` / `bootstrap-vm.ps1` 都从这份 JSON 读。
