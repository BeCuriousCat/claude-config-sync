#!/bin/bash
# claude-sync.sh - Claude Code 配置同步脚本 (多云端支持)
# 版本: 2.0.0
# 用法: ./claude-sync.sh [push|pull|sync|status|switch]
#
# 支持多种同步源：
#   - NAS (本地网络)
#   - iCloud Drive (云同步，离家可用)
#   - Git 仓库 (远程)
#
# 自动检测可用源，优先级: NAS > iCloud > Git

set -uo pipefail

# ==================== 配置区域 ====================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/sync-config.json"
CLAUDE_DIR="$HOME/.claude"
LOG_DIR="$HOME/.claude-sync-logs"
DEVICE_NAME=$(hostname -s | tr ' ' '-')

# 默认配置（可通过 sync-config.json 覆盖）
DEFAULT_NAS_MOUNT="/Volumes/claude-sync"
DEFAULT_ICLOUD_DIR="$HOME/Library/Mobile Documents/com~apple~CloudDocs/claude-config"
DEFAULT_GIT_REPO=""  # 可选：Git 仓库 URL

# 需要同步的目录
SYNC_DIRS=(
    "skills"
    "commands"
    "agents"
    "rules"
    "scripts"
    "contexts"
    "hooks"
)

# 需要同步的文件
SYNC_FILES=(
    "settings.json"
    "plugins/installed_plugins.json"
    "plugins/known_marketplaces.json"
)

# 排除模式
EXCLUDE_PATTERNS=(
    "*.log"
    "*.tmp"
    ".DS_Store"
    "*.bak"
    "__pycache__"
    "node_modules"
)

# ==================== 配置加载 ====================

load_config() {
    if [[ -f "$CONFIG_FILE" ]]; then
        # 使用 jq 解析配置
        if command -v jq &> /dev/null; then
            NAS_MOUNT=$(jq -r '.nas_mount // empty' "$CONFIG_FILE" 2>/dev/null || echo "$DEFAULT_NAS_MOUNT")
            ICLOUD_DIR=$(jq -r '.icloud_dir // empty' "$CONFIG_FILE" 2>/dev/null || echo "$DEFAULT_ICLOUD_DIR")
            GIT_REPO=$(jq -r '.git_repo // empty' "$CONFIG_FILE" 2>/dev/null || echo "")
            [[ -z "$NAS_MOUNT" ]] && NAS_MOUNT="$DEFAULT_NAS_MOUNT"
            [[ -z "$ICLOUD_DIR" ]] && ICLOUD_DIR="$DEFAULT_ICLOUD_DIR"
        else
            NAS_MOUNT="$DEFAULT_NAS_MOUNT"
            ICLOUD_DIR="$DEFAULT_ICLOUD_DIR"
            GIT_REPO=""
        fi
    else
        NAS_MOUNT="$DEFAULT_NAS_MOUNT"
        ICLOUD_DIR="$DEFAULT_ICLOUD_DIR"
        GIT_REPO="$DEFAULT_GIT_REPO"
    fi
}

# ==================== 函数定义 ====================

log() {
    local level="$1"
    shift
    local message="$*"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] [$level] $message" | tee -a "$LOG_DIR/sync.log"
}

init_log_dir() {
    mkdir -p "$LOG_DIR"
    find "$LOG_DIR" -name "sync.log" -mtime +30 -delete 2>/dev/null || true
}

# ==================== 同步源检测 ====================

check_nas_available() {
    [[ -d "$NAS_MOUNT" ]] && [[ -w "$NAS_MOUNT" ]] && return 0
    return 1
}

check_icloud_available() {
    if [[ ! -d "$ICLOUD_DIR" ]]; then
        mkdir -p "$ICLOUD_DIR" 2>/dev/null || return 1
    fi
    if [[ -d "$ICLOUD_DIR" ]] && [[ -w "$ICLOUD_DIR" ]]; then
        return 0
    fi
    return 1
}

check_git_available() {
    [[ -n "$GIT_REPO" ]] && command -v git &> /dev/null && return 0
    return 1
}

detect_best_source() {
    local source_type=""
    local source_path=""

    if check_nas_available; then
        source_type="nas"
        source_path="$NAS_MOUNT/claude-config"
    elif check_icloud_available; then
        source_type="icloud"
        source_path="$ICLOUD_DIR"
    elif check_git_available; then
        source_type="git"
        source_path="$GIT_REPO"
    else
        return 1
    fi

    echo "$source_type:$source_path"
}

