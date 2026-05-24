#!/bin/bash

# ==========================================
# 动态检测与挂载 SMB 守护脚本
# ==========================================

CONF_DIR="/etc/smb_monitor"
MOUNTS_CONF="$CONF_DIR/mounts.conf"
CONTAINERS_CONF="$CONF_DIR/containers.conf"
LOG_FILE="/var/log/smb_monitor.log"

log() {
    local msg="$(date '+%Y-%m-%d %H:%M:%S') - $1"
    echo "$msg"
    # 如果运行在后台模式，追加到日志文件
    if [ "$DAEMON_MODE" == "1" ]; then
        echo "$msg" >> "$LOG_FILE"
    fi
}

init_config() {
    if [ ! -d "$CONF_DIR" ]; then
        mkdir -p "$CONF_DIR"
        chmod 700 "$CONF_DIR"
    fi
    touch "$MOUNTS_CONF" "$CONTAINERS_CONF"
    chmod 600 "$MOUNTS_CONF" "$CONTAINERS_CONF"
}

check_dependencies() {
    if ! command -v mount.cifs &> /dev/null; then
        echo "⚠️ 未检测到系统底层的 cifs 挂载组件，正在尝试自动安装 cifs-utils..."
        if command -v apt-get &> /dev/null; then
            apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y cifs-utils
            echo "✅ cifs-utils 自动安装成功。"
        elif command -v yum &> /dev/null; then
            yum install -y cifs-utils
            echo "✅ cifs-utils 自动安装成功。"
        else
            echo "❌ 无法匹配到包管理器，请您手动安装 cifs-utils 依赖包。"
        fi
    fi
}

add_mount() {
    echo "--- 添加 SMB 挂载点 ---"
    read -p "请输入 SMB 服务器 IP 或域名: " ip
    read -p "请输入远程共享目录 (例如 //192.168.1.100/share): " remote_path
    read -p "请输入用户名: " user
    read -s -p "请输入密码: " password
    echo ""
    
    # 使用 -e 启用 readline 以支持 tab 键补全路径
    read -e -p "请输入要挂载到的本地目录: " local_dir
    
    # 移除路径末尾可能多余的斜杠
    local_dir="${local_dir%/}"
    
    if [ ! -d "$local_dir" ]; then
        read -p "本地目录 $local_dir 不存在，是否创建？(y/n) " create_dir
        if [[ "$create_dir" =~ ^[Yy]$ ]]; then
            mkdir -p "$local_dir" || { echo "创建目录失败！"; return; }
            echo "目录已创建。"
        else
            echo "已取消添加挂载点。"
            return
        fi
    fi
    
    # 简单的格式校验
    if [ -z "$ip" ] || [ -z "$remote_path" ] || [ -z "$local_dir" ]; then
        echo "IP、远程目录或本地目录不能为空！"
        return
    fi
    
    echo "$local_dir|$ip|$remote_path|$user|$password" >> "$MOUNTS_CONF"
    echo "挂载点已成功添加！"
}

list_mounts() {
    echo "--- 当前 SMB 挂载配置 ---"
    if [ ! -s "$MOUNTS_CONF" ]; then
        echo "暂无挂载点配置。"
        return 1
    fi
    awk -F '|' '{print NR". 本地目录: "$1", 远程: "$3" (IP: "$2")"}' "$MOUNTS_CONF"
    return 0
}

del_mount() {
    list_mounts || return
    echo ""
    read -p "请输入要删除的挂载点编号: " num
    if [[ "$num" =~ ^[0-9]+$ ]]; then
        # 获取要删除的记录并提取本地目录路径
        local_dir=$(sed -n "${num}p" "$MOUNTS_CONF" | awk -F '|' '{print $1}')
        
        if [ -n "$local_dir" ]; then
            sed -i "${num}d" "$MOUNTS_CONF"
            echo "已成功从配置中删除编号 $num。"
            
            # 自动执行卸载
            if mountpoint -q "$local_dir"; then
                echo "正在自动卸载目录: $local_dir ..."
                umount -l "$local_dir" &>/dev/null
                echo "目录已卸载。"
            fi
            
            # 自动重启容器以刷新挂载状态
            if [ -s "$CONTAINERS_CONF" ]; then
                echo "正在触发容器重启以应用挂载变更..."
                while read -r container; do
                    if [ -n "$container" ]; then
                        echo "Restarting container: $container"
                        docker restart "$container" &>/dev/null
                    fi
                done < "$CONTAINERS_CONF"
            fi
        else
            echo "找不到该编号对应的挂载记录。"
        fi
    else
        echo "无效输入。"
    fi
}

