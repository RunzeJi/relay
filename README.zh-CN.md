<div align="center">

<img src="docs/images/icon.png" width="112" alt="Relay 图标">

# Relay

**在你喜欢的编程助手之间自由切换。**<br>
换个地方，接着聊。你的 Skills 也能一起带走。

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111111?logo=apple&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-native-F05138?logo=swift&logoColor=white)
![100% local](https://img.shields.io/badge/100%25-local-2ea44f)
[![MIT License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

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
- **六个工具共享 Skills**：复制前可以预览全文和随附文件，已有的同名 Skill 不会被覆盖。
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

### 下载安装

安装包适用于 Apple 芯片的 Mac。

1. 从 [Releases](https://github.com/RunzeJi/relay/releases) 下载最新版本，把 **Relay.app** 拖进「应用程序」文件夹。
2. Relay 没有经过 Apple 公证，下载后会被 macOS 拦住。在终端运行一次下面的命令，移除下载标记：

   ```sh
   sudo xattr -dr com.apple.quarantine /Applications/Relay.app
   ```

3. 打开 Relay。

> [!NOTE]
> 这条命令只会让 Relay 跳过 Apple 的安全检查，请只对从本仓库下载的版本使用。如果不放心，可以自己构建。

### 从源码构建

在自己电脑上构建的版本可以直接打开，不需要上面的步骤。

```sh
git clone https://github.com/RunzeJi/relay.git
cd relay
./build-app.sh
open Relay.app
```

没有第三方依赖，不用装别的东西。首次打开时，Relay 会用示例数据带你走一遍完整流程。

## 支持的工具

| | 会话 | Skills |
| --- | :---: | :---: |
| Codex | ✅ | ✅ |
| Claude Code | ✅ | ✅ |
| OpenCode | | ✅ |
| Pi | | ✅ |
| Grok Build | | ✅ |
| Antigravity | | ✅ |

## 哪些会带走

| 会迁移 | 不会迁移 |
| --- | --- |
| 你和助手的消息 | 工具调用和结果 |
| 消息顺序和时间 | 图片、文件等附件 |
| 语音模式的文字 | 隐藏推理、登录状态和权限 |

各家工具的调用格式互不相同，硬搬过去可能让新会话打不开，所以 Relay 只搬对话文字。

## 隐私与安全

- **全部在本机完成。** Relay 不联网，不调用模型，也没有统计。
- **不改动原会话。** 每次导入都新建一份，不覆盖任何已有文件。
- **不替你执行。** 恢复命令只会复制到剪贴板，由你决定是否运行。

Skills 可能包含脚本，复制前请确认来源可信。导出的历史记录会尽量遮盖常见密钥，但仍可能遗漏，分享前请自己检查一遍。

## 命令行

不想打开窗口，也可以用 `bridge`。写入类命令默认只预览，加上 `--apply` 才会真正写入。

```sh
# 列出最近的会话
./bridge list --from codex --limit 10

# 把一段会话导入 Claude Code
./bridge import <会话.jsonl> --to claude --project ~/my-app --apply

# 把一个 Skill 复制到另一个工具
./bridge skills --from claude --to codex --name release-notes --apply

# 导出历史记录为 Markdown
./bridge handoff <会话.jsonl> -o 历史记录.md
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

图标来自 [Lobe Icons](https://github.com/lobehub/lobe-icons)（MIT）。

Relay 是独立项目，与上述工具的开发商没有关联。产品名称和商标归各自所有者所有。
