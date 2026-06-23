#!/bin/bash
# pocket-pull daily runner.
#
# Reads user config from ~/.claude/pocket-pull/config.json and invokes
# /pocket-pull headlessly. Logs, writes status JSON, fires a macOS notification,
# appends a callout to today's daily note.
#
# This script ships with the plugin and is invoked via the wrapper at
# ~/.claude/pocket-pull/runner-wrapper.sh (which the LaunchAgent points at).

set -u

CONFIG_FILE="$HOME/.claude/pocket-pull/config.json"

if [ ! -f "$CONFIG_FILE" ]; then
  echo "ERROR: $CONFIG_FILE not found. Run the plugin's scripts/install.sh first." >&2
  exit 1
fi

USER_NAME=$(jq -r '.user_name' "$CONFIG_FILE")
VAULT_PATH=$(jq -r '.vault_path' "$CONFIG_FILE")
VAULT_NAME=$(jq -r '.vault_name' "$CONFIG_FILE")
CLAUDE_BIN=$(jq -r '.claude_bin' "$CONFIG_FILE")
MODEL=$(jq -r '.model // "claude-opus-4-7"' "$CONFIG_FILE")
MAX_BUDGET=$(jq -r '.max_budget_usd // 7' "$CONFIG_FILE")

LOG_DIR="$HOME/Library/Logs/pocket-pull"
MEETINGS_DIR="$VAULT_PATH/Calendar/Records/Meetings"
DAYS_DIR="$VAULT_PATH/Calendar/Days"
STATUS_FILE="$LOG_DIR/last-run.json"

mkdir -p "$LOG_DIR"

# Idempotency check: launchd fires at multiple times to handle missed
# sleeping-laptop triggers. Skip if today already succeeded.
TODAY=$(date +%Y-%m-%d)
if [ -f "$STATUS_FILE" ]; then
  LAST_DATE=$(jq -r '.date // ""' "$STATUS_FILE" 2>/dev/null)
  LAST_STATUS=$(jq -r '.status // ""' "$STATUS_FILE" 2>/dev/null)
  if [ "$LAST_DATE" = "$TODAY" ] && [ "$LAST_STATUS" = "ok" ]; then
    if [ "${FORCE:-0}" != "1" ]; then
      exit 0
    fi
  fi
fi

# Run from the vault dir so MCP servers/skills with project-scoped config load.
# The Hey Pocket MCP server is typically registered at project scope.
cd "$VAULT_PATH" || { echo "Cannot cd to $VAULT_PATH" >&2; exit 1; }

DATE=$(date +%Y-%m-%d)
LOG_FILE="$LOG_DIR/$DATE.log"
DAILY_NOTE="$DAYS_DIR/$DATE.md"

START_TIME=$(date -u +%Y-%m-%dT%H:%M:%SZ)
START_EPOCH=$(date +%s)

# Snapshot existing meeting filenames before the run.
BEFORE=$(ls -1 "$MEETINGS_DIR" 2>/dev/null | sort)

{
  echo "===== Pocket Pull run @ $START_TIME ====="
  echo "Working dir: $(pwd)"
  echo "Config: $CONFIG_FILE"
  echo "Invoking: $CLAUDE_BIN -p /pocket-pull --permission-mode bypassPermissions --model $MODEL"
  echo "----- claude output -----"
} >> "$LOG_FILE"

EXIT_CODE=0
"$CLAUDE_BIN" \
  -p "/pocket-pull" \
  --permission-mode bypassPermissions \
  --model "$MODEL" \
  --max-budget-usd "$MAX_BUDGET" \
  --no-session-persistence \
  >> "$LOG_FILE" 2>&1 || EXIT_CODE=$?

END_TIME=$(date -u +%Y-%m-%dT%H:%M:%SZ)
DURATION_SEC=$(( $(date +%s) - START_EPOCH ))

{
  echo "----- end claude output -----"
  echo "===== Exit: $EXIT_CODE | End: $END_TIME | Duration: ${DURATION_SEC}s ====="
} >> "$LOG_FILE"