add_container() {
    echo "--- 添加需要重启的 Docker 容器 ---"
    if ! command -v docker &> /dev/null; then
        echo "未检测到 docker 命令，请确认 docker 已安装。"
        return
    fi
    
    mapfile -t containers < <(docker ps -a --format '{{.Names}}')
    if [ ${#containers[@]} -eq 0 ]; then
        echo "当前没有 Docker 容器。"
        return
    fi
    
    for i in "${!containers[@]}"; do
        echo "$((i+1)). ${containers[i]}"
    done
    
    read -p "请输入要添加的容器编号: " num
    if [[ "$num" =~ ^[0-9]+$ ]] && [ "$num" -ge 1 ] && [ "$num" -le "${#containers[@]}" ]; then
        selected_container="${containers[$((num-1))]}"
        if grep -q "^${selected_container}$" "$CONTAINERS_CONF" 2>/dev/null; then
            echo "容器 $selected_container 已在重启列表中。"
        else
            echo "$selected_container" >> "$CONTAINERS_CONF"
            echo "容器 $selected_container 已成功添加到重启列表！"
        fi
    else
        echo "无效编号。"
    fi
}

list_containers() {
    echo "--- 当前配置的需重启容器列表 ---"
    if [ ! -s "$CONTAINERS_CONF" ]; then
        echo "暂无配置。"
        return 1
    fi
    awk '{print NR". "$0}' "$CONTAINERS_CONF"
    return 0
}

del_container() {
    list_containers || return
    echo ""
    read -p "请输入要删除的容器编号: " num
    if [[ "$num" =~ ^[0-9]+$ ]]; then
        sed -i "${num}d" "$CONTAINERS_CONF"
        echo "已成功删除编号 $num 的配置。"
    else
        echo "无效输入。"
    fi
}

install_service() {
    SCRIPT_PATH="/usr/local/bin/smb_monitor.sh"
    
    # 如果脚本不在 /usr/local/bin 中，则复制一份过去
    if [ "$(realpath "$0")" != "$SCRIPT_PATH" ]; then
        cp "$0" "$SCRIPT_PATH"
        chmod +x "$SCRIPT_PATH"
        echo "已将脚本复制到 $SCRIPT_PATH"
    fi

    SERVICE_FILE="/etc/systemd/system/smb-monitor.service"
    cat <<EOF > "$SERVICE_FILE"
[Unit]
Description=Dynamic SMB Monitor and Mounter
After=network-online.target docker.service
Wants=network-online.target docker.service

[Service]
Type=simple
ExecStart=$SCRIPT_PATH --daemon
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable smb-monitor.service
    systemctl start smb-monitor.service
    echo "Systemd 守护进程服务已安装并启动。"
    
    # 配置 logrotate 日志轮转，保留 30 天
    cat <<EOF > /etc/logrotate.d/smb_monitor
$LOG_FILE {
    daily
    rotate 30
    missingok
    notifempty
    compress
    delaycompress
    create 640 root root
}
EOF
    echo "已配置日志轮换规则，日志保留 30 天。"
    echo "你可以使用 systemctl status smb-monitor 检查状态。"
}

uninstall_service() {
    echo "--- 卸载服务与清理脚本 ---"
    read -p "您确定要停止并卸载守护进程服务吗？(y/n) " confirm_svc
    if [[ "$confirm_svc" =~ ^[Yy]$ ]]; then
        systemctl stop smb-monitor.service &>/dev/null
        systemctl disable smb-monitor.service &>/dev/null
        rm -f /etc/systemd/system/smb-monitor.service
        systemctl daemon-reload
        echo "✅ Systemd 服务已停止并卸载。"
        
        if [ -f /etc/logrotate.d/smb_monitor ]; then
            rm -f /etc/logrotate.d/smb_monitor
            echo "✅ 日志轮换规则已移除。"
        fi
    else
        echo "已取消卸载服务。"
        return
    fi
    
    echo ""
    read -p "是否需要彻底删除所有配置文件 (包括账号密码记录)? 路径: $CONF_DIR (y/n) " confirm_conf
    if [[ "$confirm_conf" =~ ^[Yy]$ ]]; then
        rm -rf "$CONF_DIR"
        echo "✅ 配置文件已彻底删除。"
    fi
    
    read -p "是否需要删除运行日志文件? 路径: $LOG_FILE (y/n) " confirm_log
    if [[ "$confirm_log" =~ ^[Yy]$ ]]; then
        rm -f /var/log/smb_monitor.log*
        echo "✅ 日志文件已删除。"
    fi
    
    read -p "是否需要删除安装在系统中的脚本本体? 路径: /usr/local/bin/smb_monitor.sh (y/n) " confirm_script
    if [[ "$confirm_script" =~ ^[Yy]$ ]]; then
        rm -f /usr/local/bin/smb_monitor.sh
        echo "✅ 系统路径下的脚本已删除。"
        echo "⚠️ 提示: 卸载已完成。如果您是通过其他路径启动本脚本的，请随后手动删除当前这个脚本文件。"
    else
        echo "卸载流程完毕！"
    fi
}

# ---------------------------------------------------------
# 守护进程核心逻辑
# ---------------------------------------------------------
daemon_loop() {
    DAEMON_MODE="1"
    declare -A mount_states
    log "SMB Monitor Daemon Started."
    
    while true; do
        need_restart=0
        
        while IFS='|' read -r local_dir ip remote_path user password; do
            [ -z "$local_dir" ] && continue
            
            # 初始化状态为 INIT，解决开机时先启动容器但还未挂载的痛点
            old_state="${mount_states["$local_dir"]:-INIT}"
            new_state="$old_state"
            
            # 第一层：检测 IP 连通性
            if ping -c 1 -W 2 "$ip" &>/dev/null; then
                # 第二层：检查是否已挂载
                if mountpoint -q "$local_dir"; then
                    # 第三层：检查挂载是否假死 (Stale file handle)
                    # 使用 timeout ls 测试，如果卡死 3 秒以上说明连接已经断开了
                    if timeout 3 ls "$local_dir" &>/dev/null; then
                        new_state="ONLINE"
                    else
                        log "Stale mount detected at $local_dir. Forcing unmount."
                        umount -l "$local_dir" &>/dev/null
                        new_state="OFFLINE"
                    fi
                else
                    # 网络通但未挂载，尝试挂载
                    log "Attempting to mount $remote_path to $local_dir (SMB3)..."
                    if mount -t cifs -o "username=$user,password=$password,iocharset=utf8,vers=3.0" "$remote_path" "$local_dir" &>/dev/null; then
                        log "Mount successful."
                        new_state="ONLINE"
                    else
                        log "Mount failed."
                        new_state="OFFLINE"
                    fi
                fi
            else
                # 网络不通
                new_state="OFFLINE"
                # 如果网络不通且系统仍然认为已挂载，则懒卸载以防进程卡死
                if mountpoint -q "$local_dir"; then
                    log "Network to $ip is down. Unmounting $local_dir."
                    umount -l "$local_dir" &>/dev/null
                fi
            fi
            
            # 判断状态转换，触发重启逻辑
            if [ "$old_state" != "$new_state" ]; then
                log "Status changed for $local_dir: $old_state -> $new_state"
                
                # 状态改变时的判断：
                if [ "$old_state" == "INIT" ] && [ "$new_state" == "ONLINE" ]; then
                    need_restart=1
                elif [ "$old_state" == "OFFLINE" ] && [ "$new_state" == "ONLINE" ]; then
                    need_restart=1
                elif [ "$old_state" == "ONLINE" ] && [ "$new_state" == "OFFLINE" ]; then
                    need_restart=1
                fi
                
                # 更新状态
                mount_states["$local_dir"]="$new_state"
            fi
            
        done < "$MOUNTS_CONF"
        
        # 统一重启所有相关容器
        if [ "$need_restart" -eq 1 ]; then
            if [ -s "$CONTAINERS_CONF" ]; then
                log "Triggering container restarts..."
                while read -r container; do
                    if [ -n "$container" ]; then
                        log "Restarting container: $container"
                        docker restart "$container" &>/dev/null
                    fi
                done < "$CONTAINERS_CONF"
            else
                log "No containers configured to restart."
            fi
        fi
        
        # 暂停 10 秒后进行下一次检测
        sleep 10
    done
}

# ---------------------------------------------------------
# 交互式菜单入口
# ---------------------------------------------------------
show_menu() {
    check_dependencies
    init_config
    while true; do
        echo "==================================="
        echo "    SMB 动态挂载与守护服务菜单"
        echo "==================================="
        echo "1. 添加 SMB 挂载点"
        echo "2. 删除 SMB 挂载点"
        echo "3. 查看当前挂载点配置"
        echo "4. 添加需监控重启的 Docker 容器"
        echo "5. 删除需监控重启的 Docker 容器"
        echo "6. 查看目标容器列表"
        echo "7. 安装并启动系统守护服务 (Systemd)"
        echo "8. 卸载系统守护服务"
        echo "0. 退出"
        echo "==================================="
        read -p "请输入选项 (0-8): " choice
        
        case $choice in
            1) add_mount ;;
            2) del_mount ;;
            3) list_mounts ;;
            4) add_container ;;
            5) del_container ;;
            6) list_containers ;;
            7) install_service ;;
            8) uninstall_service ;;
            0) exit 0 ;;
            *) echo "无效选项，请重新输入" ;;
        esac
        echo ""
    done
}

# 如果带参数 --daemon 运行，则进入无限循环守护模式
if [ "$1" == "--daemon" ]; then
    init_config
    daemon_loop
else
    # 交互模式需要 root 权限，因为涉及读写 /etc/ 目录配置及后续可能的挂载操作
    if [ "$EUID" -ne 0 ]; then
        echo "⚠️ 请使用 root 权限运行此脚本 (例如: sudo bash smb_monitor.sh)"
        exit 1
    fi
    show_menu
fi
