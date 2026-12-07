# 如何在 Linux 下运行《学园偶像大师》游戏

**简体中文** · [English](README.en.md) · [日本語](README.ja.md)

![演示图片](images/example.jpg)

## 那么你要改什么呢？

使用脚本与配置前，你需要根据本机环境修改以下：

* `dmmgameplayer-uri`：Bottle 名不同则修改 `DMM_BOTTLE` 默认值；runner 不同则修改 `runner` 路径；DMM 安装位置不同则修改 `DMMGamePlayer.exe` 路径。

* `Gakumas.cmd`：工具目录不同则修改 `DRIVER` 和 `LAUNCHER`；驱动名变化则同步修改驱动文件名、所有服务名及注册表服务路径。

* `GakumasDirectLauncher.cmd`：DMM 日志位置不同则修改 `LOG`。

* Bottles 快捷方式：按实际工具目录设置参数 `/d /c "C:\GakumasTools\Gakumas.cmd"`，保留路径引号。

* 游戏目录符号链接与 Flatpak 目录权限：改为实际 NTFS 游戏目录。

---

## 本文要解决的问题

1. **驱动加载**：学马有一个反调试驱动 `usrdrv017764.sys` ，未配置时游戏直接调用 `NtLoadDriver` 加载 `usrdrv017764.sys` 无法启动。必须在同一 Wine 会话中先通过 SCM（`sc.exe` / `winedevice`）预加载原始驱动至 `RUNNING` 状态。

2. **外部浏览器登录无响应**：用 `flatpak run` 转发 `dmmgameplayer://` 回调会开启新沙箱，导致与原 DMM 主窗口单实例通信失败。必须使用 `flatpak enter` 进入 DMM 所在的现有沙箱，并清理继承的失效 Wine 内部套接字变量。

3. **日常免 DMM 一键启动**：DMM 的 Play Assist 存在兼容性报错，因此使用脚本解析 DMM 日志 `dll.log` 中缓存的最新启动参数直接拉起游戏。

4. **共享 NTFS 的游戏文件**：复用 Windows 安装的游戏文件并对 Bottles 沙箱开放。

---

本文使用的环境是 Bottles (Flatpak `com.usebottles.bottles`) 与 `DW-Proton`。

## Bottle 基础环境配置

### 安装 DMM Game Player

首先创建 Bottle （假设为 `DMMGamePlayer`）。

1. 在 Bottle 详情的 `依赖项` 中安装 `webview2` `powershell` 与 `vcredist2022`。

2. 修改 pwsh。找到 Bottle 所存放文件的文件夹，找到 `drive_c/Program Files/PowerShell/7/profile.ps1`。

备份并修改:

找到 `Function Get-CIMInstance` ，修改为：

```powershell
# Modify
Function Get-CIMInstance (
    [parameter(mandatory)]
    [string]$classname,
    [string[]]$property="*",
    [string]$filter
)
{
    if ($classname -ieq "Win32_Process") {
        Get-Process | ForEach-Object {
            [PSCustomObject]@{
                ProcessId = $_.Id
                Name = $_.ProcessName + ".exe"
                Path = $_.Path
            }
        }
        return
    }

    Get-WMIObject $classname -property $property -filter $filter
}
```

3. 在 <https://player.games.dmm.com/> 下载并安装。可能需要日本地区的 VPN，可能需要修改 User-Agent。

在目标 Bottle（本文以 `DMMGamePlayer` 为例）中安装好 DMM GAMES PLAYER 及所需基础运行库后，需完成以下环境配置：

1. **环境变量**：

* 设置 `WINE_SERVICES_SESSION0=1`（确保 `services.exe` 与 `winedevice.exe` 运行在 Windows Session 0）。
* 将 `WINEPATH` 指向当前 Runner 自带的 ICU Windows DLL 目录：
```text
Z:\home\<你的用户名>\.var\app\com.usebottles.bottles\data\bottles\runners\DW-Proton Latest\files\lib\wine\icu\x86_64-windows
```

2. **DLL Overrides**：
* 设置 `icu=b`（使用内置 ICU，规避 DMM Play Assist 的 ICU 初始化崩溃）。

3. **导出 Standalone 环境脚本**：
* 外部浏览器回调脚本依赖 Bottles 生成的 `standalone` 环境文件。若 Bottle 根目录下尚无该文件，请先通过 Bottles CLI `flatpak run --command=bottles-cli com.usebottles.bottles standalone -b <BOTTLE_NAME>` 生成 standalone 环境导出 。

> **注意**：修改影响会话初始化的环境变量后，应正常关闭 Bottle 内的所有程序再重新启动，切勿在游戏运行期间强杀 `wineserver`。

## 修复 DMM 外部浏览器登录回调

需要在 xdg-mime 中注册程序将 `dmmgameplayer://` 协议传入 Bottles 中的 DMM Game Player。

将自定义转发脚本放置在 `~/.local/bin/dmmgameplayer-uri`（赋予 `700` 权限），并创建 `~/.local/share/applications/dmmgameplayer.desktop`：

```ini
[Desktop Entry]
Type=Application
Name=DMM GAMES PLAYER
Exec=/home/<你的用户名>/.local/bin/dmmgameplayer-uri %u
MimeType=x-scheme-handler/dmmgameplayer;
NoDisplay=true
Terminal=false
```

