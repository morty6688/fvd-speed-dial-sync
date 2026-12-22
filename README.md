# FVD Speed Dial 同步器

[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-orange.svg)](https://github.com/the-shop/mitnc)

[English](README.en.md)

Windows 本地工具。这个目录存放同步器代码。一个 GitHub 私有仓库可保存多个 Chrome 配置的拨号快照和提交历史。

## 开始使用

1. 在 GitHub 创建一个私有仓库并用 README 初始化默认分支，或选一个已有的私有仓库。
2. 安装 GitHub CLI，然后双击 `Start-FvdSync.cmd`。首次使用点「登录 GitHub」完成下方的设备授权。已有登录可点「检查登录」。
3. 填入 `owner/repo`、GitHub 仓库网页链接或 SSH 克隆地址，再选 Chrome 配置。离开输入框或开始预览时，地址会统一显示为 `https://github.com/owner/repo`。
4. 在主电脑点「拨号推送」，核对「差异预览」后点「确定」。在另一台电脑点「拨号拉取」，核对差异，完全退出 Chrome 后点「确定」。也可以点「取消」清空当前预览。

本版按次手动发布和拉取。每次发布预览会读取远端文件 SHA，提交时检查这个版本。两台电脑同时改动时请先看预览，拉取会替换目标配置的拨号和分组。

### GitHub 登录

点「登录 GitHub」会弹出 GitHub CLI 窗口。记下该窗口显示的一次性授权码（形如 `ABCD-EFGH`），按窗口提示按 Enter 打开浏览器，在 [GitHub 设备授权页](https://github.com/login/device) 输入授权码并确认。授权完成后，同步器底部会显示「GitHub 已登录」和账号名。

### 仓库地址

输入框接受以下格式，都会统一为 `https://github.com/owner/repo`。

- 简写 `owner/repo` 或省略协议的 `github.com/owner/repo`
- 网页链接 `https://github.com/owner/repo` 或 HTTPS 克隆地址 `https://github.com/owner/repo.git`
- SSH 克隆地址 `git@github.com:owner/repo.git` 或 `ssh://git@github.com/owner/repo.git`

粘贴分支或文件页面的链接时，工具会提取仓库地址，并使用仓库的默认分支。以上格式都通过当前 GitHub CLI 登录访问私有仓库。

## 配置与快照

同一个私有仓库内，各配置分别使用 `fvd-speed-dial/profiles/Default.json`、`fvd-speed-dial/profiles/Profile 1.json`、`fvd-speed-dial/profiles/Profile 2.json` 等文件。两台电脑要同步同一份快照时，请选目录名相同的配置。点「显示名称」可把 `Profile 1` 显示成 `work profile (Profile 1)`。显示名称保存在本机，GitHub 文件按 Chrome 目录名保存。

升级前，把仓库根目录的 `profiles/` 整个移到 `fvd-speed-dial/profiles/`。如有旧版 `dials.json`，将其移到 `fvd-speed-dial/dials.json`。同步器只读写这个子目录里的快照，其他个人数据可放在同一私有仓库的其他目录下。

所选配置还没有对应快照时，拉取会询问是否预览旧版文件，请先核对它属于哪个配置。要建立分开的文件，从各配置分别执行一次「拨号推送」。

同步内容包括分组、拨号、顺序及远程缩略图配置。本机的缓存图像、屏蔽规则、FVD 设置和 GitHub 凭据存于本机。已匹配的拨号保留本机的点击数和可复用缩略图。Chrome 配置里的 FVD 需要先打开过一次。运行环境需要 Windows PowerShell 5.1、支持通过本地接口加载临时扩展的新版 Chrome，以及 GitHub CLI。

## 回滚

应用拉取或恢复前，工具会备份本机的 FVD IndexedDB。备份位于所选 Chrome 配置目录下的 `FvdSpeedDialSync` 文件夹。

在「恢复本机备份」中选中版本并点「预览恢复」，可以查看拨号的预计新增、修改和删除数量。核对后完全退出 Chrome，再点「确定」。

如果拉取或恢复在替换数据库时中断，完全退出 Chrome，打开「恢复本机备份」并点「修复上次中断」，即可根据本机恢复记录把数据库放回操作前的状态。

## 许可证

同步器代码采用 [MITNC-1.0](LICENSE)。
