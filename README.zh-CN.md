<div align="center">

<img src="docs/images/icon.png" width="112" alt="Relay 图标">

# Relay

**在你喜欢的编程助手之间自由切换。**<br>
换个地方，接着聊。你的 Skills 也能一起带走。

macOS 14+ · SwiftUI · [MIT](LICENSE)

[English](README.md) · [快速开始](#快速开始) · [详细文档](docs/GUIDE.md) · [反馈问题](https://github.com/RunzeJi/relay/issues)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/sessions-zh-dark.png">
  <img src="docs/images/sessions-zh-light.png" width="860" alt="Relay 会话页，左侧是会话列表，右侧是对话预览">
</picture>

</div>

## 为什么用 Relay ？

你在一个工具里聊了两个小时，想换另一个接着做，却只能从头解释一遍。Skills 也一样，写好了，只在一个地方能用。

Relay 把对话和 Skills 从一个工具搬到另一个。选中，确认，继续。

## 功能

- **接着聊**：把 Codex 的会话导入 Claude Code，或者反过来。导入后复制一条命令，就能在终端里继续。
- **一次搬多个**：勾选多段会话或多个 Skills，一次确认，逐个处理。某一项失败不影响其他项。
- **六个工具共享 Skills**：复制前可预览文本并核对标记文件，已有的同名 Skill 不会被覆盖。
- **先看清楚，再动手**：确认窗口写明从哪来、到哪去。有内容带不走时会直接提示。
- **找得到**：两边的会话放在同一个列表里，可以搜索、筛选和排序，子任务像 Finder 文件夹一样展开。
- **随时导出**：把历史记录存成 Markdown。
- **原生 Mac 应用**：SwiftUI 编写，支持深色模式、键盘操作和中英文界面。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/skills-zh-dark.png">
  <img src="docs/images/skills-zh-light.png" width="860" alt="Relay 的 Skills 页，已勾选三个 Skills">
</picture>

## 快速开始

需要 macOS 14 或更高版本，以及 Apple 命令行工具（Relay 用到其中的 Python）：

```sh
xcode-select --install
```

### 从源码构建

请先核对源码和构建脚本，只在可信目录中使用自己的开发工具构建。当前仅提供源码。本机构建使用临时签名，未经 Apple 公证。请保留 macOS 的安全检查。

```sh
git clone https://github.com/RunzeJi/relay.git
cd relay
./build-app.sh
open Relay.app
```

转换器只依赖 Python 标准库，可选的截图检查需要 Pillow。首次打开时，Relay 会用示例数据带你走一遍完整流程。

### 可选故障排查：已核验的下载副本

优先从可信源码构建。已有下载副本时，先按 [Apple 的安全打开说明](https://support.apple.com/zh-cn/102445) 正常打开，必要时查看“系统设置 → 隐私与安全性”提供的选项。**若系统报告恶意软件、应用损坏、签名无效或被篡改，请停止操作。** 以下命令不能修复这些问题。

只有你本人已通过独立可信渠道核验发布者和文件完整性（例如对照经认证的签名或校验值）、确认下方路径为实际应用且不是链接，并明确接受失去该副本下载隔离保护的风险时，才可考虑以下可选步骤。无法核验就不要执行。

```sh
sudo xattr -dr com.apple.quarantine "/Applications/Relay.app"
```

该命令使用管理员权限，递归移除这一份应用包及其内部文件的隔离标记。请先核验整个应用包，不要用于符号链接、其他目录或通配路径。若失败，请改用可信源码构建。

## 支持的工具

| | 会话 | Skills |
| --- | :---: | :---: |
| Codex | ✅ | ✅ |
| Claude Code | ✅ | ✅ |
| OpenCode | 即将支持 | ✅ |
| Pi | 即将支持 | ✅ |
| Grok Build | 即将支持 | ✅ |
| Antigravity | 即将支持 | ✅ |
| 更多工具 | 正在路上 | 正在路上 |

## 哪些会带走

| 会迁移 | 不会迁移 |
| --- | --- |
| 你和助手的消息 | 工具调用和结果 |
| 消息顺序和时间 | 图片、文件等附件 |
| 语音模式的文字 | 隐藏推理、登录状态和权限 |

各家工具的调用格式互不相同，硬搬过去可能让新会话打不开，所以 Relay 只搬对话文字。

## 隐私与安全

- Relay 在本机处理会话，不调用模型或收集分析数据。确认外链后会打开浏览器。恢复会话时，目标客户端可能把历史发送给服务商。
- 只导入可信文件。继续对话前请核对目标、原工程路径和历史指令。Relay 新建文件，不执行历史中的命令。
- 剪贴板和导出文件可能包含私人路径、语音转写和密钥。遮盖规则可能遗漏，请在分享前检查全文。剪贴板内容可能同步到其他设备。
- Skills 原样复制，可能带有脚本和未识别的凭据。每个文件最多预览 512 KiB。确认前请检查标记的原文件。详见[限制和防护](docs/GUIDE.md#存储与安全)及[安全反馈](SECURITY.md)。

## 命令行

`import` 和 `skills` 默认仅预览，核对后才加 `--apply`。`handoff` 和 `export` 会直接写入指定的新文件。以下示例使用合成数据和临时工程。

```sh
work="$(mktemp -d)" && mkdir "$work/project" &&
  ./bridge import examples/codex.jsonl --to claude --project "$work/project" --home "$work/claude" &&
  ./bridge handoff examples/claude.jsonl -o "$work/history.md"
./bridge skills --help
```

更多用法见[详细文档](docs/GUIDE.md#命令行)。

## 参与开发

界面用 SwiftUI，转换部分是只依赖标准库的 Python，两者通过标准输入输出传递 JSON。

```sh
python3 -B -m unittest discover -s tests   # 运行测试
./build-app.sh                             # 重新构建
```

欢迎提交 [Issue](https://github.com/RunzeJi/relay/issues) 和 Pull Request。代码结构见[详细文档](docs/GUIDE.md#代码结构)。

## 许可证

[MIT](LICENSE)

## 致谢

Relay 使用原创应用图标。客户端图标来自 [Lobe Icons](https://github.com/lobehub/lobe-icons)（[MIT 许可](mac/Brands/LICENSE)、[来源记录](mac/Brands/SOURCES.txt)）。产品名称仅用于说明兼容性，权利归各自所有者。Relay 是独立项目，未获各厂商背书，也不声称拥有特殊商标授权。详见[相关声明](THIRD_PARTY_NOTICES.md)。
