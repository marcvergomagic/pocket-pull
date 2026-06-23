#!/bin/bash
# pocket-pull uninstaller. Removes LaunchAgent + wrapper.
# Does NOT remove your config, name corrections, meeting notes, or logs.
# Does NOT uninstall the plugin (use /plugin uninstall pocket-pull@marcvergomagic).

set -euo pipefail

CONFIG_FILE="$HOME/.claude/pocket-pull/config.json"
WRAPPER_PATH="$HOME/.claude/pocket-pull/runner-wrapper.sh"

USER_LOWER=""
if [ -f "$CONFIG_FILE" ]; then
  USER_LOWER="$(jq -r '.user_name // empty' "$CONFIG_FILE" 2>/dev/null | tr '[:upper:]' '[:lower:]' | tr -cd '[:alnum:]')"
fi
if [ -z "$USER_LOWER" ]; then
  USER_LOWER="$(echo "$USER" | tr '[:upper:]' '[:lower:]' | tr -cd '[:alnum:]')"
fi

LAUNCH_AGENT_LABEL="com.${USER_LOWER}.pocketpull"
PLIST_PATH="$HOME/Library/LaunchAgents/$LAUNCH_AGENT_LABEL.plist"

echo "Uninstalling pocket-pull LaunchAgent + wrapper..."

if [ -f "$PLIST_PATH" ]; then
  launchctl unload "$PLIST_PATH" 2>/dev/null || true
  rm -f "$PLIST_PATH"
  echo "  removed $PLIST_PATH"
else
  echo "  (no plist at $PLIST_PATH)"
fi

if [ -f "$WRAPPER_PATH" ]; then
  rm -f "$WRAPPER_PATH"
  echo "  removed $WRAPPER_PATH"
fi

LOG_DIR="$HOME/Library/Logs/pocket-pull"
if [ -d "$LOG_DIR" ]; then
  printf "Remove logs at %s? [y/N]: " "$LOG_DIR"
  read -r reply
  if [[ "$reply" =~ ^[Yy]$ ]]; then
    rm -rf "$LOG_DIR"
    echo "  removed $LOG_DIR"
  else
    echo "  kept $LOG_DIR"
  fi
fi

if [ -f "$CONFIG_FILE" ]; then
  printf "Remove config at %s? [y/N]: " "$CONFIG_FILE"
  read -r reply
  if [[ "$reply" =~ ^[Yy]$ ]]; then
    rm -f "$CONFIG_FILE"
    rm -f "$HOME/.claude/pocket-pull/meeting-corrections.json"
    rmdir "$HOME/.claude/pocket-pull" 2>/dev/null || true
    echo "  removed config"
  else
    echo "  kept $CONFIG_FILE (and corrections file)"
  fi
fi

echo ""
echo "Done. Your meeting notes in the vault are untouched."
echo "To remove the plugin itself: /plugin uninstall pocket-pull@marcvergomagic"
