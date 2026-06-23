#!/bin/bash
# pocket-pull installer.
#
# Two-step setup:
#   1. Always: writes ~/.claude/pocket-pull/config.json
#      (so /pocket-pull works manually from Claude Code).
#   2. Optional: installs the macOS LaunchAgent for daily auto-runs.
#
# IMPORTANT: pocket-pull requires the Hey Pocket MCP server to be configured
# in Claude Code (typically via `/mcp` → add the Hey Pocket server with your
# API key). This installer does NOT configure that — it's a separate step
# you'll do once in Claude Code after install.
#
# Safe to re-run. Existing config / corrections file are preserved unless
# you explicitly say otherwise.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

GREEN='\033[0;32m'
YELLOW='\033[0;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
BOLD='\033[1m'
RESET='\033[0m'

info()  { printf "${BLUE}ℹ${RESET}  %s\n" "$1"; }
ok()    { printf "${GREEN}✓${RESET}  %s\n" "$1"; }
warn()  { printf "${YELLOW}⚠${RESET}  %s\n" "$1"; }
fail()  { printf "${RED}✗${RESET}  %s\n" "$1" >&2; }
hdr()   { printf "\n${BOLD}%s${RESET}\n" "$1"; }

prompt() {
  local q="$1" default="${2:-}"
  if [ -n "$default" ]; then
    printf "${BOLD}?${RESET} %s [%s]: " "$q" "$default"
  else
    printf "${BOLD}?${RESET} %s: " "$q"
  fi
  read -r reply
  if [ -z "$reply" ] && [ -n "$default" ]; then
    reply="$default"
  fi
}

confirm() {
  local q="$1" default="${2:-y}"
  local hint="[Y/n]"
  [ "$default" = "n" ] && hint="[y/N]"
  printf "${BOLD}?${RESET} %s %s: " "$q" "$hint"
  read -r reply
  reply="${reply:-$default}"
  [[ "$reply" =~ ^[Yy]$ ]]
}

# ---------------------------------------------------------------------------
hdr "pocket-pull installer"
printf "Plugin root: %s\n" "$PLUGIN_ROOT"

# 1. Platform
if [[ "$(uname)" != "Darwin" ]]; then
  warn "Daily auto-runs require macOS (LaunchAgent). You can still use /pocket-pull manually on other platforms."
fi

# 2. Required tools
command -v jq >/dev/null 2>&1 || { fail "'jq' is required. Install with: brew install jq"; exit 1; }
ok "jq present"

CLAUDE_BIN="$(command -v claude || true)"
if [ -z "$CLAUDE_BIN" ]; then
  fail "Claude Code CLI not found in PATH. Install from https://claude.com/claude-code first."
  exit 1
fi
ok "Claude Code CLI at: $CLAUDE_BIN"

# 3. Soft checks
if [ ! -x /usr/bin/SetFile ]; then
  warn "SetFile not found. FS birth-time backdating will be skipped on auto-runs."
  warn "Fix later with: xcode-select --install"
else
  ok "SetFile (Xcode CLI tools) present"
fi

if ! command -v obsidian-cli >/dev/null 2>&1 && [ ! -x /opt/homebrew/bin/obsidian-cli ]; then
  warn "obsidian-cli not found. Daily-note auto-creation will be skipped."
  warn "Fix later with: brew install yakitrak/yakitrak/obsidian-cli"
else
  ok "obsidian-cli present"
fi

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------
hdr "Step 1: User config"

CONFIG_DIR="$HOME/.claude/pocket-pull"
CONFIG_FILE="$CONFIG_DIR/config.json"
mkdir -p "$CONFIG_DIR"

if [ -f "$CONFIG_FILE" ]; then
  info "Existing config at $CONFIG_FILE"
  if ! confirm "Overwrite it?" "n"; then
    ok "Keeping existing config."
    CONFIG_SKIPPED=1
  else
    CONFIG_SKIPPED=0
  fi
else
  CONFIG_SKIPPED=0
fi