get_sync_dir() {
    local source_info="$1"
    local source_type=$(echo "$source_info" | cut -d: -f1)
    local source_path=$(echo "$source_info" | cut -d: -f2-)

    case "$source_type" in
        nas|icloud)
            echo "$source_path"
            ;;
        git)
            echo "$SCRIPT_DIR/.git-sync-cache"
            ;;
        *)
            echo ""
            ;;
    esac
}

# ==================== 同步操作 ====================

build_rsync_opts() {
    local opts="-av"
    for pattern in "${EXCLUDE_PATTERNS[@]}"; do
        opts+=" --exclude=$pattern"
    done
    echo "$opts"
}

sync_to_source() {
    local sync_dir="$1"
    local source_type="$2"

    log "INFO" "========== 开始上传同步 [$source_type] =========="

    mkdir -p "$sync_dir/config"

    local rsync_opts=$(build_rsync_opts)

    # 同步目录
    for dir in "${SYNC_DIRS[@]}"; do
        local src="$CLAUDE_DIR/$dir/"
        local dest="$sync_dir/config/$dir/"

        if [[ -d "$src" ]]; then
            mkdir -p "$dest"
            rsync $rsync_opts --delete "$src" "$dest" 2>&1 | grep -v "^sending\|^total size" || true
            log "INFO" "✓ 同步目录: $dir"
        fi
    done

    # 同步文件
    for file in "${SYNC_FILES[@]}"; do
        local src="$CLAUDE_DIR/$file"
        local dest="$sync_dir/config/$file"

        if [[ -f "$src" ]]; then
            mkdir -p "$(dirname "$dest")"
            cp "$src" "$dest"
            log "INFO" "✓ 同步文件: $file"
        fi
    done

    # 记录同步元数据
    cat > "$sync_dir/config/.sync-meta.json" << EOF
{
    "device": "$DEVICE_NAME",
    "timestamp": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
    "source": "$source_type",
    "action": "upload"
}
EOF

    log "INFO" "========== 上传同步完成 =========="
}

sync_from_source() {
    local sync_dir="$1"
    local source_type="$2"

    log "INFO" "========== 开始下载同步 [$source_type] =========="

    if [[ ! -d "$sync_dir/config" ]]; then
        log "WARN" "远程配置不存在，跳过下载"
        return 0
    fi

    local rsync_opts=$(build_rsync_opts)

    # 同步目录
    for dir in "${SYNC_DIRS[@]}"; do
        local src="$sync_dir/config/$dir/"
        local dest="$CLAUDE_DIR/$dir/"

        if [[ -d "$src" ]]; then
            mkdir -p "$dest"
            rsync $rsync_opts "$src" "$dest" 2>&1 | grep -v "^receiving\|^total size" || true
            log "INFO" "✓ 下载目录: $dir"
        fi
    done

    # 同步文件
    for file in "${SYNC_FILES[@]}"; do
        local src="$sync_dir/config/$file"
        local dest="$CLAUDE_DIR/$file"

        if [[ -f "$src" ]]; then
            if [[ ! -f "$dest" ]] || [[ "$src" -nt "$dest" ]]; then
                mkdir -p "$(dirname "$dest")"
                cp "$src" "$dest"
                log "INFO" "✓ 下载文件: $file"
            fi
        fi
    done

    log "INFO" "========== 下载同步完成 =========="
}

# ==================== 冲突检测与解决 ====================

detect_and_resolve_conflicts() {
    local sync_dir="$1"

    if ! command -v jq &> /dev/null; then
        log "WARN" "未安装 jq，跳过冲突检测"
        return 0
    fi

    for file in "${SYNC_FILES[@]}"; do
        local local_file="$CLAUDE_DIR/$file"
        local remote_file="$sync_dir/config/$file"

        if [[ -f "$local_file" ]] && [[ -f "$remote_file" ]]; then
            if ! diff -q "$local_file" "$remote_file" > /dev/null 2>&1; then
                log "WARN" "检测到冲突: $file"

                if [[ "$file" == *.json ]]; then
                    # JSON 深度合并
                    local merged="/tmp/claude-merge-$$.json"
                    if jq -s '.[0] * .[1]' "$remote_file" "$local_file" > "$merged" 2>/dev/null; then
                        cp "$merged" "$local_file"
                        cp "$merged" "$remote_file"
                        rm -f "$merged"
                        log "INFO" "✓ JSON 自动合并: $file"
                    else
                        log "ERROR" "JSON 合并失败，保留本地版本: $file"
                        rm -f "$merged"
                    fi
                fi
            fi
        fi
    done
}

# ==================== 备份 ====================

