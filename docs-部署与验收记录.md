# mac 环境部署 / 验收 / 回滚记录

日期：2026-12-31
宿主：Windows 10 专业版 19045 x64（HUAWEI MDG-XX，i5-13420H 8C/12T，15.7 GB 内存）
客户机：macOS 26.7.5 (25G450)，Darwin 25.6.0 x86_64，iMac20,1，6 vCPU / 4 GB / 128 GB

---

## 0. 方案选择与实际采用

任务书里的“首选 Hermit（`hmt` CLI）/ 备选 WSM”两条路径，本机均未采用，理由如下：

- **Hermit**：GitHub 搜索 `hermit macos windows vm` 返回 0 个结果；`raphamorim/hermit`、`macos/hermit`
  两个常见仓库名均 404。既无官方 Releases，就无法满足“只从官方 GitHub Releases 下载 + SHA256 校验”的要求。
- **WSM**：确实存在（`HemantKArya/WSM`，339 stars，自述为实验性项目），但它同样需要自己准备 macOS ISO，
  且目前仅是实验阶段。
- **实际采用**：本机已部署的 **reims-go / reims-ctl + `mac` CLI**（QEMU + WHPX + OpenCore，x86-64 macOS 26 客户机）。
  它已经具备任务书要求的全部形态：常驻无窗口虚拟机、`mac run <cmd>` 单命令、`mac sh` 交互 shell、
  `mac cp` 双向传文件、Windows Terminal 配置档、登录自启。所以本次工作不是重装，
  而是**修好并验收**这套环境。

---

## 1. 本次修复的两个真实故障

### 1.1 SSH 私钥权限过宽 —— `mac` 会永久卡住

**现象**：`mac run sw_vers` 不返回，终端一直挂着。

**根因**：`C:\Data\reims-go\tmp\reims_key` 继承了 `C:\Data` 的 ACL，`BUILTIN\Users` 与
`Authenticated Users` 都有访问权。Windows OpenSSH 判定私钥“too open”，直接拒绝加载：

```
Permissions for 'C:\\Data\\reims-go\\tmp\\reims_key' are too open.
Load key "reims_key": bad permissions
```

`mac.cmd` 的 ssh 没有 `BatchMode`，于是退化成交互式密码提示并无限等待。

**修复**：

```powershell
icacls C:\Data\reims-go\tmp\reims_key /inheritance:r /grant:r "<当前用户>:(F)"
```

**回滚**：原始 ACL 已备份在 `C:\Data\reims-go\tmp\reims_key.acl.bak`，恢复用
`icacls <key> /grant "BUILTIN\Users:(RX)" ...`（或直接按备份文件重设）。

### 1.2 Windows 内置 OpenSSH 与本机 sshd 数据通道不兼容 —— 输出全丢

**现象**：命令能执行、退出码也正确（`exit 42` → 42），但 stdout/stderr **一个字节都收不到**。

**根因**：客户机 sshd 为 **OpenSSH 10.5p1**（Apple 自带），
Windows 自带客户端 `C:\Windows\System32\OpenSSH\ssh.exe` 为 **9.5p1**。
协议日志显示服务端在 `exec request accepted` 之后立刻发 EOF，从未发送数据；
控制消息（exit-status）正常，只有数据流不通。scp/SFTP 同样失败。

**判别证据**：
- 内置 ssh 9.5p1：`sw_vers` → 0 字节；`-tt`、`-F none`、延时/大输出全部 0 字节
- Git 自带 ssh 10.5p1：同样命令 → 完整输出，0.49 s

**修复**：`mac.cmd` / `mac.ps1` 改为优先使用
`C:\Program Files\Git\usr\bin\ssh.exe`（10.5p1），不存在时回落到 PATH 上的 `ssh`；
同时给两端都加上 `-o BatchMode=yes`，避免密钥不可用时挂在密码提示上。

**回滚**：原脚本已备份为同目录下的
`mac.cmd.bak-20261231-164720`、`mac.ps1.bak-20261231-164721`，直接改名覆盖即可。

---

## 2. 系统级集成

| 项目 | 位置 | 状态 |
|---|---|---|
| PATH 入口 | `C:\Data\reims-go\bin` 已在用户 PATH | ✅ `where mac` → `C:\Data\reims-go\bin\mac.cmd` |
| Windows Terminal 配置档 | `%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json`，名称 `macOS`，guid `{7e3c1a2b-9d4f-4c8e-b1a6-2f5d8c9e4b31}` | ✅ 存在，原文件备份为 `settings.json.bak-mac` |
| `ssh macos` 入口 | `C:\Users\Administrator\.ssh\config`（本次新建） | ✅ |
| 登录自启 | 计划任务 `macOS-VM-Warm` → `mac.ps1 up`（Interactive / Limited，无需管理员） | ✅ 手动触发返回 0 |
| 注册表 / 系统服务 | 未新增 | ✅ 无全局改动 |