注册并验证协议关联：

```bash
xdg-mime default dmmgameplayer.desktop x-scheme-handler/dmmgameplayer
xdg-mime query default x-scheme-handler/dmmgameplayer
```

然后在 DMM Game Player 点击登录并在外部浏览器中登录。

现在你成功登录了 DMM Game Player。请下载学马游戏并启动一次。大概率会出现 Play Assist 报错退出的问题。

## 驱动预加载与免 DMM 启动链

首先提取驱动，游戏启动时释放的驱动位于 `C:\windows\system32\usrdrv017764.sys`（退出后可能被清理）。你需要从中提取完整副本，复制到 Bottle 内的 `C:\GakumasTools\usrdrv017764.sys`：

* **SHA-256**：`64035e86735d0c01e0eb0862def6a48f012ec0a8e701874092ee1506ab65d273`

然后，统一将 `Gakumas.cmd` 与 `GakumasDirectLauncher.cmd` 根据实际环境修改并统一放入 `C:\GakumasTools\`。

## 配置 Bottles 快捷启动入口

在 `DMMGamePlayer` Bottle 中添加程序入口：

* **名称**：`Gakumas`

* **可执行文件**：`drive_c/windows/system32/cmd.exe`

* **启动参数（必须为路径加上英文双引号）**：

```text
/d /c "C:\GakumasTools\Gakumas.cmd"
```

可在 Bottles 该程序条目的启动选项中开启隐藏控制台。

---

## 注意事项

1. 若通过命令行调用已保存的程序条目，应使用标准 `flatpak run --command=bottles-cli` 命令（切勿在缺乏 Xdp typelib 环境的 GUI 沙箱内直接盲调 CLI，也不要在已有 Wine 会话运行时随意另开 `flatpak run` 沙箱作服务）：

```bash
flatpak run --command=bottles-cli com.usebottles.bottles run -b DMMGamePlayer -p Gakumas
```

（待补充）

---

## 之后

现在你成功安装了学马仕！以后想要启动，打开 Bottles -> 点击 Gakumas 即可。

当缓存的认证参数过期导致进游戏提示认证失败时，在原 Bottle 中打开 **DMM**，点击一次游戏启动以刷新启动记录（即使 Play Assist 报错退出也只需确认 `drive_c/users/steamuser/AppData/Roaming/dmmgameplayer5/logs/dll.log` 日志已更新），随后重新点击 **Gakumas** 快捷方式即可。

如果游戏需要更新，请打开 DMM Game Player 更新。

---

## （可选） 挂载 NTFS 中的游戏

最近硬盘仍然很贵，如果要复用 Windows 下安装的学马游戏。直接复用 Windows 分区中已安装的学马游戏本体时，最稳妥的做法是保持 Wine 内部的 Windows 路径不变，让 `gakumas/`  文件夹通过 Linux 符号链接指向 NTFS 挂载目录。

### 1. 挂载 NTFS 分区

这里不再赘述，请阅览网上的其他经验教程。

### 2. 授予 Flatpak 最小目录权限

考虑到 Flatpak 的沙箱限制，需要单独向 Bottles 开放 NTFS 上的游戏子目录：

```bash
flatpak override --user \
  --filesystem='/mnt/ntfs/gakumas' \
  com.usebottles.bottles
```

### 3. 建立 Bottle 内符号链接

默认使用 `C:\users\steamuser\gakumas`。将原本地目录备份或移除后，将 `drive_c/users/steamuser/gakumas` 软链接至 `/mnt/ntfs/gakumas` 即可直接沿用原 Windows 路径，无需修改 DMM 安装配置或另分配盘符。

---

### 故障排查表

| 故障现象 | 优先检查项 |
| --- | --- |
| **CMD 提示 `C:GakumasToolsGakumas.cmd` 无法识别** | 检查 Bottles 程序入口的启动参数是否漏掉了英文双引号及是否存在转义异常。 |
| **CMD 返回 0，但游戏进程很快消失** | **切勿仅凭返回码 0 判断成功**。检查同一会话内 `usrdrv017764` 是否真正达到 `RUNNING`，并结合 `Player.log` 与实际画面确认。 |
| **SCM 报 RPC 1726 或服务路径不符** | 检查是否跨了不同的 Flatpak 沙箱（应在原沙箱内执行），核对 Prefix 与注册表 `ImagePath`，切勿在运行中自动删除重建服务。 |
| **网页认证成功，但 DMM 主窗口无响应** | 运行 `~/.local/bin/dmmgameplayer-uri --check` 核对目标 PID 与 Prefix，确认是通过 `flatpak enter` 进入现有沙箱且已清除失效的 `WINESERVERSOCKET` 变量。 |
| **游戏内提示认证失败** | 缓存记录可解析不代表 Token 仍有效，打开同一 Bottle 的 DMM 重新触发一次启动以刷新 `dll.log`。检查 `drive_c/users/steamuser/AppData/Roaming/dmmgameplayer5/logs/dll.log` 内是否有类似 `Execute of:: gakumas exe: C:\\users\\steamuser\\gakumas\\gakumas.exe dir:C:\\users\\steamuser\\gakumas arg:/viewer_id=1234 /onetime_token=12345678 /open_id=123456 /pf_access_token=1234567890 admin: true` 的日志 |
