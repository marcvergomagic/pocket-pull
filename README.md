# pocket-pull

A Claude Code plugin that pulls new [Hey Pocket](https://heypocket.ai)
recordings into your Obsidian vault as fully-formatted meeting notes —
mindmap, action items, transcript, the works.

Works in two modes:

- **Manual** — install the plugin, run `/pocket-pull` in Claude Code whenever you want
- **Daily** — optional macOS LaunchAgent runs it for you each morning

Each meeting becomes a note like this:

```markdown
---
up:
related:
created: 2026-05-07
collections:
  - "[[Meetings]]"
  - "[[HeyPocket]]"
groupMeetings:
one-liner: Quick voice memo flagging the contract as tonight's must-do
---

# Contract Signing

## Meeting Info
- **Date**: 2026-05-07 16:47 EDT
- **Length**: 1m
- **Type**: None
- **Attendees**: Marc (solo voice memo)

## Action Items
### For Marc
- [ ] **Sign contract** — Finalize before EOD (high priority, due today)
### For Others
*(none captured)*

## My Notes
*blank*

## Mindmap
```markmap
---
markmap:
  height: 482
---
- **Contract Signing**
    - Tonight's Priority
        - Sign the contract
```

## Enhanced Notes
### Summary
...

Hey Pocket recording ID: `76468bd1-...`

## Transcript
**Unknown Speaker 1** (00:00): All right...

---
*Estimated generation cost: ~$0.11 (Opus 4.7 list price)*
```

## How it works

```
┌─────────────────────────────────────────────────────────────┐
│ ~/.claude/pocket-pull/                                      │  ← yours, edit freely
│   config.json                  (vault, name, timezone, ...) │     survives plugin upgrades
│   meeting-corrections.json     (name find/replace)          │
│   runner-wrapper.sh            (LaunchAgent entry point)    │
└─────────────────────────────────────────────────────────────┘
                            │
                            ▼ exec's latest installed plugin
┌─────────────────────────────────────────────────────────────┐
│ ~/.claude/plugins/cache/marcvergomagic/pocket-pull/X.Y.Z/   │  ← managed by Claude Code,
│   commands/pocket-pull.md         (skill spec)              │     read-only, auto-updates
│   commands/pocket-pull-status.md  (triage skill)            │
│   scripts/runner.sh               (the actual pull logic)   │
└─────────────────────────────────────────────────────────────┘
                            │
                            ▼ writes notes into
┌─────────────────────────────────────────────────────────────┐
│ <your vault>/Calendar/Records/Meetings/                     │
│   2026-05-07 Contract Signing.md                            │
│   ...                                                       │
└─────────────────────────────────────────────────────────────┘
```

The wrapper finds the newest installed plugin version automatically, so
plugin upgrades take effect without re-running the installer.

## Requirements

- **macOS** for the LaunchAgent (manual `/pocket-pull` works on any platform)
- **[Claude Code](https://claude.com/claude-code)** CLI with `claude-opus-4-7` access
- **[Hey Pocket](https://heypocket.ai)** account + their MCP server. The MCP
  server URL is typically `https://public.heypocketai.com/mcp` (streamable HTTP
  transport, bearer-token auth — you get the API key from your Hey Pocket
  account, usually starts with `pk_`). You configure this in Claude Code via
  `/mcp` after install.
- **[Obsidian](https://obsidian.md)** vault with these community plugins:
  - [Periodic Notes](https://github.com/liamcain/obsidian-periodic-notes) or core Daily Notes
  - [Templater](https://github.com/SilentVoid13/Templater) (for daily-note wayfinder links)
  - [Mindmap Nextgen](https://github.com/lijyze/obsidian-mindmap-nextgen) (renders markmap blocks)
- **jq** (`brew install jq`)
- **obsidian-cli** (`brew install yakitrak/yakitrak/obsidian-cli`) — for native daily-note creation on auto-runs. Degrades gracefully if absent.
- **Xcode Command Line Tools** (`xcode-select --install`) — for `SetFile` to backdate file creation times. Degrades gracefully if absent.

## Install

### 1. Add the marketplace

```bash
/plugin marketplace add marcvergomagic/claude-plugins
```

### 2. Install the plugin

```bash
/plugin install pocket-pull@marcvergomagic
```

This gives you `/pocket-pull` and `/pocket-pull-status` immediately. The
skill will refuse to run until you write a config file (step 3) and connect
the Hey Pocket MCP server (step 4).

### 3. Configure

```bash
~/.claude/plugins/cache/marcvergomagic/pocket-pull/*/scripts/install.sh
```

The installer prompts for your vault, name, timezone, and budget cap. It writes:

| File | Purpose |
|---|---|
| `~/.claude/pocket-pull/config.json` | Your settings (edit any time) |
| `~/.claude/pocket-pull/meeting-corrections.json` | Name find/replace (edit to taste) |

Then asks if you want daily auto-runs. If you say yes, it adds:

| File | Purpose |
|---|---|
| `~/.claude/pocket-pull/runner-wrapper.sh` | LaunchAgent entry — exec's latest plugin runner |
| `~/Library/LaunchAgents/com.<you>.pocketpull.plist` | The 8 AM trigger |

### 4. Connect Hey Pocket MCP

In Claude Code:

```
/mcp
```

Add the Hey Pocket server (URL: `https://public.heypocketai.com/mcp`, with
your bearer token). One-time setup.

### 5. Test it

```bash
FORCE=1 ~/.claude/pocket-pull/runner-wrapper.sh
```

Or just type `/pocket-pull` in any Claude Code session.

Then triage with `/pocket-pull-status`.

## Configuration

`~/.claude/pocket-pull/config.json`:

```json
{
  "user_name": "Marc",
  "vault_path": "/Users/marc/Obsidian/MyVault",
  "vault_name": "MyVault",
  "timezone_label": "EDT",
  "timezone_name": "America/New_York",
  "dst_window": {
    "label_summer": "EDT",
    "label_winter": "EST",
    "summer_start": "2026-03-08",
    "summer_end": "2026-11-01"
  },
  "claude_bin": "/Users/you/.local/bin/claude",
  "max_budget_usd": 7,
  "model": "claude-opus-4-7",
  "default_collections": ["[[Meetings]]", "[[HeyPocket]]"],
  "pricing": {
    "input_per_mtok": 15,
    "output_per_mtok": 75
  },
  "corrections_file": "~/.claude/pocket-pull/meeting-corrections.json"
}
```

Edits take effect on the next run — no reload needed.

### Name corrections

`~/.claude/pocket-pull/meeting-corrections.json`:

```json
{
  "corrections": {
    "Sandy": "Sami",
    "Markwardt": "Marquart"
  }
}
```

Applied as a global find/replace on each new note (longest keys first). Pocket
diarization often misspells names; this file is where you correct them.

### Schedule

To change times, edit `~/Library/LaunchAgents/com.<you>.pocketpull.plist`
(the `StartCalendarInterval` array) and reload:

```bash
launchctl unload ~/Library/LaunchAgents/com.<you>.pocketpull.plist
launchctl load ~/Library/LaunchAgents/com.<you>.pocketpull.plist
```

## Switching to a different machine (e.g., Mac mini)

1. Install the plugin + run `install.sh` on the new machine.
2. Re-add the Hey Pocket MCP server on the new machine via `/mcp` (the auth
   doesn't migrate automatically).
3. Disable the LaunchAgent on the old machine:
   ```bash
   launchctl unload ~/Library/LaunchAgents/com.<you>.pocketpull.plist
   ```
   Or run `uninstall.sh` there.

## Troubleshooting

**`/pocket-pull-status` shows MCP auth failure** — run `/mcp` and reconnect
the Hey Pocket server. Tokens expire.

**Every speaker shows as "Unknown Speaker N"** — Pocket's diarization needs a
Voice Print to identify you. Enroll one in the Pocket app (Profile → Voice
Print). This is a Pocket-side limitation.

**LaunchAgent never fires** — `launchctl list | grep pocketpull` should show
the agent. If not: `launchctl load ~/Library/LaunchAgents/com.<you>.pocketpull.plist`.
macOS does NOT catch up missed `StartCalendarInterval` fires after sleep —
that's why we have six triggers across the day.

**Plugin upgrade not taking effect** — the wrapper auto-finds the newest
installed version. Verify with: `~/.claude/pocket-pull/runner-wrapper.sh`.

## Uninstall

```bash
~/.claude/plugins/cache/marcvergomagic/pocket-pull/*/scripts/uninstall.sh
/plugin uninstall pocket-pull@marcvergomagic
```

Your meeting notes in the vault are untouched.

## License

MIT — see [LICENSE](LICENSE).