`ssh macos` 需要新版客户端，因为 1.2 的原因：

```powershell
& "C:\Program Files\Git\usr\bin\ssh.exe" macos sw_vers
```

或直接用包装脚本（已自动选客户端）：`mac run sw_vers`、`mac sh`。

---

## 3. 验收结果（2026-12-31 17:2x 最终复测）

```text
mac run sw_vers   → ProductName: macOS / ProductVersion: 26.7.5 / BuildVersion: 25G450   0.67 s  exit 0
mac run uname -a  → Darwin reimsdeiMac.local 25.6.0 ... RELEASE_X86_64 x86_64            0.54 s  exit 0
mac --help        → 帮助信息正常（无参时 exit 1 是原设计）                              0.70 s
mac status        → running headless (pid 29320)，SSH 127.0.0.1:2222 已连通               1.65 s  exit 0
mac sh（管道）    → SHELL-OK / 26.7.5，交互式 shell 会话可用                            0.89 s  exit 0
mac run 工具链    → git 2.50.1 / clang 21.0.0 / swift 6.3.3 / port 2.12.7                0.91 s  exit 0
mac run brew      → exit 127（Homebrew 官方不支持 Intel，见 5.3）                        0.46 s
ssh macos         → ProductName: macOS / 26.7.5（Git 自带 ssh 10.5p1）                    0.49 s  exit 0
```

补充：PowerShell 里把 `ssh macos` 的输出直接接管道（如 `| Out-String`）时，MSYS 版 ssh
可能回不了字节；写文件或直接输出到控制台正常。需要脚本化取输出时用 `mac run` / `mac.cp`，
它们经 cmd 层转手，抓取稳定。

---

## 4. GUI 后续扩展（可选，核心阶段不启用）

当前虚拟机以 `--headless` 运行，无窗口、无 GPU 加速。

1. **在终端里看画面**（不切窗口，最轻量）
   ```powershell
   mac view
   ```
   等价于 `reims-ctl view macos_develop`：把画面渲染进当前终端，并可在此敲键盘鼠标。

2. **切成独立 QEMU 窗口**（真正的 GUI）
   ```powershell
   mac down
   mac gui
   ```
   `mac gui` = `reims-ctl start macos_develop`（不带 `--headless`）。
   依赖：一个有桌面会话的登录用户（doctor 的 `desktop` 项），显卡为 `vmware-svga` 软件光栅，
   桌面会卡；Apple 的应用级窗口集成、开始菜单/任务栏集成在本版本未提供。

3. **多显示器**
   ```powershell
   reims-ctl displays macos_develop
   ```

4. **回退**
   ```powershell
   reims-ctl stop macos_develop
   reims-ctl start --headless macos_develop
   ```
   虚拟机内保留了快照 `before-gui-experiment`：
   ```powershell
   reims-ctl snapshot restore macos_develop before-gui-experiment --yes
   ```

---

## 5. 开发工具（本次已装好 CLT + MacPorts）

### 5.1 Xcode Command Line Tools 26.6

无 GUI 会话时 `xcode-select --install` 会报 “no active GUI session” 而拒绝，改用 Apple 官方的
on-demand 渠道（Apple 源，非第三方）：

```bash
sudo touch /tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
sudo softwareupdate -l            # 此时会列出 CLT
sudo softwareupdate -i "Command Line Tools for Xcode 26.6-26.6"
```

结果：920 MB 下载 + 安装，`DONE_RC=0`，`/Library/Developer` 1.9 GB。
安装后可用：`git 2.50.1`、`Apple clang 21.0.0`、`GNU Make 3.81`、`Swift 6.3.3`、`python3 3.9.6`。

### 5.2 MacPorts 2.12.7

来源：`https://github.com/macports/macports-base/releases/download/v2.12.7/MacPorts-2.12.7-26-Tahoe.pkg`
（官方 GitHub Releases），校验值取同版本官方 `MacPorts-2.12.7.chk.txt`：

