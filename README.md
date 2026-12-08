# Queen's Domain — 谏言系统 Mod

为《Queen's Domain（女王魔域）》添加类似《黑暗之魂》的异步联机谏言系统：在地面刻写、阅读和评价留言，通过云端异步同步。

## 下载

| 文件 | 说明 |
| --- | --- |
| [QDSoulsMessages.zip](https://github.com/plankton12138/QueensDomin-mod-SoulsMessages/releases/latest/download/QDSoulsMessages.zip) | Mod 本体 |
| [install_mod.ps1](https://github.com/plankton12138/QueensDomin-mod-SoulsMessages/releases/latest/download/install_mod.ps1) | 一键安装脚本（可选） |
| [uninstall_mod.ps1](https://github.com/plankton12138/QueensDomin-mod-SoulsMessages/releases/latest/download/uninstall_mod.ps1) | 一键卸载脚本（可选） |

## 功能

- 游戏中按 `H` 打开谏言刻写功能；暂停菜单中按 `H` 进入谏言设置
- 世界地面显示他人谏言，靠近后阅读
- 好评 / 差评（自己的谏言不能评价，也不显示具体票数）
- 云端异步同步：精选 / 新鲜 / 随机三池抽样，五种显示密度
- 离线时自动隐藏在线谏言
- 管理自己的谏言：锁定保护、删除，最多 10 条

## 前置要求

- 《Queen's Domain》Steam 版
- **UE4SS v3.0.1**（必须；脚本安装时会自动检测，缺失则自动下载安装）
- 将 `UE4SS.dll`、`dwmapi.dll`、`UE4SS-settings.ini` 放在：
  `QueensDomain\QueensDomain\Binaries\Win64\`

建议在 `UE4SS-settings.ini` 中设置：

```ini
bUseUObjectArrayCache = false
GraphicsAPI = dx11
```

## 安装

### 方式一：脚本安装（推荐）

1. 下载 `QDSoulsMessages.zip` 和 `install_mod.ps1`，放在同一目录。
2. 运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\install_mod.ps1
```

脚本会自动检查 UE4SS v3.0.1；如果未安装，会从 UE4SS 官方 Release 下载并自动安装，然后安装 Mod 并写入 `mods.txt`。

如果已有离线包，可以指定：

```powershell
.\install_mod.ps1 -UE4SSZipPath ".\zDEV-UE4SS_v3.0.1.zip"
```

非默认 Steam 库：

```powershell
.\install_mod.ps1 -GameDir "D:\SteamLibrary\steamapps\common\QueensDomain"
```

### 方式二：手动安装

1. 解压 `QDSoulsMessages.zip`。
2. 把 `QDSoulsMessages` 文件夹放入：
   `QueensDomain\QueensDomain\Binaries\Win64\Mods\`
3. 在 `Mods\mods.txt` 中加入：

```text
QDSoulsMessages : 1
```

4. 启动游戏。

## 默认按键

| 按键 | 功能 |
| --- | --- |
| `H`（游戏中） | 打开谏言刻写功能 |
| `H`（暂停菜单） | 进入谏言设置 |
| `E` | 阅读附近谏言 |
| `J` | 好评 |
| `K` | 差评 |

## 运行日志

- `%LOCALAPPDATA%\QDSoulsMessages\QDSoulsMessages.log`
- `%LOCALAPPDATA%\QDSoulsMessages\ipc\agent.log`

## 卸载

### 脚本卸载（推荐）

1. 下载 `uninstall_mod.ps1`。
2. 运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall_mod.ps1
```

如需同时清除本地身份、设置和日志：

```powershell
.\uninstall_mod.ps1 -PurgeData
```

非默认 Steam 库：

```powershell
.\uninstall_mod.ps1 -GameDir "D:\SteamLibrary\steamapps\common\QueensDomain"
```

### 手动卸载

1. 删除 `Mods\QDSoulsMessages` 文件夹
2. 从 `mods.txt` 删除 `QDSoulsMessages : 1`
3. 可选：删除 `%LOCALAPPDATA%\QDSoulsMessages` 以重置本地身份和设置

## 服务器配置

客户端默认连接：

```text
http://3.149.6.133/qd-api
```

- 自建服务端：见下方「源码与本地开发」
- 修改客户端地址：编辑 `%LOCALAPPDATA%\QDSoulsMessages\settings.json` 中的 `server_url`
- 或设置环境变量 `QD_SERVER_URL`
- 当前使用 HTTP，公网传输未加密；后续建议改为域名 + HTTPS

## 源码与本地开发

| 目录 | 说明 |
| --- | --- |
| `mod/QDSoulsMessages` | UE4SS Mod 源码（Lua + 资源） |
| `mod/QDMessageRecon` | Phase 0 诊断 Probe |
| `client_agent` | C# HTTP sidecar 源码 |
| `server` | Python 标准库后端（SQLite） |
| `scripts` | 构建、部署、安装、卸载脚本 |
| `docs` | 产品设计与逆向记录 |
| `data` | 词库 |

### 本地运行服务端

```powershell
cd server
python app.py
```

默认监听 `127.0.0.1:8787`，数据库在 `server/data/messages.db`。

可用环境变量：

- `QD_HOST`
- `QD_PORT`
- `QD_DB_PATH`
- `QD_LEXICON_PATH`

### 构建 HTTP sidecar

```powershell
powershell -ExecutionPolicy Bypass -File scripts/build_agent.ps1
```

### 部署到游戏目录

```powershell
powershell -ExecutionPolicy Bypass -File scripts/deploy_mod.ps1
```