# Determine which meeting files are new
AFTER=$(ls -1 "$MEETINGS_DIR" 2>/dev/null | sort)
ALL_NEW=$(comm -13 <(echo "$BEFORE") <(echo "$AFTER") | grep -v '^$' || true)

# Filter to only HeyPocket-tagged files. Other tools (e.g., granola-pull) may
# drop files into the same dir during our run window — only count [[HeyPocket]] files.
NEW_FILES=""
EXCLUDED_FILES=""
if [ -n "$ALL_NEW" ]; then
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    if head -c 2000 "$MEETINGS_DIR/$f" 2>/dev/null | grep -q '\[\[HeyPocket\]\]'; then
      NEW_FILES+="${NEW_FILES:+$'\n'}$f"
    else
      EXCLUDED_FILES+="${EXCLUDED_FILES:+$'\n'}$f"
    fi
  done <<< "$ALL_NEW"
fi
NEW_COUNT=$(printf '%s\n' "$NEW_FILES" | grep -c '.' 2>/dev/null || true)
EXCLUDED_COUNT=$(printf '%s\n' "$EXCLUDED_FILES" | grep -c '.' 2>/dev/null || true)

if [ "$EXCLUDED_COUNT" -gt 0 ]; then
  {
    echo "Filtered out $EXCLUDED_COUNT non-HeyPocket file(s) that appeared during the run window:"
    printf '%s\n' "$EXCLUDED_FILES" | while IFS= read -r f; do
      [ -z "$f" ] && continue
      echo "  - $f"
    done
  } >> "$LOG_FILE"
fi

# Safety net: align FS birth time + mtime to the meeting's actual datetime
if [ "$NEW_COUNT" -gt 0 ]; then
  printf '%s\n' "$NEW_FILES" | while IFS= read -r f; do
    [ -z "$f" ] && continue
    fpath="$MEETINGS_DIR/$f"
    [ -f "$fpath" ] || continue
    date_line=$(grep -m1 '^- \*\*Date\*\*:' "$fpath" || true)
    if [[ "$date_line" =~ ([0-9]{4}-[0-9]{2}-[0-9]{2})[[:space:]]+([0-9]{2}:[0-9]{2})[[:space:]]+([A-Z]{3,4}) ]]; then
      meeting_dt="${BASH_REMATCH[1]} ${BASH_REMATCH[2]} ${BASH_REMATCH[3]}"
      setfile_fmt=$(date -j -f "%Y-%m-%d %H:%M %Z" "$meeting_dt" "+%m/%d/%Y %H:%M:%S" 2>/dev/null || true)
      touch_fmt=$(date -j -f "%Y-%m-%d %H:%M %Z" "$meeting_dt" "+%Y%m%d%H%M.00" 2>/dev/null || true)
      if [ -n "$setfile_fmt" ] && [ -n "$touch_fmt" ]; then
        /usr/bin/SetFile -d "$setfile_fmt" "$fpath" 2>/dev/null || true
        /usr/bin/touch -t "$touch_fmt" "$fpath" 2>/dev/null || true
        echo "Backdated FS times → $f ($meeting_dt)" >> "$LOG_FILE"
      fi
    fi
  done
fi

# Status classification
if [ "$EXIT_CODE" -eq 0 ]; then
  STATUS="ok"
  ICON="✅"
  TITLE="Pocket pull"
  if [ "$NEW_COUNT" -gt 0 ]; then
    SUBTITLE="$NEW_COUNT new meeting note(s)"
  else
    SUBTITLE="No new recordings"
  fi
else
  STATUS="error"
  ICON="❌"
  TITLE="Pocket pull failed"
  SUBTITLE="Exit $EXIT_CODE — check log"
fi