create_local_backup() {
    local backup_dir="$SCRIPT_DIR/backups"
    local backup_name=$(date '+%Y-%m-%d/%H-%M-%S')
    local backup_path="$backup_dir/$backup_name"

    mkdir -p "$backup_path"

    for dir in "${SYNC_DIRS[@]}"; do
        if [[ -d "$CLAUDE_DIR/$dir" ]]; then
            cp -r "$CLAUDE_DIR/$dir" "$backup_path/"
        fi
    done

    for file in "${SYNC_FILES[@]}"; do
        if [[ -f "$CLAUDE_DIR/$file" ]]; then
            mkdir -p "$backup_path/$(dirname "$file")"
            cp "$CLAUDE_DIR/$file" "$backup_path/$file"
        fi
    done

    log "INFO" "创建本地备份: $backup_path"

    # 清理旧备份
    find "$backup_dir" -type d -mtime +7 -exec rm -rf {} + 2>/dev/null || true
}

# ==================== Git 同步 ====================

git_sync_push() {
    local cache_dir="$SCRIPT_DIR/.git-sync-cache"

    if [[ -z "$GIT_REPO" ]]; then
        log "ERROR" "Git 仓库未配置"
        return 1
    fi

    mkdir -p "$cache_dir"
    cd "$cache_dir"

    # 初始化或更新仓库
    if [[ ! -d ".git" ]]; then
        git clone "$GIT_REPO" . 2>/dev/null || git init
    else
        git pull 2>/dev/null || true
    fi

    # 复制配置到缓存
    mkdir -p config
    for dir in "${SYNC_DIRS[@]}"; do
        [[ -d "$CLAUDE_DIR/$dir" ]] && cp -r "$CLAUDE_DIR/$dir" config/
    done
    for file in "${SYNC_FILES[@]}"; do
        [[ -f "$CLAUDE_DIR/$file" ]] && mkdir -p "config/$(dirname "$file")" && cp "$CLAUDE_DIR/$file" "config/$file"
    done

    # 提交并推送
    git add -A
    git commit -m "Sync from $DEVICE_NAME - $(date '+%Y-%m-%d %H:%M')" 2>/dev/null || true
    git push 2>/dev/null || true

    cd - > /dev/null
    log "INFO" "Git 同步完成"
}

git_sync_pull() {
    local cache_dir="$SCRIPT_DIR/.git-sync-cache"

    if [[ -z "$GIT_REPO" ]]; then
        return 0
    fi

    mkdir -p "$cache_dir"
    cd "$cache_dir"

    if [[ -d ".git" ]]; then
        git pull 2>/dev/null || true

        # 复制配置到本地
        if [[ -d "config" ]]; then
            for dir in "${SYNC_DIRS[@]}"; do
                [[ -d "config/$dir" ]] && mkdir -p "$CLAUDE_DIR/$dir" && cp -r "config/$dir/"* "$CLAUDE_DIR/$dir/" 2>/dev/null || true
            done
            for file in "${SYNC_FILES[@]}"; do
                [[ -f "config/$file" ]] && mkdir -p "$CLAUDE_DIR/$(dirname "$file")" && cp "config/$file" "$CLAUDE_DIR/$file"
            done
        fi
    fi

    cd - > /dev/null
}

# ==================== 状态显示 ====================

show_status() {
    set +e  # 临时禁用 set -e

    echo "========================================"
    echo "Claude Code 配置同步状态 v2.0"
    echo "========================================"
    echo ""
    echo "设备名称: $DEVICE_NAME"
    echo "本地配置: $CLAUDE_DIR"
    echo ""

    # 检查各同步源
    echo "同步源状态:"
    echo "  NAS ($NAS_MOUNT):"
    if check_nas_available; then
        echo "    ✓ 可用"
        local nas_dir="$NAS_MOUNT/claude-config"
        if [[ -f "$nas_dir/config/.sync-meta.json" ]]; then
            echo "    最后同步: $(jq -r '.timestamp' "$nas_dir/config/.sync-meta.json" 2>/dev/null || echo '未知')"
        fi
    else
        echo "    ✗ 不可用 (未挂载)"
    fi

    echo ""
    echo "  iCloud ($ICLOUD_DIR):"
    if check_icloud_available; then
        echo "    ✓ 可用"
        if [[ -f "$ICLOUD_DIR/config/.sync-meta.json" ]]; then
            echo "    最后同步: $(jq -r '.timestamp' "$ICLOUD_DIR/config/.sync-meta.json" 2>/dev/null || echo '未知')"
        fi
    else
        echo "    ✗ 不可用"
    fi

    echo ""
    echo "  Git:"
    if [[ -n "$GIT_REPO" ]]; then
        echo "    已配置: $GIT_REPO"
    else
        echo "    未配置"
    fi

    echo ""
    echo "本地配置大小: $(du -sh "$CLAUDE_DIR" 2>/dev/null | cut -f1)"
    echo ""
    echo "========================================"

    set -e  # 重新启用 set -e
}

