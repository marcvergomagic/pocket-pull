---
description: Pull new recordings from Hey Pocket and convert them to Obsidian meeting notes
argument-hint: "[optional: date like 2026-04-17 or ISO datetime]"
---

Pull new meetings from Hey Pocket and convert them into Obsidian meeting notes.

## Configuration

**Read user config first.** Before doing anything, read `~/.claude/pocket-pull/config.json`. This file defines:

| Key | Used as |
|---|---|
| `user_name` | First name (used in `### For <user_name>` action-item header and "the user" references below) |
| `vault_path` | Absolute path to the Obsidian vault |
| `vault_name` | Vault name for `obsidian-cli` |
| `timezone_label` | Stamp on meeting Date lines (e.g. `EDT`, `PST`, `CET`) |
| `timezone_name` | IANA timezone for date conversion (e.g. `America/New_York`) |
| `dst_window` | `{ "label_summer": "EDT", "label_winter": "EST", "summer_start": "2026-03-08", "summer_end": "2026-11-01" }` — used to pick the right label per recording date |
| `corrections_file` | Path to a `{ "corrections": { "from": "to" } }` JSON file (tilde expansion supported) |
| `default_collections` | Array of always-applied collection wikilinks (e.g. `["[[Meetings]]", "[[HeyPocket]]"]`) |
| `pricing.input_per_mtok` / `output_per_mtok` | Opus 4.7 list pricing for the cost footer |

The plugin's helper scripts (if any) live next to this command file at `<plugin_root>/helpers/`. Resolve `<plugin_root>` from the path of this file (one level up from `commands/`).

If `~/.claude/pocket-pull/config.json` doesn't exist, ask the user to run the plugin's `scripts/install.sh` first.

**Model: Opus 4.7 required.** This skill is calibrated for `claude-opus-4-7` end-to-end. The daily LaunchAgent runner pins the model with `--model claude-opus-4-7` and `--max-budget-usd 7`. When invoked interactively, verify the current session is on Opus 4.7 — if not, ask the user to switch with `/model opus` before proceeding. The cost-line formula at the bottom of each note assumes Opus 4.7 list pricing.

## Pipeline

1. **Find the cutoff date** for "new":
   - If an argument was provided: use it as the `recordingDateAfter` (accept `YYYY-MM-DD` → append `T00:00:00Z`, or full ISO datetime as-is).
   - Otherwise: find the most recent meeting note in `<vault_path>/Calendar/Records/Meetings/` matching pattern `YYYY-MM-DD *.md` and use that date + 1 hour as the cutoff.

2. **Query Pocket**: call `mcp__pocket__search_pocket_conversations_timerange` with the cutoff. Paginate via `nextRecordingDateBeforeExclusive` until `hasMore: false`. If the response is oversized and spills to a file, use:
   ```
   jq -r '.[0].text | fromjson | .data.recordings[] | "\(.recordingDate) | \(.recordingId) | \(.recordingTitle)"' <file>
   ```

3. **Screen recordings**: flag obvious tests/short clips (under ~60 seconds of content, titles like "test" or single-word fragments) and skip anything with no meaningful content. If running interactively (TTY), show the list to the user and ask which to convert if any look questionable. If running non-interactively (e.g. invoked via `claude -p` from the daily LaunchAgent), do **not** prompt — use your best judgment to filter obvious tests, duplicates of already-existing meeting notes, and built-in Pocket tutorials, and proceed without confirmation. The user will delete any note they don't want.

4. **Fetch transcripts**: call `mcp__pocket__get_pocket_conversation` per recording (or batched). For oversized responses that spill to files, extract via Python:
   ```python
   import json
   def fmt(s): return f"{int(s)//60:02d}:{int(s)%60:02d}"
   with open(path) as f: d = json.loads(json.loads(f.read())[0]['text'])
   segs = d['data'][0]['transcriptSegments']
   ```

5. **Fetch action items**: call `mcp__pocket__search_pocket_actionitems` with `recordingDateFrom` = cutoff. Match action items to their recordings by `recordingId`. Split by `assignee == "me"` (→ the user) vs everything else (→ Others).

