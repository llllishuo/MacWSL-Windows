# MacWSL — 在 Windows 命令行里使用 macOS

像 `wsl` 一样用 macOS：虚拟机常驻、无窗口、纯命令行；要图形界面时才开窗口。

- 宿主：Windows 10 专业版 19045 x64 / i5-13420H（8C12T）/ 15.7 GB 内存
- 客户机：macOS **26.7.5**（25G450）/ Darwin 25.6.0 / x86_64 / iMac20,1 / 6 vCPU / 4 GB / 128 GB
- 加速：**WHPX**（QEMU `-accel whpx`），非软件模拟
- 热路径耗时：`mac run ...` **约 0.5 s**（虚拟机已在跑时）

> 合规声明：本方案在非 Apple 硬件上运行 macOS，可能与 Apple 的软件许可条款不一致。
> 请自行评估合规性，本工具包仅作技术验证用途。

---

## 0. 先看你属于哪种情况

| 你的机器 | 从哪开始 |
|---|---|
| **全新的空白电脑**：没有虚拟机、没有 QEMU、没有镜像、没有 Git | [docs-空白机器安装指南.md](docs-空白机器安装指南.md) —— 从装 VMM 栈到拿到 macOS 镜像的完整链路 |
| 已有 `reims-ctl` 且已有一台装好 macOS 的虚拟机 | 直接看第 1 节「快速开始」 |
| 已有虚拟机，但想换一台/换名字/换端口 | 只改第 4 节的 `config\macwsl.json`，再跑一次 `install.ps1` |
| 有镜像文件但没有虚拟机 | `scripts\bootstrap-vm.ps1 -Mode installer -Path <DMG>` 或 `-Mode disk -Path <qcow2>` |

判断当前机器处于哪种情况：

```powershell
Test-Path C:\Data\reims-go\runtimes\c3f4008\bin\reims-ctl.exe   # VMM 栈在不在
Test-Path 'C:\Program Files\Git\usr\bin\ssh.exe'                # MacWSL 的硬依赖
Get-Process qemu-system-x86_64 -ErrorAction SilentlyContinue       # 虚拟机在不在跑
C:\Data\reims-go\runtimes\c3f4008\bin\reims-ctl.exe list          # 有哪些虚拟机
```

---

## 1. 快速开始（已有虚拟机的情况）

```powershell
# 1) 让本工具包的 bin 进入 PATH，并刷新 Windows Terminal / ssh 别名 / 登录自启
powershell -NoProfile -ExecutionPolicy Bypass -File D:\Work\MacWSL\scripts\install.ps1

# 2) 启动 macOS（无窗口），等到 SSH 就绪
D:\Work\MacWSL\scripts\start-mac.cmd

# 3) 用起来（新开一个终端后 mac 已在 PATH 里）
mac run sw_vers
mac sh
```

验收：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File D:\Work\MacWSL\scripts\verify.ps1
```

---

## 2. 目录结构

```text
D:\Work\MacWSL\
├─ README.md                       本文件：用法、配置、排错、限制
├─ docs-部署与验收记录.md           这次实际做了什么、修了哪些 bug、如何回滚
├─ docs-空白机器安装指南.md         ★ 全新机器：宿主机准备 → VMM 栈 → 镜像 → 建 VM → 装 MacWSL
├─ bin\
│   ├─ mac.cmd                     命令行主入口（run / sh / cp 走批处理快路径）
│   └─ mac.ps1                     up / down / status / view / gui / help 等实现
├─ config\
│   ├─ macwsl.json                 ★ 唯一配置源（改这里）
│   ├─ macwsl.env.cmd              install.ps1 生成的批处理变量，给 mac.cmd 读
│   ├─ ssh_config.snippet          ~\.ssh\config 片段（手工合并时对照）
│   ├─ windows-terminal-profile.json  Windows Terminal 配置档片段
│   ├─ backup-path.txt             安装前的用户 PATH（回滚用）
│   └─ reims_key.acl.bak           私钥原始 ACL（回滚用，install 时生成）
└─ scripts\
    ├─ install.ps1                 安装 / 刷新系统集成（幂等，可反复跑）
    ├─ uninstall.ps1               撤销本工具包做的集成（不删虚拟机）
    ├─ verify.ps1                  验收矩阵，逐项 PASS / FAIL
    ├─ bootstrap-vm.ps1            新建虚拟机 / 选镜像来源（默认只预演，加 -Execute 才执行）
    ├─ start-mac.cmd               启动虚拟机（`start-mac.cmd gui` 走窗口模式）
    └─ stop-mac.cmd                干净关机
