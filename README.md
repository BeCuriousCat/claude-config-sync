# Claude Code Config Sync

Claude Code 配置多云端同步脚本，支持 **NAS / iCloud / Git** 三种同步源，自动检测可用源。

## 特性

- 🔄 **双向同步** - 支持上传、下载、双向同步
- 🎯 **自动源检测** - 按优先级自动选择：NAS > iCloud > Git
- 🔀 **冲突处理** - JSON 文件自动合并
- 💾 **本地备份** - 每次同步前自动备份，保留 7 天
- 📱 **macOS 原生通知** - 同步完成通知

## 快速开始

### 1. 下载脚本

```bash
git clone https://github.com/BeCuriousCat/claude-config-sync.git
cd claude-config-sync
chmod +x claude-sync.sh
```

### 2. 配置同步源

```bash
./claude-sync.sh config
```

按提示配置：
- **NAS 挂载点** - 本地网络 NAS 路径（可选）
- **iCloud 目录** - 默认使用 iCloud Drive
- **Git 仓库** - 可选，用于版本控制

### 3. 执行同步

```bash
# 双向同步（默认）
./claude-sync.sh sync

# 仅上传
./claude-sync.sh push

# 仅下载
./claude-sync.sh pull

# 查看状态
./claude-sync.sh status
```

## 同步源优先级

| 优先级 | 源 | 场景 |
|--------|-----|------|
| 1 | NAS | 在家，本地网络速度快 |
| 2 | iCloud | 离家，云同步可用 |
| 3 | Git | 备选方案 |

## 命令说明

| 命令 | 说明 |
|------|------|
| `sync` | 双向同步（默认） |
| `push` | 仅上传本地配置 |
| `pull` | 仅下载远程配置 |
| `status` | 查看各同步源状态 |
| `config` | 配置同步源 |
| `backup` | 创建本地备份 |

## 同步内容

### 同步的目录
- `skills/` - 自定义技能
- `commands/` - 自定义命令
- `agents/` - 自定义代理
- `rules/` - 自定义规则
- `scripts/` - 脚本文件
- `contexts/` - 上下文配置
- `hooks/` - 钩子脚本

### 同步的文件
- `settings.json` - 主配置文件
- `plugins/installed_plugins.json` - 插件列表

### 不同步（设备特定）
- `transcripts/` - 会话记录
- `cache/` - 缓存
- `history.jsonl` - 命令历史

## 定时同步

运行安装脚本配置 launchd 定时任务（每天 9:00 和 21:00 自动同步）：

```bash
./install.sh
```

手动管理：

```bash
# 启用
launchctl load ~/Library/LaunchAgents/com.user.claude-sync.plist

# 禁用
launchctl unload ~/Library/LaunchAgents/com.user.claude-sync.plist
```

## ⚠️ 安全警告

### 敏感信息

`settings.json` 可能包含敏感信息：
- API 密钥
- 自定义端点 URL
- 权限配置

**建议：**
1. 使用环境变量存储 API 密钥，而非写入 `settings.json`
2. 如必须存储，确保同步目标是私有的
3. **切勿**将 `sync-config.json` 上传到公开仓库

## 文件结构

```
claude-config-sync/
├── claude-sync.sh              # 主脚本
├── install.sh                  # 定时任务安装脚本
├── com.user.claude-sync.plist  # launchd 配置
├── README.md                   # 说明文档
└── .gitignore                  # Git 忽略配置

~/.claude/                      # Claude Code 配置目录
├── skills/
├── commands/
├── agents/
└── settings.json
```

## 依赖

- `rsync` - 文件同步
- `jq` - JSON 解析（可选，用于冲突合并）
- `git` - Git 同步（可选）

## License

MIT
