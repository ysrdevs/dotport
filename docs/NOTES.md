# How Dotport works

An app that shows which apps use the network, how much and where to. It blocks nothing and needs no extension,
no driver and no root. One Swift package, no dependencies, AppKit drawn with layers. macOS 14 or later.

## Layout

```
Sources/Dotport/
  App/     start-up, made-up Macs for pictures and checks, the checks themselves
  Net/     everything that reads the network: macOS's statistics, nettop, the interfaces' counters,
           addresses and ports, and finding the app behind a process
  Model/   the watch (who moved how much, second by second), the history, settings
  Kit/     the dot look: colours, dot text, charts, small controls
  Menu/    the menu bar item, the panel under it, its menu, open at login
  Window/  the window: the list of apps, an app's page, the whole Mac's page, and the words they use
  Update/  the daily look for a new version, the window that offers it, installing it
Resources/ Info.plist and the icon
Scripts/   build.sh, package.sh, identity.sh, the icon and the disk image's window
```

## Reading the network

`SystemSource` looks once a second and puts three readers together into one `Reading`.

**The user's own apps** come from `NetworkStatistics.framework`, the part of macOS that `nettop` and Activity
Monitor read (`NStatReader`). It has no public header, so its calls are looked up by name when the app starts;
a Mac that no longer has them only loses this reader, and everything is read through `nettop` instead. macOS
announces each TCP and UDP socket once, describes and counts it when asked, and counts it one last time as it
closes. So a connection that lives for a moment between two looks is still counted in full. One look takes a
few thousandths of a second. An ordinary app is told only about sockets of its own account.

**macOS's own services and other accounts** come from `nettop`, which has a right ordinary apps do not. One
run of it costs about a quarter of a second of processor time, far too much to pay every second, so one is
left running (`NettopStream`):

```
nettop -L 0 -s 1 -x -n -J interface,state,bytes_in,bytes_out
```

Three things about it are worth knowing:

- It hands its output over in pieces that do not end where a sample ends. A sample is taken as whole only when
  the next one's first line has come, so these figures are a second old.
- Given `/dev/null` as its input it spins at more than a whole core. It is given a pipe that stays open and
  silent, and then costs two or three percent.
- If the app goes away without stopping it, it ends by itself the next time it prints to nobody.

`nettop` prints what is open at one moment. A connection that opens and closes between two samples is never
seen, and one that closes takes its last bytes with it, so these totals can only fall short. The window says so
on the whole Mac's page. Sockets of processes the first reader already told about, and of the user's own
account, are skipped here. While List macOS's Own Services is switched off the tool is not running at all.

**The Mac's total** comes from the interfaces' counters (`LinkCounter`, through `getifaddrs`). They are 32 bits
wide and start over every 4 GB, so what is kept is the sum of the steps between looks. Loopback, tunnels and
bridges are left out: what goes through a tunnel is counted on the link underneath.

Nothing here opens a connection, and nothing is asked of any server. There are no names for addresses, because
macOS hands an app none and looking one up would send the address to a name server. `AddressKind` tells from
the address alone whether it is on the local network, in the range carriers and VPNs share, or a group
address; `Port.name` says what a port usually means.

Measured on an M-series Mac: with no window open the app takes about 1% of one core and `nettop` 2 to 3%; with
the window open the app takes about 4%.

## Whose traffic it is

`Owner.identity` finds the app behind a process (`Net/Processes.swift`). A helper inside an app's bundle
belongs to that app, by the outermost bundle its file sits in. A helper that lives elsewhere, such as the
shared program that loads pages for Safari and every web view, belongs to whichever process macOS holds
answerable for it. A bare program started from a terminal belongs to the terminal. A program that is part of
macOS itself, or that runs as another account, is listed apart under "macOS and other accounts", with a few
words about what it is for where that is known (`Owner.purpose`).

History is kept under the app's bundle identifier, or the program's name where there is no app. `nettop` cuts
names to fifteen characters; the process list gives the whole one.