# Status JSON
NEW_FILES_JSON=$(printf '%s\n' "$NEW_FILES" | grep -v '^$' | jq -R -s -c 'split("\n") | map(select(length > 0))' 2>/dev/null || echo "[]")
jq -n \
  --arg date "$DATE" \
  --arg started "$START_TIME" \
  --arg ended "$END_TIME" \
  --arg status "$STATUS" \
  --argjson exit "$EXIT_CODE" \
  --argjson duration "$DURATION_SEC" \
  --argjson new_count "$NEW_COUNT" \
  --argjson new_files "$NEW_FILES_JSON" \
  --arg log_file "$LOG_FILE" \
  '{date:$date, started:$started, ended:$ended, status:$status, exit_code:$exit, duration_sec:$duration, new_files_count:$new_count, new_files:$new_files, log_file:$log_file}' \
  > "$STATUS_FILE"

# macOS notification
SAFE_SUBTITLE=$(printf '%s' "$SUBTITLE" | sed 's/"/\\"/g')
SAFE_TITLE=$(printf '%s' "$ICON $TITLE" | sed 's/"/\\"/g')
osascript -e "display notification \"$SAFE_SUBTITLE\" with title \"$SAFE_TITLE\"" 2>/dev/null || true

# Daily-note callout via Obsidian's native daily-note creation
OBSIDIAN_CLI="/opt/homebrew/bin/obsidian-cli"
DAILY_NOTE_CREATED_BY_RUNNER=0
if [ ! -f "$DAILY_NOTE" ]; then
  if pgrep -x "Obsidian" > /dev/null 2>&1 && [ -x "$OBSIDIAN_CLI" ]; then
    echo "Daily note missing — invoking Obsidian to create via Daily Notes plugin..." >> "$LOG_FILE"
    "$OBSIDIAN_CLI" daily --vault "$VAULT_NAME" >> "$LOG_FILE" 2>&1 || true
    for _ in 1 2 3 4 5; do
      [ -f "$DAILY_NOTE" ] && break
      sleep 1
    done
    if [ -f "$DAILY_NOTE" ]; then
      DAILY_NOTE_CREATED_BY_RUNNER=1
    fi
  else
    echo "Daily note missing and Obsidian not running — skipping daily-note callout (notification + log only)." >> "$LOG_FILE"
  fi
fi

# Render Templater date expressions in newly-created daily note
if [ "$DAILY_NOTE_CREATED_BY_RUNNER" = "1" ]; then
  YESTERDAY=$(date -v-1d +%Y-%m-%d)
  TOMORROW=$(date -v+1d +%Y-%m-%d)
  python3 - "$DAILY_NOTE" "$YESTERDAY" "$TOMORROW" <<'PYEOF'
import re, sys
path, yesterday, tomorrow = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path) as f:
    content = f.read()
pattern = re.compile(r'<%[^%]*?tp\.date\.now\(\s*["\'][^"\']*?["\']\s*,\s*(-?\d+)[^%]*?%>')
def repl(m):
    offset = int(m.group(1))
    return yesterday if offset < 0 else tomorrow if offset > 0 else ""
new_content = pattern.sub(repl, content)
if new_content != content:
    with open(path, 'w') as f:
        f.write(new_content)
PYEOF
  echo "Rendered Templater date expressions in newly-created daily note." >> "$LOG_FILE"
fi

if [ ! -f "$DAILY_NOTE" ]; then
  exit "$EXIT_CODE"
fi

CALLOUT_TYPE="note"
[ "$STATUS" != "ok" ] && CALLOUT_TYPE="warning"

{
  echo ""
  echo "> [!$CALLOUT_TYPE]+ Pocket pull · $DATE"
  if [ "$STATUS" = "ok" ] && [ "$NEW_COUNT" -gt 0 ]; then
    echo "> $ICON $NEW_COUNT new meeting note(s):"
    printf '%s\n' "$NEW_FILES" | while IFS= read -r f; do
      [ -z "$f" ] && continue
      basename="${f%.md}"
      echo "> - [[$basename]]"
    done
  elif [ "$STATUS" = "ok" ]; then
    echo "> $ICON No new recordings."
  else
    echo "> $ICON Status: \`$STATUS\` (exit $EXIT_CODE, duration ${DURATION_SEC}s)"
    echo "> Log: \`$LOG_FILE\`"
    echo "> Run \`/pocket-pull-status\` in Claude Code to triage and fix."
  fi
} >> "$DAILY_NOTE"

exit "$EXIT_CODE"