```

> 约定：所有 `.cmd` 文件一律 **ASCII + CRLF**。cmd.exe 在 GBK 代码页下读 LF 换行 + 多字节
> 中文注释会串行，把注释内容当成命令甚至塞进 ssh 参数（本工具包开发过程中真实踩过）。
> 需要中文说明就写进 `.md`，别写进 `.cmd` 的 `rem`。
> 仓库里的 `.gitattributes` 已把 `*.cmd` / `*.ps1` 固定为 `eol=crlf`，`git clone` 会自动
> 得到 CRLF；如果走 GitHub 网页的 **Download ZIP**，先确认 `.cmd` 是 CRLF、`.ps1` 开头有 BOM，
> 否则会重现上面那个坑。

> 入口只有一个：`D:\Work\MacWSL\bin`（在用户 PATH 里置顶）。
> 旧位置 `C:\Data\reims-go\bin\mac.cmd` 曾在 2026-12-31 作为转发器存在，
> 后来在「从零安装演练」里被清掉并归档，不要再往那里放任何入口。

虚拟机本体（约 58 GB 的 `disk.qcow2` 等）仍在 `C:\Data\reims-go`，本工具包只做**配置与入口的整合**。
要整体搬家见第 8 节。

---

## 3. 命令参考

| 命令 | 作用 |
|---|---|
| `mac up` | 无窗口启动虚拟机，并等到 SSH 就绪 |
| `mac down` | 客户机内 `sudo shutdown -h now` 干净关机，超时才强制断电 |
| `mac status` | 虚拟机状态 + SSH 连通性 |
| `mac sh` | 进入交互式 macOS shell（`Ctrl-D` 或 `exit` 退出） |
| `mac run <命令>` | 执行单条命令，退出码透传；`mac run "a; b"` 用双引号 |
| `mac cp <源> <目标>` | Windows ⇄ macOS 传文件，路径带盘符即视为 Windows 侧 |
| `mac view` | 在当前终端里显示 macOS 画面，并用键鼠操作（最轻量的看屏方式） |
| `mac gui` | 以独立 QEMU 窗口启动（**可选扩展**，先 `mac down`） |
| `mac` / `mac help` | 帮助 |

示例：

```powershell
mac run sw_vers
mac run "uname -a; whoami; df -h / | tail -1"
mac run "git --version; clang --version | head -1; port version"
mac cp C:\temp\a.txt /Users/reims/
mac cp /Users/reims/b.txt C:\temp\
```

退出码语义与 SSH 一致：找不到命令就是 `127`，例如 `mac run brew --version` → 127（本机 Homebrew 不可用，见第 9 节）。

---

## 4. 配置：`config\macwsl.json`

改完运行一次 `scripts\install.ps1` 生效（会重新生成 `macwsl.env.cmd` 并刷新集成）。

| 字段 | 含义 | 当前值 |
|---|---|---|
| `reimsHome` | 虚拟机与工具的数据目录 | `C:\Data\reims-go` |
| `ctlExe` | `reims-ctl.exe` 绝对路径 | `...\runtimes\c3f4008\bin\reims-ctl.exe` |
| `vmName` | 虚拟机名 | `macos_develop` |
| `ssh.host` / `ssh.port` / `ssh.user` | 客户机 SSH 端点 | `127.0.0.1` / `2222` / `reims` |
| `ssh.identityFile` | 私钥路径（ACL 必须是私有的） | `C:\Data\reims-go\tmp\reims_key` |
| `ssh.hostAlias` | 写进 `~\.ssh\config` 的别名 | `macos` |
| `sshClients` | 客户端候选列表，按序取第一个存在的 | Git 自带 `ssh.exe`（10.5p1） |
| `startup.headless` | 常驻模式是否无窗口 | `true` |
| `startup.startOnLogon` | 是否登记登录自启 | `true` |
| `startup.warmTaskName` | 计划任务名 | `macOS-VM-Warm` |
| `gui.autoEnable` | 是否在部署阶段自动开图形 | `false`（按任务约束必须为 false） |
| `image.mode` | 新虚拟机用哪种镜像来源：`download` / `offline` / `installer` / `disk` | `offline` |
| `image.path` / `image.sha256` | 本地镜像路径与已记录的校验值 | 本机 18.34 GB 离线包 |
| `create.*` | `bootstrap-vm.ps1` 新建 VM 的默认规格（6 vCPU / 4G / 128G / vmware-svga / 2222） | 与本机 `vm.toml` 一致 |

---

## 5. 架构

```text
 PowerShell / Windows Terminal
        │  mac run sw_vers
        ▼
 bin\mac.cmd ──(run / sh / cp)──► ssh 10.5p1 ──► 127.0.0.1:2222 ─┐
        │ 其它子命令                                               │ QEMU (WHPX, headless)
        ▼                                                         ▼
 bin\mac.ps1 ──► reims-ctl.exe ──► 管理 VM 生命周期        macOS 26.7.5 客户机
        │                                                        │
        └── connectTimeout/BatchMode 探测 SSH ───────────────────┘