## The watch

`Watch` is the one model, on the main thread. `take(_:)` works each reading in and nothing else changes the
figures:

- A connection's step is its total now less its total at the look before. A connection already open at the
  first look adds nothing for what it carried before; one that appears later adds all of it.
- A connection that closed adds its last step and is forgotten.
- Loopback is left out everywhere.
- A TCP connection to a port the same program listens on was made to this Mac, not by it. It counts under the
  address it came from and the port here.
- Sampled apps get their rate from the bytes between two `nettop` samples and the time between them. It is held
  until the next sample, so one that comes late is not shown as a second of twice as much and a second of
  nothing.
- Each app keeps its last three minutes second by second (`Trace`). An app with nothing open and three silent
  minutes is let go, unless its page is showing.

After every look `Watch.changed` is posted, and the views that are on screen read what they need.

## History

`History` keeps what each app sent and received hour by hour, and where to day by day, in
`~/Library/Application Support/Dotport/history.json`. Hours are counted from 1970 in UTC, so a change of time
zone moves nothing. A day's chart starts at the hour that holds local midnight, which in a half-hour time zone
is half an hour early; it still has twenty-four bars and loses nothing.

Eight days are kept, today included. For one app and one day at most 300 places are kept by name; the rest are
added up as one. The file is written when something changed, at most once a minute, and when the app
quits. Clear History removes it.

Nothing is recorded while Dotport is not running, and the charts say nothing about that time.

## The window and the menu bar

The window has the list of apps on the left and a page on the right: one app's, or the whole Mac's. A page is
cards: Now (the last three minutes, download above the line and upload below, each on its own scale), Today or
This Week (bars), Connections (what is open), and Where To (addresses and ports with what they carried). The
whole Mac's page has Apps in place of the last two, and a card that says what could not be read.

Charts are layers of dots and slide by Core Animation, so nothing is redrawn between two looks. The list is
sorted by what each app carried in the chosen range.

The menu bar item shows the two rates as dot text. Its panel has the same chart and the five busiest apps; its
menu has the settings: rates in the menu bar, the list of macOS's own services, open at login, the colour,
clearing the history and updates.

## Updates

Once a day, unless that is switched off in the menu bar item's menu, the app asks GitHub for the newest release
of `ysrdevs/dotport`: one request, with nothing about the Mac in it. It is the only connection Dotport ever
makes. Nothing is downloaded until Install and Relaunch is pressed. Then the release's disk image is downloaded
and has to be the size GitHub gave. It is opened read-only and out of sight, and the app inside is checked by
macOS against one rule: it is Dotport, signed with the developer's Developer ID, and notarized by Apple. Its
version has to be newer than the one running. It is copied beside the installed app and checked again, the two
change places in one step, and the new one is opened.

The notes shown are the release's text up to its `## Install` or `## Checksum` heading. A release needs a tag
that is a version (`v1.1`) and a `.dmg` with `Dotport.app` at its top.

## Checks and pictures

The checks run inside the app:

```bash
DOTPORT_HOME=/tmp/dotport-check DOTPORT_STILL=1 build/Dotport.app/Contents/MacOS/Dotport --self-test core
```

`core` runs on made-up readings only. It covers addresses and ports, what `nettop` prints (whole, cut short,
in pieces), what macOS's statistics describe, finding the app behind a process, the interfaces' counters
starting over, amounts as text, the history over days and time zones and its file, counting (first sight,
steps, closing, loopback, incoming connections, sampled apps, late samples), the lists and their order, every
sentence the window writes, the charts, the made-up Macs, and the window, panel and menu drawn from them.

`update` covers versions, GitHub's answer, the notes, the update window's states, and an install on a copy in a
scratch folder; with `DOTPORT_UPDATE_TEST_IMAGE=<a released .dmg>` it also installs that image under the real
rule.

`real` reads this Mac's real network and prints only counts and totals, never a name or an address:

