<div align="center">

<img src="App/Assets.xcassets/AppIcon.appiconset/icon-256.png" width="112" alt="Notchfax icon">

# Notchfax

**A tiny printer that lives in your MacBook's notch**

Paper feeds out of the top of your screen, right below the notch. Grab it and swing it, tear it off sideways, or drag it out to save it as an image.

[![Latest release](https://img.shields.io/github/v/release/kadaliao/notchfax)](https://github.com/kadaliao/notchfax/releases/latest)
[![Tests](https://github.com/kadaliao/notchfax/actions/workflows/ci.yml/badge.svg)](https://github.com/kadaliao/notchfax/actions/workflows/ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
[![MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[中文](README.md) · English

<img src="docs/media/overview.webp" width="820" alt="Notchfax demo: a welcome slip, an on-this-day photo, a photo-booth strip, a fax reply and a terminal receipt come out of the notch one after another">

</div>

> The app's interface and printouts are in Simplified Chinese. This page is a translation of the [Chinese README](README.md), which is the one kept most up to date.

## Contents

- [What it does](#what-it-does)
- [Install](#install)
- [Command line](#command-line)
- [AI session receipts](#ai-session-receipts)
- [Fax and privacy](#fax-and-privacy)
- [Build from source](#build-from-source)
- [Project status](#project-status)
- [Contributing](#contributing)

## What it does

Notchfax lives in the menu bar; everything is in its little paper-slip icon.

### On this day

<img src="docs/media/memories.webp" width="560" alt="On this day: a photo from this date in an earlier year comes out of the notch and is dragged onto the screen">

Every day it finds photos taken on this date in earlier years in your Photos library and prints one on glossy photo paper, with an orange dot-matrix date stamp and "N years ago today" on the border. Photos are read on your Mac only and never uploaded.

Only one prints by itself each day. When other years have photos too, the border also reads "1/3": hover over the photo for 下一张 (Next) or 今天就到这 (That's all for today), and when you take the photo off, a small stub asks whether to go on; the next one prints only when you click it. Ignore it and nothing more prints that day; 继续那年今日 (Continue) in the menu picks up where you left off if you change your mind.

### Photo booth

<img src="docs/media/photobooth.webp" width="560" alt="Photo booth: a viewfinder counts down, takes four shots and prints them as a strip">

A viewfinder drops down below the slot, counts down three seconds and takes four shots, printed as a strip. Ten looks (cartoon, comic, sketch, pop, dreamy, instant, warm, cool, black and white, colour), switched with the arrow keys. Shortcut <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>B</kbd>.

### Fax

<img src="docs/media/fax.webp" width="560" alt="Fax: a letter to a stranger is torn off and sent, then a reply prints">

Write an anonymous fax to a random stranger. The first one can only be text; once they reply, the line connects and you can send pictures too, always converted to black-and-white dots. No accounts, no names.

Every line's conversation stays on your Mac. Choose 聊天记录… (History) under 线路 (Lines) in the menu and the whole exchange hangs down from the notch, theirs on the left and yours on the right; any page can be printed again. Lines that were hung up can be read too, and deleted when you no longer want them.

### Command line and AI session receipts

<img src="docs/media/receipt.webp" width="560" alt="Command line: running notchfax print in a terminal prints a Claude Code session receipt">

Print from the terminal with `notchfax print`, or have your coding agent print a cost receipt every time a session ends.

### Today's AI spending

Once a day, at a time you pick, a receipt of what this Mac spent on AI models since midnight: tokens and cost for each model, what each coding agent spent, and the total. The header names only the computer, its model and its chip.

The numbers come from the usage history of [magpie](https://usemagpie.ai) on this Mac (calls through its gateway, plus what the agents' own session logs record), so the menu items only appear on a Mac with magpie installed. It is off by default: tick 每天打印 AI 花费 (Print AI spending daily) and pick a time under 打印时间 (Print time), 18:30 unless you change it. If nobody is at the Mac when the time comes, it waits for you to come back; after midnight that day's receipt is skipped. 打印今日 AI 花费 (Print today's AI spending) prints one any time without affecting the scheduled one.

### A quote

打印一句话 (Print a quote) prints a slip with one quote: mostly things people in AI have said lately, plus some older classics. Under the Chinese text, a quote first said in another language has its original wording; the foot of the slip says who said it, where and when. Below the paper, 出处 (Source) opens the page it comes from, 拷贝 (Copy) puts the quote and its author on the clipboard, and 换一句 (Another) takes the slip back and prints a different one.

Every quote has been checked against its source, and the links are in [`quotes.json`](Packages/NotchfaxKit/Sources/Quotes/Resources/quotes.json). None repeats until all have come round once. Under 内容 (Content) you can keep only AI 圈 (AI) or 经典 (Classics). New quotes go straight into that file: Notchfax fetches it from the repository at most once a day, so they arrive without a new release. The request carries nothing but the file's address.

It can also print one every day: off by default; tick 每天自动打印 (Print daily) and pick a time under 打印时间 (Print time), 10:00 unless you change it. If nobody is at the Mac when the time comes, it waits for you to come back.

On screens without a notch, Notchfax draws a slot at the top centre. With Reduce Motion turned on, paper fades in and out instead of feeding.

## Install

```sh
brew install --cask kadaliao/tap/notchfax
```

Or download the dmg from [Releases](https://github.com/kadaliao/notchfax/releases/latest) and drag Notchfax into Applications.

- Requires macOS 14 or later. Universal (Apple Silicon and Intel), signed and notarized by Apple.
- On first launch it asks for Photos and Camera access (for On this day and Photo booth), then prints a welcome slip.
- It updates itself: every six hours it looks at the releases page, downloads a newer version in the background, checks its checksum and developer signature, then prints a slip from the notch. Press 现在重启 (Restart now) to switch over, or leave it and it goes in the next time Notchfax quits. Turn 自动更新 (Automatic updates) off in the menu, or use 检查更新… (Check for updates) at any time. Homebrew installs update the same way, and `brew upgrade --cask notchfax` still works.

## Command line

The Homebrew cask installs the `notchfax` command. If you installed from the dmg, choose "安装命令行工具…" (Install Command Line Tool) in the menu to put `notchfax` in `/usr/local/bin` (asks for an administrator password once). It is the app's own executable, so a symlink works too:

```sh
ln -s /Applications/Notchfax.app/Contents/MacOS/Notchfax ~/.local/bin/notchfax
```

```sh
notchfax print hello                           # a thermal receipt
echo hello | notchfax print                    # from a pipe
notchfax print -i shot.png "## Today's shot"   # picture on top, text below, dithered to dots
notchfax print --photo -i photo.jpg            # on glossy photo paper
notchfax help                                  # every option
```

If Notchfax is not running it is opened in the background first (`--no-launch` fails instead). The command returns once the job is queued, without waiting for the paper.

| Exit code | Meaning |
|---|---|
| 0 | Printed |
| 1 | Refused by the app, e.g. too long |
| 2 | Bad usage or input |
| 3 | Could not reach the app |

A few line-start marks lay out receipts:

| Write | Result |
|---|---|
| `# Title` | Large bold, centred |
| `## Text` | Bold |
| `> Text` | Small |
| `^ Text` | Centred; combines with other marks: `^ > Thank you` |
| `---` / `===` | Dashed / solid rule |
| `left<Tab>right` | Two columns, right one right-aligned, for prices |

Add `--plain` to print text as is. A sheet is at most about 1400 points tall; longer text is an error, never cut off.

## AI session receipts

Have Claude Code, Pi, OpenCode and other coding agents print a receipt from the notch every time a session ends: which models, how many tokens, and what it cost at list prices.

The easy way: open "AI 会话小票…" (AI session receipts) in the menu, copy the prompt and send it to your agent. It installs a hook or plugin its own way, then prints a sample to show you. "打一张样票" in the panel prints a sample first.

Every agent hooks in differently and keeps changing, so Notchfax does not install into them. [`integrations/`](integrations/) holds working setups, and the prompt points agents at them:

| Agent | Directory | When it prints |
|---|---|---|
| Claude Code | [`claude-code/`](integrations/claude-code/) | `SessionEnd` hook |
| Pi | [`pi/`](integrations/pi/) | Session shutdown (quit, new, resume, fork) |
| OpenCode | [`opencode/`](integrations/opencode/) | TUI exit |
| DeepSeek Harness desktop | [`dsh/`](integrations/dsh/) | Archiving a session, quitting the app |

Each directory explains how to install, turn off and print a statement by hand. For another agent, follow the shared conventions and receipt layout in [`integrations/README.md`](integrations/README.md); pull requests adding yours are welcome.

## Fax and privacy

Faxes go through a relay, the public one at `notchfax.liaoxingyi.com` by default. You can deploy [`server/`](server/) to your own Cloudflare account (the free plan is enough) and switch to it under "传真服务器…" (Fax server) in the menu.

- No accounts, names or email. Your identity is a key generated on your Mac and kept in the login keychain.
- The server does not record IP addresses and keeps no request logs.
- Pictures are deleted 24 hours after the recipient confirms them; lines are purged 30 days after they close.
- Text is deleted from the server as soon as the recipient confirms it. Your conversations live only on your own Mac; they are never cleaned up automatically, only when you delete them.
- Your photo library and camera are processed on your Mac only. Only faxes you send leave it.

The protocol is in [`docs/protocol.md`](docs/protocol.md); the server's design and limits are in [`server/README.md`](server/README.md) (Chinese).

## Build from source

Requires macOS 14+, Xcode (Swift 6) and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The app has no third-party dependencies.

```sh
xcodegen generate
xcodebuild -scheme Notchfax -configuration Debug -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/Notchfax.app
```

Debug builds fax through a local relay at `http://127.0.0.1:8787`. Tests, launch arguments, running the relay locally, the source layout and the release process are in [CONTRIBUTING.md](CONTRIBUTING.md) (Chinese).

## Project status

A spare-time project with one maintainer, versioned with [Semantic Versioning](https://semver.org/). Every release is recorded in [CHANGELOG.md](CHANGELOG.md) (Chinese).

It was developed on a Mac mini with no notch and no camera. These parts are verified only by code paths, off-screen renders and scripts, not on real hardware; please [open an issue](https://github.com/kadaliao/notchfax/issues/new/choose) if something is off:

- **A real notch**: position and width come from `NSScreen`'s safe area and auxiliary areas, checked only with a simulated notch.
- **A real camera**: the photo booth has only run on simulated frames; real cameras, Continuity Camera and the permission prompt are untested.
- **Automatic On this day prints**: printing by hand works; the daily schedule depends on time and presence detection and has not waited out a real day.
- **Scheduled AI spending receipts**: printing by hand has run on real hardware; the schedule shares On this day's time and presence checks and has not waited out a real day either.
- **Daily quotes and online updates**: printing by hand, the off-screen layout and updating from a local file have run; the schedule has not waited out a real day either, and online updates only find the quotes file once it is on `main`.
- **Multiple displays, full-screen spaces, closing and reopening the lid**: handled in code, untested.
- **Sound and haptics**: all sound is synthesized and its waveforms are unit-tested, but nobody has listened carefully; haptics need a Force Touch trackpad.
- **Install Command Line Tool**: shows an administrator prompt; only the assembled command has been checked. The `notchfax` command and the Claude Code receipt have run for real; the Pi, OpenCode and DSH plugins are in daily use on the author's machine, and the cleaned-up versions here have been run by hand.

## Contributing

Issues and pull requests are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first, and open an issue to discuss larger changes before starting.

## License

[MIT](LICENSE) © Kada Liao