# ==================== 配置向导 ====================

configure_sources() {
    echo "========================================"
    echo "Claude Code 同步源配置"
    echo "========================================"
    echo ""

    # NAS 配置
    echo "[1] NAS 本地网络"
    read -p "    NAS 挂载点路径 (默认: $DEFAULT_NAS_MOUNT): " nas_input
    NAS_MOUNT=${nas_input:-$DEFAULT_NAS_MOUNT}

    # iCloud 配置
    echo ""
    echo "[2] iCloud Drive (离家可用)"
    read -p "    iCloud 目录 (默认: $DEFAULT_ICLOUD_DIR): " icloud_input
    ICLOUD_DIR=${icloud_input:-$DEFAULT_ICLOUD_DIR}

    # Git 配置
    echo ""
    echo "[3] Git 仓库 (可选)"
    read -p "    Git 仓库 URL (留空跳过): " git_input
    GIT_REPO="$git_input"

    # 保存配置
    cat > "$CONFIG_FILE" << EOF
{
    "nas_mount": "$NAS_MOUNT",
    "icloud_dir": "$ICLOUD_DIR",
    "git_repo": "$GIT_REPO"
}
EOF

    echo ""
    echo "✓ 配置已保存到: $CONFIG_FILE"
    echo ""

    # 创建 iCloud 目录
    mkdir -p "$ICLOUD_DIR/config"
    echo "✓ iCloud 目录已创建: $ICLOUD_DIR"
}

# ==================== 主流程 ====================

main() {
    local command=${1:-"sync"}

    init_log_dir
    load_config

    case "$command" in
        status)
            show_status
            exit 0
            ;;
        config|setup)
            configure_sources
            exit 0
            ;;
        help|--help|-h)
            echo "用法: $0 [命令]"
            echo ""
            echo "命令:"
            echo "  sync    - 双向同步（自动选择最佳源）"
            echo "  push    - 仅上传"
            echo "  pull    - 仅下载"
            echo "  status  - 查看同步状态"
            echo "  config  - 配置同步源"
            echo "  backup  - 创建本地备份"
            echo "  help    - 显示帮助"
            echo ""
            echo "同步源优先级: NAS > iCloud > Git"
            exit 0
            ;;
        backup)
            create_local_backup
            exit 0
            ;;
    esac

    log "INFO" "============================================"
    log "INFO" "Claude Code 配置同步开始"
    log "INFO" "设备: $DEVICE_NAME | 命令: $command"
    log "INFO" "============================================"

    # 检测最佳同步源
    local source_info=$(detect_best_source)
    if [[ -z "$source_info" ]]; then
        log "ERROR" "没有可用的同步源"
        log "INFO" "提示: 运行 '$0 config' 配置同步源"
        send_notification "同步失败" "没有可用的同步源"
        exit 1
    fi

    local source_type=$(echo "$source_info" | cut -d: -f1)
    local sync_dir=$(get_sync_dir "$source_info")

    log "INFO" "使用同步源: $source_type ($sync_dir)"

    # Git 同步特殊处理
    if [[ "$source_type" == "git" ]]; then
        case "$command" in
            push)
                git_sync_push
                ;;
            pull)
                git_sync_pull
                ;;
            sync|*)
                git_sync_push
                git_sync_pull
                ;;
        esac
        log "INFO" "============================================"
        log "INFO" "Git 同步完成"
        log "INFO" "============================================"
        exit 0
    fi

    # 确保同步目录存在
    mkdir -p "$sync_dir/config"

    # 创建本地备份
    create_local_backup

    # 执行同步
    case "$command" in
        push)
            sync_to_source "$sync_dir" "$source_type"
            ;;
        pull)
            sync_from_source "$sync_dir" "$source_type"
            ;;
        sync|*)
            detect_and_resolve_conflicts "$sync_dir"
            sync_to_source "$sync_dir" "$source_type"
            sync_from_source "$sync_dir" "$source_type"
            ;;
    esac

    log "INFO" "============================================"
    log "INFO" "同步完成 (源: $source_type)"
    log "INFO" "============================================"

    send_notification "同步完成" "已同步到 $source_type"
}

send_notification() {
    local title="$1"
    local message="$2"
    command -v osascript &> /dev/null && osascript -e "display notification \"$message\" with title \"$title\"" 2>/dev/null || true
}

# 执行
main "$@"