```bash
DOTPORT_HOME=/tmp/dotport-real build/Dotport.app/Contents/MacOS/Dotport --self-test real --real-network
```

It opens a listener on this Mac, sends itself a known number of bytes and checks that macOS's statistics count
them to the byte on both ends, and that a connection opened and closed between two looks is counted too. It
runs `nettop` once and left running, checks that totals only grow and that the tool stops when asked, reads
the interfaces, checks that Dotport knows itself by its identifier, and lets the whole reader run for nine
looks into a model of its own. It connects only to this Mac and changes nothing.

With `DOTPORT_HOME` set the app shows a made-up Mac, keeps its settings and history in that folder, keeps its
window far off screen, puts nothing in the menu bar and reads nothing of the real network. Checks and pictures
refuse to run without it. Every picture in this repository and on the site is one the app took of itself this
way; the addresses in them are from the ranges set aside for examples.

| Switch | What it does |
| --- | --- |
| `DOTPORT_HOME=<folder>` | A made-up Mac, settings and history in that folder, window off screen |
| `--real-network` | With `DOTPORT_HOME`: the real network all the same |
| `DOTPORT_DEMO=<name>` | Which made-up Mac: busy, quiet, download, call, overview, empty, new |
| `DOTPORT_CAPTURE=<png>` | A picture of the window, then quit |
| `DOTPORT_CAPTURE_PANEL=<png>` | A picture of the menu bar item with its panel open |
| `DOTPORT_CAPTURE_ICON=<png>` | A picture of the menu bar item alone |
| `DOTPORT_CAPTURE_DELAY=<seconds>` | How long after starting a picture is taken |
| `DOTPORT_SELECT=<app name>` or `all` | Whose page such a picture shows |
| `DOTPORT_RANGE=today` or `week` | The range it shows |
| `DOTPORT_SCROLL=<points>` | How far down the page it is scrolled |
| `DOTPORT_SIZE=760x480` | The window's size in such a picture |
| `DOTPORT_BACKDROP=none` | The picture with nothing behind the window |
| `DOTPORT_NOW=2026-12-06T21:40:00` | The time a made-up Mac thinks it is |
| `DOTPORT_READS=none` or `own` | A made-up Mac where nothing, or only the user's own apps, can be read |
| `DOTPORT_LOGIN=on` or `approval` | Stands in for macOS's answer about opening at login |
| `DOTPORT_MENU=on` | The menu bar item even in a scratch home |
| `DOTPORT_WINDOW=off` | Starts with no window open |
| `DOTPORT_SET="key=value,…"` | Settings for one run, not saved |
| `DOTPORT_SCALE=2` | Pictures at that scale whatever the screen |
| `DOTPORT_STILL=1` | No motion, so a picture shows the settled state |
| `DOTPORT_UPDATE_DEMO=<state>` with `DOTPORT_CAPTURE_UPDATE=<png>` | A picture of the update window with a made-up release |
| `DOTPORT_UPDATE_FEED=<json or address>` | A made-up answer in place of GitHub's |
| `--update-check` | Asks GitHub once, prints what it found and exits |
| `--self-test <name>` | Runs a check and exits |

## Icon and packaging

`swift Scripts/make-icon.swift Resources` draws the icon in code and writes `Resources/AppIcon.icns` and
`docs/icon.png`. Every size is drawn at that size: a dot display with the two arrows from 64 points up, two
plain arrows below that.

`Scripts/package.sh` builds `dist/Dotport-<version>.dmg`: an Apple silicon build, signed with Developer ID and
the hardened runtime, notarized and stapled, in a laid-out image that is itself signed, notarized and stapled.
The app is signed with no entitlements; it needs none. The notary profile's name comes from `NOTARY_PROFILE`
in the environment, then the untracked `Scripts/local.env`. The image's window is drawn by
`Scripts/make-dmg-background.swift` and laid out by `Scripts/make-dmg-layout.swift`.
