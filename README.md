# Dotport

See which apps use your network. Free and open source, for macOS 14 or later on Apple silicon.

[dotport.app](https://dotport.app)

Dotport sits in the menu bar and shows how much your Mac is downloading and uploading right now. Its window lists the apps behind it: how much each one sends and receives, the addresses it is connected to, and what it has carried today and this week.

![Dotport's window: the list of apps, and Safari's page with its last three minutes, its day hour by hour and its open connections](docs/window.png)

## Install

Download the latest disk image from [Releases](https://github.com/ysrdevs/dotport/releases/latest), open it and drag Dotport to Applications. It is signed and notarized.

It keeps itself up to date: once a day it asks GitHub which version is the newest and shows what changed when there is a new one. A new version is installed only when you press Install, and only if macOS confirms it is Dotport, signed by its developer and notarized by Apple.

## What it shows

- **The menu bar item**: download and upload rates, second by second. Click it for the busiest apps right now and today's total.
- **Apps**: every app with a connection open, and every app that carried anything today or this week, the busiest first. An app's helper programs are counted with the app: the program that loads Safari's pages is Safari.
- **One app**: its last three minutes, its day hour by hour or its week day by day, every connection it has open (address, port, TCP or UDP, how much so far, how fast now) and the addresses it talked to, the most first.
- **This Mac**: the same for everything together.
- **macOS and other accounts**: the system's own services, such as iCloud and software update, in a list of their own. It can be switched off.

![The panel under the menu bar item: rates, a chart of the last minutes and the five busiest apps](docs/panel.png)

## What it cannot see

Dotport is a watcher. It blocks nothing, and it installs no system extension, no driver and no helper that runs as root. What macOS shows an ordinary app has limits, and these are the ones you will notice:

- **Addresses, not names.** macOS tells an app the address a connection goes to (`203.0.113.80`), not the name that was typed (`example.com`). Dotport does not look names up, because that would mean sending your addresses to a server. There are no countries for the same reason.
- **macOS's own services are read less exactly.** Your own apps are counted as they go, to the byte. The system's services and other accounts are read once a second through `nettop`, the tool that comes with macOS. A connection of theirs that opens and closes within that second is missed, so their totals may fall short.
- **History is kept only while Dotport runs.** What happened while it was closed is not in the charts. Eight days are kept.
- **Traffic inside the Mac is left out.** Programs talking to each other on this Mac never reach a network and are not counted.

## How it works

macOS keeps count of every connection for its own tools, Activity Monitor among them. Dotport asks the same part of macOS, which hands an app the connections of its own account as they open, move and close. The rest comes from `nettop`, left running in the background, and the Mac's total from its network interfaces. Reading costs about one percent of one processor core, and two or three more for `nettop`; switching off the list of macOS's own services stops `nettop` altogether.

## Privacy

Dotport asks macOS for no permission. What it learns stays on this Mac: the history is one file in `~/Library/Application Support/Dotport`, and Clear History in the menu removes it. There is no account and no analytics.

Dotport uses the network for one thing. Once a day it asks GitHub which version is newest; that can be switched off in the menu bar item's menu.

## Build

```bash
Scripts/build.sh release --run
```

Needs Xcode's command line tools (Swift 6). `Scripts/package.sh` builds the notarized disk image, and `docs/NOTES.md` explains how the app works inside and how it is checked.

## Licence

MIT.
