# UsageTracker

A minimal macOS menu bar app that shows how much of your AI subscription limits you
have used. No dashboard, no settings window, no history — a number in the menu bar and
a small popover with the details.

- **Claude** (on by default): 5-hour, weekly and per-model weekly limits read from the
  Claude Code sign-in you already have.
- **OpenCode** (opt-in): OpenCode Go 5-hour/weekly/monthly limits and Console budgets,
  read through your local `opencode` CLI. The 5-hour row comes from the field the API
  calls "rolling".

The menu bar shows the highest current utilization ("53%"), or "`–`" before the first
fetch. It only counts rate-limit windows — Claude's windows and OpenCode's 5-hour,
weekly and monthly limits. Spend budgets never move the menu bar number, because a
budget percentage is a different kind of measurement; they still appear in the popover.

The popover lists each window with its percentage, a bar, the reset time and, for
budgets, the amount spent. Once the list gets long it scrolls, with the footer
(updated time, refresh, quit) pinned below it.

## Requirements

- macOS 14 or newer.
- **Claude**: [Claude Code](https://claude.com/claude-code) installed and signed in
  (`claude`) on the same Mac. If the login expires, run `claude` and relaunch the app.
- **OpenCode** (optional): the `opencode` CLI installed, signed in to the OpenCode
  Console (`opencode auth login`) with a workspace that has a Go plan or budgets.
  Homebrew, `~/.opencode/bin`, `~/.local/bin`, `~/.bun/bin` and `PATH` are searched for
  the binary.

## How the data is obtained

**Claude.** The app reads Claude Code's own OAuth token from the login Keychain and
calls Anthropic's usage endpoint (`/api/oauth/usage`) roughly every five minutes. The
read is read-only and happens through `/usr/bin/security`, the same command Claude Code
users already trust, so the app gets no Keychain access of its own and cannot modify
anything. The token is held in memory for the length of a request, is never written
anywhere, never refreshed, and never logged. The endpoint is undocumented and may change
without notice.

**OpenCode.** This provider is **off until you click Enable** in the popover, because it
makes a request through your own `opencode` CLI with your Console login. Once enabled,
the app runs `opencode api experimental.usage.limits`, which lets the CLI handle its own
authentication, and reads the JSON it prints. The app never sees or stores OpenCode
credentials. Turn it back off with the small "Disable" button in the OpenCode section.
That command is experimental and may change without notice.

Claude and OpenCode refresh independently every five minutes, when the popover opens,
and when you press the refresh button — never more than once a minute per provider and
never overlapping. A failed refresh leaves the last good numbers on screen with their
age and a short note explaining what went wrong.

Budget amounts are shown as a ratio bar plus the raw `spent / limit` values. Their units
are not documented, so they are only formatted as dollars when both numbers look like
plain dollar amounts; otherwise the raw numbers are shown.

The OpenCode CLI is looked for in this order: `/opt/homebrew/bin/opencode`,
`/usr/local/bin/opencode`, `~/.opencode/bin/opencode`, `~/.local/bin/opencode`,
`~/.bun/bin/opencode`, then the first executable `opencode` on `PATH`. Only a regular
executable file counts.

## Privacy

No telemetry, no analytics, no crash reporting, no account of any kind. Nothing leaves
the Mac except the two usage requests described above, both made with credentials that
already exist on the machine. The app stores one preference: whether OpenCode is
enabled. It does not store, log or transmit tokens, usage data or workspace identifiers.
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

Builds made this way are **ad-hoc signed**, not notarized: they run on the machine that
built them, but Gatekeeper will warn anyone else who opens a copy. Signing with a
Developer ID and notarizing are covered in [docs/RELEASING.md](docs/RELEASING.md),
along with packaging and the pre-release checklist.

## License

MIT — see [LICENSE](LICENSE).