if [ "${CONFIG_SKIPPED:-0}" -eq 0 ]; then
  # Auto-detect Obsidian vaults
  info "Scanning for Obsidian vaults..."
  mapfile -t CANDIDATE_VAULTS < <(find "$HOME/Obsidian" "$HOME/Documents" -maxdepth 2 -type d -name ".obsidian" 2>/dev/null | sed 's|/.obsidian||')

  VAULT_PATH=""
  if [ "${#CANDIDATE_VAULTS[@]}" -eq 1 ]; then
    VAULT_PATH="${CANDIDATE_VAULTS[0]}"
    ok "Found vault: $VAULT_PATH"
    if ! confirm "Use this vault?"; then VAULT_PATH=""; fi
  elif [ "${#CANDIDATE_VAULTS[@]}" -gt 1 ]; then
    echo "Found vaults:"
    for i in "${!CANDIDATE_VAULTS[@]}"; do
      printf "  %d) %s\n" "$((i+1))" "${CANDIDATE_VAULTS[$i]}"
    done
    prompt "Which one (number)?" "1"
    idx=$((reply - 1))
    VAULT_PATH="${CANDIDATE_VAULTS[$idx]}"
  fi

  if [ -z "$VAULT_PATH" ]; then
    prompt "Path to your Obsidian vault (absolute)"
    VAULT_PATH="$reply"
  fi

  [ -d "$VAULT_PATH/.obsidian" ] || { fail "$VAULT_PATH doesn't look like an Obsidian vault."; exit 1; }
  VAULT_NAME="$(basename "$VAULT_PATH")"

  prompt "Your first name (used in skill spec: '### For <name>')" "$USER"
  USER_NAME="$reply"

  prompt "Timezone label (summer/DST: EDT, PDT, BST...)" "EDT"
  TIMEZONE_LABEL="$reply"

  prompt "Winter timezone label (EST, PST, GMT...)" "EST"
  TIMEZONE_WINTER="$reply"

  prompt "IANA timezone name (America/New_York, America/Los_Angeles, ...)" "America/New_York"
  TIMEZONE_NAME="$reply"

  prompt "Max budget per daily run (USD)" "7"
  MAX_BUDGET="$reply"

  # Write config
  jq -n \
    --arg schema "https://raw.githubusercontent.com/marcvergomagic/pocket-pull/main/config.schema.json" \
    --arg user_name "$USER_NAME" \
    --arg vault_path "$VAULT_PATH" \
    --arg vault_name "$VAULT_NAME" \
    --arg timezone_label "$TIMEZONE_LABEL" \
    --arg timezone_name "$TIMEZONE_NAME" \
    --arg label_summer "$TIMEZONE_LABEL" \
    --arg label_winter "$TIMEZONE_WINTER" \
    --arg claude_bin "$CLAUDE_BIN" \
    --argjson max_budget_usd "$MAX_BUDGET" \
    --arg model "claude-opus-4-7" \
    --arg corrections_file "$CONFIG_DIR/meeting-corrections.json" \
    '{
      "$schema": $schema,
      user_name: $user_name,
      vault_path: $vault_path,
      vault_name: $vault_name,
      timezone_label: $timezone_label,
      timezone_name: $timezone_name,
      dst_window: {
        label_summer: $label_summer,
        label_winter: $label_winter,
        summer_start: "2026-03-08",
        summer_end: "2026-11-01"
      },
      claude_bin: $claude_bin,
      max_budget_usd: $max_budget_usd,
      model: $model,
      default_collections: ["[[Meetings]]", "[[HeyPocket]]"],
      pricing: { input_per_mtok: 15, output_per_mtok: 75 },
      corrections_file: $corrections_file
    }' > "$CONFIG_FILE"
  ok "Wrote $CONFIG_FILE"
fi

# Corrections file (don't overwrite)
CORRECTIONS_FILE="$CONFIG_DIR/meeting-corrections.json"
if [ ! -f "$CORRECTIONS_FILE" ]; then
  cp "$PLUGIN_ROOT/templates/meeting-corrections.example.json" "$CORRECTIONS_FILE"
  ok "Wrote $CORRECTIONS_FILE (edit to add your name corrections)"
else
  info "Existing $CORRECTIONS_FILE preserved"
fi