```text
官方 SHA2-256 : 588f14ccd3c6199559a070a80e6cddd6871721a08cc434775bf54378fd667910
实际 SHA256  : 588f14ccd3c6199559a070a80e6cddd6871721a08cc434775bf54378fd667910   ✅ 一致
官方 MD5     : 0bab83d85beefd472aedecbbb701639b  （交叉核对一致）
```

安装：`mac cp` 传入客户机 → `sudo installer -pkg ... -target /`；postinstall 自带
`port -v selfupdate` 同步 ports 树（219 MB）。

PATH 集成：`/etc/paths.d/macports` 内原本为空，已写 `/opt/local/bin`、`/opt/local/sbin`；
并在 `~/.zshenv` 加一段守卫式 PATH，使 `ssh macos 'port version'` 这类非登录 shell 也能找到。

验收：`port version` → `Version: 2.12.7`；`port list | wc -l` → **42770** 个 ports。

### 5.3 Homebrew：官方已不支持 Intel macOS

官方安装脚本直接拒绝：

```text
Homebrew on macOS is only supported on Apple Silicon processors!
DONE_RC=1
```

不是网络问题，是 Homebrew 自身的平台策略。本客户机是 x86_64（Intel iMac20,1），
因此包管理器走 MacPorts；如果确实要 brew，只能换 arm64 客户机（`reims-ctl` 支持
vmapple-arm64，需另装 arm64 的 QEMU，当前缺失）。

---

## 6. 未解决 / 限制

1. **Homebrew 不可用**：官方脚本拒绝 Intel macOS（见 5.3），已用 MacPorts 替代。
2. **无 GPU 加速**：`vmware-svga` 软件光栅，`mac gui` 下桌面卡顿；命令行场景不受影响。
3. **WHPX 不支持内存快照**，常驻虚拟机是唯一能做到热路径 0.5 s 的办法。
4. 宿主机内存偏紧（总 15.7 GB，实测可用常在 1.6–1.9 GB），虚拟机常驻占 4 GB，
   重负载时可 `mac down`。
5. `reims-ctl doctor` 有两项 FAIL：arm64 的 QEMU 未安装（本机 VM 是 x86-64，不影响）、
   无 install record（只影响 `reims-ctl update`）。
6. Windows 自带的 `ssh.exe`（9.5p1）对本客户机不可用，`ssh macos` 必须用 Git 自带的
   10.5p1，或直接用 `mac sh` / `mac run`。
7. `mac.cmd run` 用单引号传参会丢引号（cmd 语义），复杂命令用双引号或 `ssh macos`。

---

## 7. 工具包化：全部整合进 D:\Work\MacWSL

原本可用的实现散在 `C:\Data\reims-go\bin`，路径硬编码在脚本里。现在：

```text
D:\Work\MacWSL\
├─ README.md                      用法/配置/架构/排错/限制
├─ docs-部署与验收记录.md          本文件
├─ bin\mac.cmd, mac.ps1           实现（从 config\macwsl.json 读参数）
├─ config\macwsl.json             ★ 唯一配置源
├─ config\macwsl.env.cmd          install.ps1 生成的批处理变量（给 mac.cmd 快路径）
├─ config\ssh_config.snippet      ~\.ssh\config 片段
├─ config\windows-terminal-profile.json
└─ scripts\install.ps1 / uninstall.ps1 / verify.ps1 / start-mac.cmd / stop-mac.cmd
```

- `mac.ps1` 改为读 `config\macwsl.json`（缺失才回落到内置默认值）；
  `mac.cmd` 读 `install.ps1` 生成的 `config\macwsl.env.cmd`；
- `C:\Data\reims-go\bin\mac.cmd`、`mac.ps1` 已改成**转发器**，旧引用继续可用，
  实现只有一份（避免两处漂移）；原文件备份为 `*.bak-before-forwarder`；
- Windows Terminal 配置档、登录自启任务、用户 PATH 全部重新指向 MacWSL
  （`install.ps1` 幂等，可反复跑）。

### 整合过程中又踩到的三个坑（都已修复并写进 README）

1. **`.ps1` 无 BOM**：PowerShell 5.1 把无 BOM 的 UTF-8 当 GBK 读，中文注释把脚本解析搞崩
   （`Unexpected token`）。→ 所有 `.ps1` 统一写 UTF-8 **带 BOM**。
2. **`Set-Content -Encoding UTF8` 给 `~\.ssh\config` 加了 BOM**：ssh 直接报
   `Bad configuration option: \357\273\277#` 并退出 255，于是 SSH 探测判为“未连通”，
   `mac run` 转而等 20 分钟冷启动。→ 改用 `[IO.File]::WriteAllText(... UTF8Encoding($false))`。
