<div align="center">

<img src="docs/images/icon.png" width="112" alt="Relay icon">

# Relay

**Move between your favorite harnesses.**<br>
Pick up right where you left off. You can also copy your skills.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111111?logo=apple&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-native-F05138?logo=swift&logoColor=white)
![100% local](https://img.shields.io/badge/100%25-local-2ea44f)
[![MIT License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[简体中文](README.zh-CN.md) · [Quick start](#quick-start) · [Guide](docs/GUIDE.en.md) · [Issues](https://github.com/RunzeJi/relay/issues)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/sessions-en-dark.png">
  <img src="docs/images/sessions-en-light.png" width="860" alt="Relay showing a list of sessions and a conversation preview">
</picture>

</div>

## Why Relay?

You spend two hours in one coding agent, want to continue in another, and have to explain everything again. Skills have the same problem: you write one, and it only works in one place.

Relay carries conversations and skills across. Pick, confirm, keep going.

## Features

- **Keep the conversation.** Import a Codex session into Claude Code, or the other way around. Then copy one command to continue in Terminal.
- **Move several at once.** Check any number of sessions or skills and confirm once. Each is handled separately, so one failure never stops the rest.
- **Share skills across six tools.** Read the full text and bundled files first. Existing skills with the same name are never replaced.
- **See it before it happens.** The review shows where everything comes from and where it goes. Relay tells you when something can't come along.
- **Find anything.** Sessions from both tools share one list with search, filters and sorting. Subtasks open like folders in Finder.
- **Export any time.** Save a session's history as Markdown.
- **A real Mac app.** Built with SwiftUI, with dark mode, keyboard navigation, and English and Chinese interfaces.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/skills-en-dark.png">
  <img src="docs/images/skills-en-light.png" width="860" alt="The Skills page with three skills checked">
</picture>

## Quick start

You need macOS 14 or later and Apple's command line tools, which include the Python that Relay uses:

```sh
xcode-select --install
```

### Download

The prebuilt app is for Apple silicon.

1. Get the latest build from [Releases](https://github.com/RunzeJi/relay/releases) and move **Relay.app** to your Applications folder.
2. Relay isn't notarized by Apple, so macOS blocks downloaded copies. Remove the download flag once:

   ```sh
   sudo xattr -dr com.apple.quarantine /Applications/Relay.app
   ```

3. Open Relay.

> [!NOTE]
> This skips Apple's malware check for Relay only. Run it only on a copy you downloaded from this repository. If you'd rather not, build it yourself.

### Build from source

An app you build on your own Mac opens without the step above.

```sh
git clone https://github.com/RunzeJi/relay.git
cd relay
./build-app.sh
open Relay.app
```

There are no third-party dependencies. On first launch, Relay walks you through the whole flow with sample data.

## Supported tools

| | Sessions | Skills |
| --- | :---: | :---: |
| Codex | ✅ | ✅ |
| Claude Code | ✅ | ✅ |
| OpenCode | | ✅ |
| Pi | | ✅ |
| Grok Build | | ✅ |
| Antigravity | | ✅ |

## What comes along

| Transferred | Not transferred |
| --- | --- |
| Your messages and the replies | Tool calls and results |
| Message order and time | Images, files and other attachments |
| Text from voice mode | Hidden reasoning, sign-ins and permissions |

Every tool records its calls differently, and forcing them across could leave a session that won't open. Relay moves the conversation text only.

## Privacy and safety

- **Everything stays on your Mac.** Relay makes no network requests, calls no models and collects no analytics.
- **Your originals are untouched.** Every import creates a new session. Existing files are never overwritten.
- **Nothing runs on its own.** Relay copies the resume command to your clipboard. Running it is up to you.

Skills can contain scripts, so only copy ones you trust. Exports mask common secrets on a best-effort basis. Check them before you share.

## Command line

Prefer the terminal? Use `bridge`. `import` and `skills` only preview until you add `--apply`.

```sh
# List recent sessions
./bridge --lang en list --from codex --limit 10

# Import a session into Claude Code
./bridge --lang en import <session.jsonl> --to claude --project ~/my-app --apply

# Copy a skill to another tool
./bridge --lang en skills --from claude --to codex --name release-notes --apply

# Export the history as Markdown
./bridge --lang en handoff <session.jsonl> -o history.md
```

See the [guide](docs/GUIDE.en.md#command-line) for more.

## Contributing

The interface is SwiftUI. The converter is Python with only the standard library. They exchange JSON over standard input and output.

```sh
python3 -B -m unittest discover -s tests   # run the tests
./build-app.sh                             # rebuild the app
```

[Issues](https://github.com/RunzeJi/relay/issues) and pull requests are welcome. The [guide](docs/GUIDE.en.md#code-layout) explains the code layout.

## License

[MIT](LICENSE)

## Credits

Icons come from [Lobe Icons](https://github.com/lobehub/lobe-icons) (MIT).

Relay is an independent project and is not affiliated with the makers of these tools. Product names and trademarks belong to their owners.