# ---------------------------------------------------------------------------
# Optional: LaunchAgent
# ---------------------------------------------------------------------------
echo ""
if [[ "$(uname)" != "Darwin" ]]; then
  info "Skipping LaunchAgent setup (non-macOS)."
  info "Use /pocket-pull manually from Claude Code to pull meetings on demand."
  hdr "IMPORTANT: Configure the Hey Pocket MCP server"
  echo "In Claude Code, run:  /mcp"
  echo "and add the Hey Pocket server with your API key (visit https://heypocket.ai to get one)."
  exit 0
fi

hdr "Step 2: Daily auto-run (optional)"

if ! confirm "Set up a macOS LaunchAgent to run /pocket-pull daily?"; then
  ok "Skipped. Use /pocket-pull manually when you want to pull."
  hdr "IMPORTANT: Configure the Hey Pocket MCP server"
  echo "In Claude Code, run:  /mcp"
  echo "and add the Hey Pocket server with your API key (visit https://heypocket.ai to get one)."
  exit 0
fi

USER_LOWER="$(jq -r '.user_name' "$CONFIG_FILE" | tr '[:upper:]' '[:lower:]' | tr -cd '[:alnum:]')"
LAUNCH_AGENT_LABEL="com.${USER_LOWER}.pocketpull"
WRAPPER_PATH="$CONFIG_DIR/runner-wrapper.sh"
PLIST_PATH="$HOME/Library/LaunchAgents/$LAUNCH_AGENT_LABEL.plist"
LOG_DIR="$HOME/Library/Logs/pocket-pull"

mkdir -p "$LOG_DIR"
mkdir -p "$HOME/Library/LaunchAgents"

# Wrapper script
cp "$PLUGIN_ROOT/templates/runner-wrapper.sh.template" "$WRAPPER_PATH"
chmod +x "$WRAPPER_PATH"
ok "Wrote wrapper: $WRAPPER_PATH"

# LaunchAgent plist
sed \
  -e "s|__LAUNCH_AGENT_LABEL__|$LAUNCH_AGENT_LABEL|g" \
  -e "s|__WRAPPER_PATH__|$WRAPPER_PATH|g" \
  -e "s|__HOME_DIR__|$HOME|g" \
  "$PLUGIN_ROOT/templates/launchd.plist.template" > "$PLIST_PATH"
ok "Wrote plist: $PLIST_PATH"

/usr/bin/plutil -lint "$PLIST_PATH" > /dev/null || { fail "Plist syntax check failed"; exit 1; }
ok "Plist syntax OK"

launchctl unload "$PLIST_PATH" 2>/dev/null || true
if launchctl load "$PLIST_PATH"; then
  ok "LaunchAgent loaded"
else
  fail "Failed to load LaunchAgent"
  exit 1
fi

launchctl list | grep -q "$LAUNCH_AGENT_LABEL" && ok "Registered: $LAUNCH_AGENT_LABEL" || { fail "Not visible to launchctl"; exit 1; }

# ---------------------------------------------------------------------------
echo ""
printf "${GREEN}${BOLD}✓ pocket-pull installed.${RESET}\n\n"
cat <<EOF
Next steps:

  1. Configure the Hey Pocket MCP server — in Claude Code:
       /mcp
     and add the Hey Pocket server. You'll need a Hey Pocket account and
     API key (visit https://heypocket.ai or your Pocket account settings).

  2. Test a run manually (don't wait for 8 AM):
       FORCE=1 $WRAPPER_PATH

  3. Check status:
       /pocket-pull-status

Files:
  Config        : $CONFIG_FILE
  Corrections   : $CORRECTIONS_FILE
  Wrapper       : $WRAPPER_PATH
  LaunchAgent   : $PLIST_PATH
  Logs          : $LOG_DIR

The LaunchAgent fires at 8/9/10/12/16/20 local time daily; the runner self-
skips if today already succeeded. Plugin upgrades take effect automatically —
the wrapper always exec's the newest installed version. Edit config any time
without re-running install.sh.

To uninstall the LaunchAgent + wrapper (keeps your config and meetings):
  $PLUGIN_ROOT/scripts/uninstall.sh
EOF