3. **`.cmd` 用 LF 换行 + 中文注释**：cmd.exe 在 GBK 代码页下串行，把 `rem` 里的中文当成命令，
   甚至塞进 ssh 参数（`Could not resolve hostname \347\201...`）。→ 所有 `.cmd` 统一
   **ASCII + CRLF**，中文说明只写在 `.md`。

### 工具包化后的实测

```text
scripts\install.ps1   → 8 个步骤全 OK，exit 0
scripts\verify.ps1    → 验收 8 项 PASS 8 / FAIL 0；集成 4 项全 PASS
scripts\stop-mac.cmd  → 干净关机 10.4 s，qemu 进程归零
scripts\start-mac.cmd → 启动并等到就绪 36.6 s（客户机 uptime 23 s，其余是 5 s 轮询间隔）
旧位置转发器           → C:\Data\reims-go\bin\mac.cmd run sw_vers 仍返回 26.7.5
```

---

## 8. 从零安装演练（2026-12-31 18:0x）

目的：验证工具包对「一台什么都没配过的机器」是否够用，而不是只在已经调通的环境里能跑。

### 8.1 清理动作（先归档，再清空）

归档点：`D:\Work\MacWSL-rollback\20261231-175941\`
（`user-path.txt`、`macOS-VM-Warm.xml`、`reims_key.acl.txt`、`files\` 下的 WT/ssh/旧入口/生成物副本）

| 清理项 | 方式 |
|---|---|
| 用户 PATH 的 `D:\Work\MacWSL\bin` | `scripts\uninstall.ps1` |
| Windows Terminal 的 `macOS` 配置档 | uninstall 还原后，再从 settings.json 里整段移除（10 → 9 个配置档） |
| `~\.ssh\config` 的 MacWSL 段 | uninstall（文件变 0 字节） |
| 计划任务 `macOS-VM-Warm` | uninstall 注销 |
| 旧位置 `C:\Data\reims-go\bin\mac.cmd` / `mac.ps1` 及其备份 | 移到归档目录（今后只有 MacWSL 一份实现） |
| `config\` 里 install 生成物（`macwsl.env.cmd`、`backup-path.txt`、任务 XML） | 移到归档目录 |
| SSH 私钥 ACL | `icacls /reset` 还原成继承来的松散权限（即最初那个卡死故障的现场） |
| 虚拟机 | `mac down` 关机，qemu 进程归零 |

清空后以新用户视角核对：`where mac` → 找不到（exit 1）；无 WT 配置档、无任务、ssh 配置 0 字节；
`config\` 只剩 `macwsl.json`、`ssh_config.snippet`、`windows-terminal-profile.json`；虚拟机已停。

### 8.2 演练中发现并修掉的 bug

`~\.ssh\config` **存在但为空**时，`Get-Content -Raw` 返回 `$null`，脚本在步骤 6 直接崩：

```text
You cannot call a method on a null-valued expression.
At install.ps1:176  $cur.Trim().Length
[install exit=1]
```

之前的测试环境里该文件非空（有上一版写入的 Host 段），所以从来没走到这条分支。
`install.ps1` 与 `uninstall.ps1` 都已加 `if ($null -eq $cur) { $cur = '' }`。

### 8.3 从零安装结果

```text
scripts\install.ps1
  [3] 私钥权限过宽 -> 已收紧为仅 <当前用户>        （自动修复了最初的卡死故障现场）
  [4] 已把 D:\Work\MacWSL\bin 加到用户 PATH 最前面
  [5] 已新增 macOS 配置档（配置档数 9 -> 10）
  [6] 已写入 Host macos
  [7] 原任务不存在，无需备份 -> 已登记 macOS-VM-Warm
  [8] WARN 连不上（虚拟机没启动）-> 指引执行 start-mac.cmd     ← 新机器的正常状态
  exit 0

scripts\start-mac.cmd   冷启动到 SSH 就绪 27.4 s（客户机 uptime 16 s）

新 shell：where mac -> D:\Work\MacWSL\bin\mac.cmd；mac run sw_vers -> 26.7.5 / 25G450

scripts\verify.ps1      验收 8 项 PASS 8 / FAIL 0
                        集成 4 项全 PASS（WT 配置档、ssh 别名、用户 PATH、自启任务）
```

结论：工具包在空白宿主上可用；唯一需要的外部依赖是「Git 自带的 OpenSSH 10.x」与
`C:\Data\reims-go` 里的虚拟机本体。