```

- **为什么快路径走批处理**：`mac run` 不启动 PowerShell（省 0.5–1 s），直接 `ssh`。
  虚拟机若没起来，退出码 255 会让它回落到 `mac.ps1 up` 自动拉起再重试。
- **为什么必须用 Git 自带的 ssh**：客户机 sshd 是 OpenSSH 10.5p1，Windows 自带的
  `C:\Windows\System32\OpenSSH\ssh.exe` 是 9.5p1 —— 能认证、能拿到退出码，但 **stdout 一个字节都收不到**
  （scp/SFTP 同样失败）。Git 自带的 10.5p1 正常。`install.ps1` 会把这层选择写进
  `macwsl.env.cmd` 和 `mac.ps1`。

---

## 6. 可选扩展：图形界面（默认未启用）

核心部署阶段一律无窗口，以下命令需要时再敲：

```powershell
mac view                         # 终端里看画面（不切换窗口模式，最轻）
mac down; mac gui                # 切成独立 QEMU 窗口
reims-ctl displays macos_develop # 查看/插拔显示器
```

- 依赖：有一个已登录的桌面会话（`reims-ctl doctor` 的 `desktop` 项）。
- 显卡是 `vmware-svga` **软件光栅，无 GPU 加速**，桌面会卡；命令行场景不受影响。
- Apple 的应用级独立窗口、开始菜单 / 任务栏集成，本版本不提供。
- 回退：`mac down` → `scripts\start-mac.cmd`；或
  `reims-ctl snapshot restore macos_develop before-gui-experiment --yes`。

---

## 7. 排错

| 现象 | 原因 / 处理 |
|---|---|
| `mac run` 卡住不返回，没有任何输出 | 私钥权限过宽，ssh 退化到密码提示。跑 `scripts\install.ps1`（会自动 `icacls` 收紧），或手工 `icacls <key> /inheritance:r /grant:r "$env:USERNAME:(F)"` |
| 命令能跑、退出码对，但**没有输出** | 用了 Windows 自带的 ssh 9.5p1。用 `mac run`（已自动选 10.5p1）或显式调 `& "C:\Program Files\Git\usr\bin\ssh.exe" macos` |
| `mac cp` 报 `dest open "C:/Program Files/Git/Users/reims/"` | MSYS 路径转换。`mac.cmd` 已设 `MSYS2_ARG_CONV_EXCL=*`；如果你在 Git Bash 里调用，bash 自身也会转换，改用 PowerShell 调用 |
| `mac run` 报 `syntax of parameter is incorrect` | cmd 里用了单引号。改用双引号 `mac run "cmd arg"` |
| `ssh macos` 在 PowerShell 里接管道没字节 | MSYS 版 ssh 与控制台管道的老问题；输出写文件或直接显示正常。脚本化请用 `mac run` |
| 第一次 `mac run` 花了 20–30 s | 虚拟机冷启动。`startup.startOnLogon` 的登录自启任务就是为了消掉这段 |
| `reims-ctl doctor` 报 arm64 QEMU 缺失 / no install record | 与本机 x86-64 虚拟机无关；只影响 arm64 虚拟机与 `reims-ctl update` |

---

## 8. 把虚拟机数据也搬进这个目录（可选）

约 58 GB，必须在关机状态搬：

```powershell
D:\Work\MacWSL\scripts\stop-mac.cmd
# 移动整个数据目录
robocopy C:\Data\reims-go D:\Work\MacWSL\vm /E /MOVE
# 改配置里的三条路径
#   reimsHome -> D:\Work\MacWSL\vm
#   ctlExe    -> D:\Work\MacWSL\vm\runtimes\c3f4008\bin\reims-ctl.exe
#   ssh.identityFile -> D:\Work\MacWSL\vm\tmp\reims_key
powershell -NoProfile -ExecutionPolicy Bypass -File D:\Work\MacWSL\scripts\install.ps1
```

---

## 9. 已知限制

1. **Homebrew 不可用**：官方安装脚本直接拒绝 —— `Homebrew on macOS is only supported on Apple Silicon processors!`
   本客户机是 x86-64，包管理器用 **MacPorts 2.12.7**（已装，42770 个 ports）。
2. **从源码构建 VMM 栈（空白机器指南的路径 A）未实跑**：本机用的是官方预编译 runtime
   `runtime-c3f4008`（路径 B）。路径 A 的耗时与体积是按脚本说明的估算。
2. 无 GPU 加速，图形界面卡顿；WHPX 也不支持内存快照，所以「常驻虚拟机」是拿到 0.5 s 热路径的唯一办法。
3. 宿主内存偏紧（总 15.7 GB，空闲常 1.6–1.9 GB），虚拟机常驻占 4 GB，重负载时请 `scripts\stop-mac.cmd`。
4. Setup Assistant 可能在图形会话里出现；headless 无人登录，不影响 SSH。
5. macOS 26 是最后一个支持 Intel 的版本。

---

## 10. 回滚

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File D:\Work\MacWSL\scripts\uninstall.ps1
```

清理整套集成后如需“真正的从零重装”（连虚拟机一起），额外做：

```powershell
# 1) 销毁虚拟机（磁盘一并删掉；会丢客户机内所有数据）
$env:REIMS_CTL_CONFIG_DIR='C:\Data\reims-go\config\reims-ctl'; $env:REIMS_CTL_DATA_DIR='C:\Data\reims-go'
C:\Data\reims-go\runtimes\c3f4008\bin\reims-ctl.exe delete macos_develop
# 2) 重新下载 macOS 安装镜像并用 reims-ctl 重建（约 20 GB）
#    reims-ctl downloads / create / insert 的完整流程见 reims-ctl --help
```

这是小时级动作且不可逆，本次演练**未执行**，只做到“宿主配置清空”这一层。

逐项还原：用户 PATH、Windows Terminal（`settings.json.bak-macwsl`）、`~\.ssh\config` 的 MacWSL 段、
登录自启任务；私钥 ACL 按 `config\reims_key.acl.bak` 手工决定是否放宽（不建议）。
虚拟机、客户机内的 CLT / MacPorts 不受影响。
