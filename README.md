<div align="center">

<img src="docs/images/icon.png" width="112" alt="Relay icon">

# Relay

**Move between your favorite harnesses.**<br>
Pick up right where you left off. You can also copy your skills.

macOS 14+ · SwiftUI · [MIT](LICENSE)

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
- **Share skills across six tools.** Preview text and inspect flagged attachments before copying. Existing skills with the same name are never replaced.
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

### Build from source

Review the source and build script before running them. Use a trusted checkout and your own developer tools. This repository distributes source only. The local build uses an ad hoc signature, without Apple notarization. Keep macOS security checks enabled.

```sh
git clone https://github.com/RunzeJi/relay.git
cd relay
./build-app.sh
open Relay.app
```

The converter uses the Python standard library. Optional screenshot tests use Pillow. On first launch, Relay walks you through the whole flow with sample data.

### Optional troubleshooting for a verified download

Prefer a trusted source build. For a downloaded copy, try opening it normally and follow [Apple’s safe opening guidance](https://support.apple.com/en-us/102445), including the options in System Settings → Privacy & Security. **Stop if macOS reports malware, damage, tampering or an invalid signature.** The command below cannot fix those warnings.

Only consider this if you personally verified both the publisher and file integrity through an independent trusted channel (for example, an authenticated signature or checksum), confirmed this exact app path is not a symlink, and understand that removing the quarantine flag weakens download protection for this copy. If you cannot verify it, do not proceed.

```sh
sudo xattr -dr com.apple.quarantine "/Applications/Relay.app"
```

This uses administrator privileges and recursively removes the quarantine flag from this specific app bundle and its contents. Review the whole bundle first. Do not use it on a symlink, another directory, or a wildcard path. If it fails, build from trusted source instead.

## Supported tools

| | Sessions | Skills |
| --- | :---: | :---: |
| Codex | ✅ | ✅ |
| Claude Code | ✅ | ✅ |
| OpenCode | Coming soon | ✅ |
| Pi | Coming soon | ✅ |
| Grok Build | Coming soon | ✅ |
| Antigravity | Coming soon | ✅ |
| More harnesses | On the way | On the way |

## What comes along

| Transferred | Not transferred |
| --- | --- |
| Your messages and the replies | Tool calls and results |
| Message order and time | Images, files and other attachments |
| Text from voice mode | Hidden reasoning, sign-ins and permissions |

Every tool records its calls differently, and forcing them across could leave a session that won't open. Relay moves the conversation text only.

## Privacy and safety

- Relay processes history locally and does not call models or collect analytics. A confirmed web link opens in your browser. When you resume a session, the other client may send its contents to its provider.
- Only import trusted files. Check the destination, original project path and instructions before continuing. Relay creates new files and does not run commands from your history.
- Copied text and exports can include personal paths, voice transcripts and secrets. Masking is best effort. Check the entire export before sharing. Clipboard contents may sync to other devices.
- Skills are copied byte for byte, including scripts and credentials missed by the checks. Preview is limited to 512 KiB per file. Inspect flagged files before accepting. See [limits and safeguards](docs/GUIDE.en.md#storage-and-safety) and [reporting security issues](SECURITY.md).

## Command line

`import` and `skills` preview by default. Add `--apply` only after review. `handoff` and `export` write directly to the specified new file. These examples use synthetic data and a temporary project.

```sh
work="$(mktemp -d)" && mkdir "$work/project" &&
  ./bridge --lang en import examples/codex.jsonl --to claude --project "$work/project" --home "$work/claude" &&
  ./bridge --lang en handoff examples/claude.jsonl -o "$work/history.md"
./bridge --lang en skills --help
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

## Acknowledgments

The Relay app icon is original artwork. Client icons come from [Lobe Icons](https://github.com/lobehub/lobe-icons) ([MIT](mac/Brands/LICENSE), [source details](mac/Brands/SOURCES.txt)). Names identify compatible products and belong to their owners. Relay is independent and claims no endorsement or special trademark permissions. See [notices](THIRD_PARTY_NOTICES.md).
