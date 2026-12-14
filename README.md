# UsageTracker

A minimal macOS menu bar app that shows how much of your AI subscription limits you
have used. No dashboard, no settings window, no history — a number in the menu bar and
a small popover with the details.

- **Claude**: 5-hour, weekly and per-model weekly limits read from the Claude Code
  sign-in you already have.
- **OpenCode**: OpenCode Go 5-hour/weekly/monthly limits and Console budgets, read
  through your local `opencode` CLI. The 5-hour row comes from the field the API calls
  "rolling".

Providers are detected, not configured: each one appears only if you are already signed
in to it, and disappears if you sign out. If none are signed in, the popover says so
instead of showing an empty shell.

The menu bar shows the highest current utilization ("53%"), or "`–`" before the first
fetch. It only counts rate-limit windows — Claude's windows and OpenCode's 5-hour,
weekly and monthly limits. Spend budgets never move the menu bar number, because a
budget percentage is a different kind of measurement; they still appear in the popover.

The popover lists each window with its percentage, a bar, the reset time and, for
budgets, the amount spent. Once the list gets long it scrolls, with the footer
(updated time, refresh, quit) pinned below it.

## Install

Download `UsageTracker-<version>.zip` (or the `.dmg`) from this repository's Releases
page and move `UsageTracker.app` to `/Applications`.

The first launch is blocked. The app is ad-hoc signed, not notarized, so macOS refuses
to open it until you approve it once, and the dialog offers no Open button (on macOS 15
and later, right-click → Open does not get around this either).

1. Try to open the app. macOS warns and offers only to dismiss it. Close the dialog.
2. Open **System Settings → Privacy & Security**, scroll to **Security**, click
   **Open Anyway** for UsageTracker, then authenticate. The button appears for about an
   hour after the blocked attempt.
3. Open the app again. It runs normally from then on.

Only do this if you trust this project: that warning means macOS could not check the
app for malware before handing it to you.

**Alternative, if you would rather not use the Settings pane.** After copying the app to
`/Applications`:

```sh
xattr -dr com.apple.quarantine /Applications/UsageTracker.app
```

That removes the "downloaded from the internet" marker that makes macOS check the app,
so it opens with no prompt. It also skips Gatekeeper's first-run check entirely, which
is why it is the fallback rather than the instructions.

Each release is a new build, so macOS may ask you to approve the next one too.

**Check the download.** Download `SHA256SUMS` from the same release next to the other
files, then:

```sh
shasum -a 256 -c SHA256SUMS
```

**Prefer no warning at all?** [Build from source](#build-from-source): apps built on
your own Mac are never quarantined, so they launch with no prompt.

## Requirements

- macOS 14 or newer.
- **Claude**: [Claude Code](https://claude.com/claude-code) installed and signed in
  (`claude`) on the same Mac. If the login expires, run `claude` and relaunch the app.
- **OpenCode** (optional): the `opencode` CLI installed and signed in to the OpenCode
  Console (`opencode auth login`) with a workspace that has a Go plan or budgets. If any
  of that is missing, the provider simply doesn't appear. Homebrew, `~/.opencode/bin`,
  `~/.local/bin`, `~/.bun/bin` and `PATH` are searched for the binary.

## How the data is obtained

**Claude.** The app reads Claude Code's own OAuth token from the login Keychain and
calls Anthropic's usage endpoint (`/api/oauth/usage`) roughly every five minutes. The
read is read-only and happens through `/usr/bin/security`, the same command Claude Code
users already trust, so the app gets no Keychain access of its own and cannot modify
anything. The token is held in memory for the length of a request, is never written
anywhere, never refreshed, and never logged. The endpoint is undocumented and may change
without notice.

**OpenCode.** Before anything runs, the app checks opencode's own local database
(`~/.local/share/opencode/opencode.db`, or under `$XDG_DATA_HOME`) read-only for an
active Console credential row. It asks the database whether a credential row exists and
never selects, decodes or keeps its value. Without that row nothing is spawned and the
provider stays hidden. With it, the app runs your `opencode` CLI's
`api experimental.usage.limits` command, which handles its own authentication and
contacts opencode.ai with the Console login saved by `opencode auth login`.

The command always runs with `--standalone`, which keeps a private server inside that
one call: the app never starts or modifies your shared background service and leaves
nothing running. It only reads the JSON the command prints; it never sees or stores
OpenCode credentials. The command is experimental and may change without notice.

Both providers are re-checked on every poll, so signing in or out shows up within a few
minutes. Claude and OpenCode refresh independently every five minutes, when the popover
opens, and when you press the refresh button — never more than once a minute per
provider and never overlapping. A failed refresh leaves the last good numbers on screen
with their age and a short note explaining what went wrong.

Budget amounts are shown as a ratio bar plus the raw `spent / limit` values. Their units
are not documented, so they are only formatted as dollars when both numbers look like
plain dollar amounts; otherwise the raw numbers are shown.

The OpenCode CLI is looked for in this order: `/opt/homebrew/bin/opencode`,
`/usr/local/bin/opencode`, `~/.opencode/bin/opencode`, `~/.local/bin/opencode`,
`~/.bun/bin/opencode`, then the first executable `opencode` on `PATH`. Only a regular
executable file counts.

## Privacy

No telemetry, no analytics, no crash reporting, no account of any kind. Nothing leaves
the Mac except the requests described above: one to Anthropic's usage endpoint, and —
only when an OpenCode Console credential exists — one made by your own `opencode` CLI to
opencode.ai. Both use credentials that already exist on the machine. The app stores no
preferences at all. It does not store, log or transmit tokens, usage data or workspace
identifiers.
The Claude token is read fresh for each request, used only in the `Authorization`
header sent to Anthropic's own API, and then dropped; it is never written to disk, never
sent anywhere else, and never refreshed or modified by this app.

**On Anthropic's terms.** Anthropic's terms state that developers "may not collect,
store, or intermediate Claude.ai credentials or session tokens", and in general the use
of a local Claude Code login by a third-party app may fall outside what Anthropic
permits. This app reads the token Claude Code already stores on the machine, read-only
and through `/usr/bin/security`, keeps it in memory for a single request to Anthropic's
own API, and never stores or forwards it. Whether that is acceptable is not something
this project can decide: check Anthropic's current terms yourself before relying on it.
This project makes no legal claim either way.

## Not affiliated

This is an independent project. It is not affiliated with, endorsed by, or supported by
Anthropic or OpenCode. "Claude" and "Anthropic" are trademarks of Anthropic PBC;
"OpenCode" belongs to its respective owners. Both usage endpoints are undocumented and
can break at any time — if they do, the app shows an error in the popover rather than
invented numbers.

## Build from source

```sh
swift build -c release        # compile only
scripts/build-app.sh          # compile + assemble + sign build/UsageTracker.app
open build/UsageTracker.app   # launch (menu bar only, no Dock icon)
```

Requires Xcode 16 or newer (Swift 6). No third-party dependencies. Quit from the
popover, or `pkill -x UsageTracker`.

Builds made this way are **ad-hoc signed**, not notarized. A build made on your own Mac
is never quarantined, so it opens with no prompt; if you copy it to another Mac that
copy will be warned about like any other ad-hoc download. Packaging, release steps and
the optional notarized route are in [docs/RELEASING.md](docs/RELEASING.md).

## License

MIT — see [LICENSE](LICENSE).
