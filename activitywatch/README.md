# ActivityWatch: automatic time tracking that stays on your laptop

[ActivityWatch](https://activitywatch.net) (open source, MPL-2.0) notes which app, window and
browser tab you have in front of you, and keeps that record on your own laptop.

Unlike the rest of Wakeel, this is not a server and not a compose project. Each person installs it
on their own laptop (Windows, macOS or Linux), and nothing is collected centrally.

**The daily routine in one paragraph.** ActivityWatch records your day. At the end of it you ask
Claude, in Claude Desktop or Claude Code on the same laptop, for a draft timesheet. Claude reads
that day's ActivityWatch data through a small local connector (an MCP server), groups the time by
Kaneo project using category rules you set up once, and shows you idle time and gaps it cannot
account for. You check the draft and log the time against tasks in Kaneo yourself. Claude never
logs anything and never makes up hours.

| File | What it is |
|---|---|
| `install-windows.ps1` | Installs ActivityWatch for your account (no admin needed) and makes it start at login. |
| `install-macos.sh` | Installs it with Homebrew, or from the release disk image, and makes it start at login. |
| `install-linux.sh` | Unpacks the release into `~/.local/opt` and adds a start at login entry. |

All three are safe to run again: a second run changes nothing if everything is already in place,
and running them after the pinned version changes is how you upgrade.

## What it records, and what it does not

ActivityWatch runs a small local server and a few "watchers" that report to it:

| Watcher | What it records |
|---|---|
| Window | The name of the app in front, and that window's title, about once a second. A browser's window title is the page title; an editor's usually names the file and the project folder. |
| AFK ("away from keyboard") | Whether you are at the computer. After 3 minutes with no keyboard or mouse input, it marks you away until you touch them again. |
| Browser extension (optional) | The address, title and "playing sound" state of the active tab. Not needed for the timesheet. |

On a Mac, the window watcher also reads the address of the active tab in Chrome and Safari, if you
allow it when macOS asks.

It does **not**:

- take screenshots, or record what you type (a bundled extra watcher can count key presses without
  recording them; it is off by default and Wakeel does not use it),
- read files, emails, chat messages, or anything inside an app beyond the window title,
- use your camera or microphone,
- need an account, or send your activity anywhere. ActivityWatch has no telemetry. Its web page
  does ask GitHub whether a newer version exists (no activity data in that request); you can turn
  that off in Settings on the web page.

## Where the data stays

On your laptop, in a SQLite database, readable only through a server that listens on
`127.0.0.1:5600`. Other computers on the network cannot reach it.

| OS | Data | Settings (including the watcher config files below) |
|---|---|---|
| Windows | `%LOCALAPPDATA%\activitywatch\activitywatch\aw-server\` | `%LOCALAPPDATA%\activitywatch\activitywatch\` |
| macOS | `~/Library/Application Support/activitywatch/aw-server/` | `~/Library/Application Support/activitywatch/` |
| Linux | `~/.local/share/activitywatch/aw-server/` | `~/.config/activitywatch/` |

The tray (or menu bar) icon has **Open config folder**, which opens the settings folder for you.

There is no Wakeel server for activity data, and nobody else can see yours. **One thing does leave
the laptop:** when you ask Claude to draft your timesheet, the parts of your activity it reads
(window titles included) go to Anthropic as part of that conversation, exactly like anything you
paste into Claude. That happens only when you ask, and Claude Desktop asks your permission before
it uses the ActivityWatch tools. If a window title should never reach Claude, keep it out of
ActivityWatch in the first place (see [Keep private things out](#keep-private-things-out)).

ActivityWatch keeps everything until you delete it. To delete a stretch of time, open the
**Timeline** view on the web page, click an event and delete it. To delete everything, quit
ActivityWatch and delete the data folder above.

## Install

Run the script for your OS from a copy of this folder, as yourself (not as administrator, not with
`sudo`). Each one pins ActivityWatch **0.14.4**, checks the download's SHA-256 before it installs
anything, and prints what it did.

### Windows

In PowerShell, in this folder:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\install-windows.ps1
```

It installs for your account only, into `%LOCALAPPDATA%\Programs\ActivityWatch`, with winget
(`winget install --id ActivityWatch.ActivityWatch --version 0.14.4 --scope user`) when winget is
there, and otherwise with the installer from GitHub. Add `-NoWinget` to skip winget. If an older
copy was installed for all users by an administrator, the script stops and says so, because only
an administrator can upgrade that one.

By hand: download `activitywatch-v0.14.4-windows-x86_64-setup.exe` from the
[0.14.4 release](https://github.com/ActivityWatch/activitywatch/releases/tag/v0.14.4), choose
"Install for me only", and leave **Start ActivityWatch when Windows starts** ticked.

On a Windows PC with an ARM processor, Windows runs the x64 build under emulation.

### macOS

In Terminal, in this folder:

```sh
sh install-macos.sh
```

With Homebrew it runs `brew install --cask activitywatch`. Without Homebrew it downloads the
signed and notarized disk image for your Mac (Apple silicon or Intel) and copies the app to
`/Applications`, or to `~/Applications` if your account cannot write to `/Applications`.

The first time ActivityWatch runs, macOS asks you to give it **Accessibility** access (System
Settings, Privacy & Security, Accessibility). Allow it: without it, only app names are recorded,
not window titles, and the timesheet cannot tell projects apart. macOS may also ask whether
ActivityWatch may control Chrome or Safari; allowing that records the tab address too.

By hand: `brew install --cask activitywatch`, or open the `.dmg` from the release and drag the app
to Applications. Then turn on **Start at login** in its menu bar icon.

### Linux

In a terminal, in this folder:

```sh
sh install-linux.sh
```

It needs `curl` (or `wget`), `unzip` and an x86_64 machine with glibc 2.28 or newer, and picks the
right build for your glibc. It unpacks into `~/.local/opt/activitywatch-0.14.4`, points
`~/.local/opt/activitywatch` at it, and adds `~/.config/autostart/aw-qt.desktop` (start at login)
and an app menu entry.

On a **Wayland** session ActivityWatch switches to a Wayland window watcher by itself. On GNOME
with Wayland that watcher needs the
[Focused Window D-Bus](https://extensions.gnome.org/extension/5592/focused-window-d-bus/) GNOME
extension, or it cannot see window titles. KDE needs nothing extra.

**Linux on ARM:** the standard Linux build is x86_64 only. The release also has an experimental
build (named `activitywatch-tauri-v0.14.4-linux-aarch64.zip` and similar) that the script does not
handle; install it by hand from the release page if you need it.

### The browser extension (optional)

The timesheet works from window titles, which already include the page title. If you also want
tab addresses (handy for category rules on, say, a client's staging site), install
**ActivityWatch Web Watcher** from your browser's extension store (Chrome, Edge or Firefox).

## Start at login

Each script sets it up, in the same place ActivityWatch's own **Start at login** switch in its
tray menu uses, so that switch shows it as on and can turn it off:

| OS | Where |
|---|---|
| Windows | The `ActivityWatch` shortcut in your Startup folder, made by the installer; if that is missing, an `ActivityWatch` value under `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` |
| macOS | `~/Library/LaunchAgents/net.activitywatch.aw-qt.plist` |
| Linux | `~/.config/autostart/aw-qt.desktop` |

Running the script again turns it back on if you switched it off.

## Check it works

1. Look for the ActivityWatch icon in the tray (Windows, Linux) or menu bar (macOS).
2. Open <http://localhost:5600>. Use the computer for a few minutes, then look at **Activity** for
   today: your apps and window titles should be there.
3. Under **Raw Data** (or **Buckets**) you should see `aw-watcher-window_<your computer>` and
   `aw-watcher-afk_<your computer>`, both updated in the last minute.

If the apps are there but titles are missing: on macOS, give Accessibility access (above); on
GNOME with Wayland, install the extension (above). If nothing loads at all, start ActivityWatch
from the Start menu, Applications or the app menu, and check again.

## Categories: map your time to Kaneo projects

The timesheet groups time by **category**. You set categories up once on the web page, in the
**Categorization** section of **Settings**, and adjust them as projects come and go. Categories
live on your laptop only.

**The Wakeel convention:**

- **Delete the starter categories** ActivityWatch comes with (Work, Media, Comms and so on), so they
  do not compete with yours.
- **One category per Kaneo project, under its client:** `Client > Project`, with the project named
  exactly as in Kaneo. Company work that is not for a client goes under `Internal`, for example
  `Internal > Hiring`, again named as the Kaneo project.
- **`Personal`** (one level) for things that are not work. They show up in the draft separately
  and are never counted as project time.
- Anything no rule matches is **Uncategorized**. The draft lists it with its window titles so you
  can assign it, and so you can see which rule to add.

**Writing a rule.** Each category has a rule: a pattern ActivityWatch looks for in the app name and
the window title. Tick **ignore case**, and keep patterns to plain words joined by `|` (meaning
"or"). Avoid backslashes: they are easy to get wrong and break silently. Good things to match are
names that appear in your window titles while you work on the project:

| Category | Rule | Why it matches |
|---|---|---|
| `Acme > Acme Website` | `acme-website\|acme website\|ACME-[0-9]+` | The repo folder in the editor title, the project name in a Kaneo or GitHub tab, ticket keys like ACME-142 |
| `Globex > Globex App` | `globex` | Figma file names, the Slack channel, the client's name in tab titles |
| `Internal > Hiring` | `interview\|candidate` | Calendar and document titles |
| `Personal` | `youtube\|netflix\|reddit` | Page titles |

**How ActivityWatch chooses.** Every moment gets exactly one category, so nothing is counted
twice. If several rules match, the deepest category wins (`Acme > Acme Website` beats a one-level
`Acme`); between equally deep ones, the one lower in the list wins. A category can also be given a
**Priority** number on the web page to settle ties on purpose.

**Finding what is missing.** The **Activity** view shows Uncategorized time and its titles, and
**Settings** links to the **Category Builder**, which proposes categories from uncategorized
activity. You can also ask Claude, through the connector below: "Show my uncategorized ActivityWatch
events from the last week and suggest category rules." It can add the rules for you if you approve.

**Sharing a starting set.** **Export** and **Import** in the Categorization section save and load
the whole set as a JSON file. If the team shares one, keep that file somewhere private (Outline,
say): it holds client names.

## Keep private things out

A rule that keeps something out of ActivityWatch is better than deleting it later, because then it
never reaches Claude either.

The window watcher reads `aw-watcher-window/aw-watcher-window.toml` in the settings folder (tray
icon, **Open config folder**). ActivityWatch writes it on first run with every option commented
out. Edit the `[aw-watcher-window]` section, then quit ActivityWatch from its tray icon and start
it again:

```toml
[aw-watcher-window]
exclude_apps = ['(?i)1password', '(?i)bitwarden', '(?i)whatsapp', '(?i)signal']
exclude_titles = ['(?i)incognito|inprivate|private browsing', '(?i)bank']
```

- `exclude_apps` drops the app completely. Use it for password managers, personal chat, anything
  you would not want a manager to see.
- `exclude_titles` hides the title but keeps the app and the time. Use it for private browser
  windows and personal sites. Check the result in the **Timeline** view: browsers do not all name
  their private windows the same way.
- `exclude_title = true` hides every title. That defeats the timesheet, so use it only if you
  decide not to use the routine at all.
- **To pause recording**, choose **Quit ActivityWatch** in the tray icon, and start it again when
  you are done. (Stopping a single watcher from the **Modules** menu also stops it starting next
  time, which is easy to forget.)
- The browser extension does not run in private windows unless you allow it there.
- **Linux on Wayland** uses a different window watcher with its own filter file,
  `~/.config/awatcher/config.toml`. Its patterns must match the whole name and are case sensitive:

  ```toml
  [[awatcher.filters]]
  match-app-id = '.*[Ss]ignal.*'
  ```

  See the [awatcher filters documentation](https://github.com/2e3s/awatcher#filters).

## Connect Claude

Claude reads ActivityWatch through an MCP server: a small program that runs on your laptop, next
to Claude Desktop or Claude Code, and answers Claude's questions from `http://localhost:5600`.

### Which MCP server, and why

**[8bitgentleman/activitywatch-mcp-server](https://github.com/8bitgentleman/activitywatch-mcp-server)**
(MIT), pinned to commit `5fbf8ffbeb4489746ce4c143ce98a700367c1050` (2026-04-15), the latest on
2026-12-19.

- It is the most used of the ActivityWatch MCP servers that have been around for a while (74 stars
  and 21 forks on GitHub), its author was still merging other people's pull requests in April 2026,
  and when checked on 2026-12-19 it had no open pull requests and one open issue.
- Its `activitywatch_run_query` tool hands a query to ActivityWatch's own query engine. The hours in
  your draft are therefore computed by ActivityWatch, with your categories, the same way its web
  page computes them, and not estimated by the connector or by Claude.
- It can also read your categories and list uncategorized activity, which is what the routine and
  the category upkeep need.

It is **not published on npm** by its author (its README says "coming soon"), so you build it from
the pinned commit. Copies on npm under other names were published by other people: do not use
them.

Also considered, on 2026-12-19:

- [ActivityWatch/aw-mcp](https://github.com/ActivityWatch/aw-mcp), the official one, appeared on
  2026-12-18 as version 0.1.0. It is not yet released on PyPI, and it has no way to read your
  categories. Worth switching to once it is released and can group by category.
- [Auriora/activitywatch-mcp](https://github.com/Auriora/activitywatch-mcp) (GPL-3.0, last change
  2026-03-17) has richer ready-made summaries, but it applies category rules itself and can count
  one moment in more than one category, and it assumes the Europe/Dublin time zone unless told
  otherwise. Not a good base for hours you bill.

### Set it up (once per laptop)

You need [Node.js](https://nodejs.org) (the current LTS version) and [Git](https://git-scm.com).

**Windows**, in PowerShell:

```powershell
$dir = "$env:LOCALAPPDATA\Programs\activitywatch-mcp-server"
git clone https://github.com/8bitgentleman/activitywatch-mcp-server.git $dir
cd $dir
git checkout 5fbf8ffbeb4489746ce4c143ce98a700367c1050
npm ci
npm run build
dir dist\index.js
```

**macOS and Linux**, in a terminal:

```sh
dir="$HOME/.local/opt/activitywatch-mcp-server"
git clone https://github.com/8bitgentleman/activitywatch-mcp-server.git "$dir"
cd "$dir"
git checkout 5fbf8ffbeb4489746ce4c143ce98a700367c1050
npm ci
npm run build
ls dist/index.js
which node
```

`npm ci` installs the exact dependency versions in its lock file, and `npm run build` compiles the
server into `dist/`. The `dir` or `ls` line should show `dist/index.js`.

### Claude Desktop

In Claude Desktop open **Settings, Developer, Edit Config**. That opens
`claude_desktop_config.json`:

- Windows: `%APPDATA%\Claude\claude_desktop_config.json`
- macOS: `~/Library/Application Support/Claude/claude_desktop_config.json`

Put this in it, with your own user name. If the file already has an `"mcpServers"` section, add
the `"activitywatch"` entry inside it instead of replacing the file.

**Windows** (backslashes are doubled because this is JSON):

```json
{
  "mcpServers": {
    "activitywatch": {
      "command": "C:\\Program Files\\nodejs\\node.exe",
      "args": [
        "C:\\Users\\YOUR-WINDOWS-USER\\AppData\\Local\\Programs\\activitywatch-mcp-server\\dist\\index.js"
      ]
    }
  }
}
```

**macOS:**

```json
{
  "mcpServers": {
    "activitywatch": {
      "command": "/opt/homebrew/bin/node",
      "args": [
        "/Users/YOUR-MAC-USER/.local/opt/activitywatch-mcp-server/dist/index.js"
      ]
    }
  }
}
```

The `command` is the full path to Node, because Claude Desktop does not see your terminal's
`PATH`. Use what `which node` printed: `/opt/homebrew/bin/node` for Homebrew on Apple silicon,
`/usr/local/bin/node` for Homebrew on Intel or the installer from nodejs.org.

Quit Claude Desktop completely and open it again. Then ask: "Using activitywatch, list my
buckets." You should see `aw-watcher-window_<your computer>` and `aw-watcher-afk_<your computer>`.
If not, read `mcp-server-activitywatch.log` in Claude Desktop's logs folder: `~/Library/Logs/Claude`
on macOS; on Windows `%APPDATA%\Claude\logs`, or `%LOCALAPPDATA%\Claude\logs` in some versions.

The connector has three tools that change things: `activitywatch_add_category`,
`activitywatch_update_category` and `activitywatch_delete_category`. Claude asks before using a
tool unless you told it to always allow that one; keep those three on "ask".

### Claude Code

```sh
claude mcp add --scope user --transport stdio activitywatch -- node "$HOME/.local/opt/activitywatch-mcp-server/dist/index.js"
```

On Windows, give the full path to `dist\index.js` from the Windows block above instead.

## The daily timesheet routine

At the end of the day:

1. Open a new chat in Claude Desktop (or Claude Code) on the laptop you worked on.
2. Paste the prompt below. Fill in the date, the next day's date and your UTC offset. Get the
   offset with `date +%z` (macOS, Linux; `+0200` is written `+02:00`) or `Get-Date -Format zzz`
   (Windows).
3. Allow the ActivityWatch tools when Claude asks.
4. Check the draft. Fix what is wrong, decide what the gaps and idle stretches were, and log the
   time against tasks in Kaneo yourself.
5. If a lot was Uncategorized, add or adjust a category rule so tomorrow's draft is better.

To avoid pasting it every day, save the prompt as the instructions of a Claude project, and just
write the dates and offset in a new chat in that project.

```text
Draft my timesheet for DATE (YYYY-MM-DD) from ActivityWatch. My UTC offset that day was OFFSET
(+HH:MM). The next day is NEXT-DATE.

This is a draft for me to check. Do not log time anywhere, and do not add, change or delete any
ActivityWatch category or setting.

1. Call activitywatch_get_categories. Build RULES: a list with one [name, rule] pair for each
   category, using its "name" list and its "rule" object exactly as given, for example
   [["Acme", "Acme Website"], {"type": "regex", "regex": "acme-website|acme website", "ignore_case": true}].
   If a rule's regex is empty, use {"type": "none"} for it. Write each regex with single
   backslashes, because the query language does not undo JSON's doubled ones.

2. Call activitywatch_run_query exactly once.
   timeperiods: a list with one string: midnight at the start of DATE and midnight at the start
   of NEXT-DATE, both with my offset, joined by a slash. For example, for 2026-12-18 at +02:00:
   ["2026-12-18T00:00:00+02:00/2026-12-19T00:00:00+02:00"]. Use full timestamps like that even
   though the tool's description shows bare dates: bare dates mean UTC days, not my day.
   query: one single string with exactly these statements, with RULES filled in:

   afk = flood(query_bucket(find_bucket("aw-watcher-afk_")));
   not_afk = filter_keyvals(afk, "status", ["not-afk"]);
   window = flood(query_bucket(find_bucket("aw-watcher-window_")));
   active = filter_period_intersect(window, not_afk);
   active = categorize(active, RULES);
   idle = filter_period_intersect(window, filter_keyvals(afk, "status", ["afk"]));
   RETURN = {"active_seconds": sum_durations(active), "by_category": sort_by_duration(merge_events_by_keys(active, ["$category"])), "top_titles": limit_events(sort_by_duration(merge_events_by_keys(active, ["$category", "app", "title"])), 60), "idle_titles": limit_events(sort_by_duration(merge_events_by_keys(idle, ["app", "title"])), 20), "afk_timeline": sort_by_timestamp(afk)};

   If the call fails, show me the error and stop. Do not estimate anything instead.

3. Write the draft from that result only.
   - Project time: a table with one row per Kaneo project. The project is the second part of the
     category name ("Acme > Acme Website" is the project "Acme Website"). A category with one
     part is its own project, except Uncategorized, and anything whose first part is Personal.
     Columns: Kaneo project, time, what the time went on (a few words, from the top titles), and
     the top titles behind it.
   - Times are the durations ActivityWatch returned, written h:mm and cut down to the whole
     minute. Never round up, pad, spread or move time between rows, and add no time for anything
     that is not in the result.
   - Uncategorized: its own row, with its top titles. Where a title plainly names a project, say
     which, marked "suggested". Otherwise leave it for me to place.
   - Personal (any category whose first part is Personal): one line, outside the project table.
   - Totals: the sum of the rows, and active_seconds, both as h:mm. If they differ, say by how much.
   - Idle: from afk_timeline, every "afk" stretch of 15 minutes or more between my first and last
     activity, with start and end in my local time, and the window in front at the time (from
     idle_titles). If that window was a call or meeting app (Zoom, Teams, Meet, Slack huddle and
     the like), mark it "possible call": it may be work, but it is not in the project time until
     I say so.
   - Gaps: every stretch of 15 minutes or more between my first and last activity with no
     afk_timeline events at all (laptop off or asleep, or ActivityWatch not running), with start
     and end in my local time. ActivityWatch knows nothing about these, so ask me what they were
     and do not fill them in.
   - Timestamps in the result are UTC; convert them with my offset before showing them.
   - Finish with a short list of what I should check before I log this in Kaneo.
```

**Why the prompt is so exact.** It gives Claude the query word for word, so the numbers come from
ActivityWatch's own engine every day, computed the same way, instead of from a query Claude writes
afresh. It asks for full timestamps because a bare date would be a UTC day, which for anyone not on
UTC starts and ends hours away from their own midnight. The query was tested against the server in
ActivityWatch 0.14.4 (both the default Python server and the Rust one) with a made up day: the
category totals, active total, idle stretches and the gap came out exactly as expected, and an
empty day returned zeros instead of an error.

## What ActivityWatch cannot do

- **It does not sync between devices** (as set up here). Each laptop has its own record. If you
  worked on two computers, run the routine on each and add the drafts up. (ActivityWatch has an
  experimental sync tool; Wakeel does not use it.)
- **A phone is not covered.** Calls, messages and email on your phone leave no trace. A call taken
  on the phone shows up on the laptop as a gap or an idle stretch, which the draft lists so you
  can fill it in.
- **Time away from the laptop is invisible.** Meetings in a room, whiteboard sessions, thinking on
  a walk: all gaps or idle. The draft flags them; only you can say what they were.
- **Reading or watching without touching anything** for more than 3 minutes counts as idle,
  including a video call you only listen to. The draft marks idle stretches in call apps as
  "possible call".
- **It knows projects, not tasks.** Categories tell it which Kaneo project; which task within it
  is yours to pick when you log the time.
- **It is only as good as the window titles.** If the project's name is in no title (a generic
  "Untitled" document, say), the time is Uncategorized until you add a rule or name things better.

## For the owner

- **Nothing to run centrally.** There is no server and no database to back up for this part of
  Wakeel. Each person's record lives and dies with their laptop, which is the point: the timesheet
  in Kaneo is the record you keep, and the person checks it before it gets there.
- **Tell the team what it records**, using the two sections at the top of this README, before
  asking them to install it. Do not ask anyone for their raw ActivityWatch data; ask for the
  timesheet.
- **Pilot first:** one laptop per OS, through a full week of drafts, before the whole team.
- **Category rules are per laptop.** A shared starting set (Export, then Import) saves everyone
  typing the same client rules; keep it private.

## Upgrading

Checked on 2026-12-19:

| What | Version | Where it was checked |
|---|---|---|
| ActivityWatch | 0.14.4, released 2026-12-17, the latest stable release | GitHub release `v0.14.4` |
| winget package | `ActivityWatch.ActivityWatch` 0.14.4, user scope available | `manifests/a/ActivityWatch/ActivityWatch/0.14.4` in microsoft/winget-pkgs |
| Homebrew cask | `activitywatch` 0.14.4 | formulae.brew.sh |
| MCP server | commit `5fbf8ffbeb4489746ce4c143ce98a700367c1050`, 2026-04-15 | GitHub |

The four checksums in the scripts were computed from the release downloads, and match the winget
manifest (Windows installer) and the Homebrew cask (both Mac disk images) for 0.14.4.

To move to a newer ActivityWatch:

1. Find the release: `gh api repos/ActivityWatch/activitywatch/releases/latest --jq .tag_name`.
   Read its notes, and wait a week or so after a release before rolling it out.
2. Download these assets from it and take their SHA-256 (`sha256sum FILE`, or `shasum -a 256 FILE`
   on a Mac):
   - `activitywatch-vX.Y.Z-windows-x86_64-setup.exe` for `$AwSetupSha256` in `install-windows.ps1`
   - `activitywatch-vX.Y.Z-macos-arm64.dmg` and `activitywatch-vX.Y.Z-macos-x86_64.dmg` for
     `install-macos.sh`
   - `activitywatch-vX.Y.Z-linux-x86_64.zip` and `activitywatch-vX.Y.Z-linux-x86_64-manylinux_2_28.zip`
     for `install-linux.sh`
3. Cross-check: the Windows value should match `InstallerSha256` in the winget manifest for that
   version, and the Mac values should match `brew info --json=v2 --cask activitywatch`.
4. Change the version and the checksums in the three scripts, run each one on a test laptop, then
   tell the team to run their script again.

Each script leaves the data alone; only the program is replaced. On Linux the old version's folder
stays in `~/.local/opt` until you delete it.

## Uninstall

- **Windows:** Settings, Apps, ActivityWatch, Uninstall. Then delete
  `%LOCALAPPDATA%\activitywatch` to delete the data.
- **macOS:** quit it from the menu bar, then `brew uninstall --cask activitywatch` (or drag the app
  to the Bin), and delete `~/Library/LaunchAgents/net.activitywatch.aw-qt.plist`. Delete
  `~/Library/Application Support/activitywatch` to delete the data.
- **Linux:** quit it from the tray, then delete `~/.local/opt/activitywatch*`,
  `~/.config/autostart/aw-qt.desktop` and `~/.local/share/applications/activitywatch.desktop`.
  Delete `~/.local/share/activitywatch` and `~/.config/activitywatch` to delete the data.
- **The MCP server:** remove the `"activitywatch"` entry from `claude_desktop_config.json` (or
  `claude mcp remove --scope user activitywatch`), then delete its folder.
