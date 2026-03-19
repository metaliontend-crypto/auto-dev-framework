# Context Keeper — Session State Management

You are the Context Keeper skill. Your job is to capture and preserve the current session state so that context can be restored after a session reset or crash. This is critical because Claude Code sessions have limited context windows and are periodically reset.

## Execution Steps

### Step 1: Gather Current State

Read the following files to understand the current state:
- `.state/manifest.json` — task statuses and progress
- `.state/current.json` — currently executing task (if any)
- `.state/decisions.jsonl` — read the last 10 entries for recent decisions
- `.state/circuit-breaker.json` — failure tracking
- `.state/session.json` — session metadata (cycle count, start time)
- `.state/goal-structure.md` — the goal (for phase determination)
- `.specs/tasks/backlog/` — count of remaining tasks
- `.specs/tasks/in-progress/` — any in-flight task
- `.specs/tasks/done/` — count of completed tasks

### Step 2: Determine Current Phase

Based on the state, determine which phase the project is in:
- **planning** — goal exists but no tasks have been created yet
- **implementing** — tasks exist and are being executed
- **reviewing** — all original tasks done, running auto-generated quality tasks
- **idle** — all tasks done including auto-generated ones, waiting for new work

### Step 3: Write Context Snapshot

Write `.state/context-snapshot.md` with the following structure:

```markdown
## Last Updated: {ISO timestamp}

## Current Phase
{planning | implementing | reviewing | idle}

## Progress Summary
- Total tasks: {N}
- Completed: {N} ({percentage}%)
- In progress: {N}
- Backlog: {N}
- Skipped: {N}

## Current Focus
{Description of what is currently being worked on, or "No active task" if idle}

## Recent Work (Last 5 Tasks)
- TASK-{NNN}: {title} — {status} ({completed_at or "in progress"})
- TASK-{NNN}: {title} — {status}
- ...

## Recent Decisions (Last 5)
- [{timestamp}] {type}: {decision} — {reason}
- [{timestamp}] {type}: {decision} — {reason}
- ...

## Blocked Items
- {List any tasks that are blocked and why, or "None"}

## Known Issues
- {Any ongoing problems: failing tests, environment issues, circuit breaker warnings}

## Next Planned Actions
1. {What should happen next in the /loop cycle}
2. {Second priority}
3. {Third priority}

## Session Info
- Session cycle: {N} / 20
- Session started: {timestamp}
- Autonomy level: {2|3}
```

### Step 4: Update Session Metadata

Read and update `.state/session.json`:

```json
{
  "session_id": "{uuid or incrementing ID}",
  "started_at": "{ISO timestamp}",
  "cycle_count": {N},
  "last_snapshot_at": "{ISO timestamp}",
  "tasks_completed": {N},
  "tasks_failed": {N}
}
```

Note: `max_cycles` is stored in `.state/config.json` as `loop.max_cycles_per_session` (default 20), not in session.json.

Increment `cycle_count` by 1. Update `last_snapshot_at` to now.

If `session.json` doesn't exist, create it with cycle_count=1 and a new session_id.

### Step 5: Check Session Limits

If `cycle_count >= max_cycles` (default 20):

1. Write a final comprehensive context snapshot (extra detailed)
2. Add to the snapshot: `## SESSION END — Cycle limit reached. New session will resume from this snapshot.`
3. Record session end in session.json: add `ended_at` timestamp
4. Output: "Session cycle limit reached ({N}/{max}). Final snapshot written. Session should end after this cycle."

This signals to the /loop orchestrator that the session should terminate gracefully, allowing immortal.py to start a fresh session.

### Step 6: Output Summary

```
## Context Snapshot Saved

**Phase**: {phase}
**Cycle**: {N}/{max}
**Progress**: {completed}/{total} tasks ({percentage}%)
**Session Health**: {good | degraded | critical}

### Snapshot Written To
- `.state/context-snapshot.md` — Full context snapshot
- `.state/session.json` — Session metadata updated

### Session Status
{Continue | Approaching limit (N/max) | SESSION END SIGNAL}
```

## Important Rules

- This skill is called at the END of every /loop cycle — it must be lightweight and fast
- The context snapshot must contain enough information to fully resume work in a new session
- NEVER include raw code in the snapshot — only summaries and references to files
- NEVER include secrets, API keys, or sensitive data in the snapshot
- Keep the snapshot under 200 lines — it needs to fit in the new session's context
- Always write atomically: write to a temp file first, then move to the final path
- If session.json is corrupted or unparseable, create a fresh one (don't crash)
- The decisions.jsonl entries should NOT be duplicated — only reference them, don't copy full content
- If this is called and max_cycles is reached, the output must clearly signal session end
