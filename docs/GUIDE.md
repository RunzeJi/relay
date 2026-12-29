# Relay 详细文档

[返回 README](../README.zh-CN.md) · [English](GUIDE.en.md)

- [会话](#会话)
- [Skills](#skills)
- [目录与环境变量](#目录与环境变量)
- [存储与安全](#存储与安全)
- [命令行](#命令行)
- [代码结构](#代码结构)
- [测试](#测试)

## 会话

**选择与导入。** 点标题预览，点行首的方框加入批量导入。按住 Shift 可连续选择。在顶部选择目标，Relay 会记住每个来源的目标。不同来源的会话可以一起导入，确认窗口会列出每段会话的去向。子任务需要单独勾选，不会跟着主会话一起导入。

**目标工程。** 决定恢复会话时所在的文件夹，默认是会话原来的工程，可在确认窗口更改。文件夹必须已经存在。标题下方会显示原来的路径，如果它已经不在了，Relay 会先说明原因，再让你选择新的文件夹。

**思考过程。** 有些模型会把 `<think>` 这样的思考标签写进回复里。Relay 会把它们单独折叠显示，不会迁移或导出。

**遗漏提示。** 有图片、无法识别的记录等内容带不走时，标题下方会出现橙色提示。记录有损坏或缺失时，需要勾选确认才能导入。

**会话标题。** Codex 的标题按线程 ID 从本地索引读取，找不到时使用第一条用户消息。OpenCode 的标题来自它的数据库。重命名后按 ⌘R 刷新。

**筛选。** 默认显示主会话和未标明类型的会话。勾选「子任务」可单独列出全部子任务，勾选「自动审批」可查看 Codex Guardian 的只读记录。

**导出。** 可存成 Markdown 历史记录，或 Relay 通用的 JSONL。Markdown 包含逐条消息、关键词索引和遗漏统计，并标注原始行号。样例见 [HANDOFF.zh-Hans.md](../examples/HANDOFF.zh-Hans.md)。索引只匹配关键词，不能证明命令真的执行过。

### 已知限制

- 导入 OpenCode 需要 2 或更新版本的 `opencode` 命令。如果数据还是 1.x 格式，请先打开一次 OpenCode。读取 1.x 数据不受影响。
- 压缩、回滚过的会话，以及客户端更新后的新格式，不一定能完全还原。
- 导入 Claude Code 时，工程路径不能超过 200 个字符，也不能含 emoji 等特殊字符。
- 建议等原会话停止回复后再导入。
- 导入后客户端列表可能不会立即刷新，用恢复命令可以直接打开。

### 快捷键

| 按键 | 作用 |
| --- | --- |
| ↑ ↓ | 切换选中项 |
| ← → | 收起或展开子任务 |
| ⌘↩ | 导入或复制 |
| ⌘F | 搜索 |
| ⌘R | 重新加载 |
| ⌘O | 打开文件 |
| ⌘, | 设置 |

## Skills

Relay 只处理包含 `SKILL.md` 的独立文件夹，文件原样复制，包括脚本。插件、内置 Skills 和账户同步的 Skills 只能查看。

| 标记 | 含义 |
| --- | --- |
| ✓ | 目标已有同名 Skill |
| 链条 | 两端读取同一个文件夹，无需复制 |
| 锁 | 由客户端管理，只读 |
| 三角 | 含链接、敏感文件或有权限问题，不能复制 |

同名判断同时看文件夹名和 `SKILL.md` 里的 `name`。不同工具的指令、工具名和依赖可能不一样，复制后也许需要自己调整。

### 目录

| 工具 | 默认写入位置 | 同时检查的用户目录 | 工程目录 |
| --- | --- | --- | --- |
| Codex | `~/.codex/skills` | `~/.agents/skills` | `.agents/skills`、`.codex/skills` |
| Claude Code | `~/.claude/skills` | 账户同步目录（只读） | `.claude/skills` |
| OpenCode | `~/.config/opencode/skills` | `~/.claude/skills`、`~/.agents/skills` | `.opencode/skills`、`.claude/skills`、`.agents/skills` |
| Pi | `~/.pi/agent/skills` | `~/.agents/skills` | `.pi/skills`、`.agents/skills` |
| Grok Build | `~/.cursor/skills` | `~/.agents/skills`、`skills-cursor`（只读） | `.cursor/skills`、`.agents/skills` |
| Antigravity | `~/.gemini/config/skills` | `~/.agents/skills`、`~/.gemini/skills`、`~/.gemini/antigravity/skills`、`~/.gemini/antigravity-cli/skills` | `.agents/skills`、`.agent/skills` |

选定工程后，会从该文件夹向上查找到最近的 Git 根目录。没有安装某个工具时，也可以先把 Skills 复制到它的目录。

规则参考各工具的文档：[Codex](https://developers.openai.com/codex/skills/)、[Claude Code](https://code.claude.com/docs/en/skills)、[OpenCode](https://opencode.ai/docs/skills/)、[Pi](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/skills.md)、[Grok Build](https://grok.com/help/customization/skills)、[Antigravity](https://antigravity.google/docs/skills/)。

## 目录与环境变量

默认读取 `~/.codex`、`~/.claude`，OpenCode 会话读取 `~/.local/share/opencode`，可在设置中更改。

也支持 `CODEX_HOME`、`CLAUDE_CONFIG_DIR`、`OPENCODE_CONFIG_DIR`、`XDG_CONFIG_HOME`、`XDG_DATA_HOME` 和 `PI_CODING_AGENT_DIR`，需要是绝对路径。从 Finder 打开应用时通常读不到终端里设置的变量，请改用设置。

## 存储与安全

- 将外部会话视为不可信输入。请核对完整工程路径、来源与语音转写。历史指令可能影响恢复后的客户端，客户端可能把历史发送给服务商。打开外链前请核对地址。
- Relay 在 `sessions/YYYY/MM/DD` 或 `projects/<工程>` 中新建文件。OpenCode 的会话都在一个数据库里，Relay 只读取它。导入时，Relay 运行已安装的 `opencode session import`，并关闭你的配置、插件和工程设置，完成后再读回核对。如果更新 OpenCode 后还没打开过，第一次导入会顺带升级它的数据库，和打开它的效果一样。预览和写入时检查源文件元数据与内容。导出前若内容已变化，请重新预览。在可信本地目录操作。共享文件夹、备份及剪贴板同步可能暴露内容。导出默认仅授予当前用户权限，不加密。规则遮盖可能遗漏。
- 会话 JSONL 限 128 MiB、每行 8 MiB、25 万行。应用限制单次转换器返回数据为 64 MiB，转换处理时限为 110 秒。侧栏可停止预览或后台扫描，重新加载可重试。批量写入在当前项结束后停止，已完成的项保留。
- 每个 Skill 最多 1 万个条目、32 层目录、单文件 32 MiB、合计 128 MiB。文本仅预览前 512 KiB，二进制不提供正文预览，脚本识别及遮盖可能遗漏。请检查标记的脚本、可执行文件、二进制及预览被遮盖或截断的原文件，再勾选信任。复制保留原始内容和可执行属性，目标工具可能自动加载。
- 会话文件和 Skill 内文件须为普通文件，避免使用软硬链接。传输期间请勿改动源文件或目标目录。路径检查和排他发布不能隔离恶意本地进程。不同工程名可能映射到同一 Claude 目录，请核对确认单。
- 仅用本机 Apple 开发工具构建可信源码。应用未经公证。安全反馈和数据处理见 [SECURITY.md](../SECURITY.md)。

参见 [下载的应用](../README.zh-CN.md#下载的应用)。

## 命令行

命令行默认使用中文，`--lang en` 切换为英文，要放在子命令前面。

| 命令 | 作用 |
| --- | --- |
| `list` | 列出本地会话路径 |
| `import` | 预览或导入一段会话 |
| `skills` | 预览或复制一个 Skill |
| `handoff` | 导出历史记录为 Markdown |
| `export` | 导出通用 JSONL |

`import` 和 `skills` 默认只预览，加 `--apply` 才写入。记录有损坏或缺失时，`import` 还需要 `--allow-partial`。

复制标记的 Skill 时请先审阅，需要同时指定 `--apply` 和 `--accept-risk`。导出命令直接写入。请使用 PATH 中可信的 Python。

```sh
work="$(mktemp -d)" && mkdir "$work/project" &&
  ./bridge handoff examples/codex.jsonl -o "$work/历史记录.md" &&
  ./bridge import examples/codex.jsonl --to claude --project "$work/project" --home "$work/claude" --apply &&
  ./bridge list --from claude --home "$work/claude"
```

去掉 `--home` 就会使用真实的客户端目录。`skills` 可用 `--source-dir` 和 `--target-dir` 指定目录。

## 代码结构

| 文件 | 职责 |
| --- | --- |
| [`mac/`](../mac/) | SwiftUI 界面 |
| [`desktop.py`](../desktop.py) | 界面与转换器之间的 JSON 接口 |
| [`bridge`](../bridge) | 命令行入口 |
| [`history.py`](../history.py) | 读取会话，提取可见消息 |
| [`native.py`](../native.py) | 生成目标工具的会话文件 |
| [`opencode.py`](../opencode.py) | 读取 OpenCode 数据库，并通过它的命令导入 |
| [`handoff.py`](../handoff.py) | 生成 Markdown 历史记录 |
| [`titles.py`](../titles.py)、[`guardian.py`](../guardian.py) | 会话标题、子任务和自动审批记录 |
| [`discovery.py`](../discovery.py)、[`clients.json`](../clients.json) | 查找 Skills、判断冲突、定义支持的工具 |
| [`storage.py`](../storage.py) | 安全写入与复制 |
| [`en.json`](../en.json) | 英文翻译，以简体中文为键 |

要支持新的会话格式，在 `history.py` 注册读取器，在 `native.py` 注册写入器。

## 测试

```sh
python3 -B -m unittest discover -s tests   # 转换器
tests/skills_window.sh                     # Skills 窗口，只用示例数据
python3 -B tests/native_smoke.py           # 真实客户端读回，需已安装 codex 和 claude，装有 opencode 时一并测试
```

`native_smoke.py` 使用隔离的临时目录和虚构凭据，不会发送消息。

可选截图检查需要 Pillow。请只使用合成样本。