6. **Write each note** to `<vault_path>/Calendar/Records/Meetings/YYYY-MM-DD Title In Title Case.md`. Use the date from the `search_pocket_conversations_timerange` endpoint (start time), not `get_pocket_conversation` (completion time).

   - YAML frontmatter with `up`, `related`, `created`, `collections` (use `default_collections` from config + any inferred topic collections), `groupMeetings`, `one-liner`.
   - `# Title`
   - `## Meeting Info`:
     - **Date**: `YYYY-MM-DD HH:MM <timezone_label>` — convert UTC `recordingDate` to `timezone_name`, then pick `label_summer` or `label_winter` based on `dst_window` from config.
     - **Length**: `Hh Mm` from the last segment's `end` time (e.g. `1h 13m`, `4m`)
     - **Type**: `None`
     - **Attendees**: inferred from the transcript (speakers + any names mentioned as participants)
   - `## Action Items` with `### For <user_name>` and `### For Others` sub-sections; each item `- [ ] **Label** — context (priority, due date)`; use `*(none captured)*` for empty subsections
   - `## My Notes` — `*blank*` placeholder for the user to fill in by hand later
   - `## Mindmap` wrapped in a ` ```markmap ` fenced code block. **The first lines inside the fence must be a YAML frontmatter block delimited by `---` markers**, like this:
     ````
     ```markmap
     ---
     markmap:
       height: 482
     ---

     - **Central Theme**
         - Main Branch
             - Node
     ```
     ````
     The `---` delimiters are required — without them, the Mindmap Nextgen plugin does not recognize the config and the diagram fails to render. Use hierarchical bullets (Central Theme → Main Branches → Nodes).
   - `## Enhanced Notes` — `### Summary` paragraph + topic-headed bullet sections (Granola-style, organized by subject not chronology)
   - `Hey Pocket recording ID:` backtick line
   - `## Transcript` — full segments as `**Speaker** (MM:SS): text` with blank lines between
   - At the very end of the file (after the transcript), append a horizontal rule and a one-line cost estimate:
     ```
     ---
     *Estimated generation cost: ~$X.XX (Opus 4.7 list price)*
     ```
     Compute `X.XX` as `(note_size_kb × 0.022) + 0.05`, rounded to 2 decimals. `note_size_kb` is the total byte size of the file you just wrote, divided by 1024. This is a rough estimate — output tokens dominate, and Opus 4.7 charges `$pricing.output_per_mtok` per output Mtok and `$pricing.input_per_mtok` per input Mtok.

7. **Apply name corrections** before writing (global replace). Read mappings from the path in `corrections_file` from config (expand `~`). The `corrections` object is `{ "from": "to" }` pairs. Apply longest keys first to avoid prefix collisions. If the file is missing or has an empty corrections object, skip this step.

8. **Backdate the file's FS birth time and mtime** to match the meeting's actual start time so "Sort by created date" in the file explorer lists meetings in chronological order (not in pull order). After writing each note, parse the meeting time from the `## Meeting Info` Date line you just wrote (`YYYY-MM-DD HH:MM <timezone_label>`) and run:
   ```bash
   # MM/DD/YYYY HH:MM:SS in local time for SetFile (birth time)
   /usr/bin/SetFile -d "$(date -j -f "%Y-%m-%d %H:%M %Z" "2026-05-04 12:01 EDT" "+%m/%d/%Y %H:%M:%S")" "$path"
   # YYYYMMDDhhmm.SS for touch (mtime + atime)
   /usr/bin/touch -t "$(date -j -f "%Y-%m-%d %H:%M %Z" "2026-05-04 12:01 EDT" "+%Y%m%d%H%M.00")" "$path"
   ```
   Both commands run together. SetFile is at `/usr/bin/SetFile` on macOS (Xcode CLI tools). If SetFile is unavailable, skip silently — the runner's safety-net will retry.

9. **Summarize** at the end: list files created with sizes, flag any speaker-ID issues (if Pocket diarization is broken — each segment has a unique "Unknown Speaker N" tag — mention that the user can enroll a Voice Print in Pocket to fix it), and note any action items worth highlighting (high priority, near-term due dates).

## Notes

- Filename format: `YYYY-MM-DD Title.md` (single-digit months/days zero-padded).
- Pocket diarization is broken until the user enrolls a Voice Print in the Pocket app — every segment gets a fresh "Unknown Speaker N" tag. Flag this in the summary if it shows up.
- Transcripts are long; transcripts go at the bottom of each note.
- `recordingDate` from Pocket is UTC. Convert to `timezone_name` from config for the `Date` field and append the appropriate `timezone_label` per the DST window so the timezone is unambiguous on the page.

$ARGUMENTS
