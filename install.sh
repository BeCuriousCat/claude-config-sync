#!/bin/bash
# install.sh - Claude Code 同步脚本安装器
# 用法: ./install.sh

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLIST_NAME="com.user.claude-sync.plist"
PLIST_DEST="$HOME/Library/LaunchAgents/$PLIST_NAME"
LOG_DIR="$HOME/.claude-sync-logs"

echo "============================================"
echo "Claude Code 配置同步脚本 - 安装程序"
echo "============================================"
echo ""

# 1. 检查依赖
echo "[1/5] 检查依赖..."

if ! command -v rsync &> /dev/null; then
    echo "❌ rsync 未安装"
    exit 1
fi
echo "✓ rsync 已安装"

if ! command -v jq &> /dev/null; then
    echo "⚠ jq 未安装（JSON 合并功能将不可用）"
    echo "  安装方法: brew install jq"
else
    echo "✓ jq 已安装"
fi

# 2. 创建日志目录
echo ""
echo "[2/5] 创建日志目录..."
mkdir -p "$LOG_DIR"
echo "✓ 日志目录: $LOG_DIR"

# 3. 配置 NAS 挂载点
echo ""
echo "[3/5] 配置 NAS 挂载点..."
echo ""
echo "请输入 NAS 挂载点路径（默认: /Volumes/claude-sync）"
echo "例如: /Volumes/nas-share-name"
read -p "路径: " nas_path
nas_path=${nas_path:-/Volumes/claude-sync}

# 更新脚本中的挂载点
sed -i '' "s|NAS_MOUNT=.*|NAS_MOUNT=\"$nas_path\"|" "$SCRIPT_DIR/claude-sync.sh"
echo "✓ NAS 挂载点已设置为: $nas_path"

# 4. 安装 launchd 任务
echo ""
echo "[4/5] 安装定时任务..."

# 先卸载旧的（如果存在）
if [[ -f "$PLIST_DEST" ]]; then
    launchctl unload "$PLIST_DEST" 2>/dev/null || true
fi

# 复制新的 plist
cp "$SCRIPT_DIR/$PLIST_NAME" "$PLIST_DEST"
echo "✓ 配置文件已复制到: $PLIST_DEST"

# 询问是否立即加载
echo ""
echo "是否立即启用定时任务？(每天 9:00 和 21:00 自动同步)"
read -p "启用? (y/n): " enable_cron
enable_cron=${enable_cron:-y}

if [[ "$enable_cron" == "y" || "$enable_cron" == "Y" ]]; then
    launchctl load "$PLIST_DEST"
    echo "✓ 定时任务已启用"
else
    echo "⏸ 定时任务未启用，稍后可手动启用:"
    echo "  launchctl load $PLIST_DEST"
fi

# 5. 显示使用说明
echo ""
echo "[5/5] 安装完成！"
echo ""
echo "============================================"
echo "使用说明"
echo "============================================"
echo ""
echo "手动同步命令:"
echo "  $SCRIPT_DIR/claude-sync.sh sync    # 双向同步"
echo "  $SCRIPT_DIR/claude-sync.sh push    # 仅上传"
echo "  $SCRIPT_DIR/claude-sync.sh pull    # 仅下载"
echo "  $SCRIPT_DIR/claude-sync.sh status  # 查看状态"
echo ""
echo "定时任务管理:"
echo "  启用:  launchctl load $PLIST_DEST"
echo "  禁用:  launchctl unload $PLIST_DEST"
echo "  状态:  launchctl list | grep claude-sync"
echo ""
echo "日志位置:"
echo "  $LOG_DIR/sync.log"
echo ""
echo "NAS 挂载:"
echo "  确保同步前 NAS 已挂载到: $nas_path"
echo "  可以通过 Finder > 前往 > 连接服务器 挂载"
echo ""
echo "============================================"

# 询问是否立即测试
echo ""
echo "是否立即测试同步？(需要 NAS 已挂载)"
read -p "测试? (y/n): " test_now
test_now=${test_now:-n}

if [[ "$test_now" == "y" || "$test_now" == "Y" ]]; then
    echo ""
    echo "执行测试同步..."
    "$SCRIPT_DIR/claude-sync.sh" status
fi
