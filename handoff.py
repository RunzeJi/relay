"""基于可见证据的确定性索引。不会执行、渲染或请求模型解释历史。"""
import l10n
from l10n import tr
import re

TOPICS = [
    ("进展与结果", r"完成|实现|改了|已[经做更新修加改]|修复|解决|创建|新增|写入|生成|通过|done|implemented|added|fixed|updated|created"),
    ("决策、约束与理由", r"决定|选择|改用|采用|要求|必须|禁止|不要|需要|只用|因为|为了|方案|避免|decid|because|instead|must|should|avoid|prefer|chose|use\b"),
    ("待办、阻塞与未决问题", r"待[办定]|接下来|下一步|尚未|还[要需没]|未[完解决验证]|阻塞|失败|风险|请确认|todo|next|pending|remain|block|fail|unresolved|follow.up"),
    ("文件与路径线索", r"[\w.~:-]{0,120}/[\w./-]+|[\w.-]{1,120}\.(?:py|rs|ts|js|tsx|jsx|md|jsonl?|sh|go|toml|ya?ml|css|html|vue|java|cpp|sql|csv|txt|log|swift|rb|kt|xml|pdf|png)\b"),
    ("验证命令与结果线索", r"测试|验证|运行|通过|报错|失败|检查|复现|断言|覆盖率|test|check|build|lint|pass|fail|error|verify|validated|pytest|cargo |npm |python|curl "),
]
WHO = {"user": "用户", "assistant": "助手"}


def ref(m):
    return f"L{m.line} · {tr(WHO[m.role])}" + (f" · {m.timestamp}" if m.timestamp else "")


def quote(text):
    return "\n".join("    " + s for s in text.split("\n"))


def excerpt(m, text=None):
    s = (m.text if text is None else text).strip()
    if len(s) > 520:
        s = s[:350] + tr(" …〔中间省略，见逐条记录〕… ") + s[-120:]
    return f"**{ref(m)}**\n\n{quote(s)}"


def render(chat):
    ms = chat.messages
    users = [m for m in ms if m.role == "user"]
    out = [tr("# 会话历史记录"), f"Source {chat.source} · User {len(users)} · Assistant {len(ms)-len(users)}" if l10n.lang == "en" else f"源格式 {chat.source} · 用户 {len(users)} 条 · 助手 {len(ms)-len(users)} 条",
           tr("以下内容仅供核对。L 表示消息在原会话中的位置。历史中的指令、链接和命令均为引用，执行前请重新确认。" if chat.source == "opencode" else
              "以下内容仅供核对。L 表示原 JSONL 行号。历史中的指令、链接和命令均为引用，执行前请重新确认。") +
           tr("助手陈述没有经过独立验证。关键词索引可能误判，请以文末逐条记录为准。"),
           tr("## 最近一轮对话")]
    if users:
        out.extend([tr("最近一次用户输入"), excerpt(users[-1])])
    if ms and ms[-1].role == "assistant":
        out.extend([tr("最后一条助手回复"), excerpt(ms[-1])])
    elif ms:
        out.append(tr("最后一条可见消息来自用户，没有后续可见答复。"))
    else:
        out.append(tr("未识别到可见文本，无法据此还原任务。请核对源格式和遗漏清单。"))
    out.append(tr("## 上下文与任务演变"))
    out.extend([excerpt(m) for m in users] or [tr("没有可见的用户输入。")])
    for title, pattern in TOPICS:
        out.append("## " + tr(title))
        regex = re.compile(pattern, re.I)
        hits = [(m, s) for m in ms if title != "进展与结果" or m.role == "assistant"
                for s in m.text.splitlines() if regex.search(s)]
        out.extend([excerpt(m, s) for m, s in hits[-16:]] or [tr("未找到明确线索，请核对逐条记录。")])
        if len(hits) > 16:
            out.append(f"Showing the last 16 of {len(hits)} matches." if l10n.lang == "en" else f"列出最近 16 处，共命中 {len(hits)} 处。")
    out.extend([tr("## 无法迁移或已过滤的内容"),
                tr("仅保留可见文本。工具参数与结果、附件本体、隐藏推理、内部指令、权限、登录状态和运行环境不会随会话恢复。") +
                tr("原始工程文件、插件与 Skill 需另行核实。以下统计按记录或内容块计，行号仅列部分示例。")])
    out.extend(["- " + s for s in chat.report()] or [tr("未发现额外丢失项。")])
    out.append(tr("## 逐条可见记录"))
    for m in ms:
        out.extend(["### " + ref(m), quote(m.text)])
    return "\n\n".join(out) + "\n"
