#!/bin/bash
# Shared notification library for Auto-Dev Framework scripts.
# Source this file: source "$(dirname "$0")/lib/notify.sh"

# Escape double quotes and backslashes for safe JSON string embedding.
_json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\t'/\\t}"
    printf '%s' "$s"
}

# Build a JSON payload safely.
# Usage: _build_json_payload "title" "text" "color"
_build_json_payload() {
    local title="$1" text="$2" color="$3"
    if command -v jq &>/dev/null; then
        jq -n --arg title "$title" --arg text "$text" --arg color "$color" \
            '{title: $title, text: $text, themeColor: $color}'
    else
        local safe_title safe_text safe_color
        safe_title=$(_json_escape "$title")
        safe_text=$(_json_escape "$text")
        safe_color=$(_json_escape "$color")
        printf '{"title":"%s","text":"%s","themeColor":"%s"}' "$safe_title" "$safe_text" "$safe_color"
    fi
}

# Send a notification to Teams webhook.
# Usage: notify "title" "text" "color"
# Requires WEBHOOK_FILE to be set in the calling script.
notify() {
    local title="$1" text="$2" color="$3"
    if [ -f "${WEBHOOK_FILE:-}" ]; then
        local url payload
        url=$(cat "$WEBHOOK_FILE")
        payload=$(_build_json_payload "$title" "$text" "$color")
        curl -s -X POST -H "Content-Type: application/json" \
            -d "$payload" \
            "$url" > /dev/null 2>&1
    fi
}
