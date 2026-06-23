---
description: Read the last pocket-pull run's status, summarize it, and offer fixes if anything failed
---

**Model: Opus 4.7 required** (matches the `/pocket-pull` pipeline). If the current session is on a different model, ask the user to switch with `/model opus` before triaging — error analysis and re-run decisions need the same reasoning quality as the original pull.

Triage the most recent automated `/pocket-pull` run.

## Steps

1. **Read user config**: `~/.claude/pocket-pull/config.json` — for the user's name and timezone.
2. **Read the status file**: `~/Library/Logs/pocket-pull/last-run.json`
3. **Read the corresponding log**: `log_file` field in the JSON (typically `~/Library/Logs/pocket-pull/YYYY-MM-DD.log`)
4. **Report**:
   - When the run started/ended (convert UTC → the user's `timezone_name` from config)
   - Status (`ok` / `error`) and exit code
   - List of new meeting notes created (link them as `[[basename]]`)
   - Any high-priority action items captured in those notes (parse the `### For <user_name>` sections of the new files)
5. **If status is `error`**: surface the most likely root cause from the log:
   - **MCP auth failure** (`401`, `unauthorized`, `not authenticated`) → suggest `/mcp` to re-authenticate the Pocket server
   - **Budget exceeded** → suggest raising `max_budget_usd` in `~/.claude/pocket-pull/config.json`
   - **Skill-level error** (could not parse Pocket response, etc.) → quote the relevant lines
   - **Timeout / hang** → suggest investigating the slow recording (check `duration_sec` in `last-run.json`)
   Then offer to:
   - Re-run interactively now (just call `/pocket-pull` from this session)
   - Edit the config or wrapper
   - Tail more of the log
6. **If status is `ok` but `new_files_count` is 0**: confirm "no new recordings since last run" and stop. No need to re-run.
7. **If status is `ok` and there are new files**: list them, mention any high-priority action items, and stop.

## Notes

- Don't be verbose. One screen of output max unless asked for more.
- The runner wrapper lives at `~/.claude/pocket-pull/runner-wrapper.sh` and exec's the latest installed plugin version's runner. The actual runner is inside the plugin cache.
- The LaunchAgent plist label is `com.<user>.pocketpull` — find with `launchctl list | grep pocketpull`.
- Pocket diarization is broken until the user enrolls a Voice Print in the Pocket app — flag this only if asked about speakers.
