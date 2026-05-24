# SMB Dynamic Monitor & Auto-Mounter

这是一个基于 Bash 编写的轻量级 SMB 挂载状态监控与容器联动守护脚本。专为解决宿主机 SMB 挂载点掉线、假死以及机器重启时容器启动早于网络挂载等痛点而设计。

## 🌟 核心特性

- **纯原生脚本**：无需额外安装 Autofs 或修改 fstab，极低资源占用。
- **动态状态机**：精准追踪 `INIT -> ONLINE`、`OFFLINE -> ONLINE`、`ONLINE -> OFFLINE` 状态转换。
- **开机挂载闭环**：完美解决开机时 Docker 优先启动导致容器媒体库为空的问题（首次挂载成功即刻触发容器重启刷新环境）。
- **防假死保护**：运用 `timeout ls` 机制探测由于断网造成的 `Stale file handle`（陈旧的文件句柄）并自动触发懒卸载 (`umount -l`)。
- **交互式管理**：提供友好的 CLI 菜单，支持自动探测存在的 Docker 容器，告别手打拼写错误。
- **完善的日志系统**：支持单独输出日志至 `/var/log/smb_monitor.log`，并自动配置 `logrotate` 进行 30 天滚动轮换。
- **彻底卸载无残留**：一键彻底清理服务、配置、日志和自身二进制文件。

## 🚀 快速开始

### 运行环境
- Linux 系统 (支持 Systemd)
- 具有 root 或 sudo 权限
- 已安装 Docker (如需联动容器重启)
- 已安装 `cifs-utils` (用于执行 SMB 挂载操作)

### 使用方法

1. 获取脚本并赋予执行权限：
   ```bash
   chmod +x smb_monitor.sh
   ```

2. 启动交互式管理菜单：
   ```bash
   sudo bash smb_monitor.sh
   ```

3. 按照屏幕提示进行配置：
   - 输入 `1`：添加你的 SMB 服务器配置与挂载点。
   - 输入 `4`：选择当挂载状态改变时，需要重启的容器（如 jellyfin, plex）。
   - 输入 `7`：一键安装 Systemd 守护进程并在后台启动监控。

### 停止与卸载

运行菜单，选择选项 `8` 即可进入交互式深度清理流程，你可以选择仅停止服务，或彻底清除包括密码在内的所有配置与日志。

## 📁 目录及文件说明

- `/etc/smb_monitor/`: 配置文件默认存放目录 (权限 700)。
- `/usr/local/bin/smb_monitor.sh`: 安装服务后脚本所在路径。
- `/var/log/smb_monitor.log`: 守护进程的运行日志。
- `/etc/logrotate.d/smb_monitor`: 日志轮转规则配置。

## ⚠️ 安全说明

该脚本需要在配置文件中保存 SMB 挂载密码，配置文件目录及其内容的权限均被严格限制为只有 `root` 用户可读写（`600` / `700`）。请妥善保管你的 root 权限。
