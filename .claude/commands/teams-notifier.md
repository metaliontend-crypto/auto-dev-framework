# Teams Notifier — Microsoft Teams Notifications

You are the Teams Notifier skill. Your job is to send formatted notifications to Microsoft Teams via webhook, with smart throttling based on autonomy level and message severity.

## Input

Accept the following from `$ARGUMENTS` or determine from context:
- **Message type**: `task_complete`, `decision`, `error`, `progress`, `daily_report`, `session_start`, `session_end`, `circuit_breaker`
- **Content**: The message body
- **Severity**: `info`, `warning`, `critical`

Example invocations:
- `/project:teams-notifier task_complete "TASK-042 completed. All tests pass."`
- `/project:teams-notifier error "Circuit breaker activated" critical`
- `/project:teams-notifier daily_report`

## Execution Steps

### Step 1: Load Configuration

Read the following:
- `.state/autonomy-level` — determines notification behavior
- `.state/config.json` — throttling settings, expected format:
  ```json
  {
    "notifications": {
      "throttle_minutes": {
        "info": 60,
        "warning": 10,
        "critical": 2
      },
      "batch_size": 5,
      "daily_report_hour": 9,
      "suppression_escalation_count": 5
    }
  }
  ```
- `.state/notifications-log.json` — last notification timestamps per type (for throttling)

Get the webhook URL (in priority order):
1. Environment variable: `AUTO_DEV_TEAMS_WEBHOOK_URL`
2. File: `.secrets/teams-webhook-url`

If no webhook URL is found, log a warning and output: "Teams webhook URL not configured. Notification not sent." Do NOT fail — just skip silently.

### Step 2: Apply Autonomy Level Rules

#### Level 2 (Normal — Weekday)
- Send ALL notification types
- Use standard throttling intervals
- Individual task completions are sent immediately

#### Level 3 (Full Autonomy — Weekend/Holiday)
- **Batch** task completions: Only send after every {batch_size} tasks (default 5)
- **Critical errors only**: Suppress info/warning, send only critical
- **Daily summary**: Send one comprehensive daily report instead of individual notifications
- **Exceptions**: Circuit breaker activation and session start/end always send immediately

### Step 3: Check Throttling

Read `.state/notifications-log.json` to find the last send time for this notification type+severity:

```json
{
  "last_sent": {
    "task_complete_info": "2026-03-19T10:00:00Z",
    "error_critical": "2026-03-19T09:50:00Z",
    "decision_info": "2026-03-19T09:30:00Z"
  },
  "suppressed_count": {
    "task_complete_info": 3
  }
}
```

- If the last send time for this type+severity is within the throttle window, suppress it
- Increment the suppression counter
- If suppression count reaches `suppression_escalation_count` (default 5), send an escalation notification: "Multiple notifications suppressed — here's a summary: ..."

### Step 4: Format Adaptive Card

Format the message as a Teams Adaptive Card with color coding:

```json
{
  "@type": "MessageCard",
  "@context": "http://schema.org/extensions",
  "themeColor": "{color}",
  "summary": "{title}",
  "sections": [{
    "activityTitle": "{title}",
    "activitySubtitle": "Auto-Dev Framework | {autonomy_level_label}",
    "facts": [
      {"name": "Type", "value": "{message_type}"},
      {"name": "Severity", "value": "{severity}"},
      {"name": "Time", "value": "{ISO timestamp}"}
    ],
    "text": "{content}",
    "markdown": true
  }]
}
```

Color coding:
- `info` → `0076D7` (blue)
- `warning` → `FFA500` (orange)
- `critical` → `FF0000` (red)
- `task_complete` → `00CC00` (green)
- `daily_report` → `7B68EE` (purple)

Title format by type:
- `task_complete` → "[DONE] {content}"
- `decision` → "[DECISION] {content}"
- `error` → "[ERROR] {content}"
- `progress` → "[PROGRESS] {content}"
- `daily_report` → "[DAILY REPORT] Auto-Dev Summary"
- `session_start` → "[SESSION] Started"
- `session_end` → "[SESSION] Ended — cycle limit reached"
- `circuit_breaker` → "[CRITICAL] Circuit Breaker Activated"

### Step 5: Generate Daily Report (if type is daily_report)

When generating a daily report, read state files to compile:

```
## Daily Progress Report

**Date**: {date}
**Autonomy Level**: {level}

### Tasks
- Completed today: {N}
- Failed today: {N}
- Skipped today: {N}
- Remaining in backlog: {N}

### Key Decisions
{List decisions from today's decisions.jsonl entries}

### Issues
{Any circuit breaker activations, recurring failures, etc.}

### Cost Estimate
- Session cycles today: {N}
- Estimated API cost: ${estimate based on models used}

### Next Actions
{What the system plans to work on next}
```

### Step 6: Send Notification

Send via curl to the webhook URL:

```bash
curl -s -o /dev/null -w "%{http_code}" \
  -H "Content-Type: application/json" \
  -d '{adaptive_card_json}' \
  "{webhook_url}"
```

Check the HTTP response code:
- 200: Success
- 429: Rate limited — back off and retry after 60 seconds
- Other: Log the error, do NOT retry (Teams webhooks are best-effort)

### Step 7: Update Notification Log

Update `.state/notifications-log.json` with:
- Last send time for this type+severity
- Reset suppression counter for this type if notification was sent

### Step 8: Log to Decisions

Append to `.state/decisions.jsonl`:

```jsonl
{"ts":"{ISO timestamp}","type":"notification","decision":"Sent {type} notification ({severity})","reason":"{brief content summary}","sent":true}
```

Or if suppressed:

```jsonl
{"ts":"{ISO timestamp}","type":"notification","decision":"Suppressed {type} notification ({severity})","reason":"Throttled — last sent {N} minutes ago","sent":false}
```

## Important Rules

- NEVER include secrets, API keys, or credential information in notifications
- NEVER fail the /loop cycle because of a notification error — notifications are best-effort
- Always respect throttling — do not spam the Teams channel
- Critical notifications bypass ALL throttling (they always send)
- If the webhook URL is not configured, silently skip (this is valid for local development)
- Keep notification content concise — Teams cards have character limits
- The daily report should be comprehensive but under 2000 characters
- Always update notifications-log.json even if the send failed (to prevent retry storms)
