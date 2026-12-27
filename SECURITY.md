# Security and privacy

Use a [private vulnerability report](https://github.com/RunzeJi/relay/security/advisories/new) if that option is enabled. If it is unavailable, ask the maintainer for a private channel without disclosing the issue publicly. Include the revision, macOS and Python versions, and a minimal synthetic example. Never attach live conversations, tokens, credentials, unredacted paths or real Skills.

Relay is a local migration tool. Importing history can affect a future agent session. Verify the source and destination project. Inspect the originals of all Skills, including scripts and attachments. Do not rely on redaction for safe publication. The app does not install clients, run copied scripts, or automatically send conversations to a model.

Before publishing, maintainers should enable private reporting, review repository visibility and branch protection, verify licenses and every screenshot, and inspect the full reachable Git history. Older snapshots may contain retired icons or screenshots. Revoke exposed secrets before any history cleanup. Build releases from a reviewed commit, include LICENSE and notices, use Developer ID signing and notarization for downloadable apps, and publish checksums. Keep system-wide macOS protections enabled. Never use the optional per-bundle download procedure to dismiss a malware or tampering warning.

## 安全反馈

如仓库已启用私密漏洞报告，请通过上方链接提交。否则只询问私密沟通渠道，避免公开披露细节。请提供版本、环境和最小合成样例。不要粘贴真实聊天、凭据、私人路径、原始 Skills 或未处理的截图。导入前核对工程和来源，复制前检查原文件，导出后请按私密资料保管。
