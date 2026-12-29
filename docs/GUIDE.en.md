# Relay Guide

[Back to README](../README.md) · [简体中文](GUIDE.md)

- [Sessions](#sessions)
- [Skills](#skills)
- [Folders and environment variables](#folders-and-environment-variables)
- [Storage and safety](#storage-and-safety)
- [Command line](#command-line)
- [Code layout](#code-layout)
- [Tests](#tests)

## Sessions

**Selecting and importing.** Click a title to preview it. Check the box at the start of a row to import it with others, and hold Shift to select a range. Choose the destination at the top. Relay remembers it for each source. Sessions from different tools can be imported together, and the review shows where each one goes. Subtasks are checked separately and never come along with their parent.

**Project.** This is the folder a session resumes in. It defaults to the original project and can be changed in the review. The folder must already exist. The original path appears under the title. If it is gone, Relay explains why it needs a folder before asking you to choose one.

**Thinking.** Some models write reasoning tags such as `<think>` into their replies. Relay shows them as a separate collapsed block and never transfers or exports them.

**Omissions.** An orange notice appears under the title when images, unrecognized records or similar content can't be transferred. Damaged or missing records need an explicit confirmation.

**Titles.** Codex titles are looked up by thread ID in the local index, falling back to the first user message. OpenCode titles come from its database. Press ⌘R after renaming a session.

**Filters.** Main sessions and sessions of unspecified type are shown by default. Check Subtasks to list all of them separately, or Auto Approve to read Codex Guardian records.

**Export.** Save the history as Markdown or as Relay's portable JSONL. The Markdown file contains every message, a keyword index and a list of omissions, with original line numbers. See [HANDOFF.en.md](../examples/HANDOFF.en.md) for a sample. The index matches keywords only and does not prove that a command ran.

### Known limits

- Compacted or rolled-back sessions, and new formats introduced by client updates, may not be restored completely.
- Importing into OpenCode needs the `opencode` command, version 2 or later. If its data still uses the version 1 format, open OpenCode once first. Reading version 1 data works.
- When importing into Claude Code, the project path can't exceed 200 characters or contain emoji and similar characters.
- Wait until the original session has finished replying before you import it.
- The client's own list may not refresh right away. The resume command opens the session directly.

### Shortcuts

| Key | Action |
| --- | --- |
| ↑ ↓ | Move the selection |
| ← → | Close or open subtasks |
| ⌘↩ | Import or copy |
| ⌘F | Search |
| ⌘R | Reload |
| ⌘O | Open a file |
| ⌘, | Settings |

## Skills

Relay works with standalone folders that contain a `SKILL.md`. Files are copied as they are, including scripts. Plugins, built-in skills and account-synced skills are read-only.

| Mark | Meaning |
| --- | --- |
| ✓ | The destination already has a skill with this name |
| Link | Both tools read the same folder, so no copy is needed |
| Lock | Managed by the client, read-only |
| Triangle | Contains links or sensitive files, or has a permission problem |

Names are compared by folder name and by `name` in `SKILL.md`. Instructions, tool names and dependencies differ between tools, so a copied skill may need adjusting.

### Folders

| Tool | Default destination | Other user folders checked | Project folders |
| --- | --- | --- | --- |
| Codex | `~/.codex/skills` | `~/.agents/skills` | `.agents/skills`, `.codex/skills` |
| Claude Code | `~/.claude/skills` | Account-synced folder (read-only) | `.claude/skills` |
| OpenCode | `~/.config/opencode/skills` | `~/.claude/skills`, `~/.agents/skills` | `.opencode/skills`, `.claude/skills`, `.agents/skills` |
| Pi | `~/.pi/agent/skills` | `~/.agents/skills` | `.pi/skills`, `.agents/skills` |
| Grok Build | `~/.cursor/skills` | `~/.agents/skills`, `skills-cursor` (read-only) | `.cursor/skills`, `.agents/skills` |
| Antigravity | `~/.gemini/config/skills` | `~/.agents/skills`, `~/.gemini/skills`, `~/.gemini/antigravity/skills`, `~/.gemini/antigravity-cli/skills` | `.agents/skills`, `.agent/skills` |

After you choose a project, Relay searches from that folder up to the nearest Git root. You can also copy skills into a tool's folder before installing the tool.

These rules follow each tool's documentation: [Codex](https://developers.openai.com/codex/skills/), [Claude Code](https://code.claude.com/docs/en/skills), [OpenCode](https://opencode.ai/docs/skills/), [Pi](https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/skills.md), [Grok Build](https://grok.com/help/customization/skills) and [Antigravity](https://antigravity.google/docs/skills/).

## Folders and environment variables

Relay reads `~/.codex`, `~/.claude` and, for OpenCode sessions, `~/.local/share/opencode` by default. Change them in Settings.

`CODEX_HOME`, `CLAUDE_CONFIG_DIR`, `OPENCODE_CONFIG_DIR`, `XDG_CONFIG_HOME`, `XDG_DATA_HOME` and `PI_CODING_AGENT_DIR` are also supported and must be absolute paths. Apps opened from Finder usually can't see variables set in your shell, so use Settings instead.

## Storage and safety

- Treat imported conversations as untrusted input. Inspect the full project path and source, including voice transcripts. Instructions may influence the destination agent when resumed. The destination may send history to its provider. Confirm the web address before opening any link.
- Relay adds new files under `sessions/YYYY/MM/DD` or `projects/<project>`. OpenCode keeps its sessions in one database, which Relay only opens for reading. To import, Relay runs the installed `opencode session import` with your configuration, plugins and project settings switched off, then reads the session back and compares it. If you updated OpenCode but haven't opened it since, this first run also upgrades its database, just as opening it would. Relay checks source metadata and content on review and write. If export data changes, preview it again. Keep files in a trusted local folder. Shared folders, backups and clipboard synchronization can expose data. Export files start with owner-only permissions, without encryption. Masking is best effort.
- Session limits are 128 MiB per JSONL file, 8 MiB per line and 250,000 lines. The app limits converter replies to 64 MiB. A conversion has a 110-second deadline. Stop a preview or background scan from the sidebar. Reload to restart. A batch stops after the active item, retaining completed files.
- Skills are limited to 10,000 entries, 32 directory levels, 32 MiB per file and 128 MiB per skill. A text preview covers at most the first 512 KiB. Masking and script detection are heuristic. Binary files cannot be previewed. Only copy trusted originals. Review each marked path and acknowledge scripts, executables, binary files, masked previews and truncated previews. The original files retain their contents and executable status. A destination tool may load them automatically.
- Session and skill sources must be regular, unlinked files. Avoid symbolic links and changing the source or destination during transfer. Path checks and exclusive publication reduce accidental overwrites but do not isolate malicious local processes. Different project names can normalize to the same Claude folder. Verify the path in the review.
- Build only trusted source with local Apple tools. The application is not notarized. For disclosure and data handling see [SECURITY.md](../SECURITY.md).

See [Downloaded app](../README.md#downloaded-app).

## Command line

The command line speaks Chinese by default. Put `--lang en` before the subcommand for English.

| Command | Purpose |
| --- | --- |
| `list` | List local session paths |
| `import` | Preview or import one session |
| `skills` | Preview or copy one skill |
| `handoff` | Export the history as Markdown |
| `export` | Export portable JSONL |

`import` and `skills` only preview until you add `--apply`. If records are damaged or missing, `import` also needs `--allow-partial`.

For flagged Skills, review the files first. Copying them requires both `--apply` and `--accept-risk`. The export and handoff commands write immediately. Use a trusted Python interpreter on PATH.

These examples only write to a temporary folder:

```sh
work="$(mktemp -d)" && mkdir "$work/project" &&
  ./bridge --lang en handoff examples/claude.jsonl -o "$work/history.md" &&
  ./bridge --lang en import examples/codex.jsonl --to claude --project "$work/project" --home "$work/claude" --apply &&
  ./bridge --lang en list --from claude --home "$work/claude"
```

Without `--home`, Relay uses your real client folder. For `skills`, set folders with `--source-dir` and `--target-dir`.

## Code layout

| File | Role |
| --- | --- |
| [`mac/`](../mac/) | SwiftUI interface |
| [`desktop.py`](../desktop.py) | JSON interface between the app and the converter |
| [`bridge`](../bridge) | Command line entry point |
| [`history.py`](../history.py) | Reads sessions and extracts visible messages |
| [`native.py`](../native.py) | Writes session files for the destination |
| [`opencode.py`](../opencode.py) | Reads the OpenCode database and imports through its command |
| [`handoff.py`](../handoff.py) | Writes the Markdown history |
| [`titles.py`](../titles.py), [`guardian.py`](../guardian.py) | Session titles, subtasks and Auto Approve records |
| [`discovery.py`](../discovery.py), [`clients.json`](../clients.json) | Finds skills, detects conflicts and defines the supported tools |
| [`storage.py`](../storage.py) | Safe writing and copying |
| [`en.json`](../en.json) | English strings, keyed by Simplified Chinese |

To support another session format, register a reader in `history.py` and a writer in `native.py`.

## Tests

```sh
python3 -B -m unittest discover -s tests   # converter
tests/skills_window.sh                     # Skills window, sample data only
python3 -B tests/native_smoke.py           # reads back in the real clients, needs codex and claude, also covers opencode if installed
```

`native_smoke.py` uses isolated temporary folders and made-up credentials, and sends no messages.

The optional screenshot checks require Pillow. Use synthetic fixtures only.
