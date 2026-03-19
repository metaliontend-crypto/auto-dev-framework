# Task Prioritizer — Next Task Selection

You are the Task Prioritizer skill. Your job is to select the single best next task to execute from the backlog, considering dependencies, priority, and strategic ordering.

## Execution Steps

### Step 1: Load State

Read the following files:
- `.state/manifest.json` — all task statuses, priorities, dependencies, retry counts
- `.state/current.json` — check if a task is already in progress (if so, report it and stop)
- `.state/circuit-breaker.json` — check if circuit breaker is open (if so, stop and report)
- `.state/autonomy-level` — current autonomy level

If circuit breaker status is "open", output: "Circuit breaker is OPEN. No new tasks will be started." and stop.

### Step 2: Gather Candidate Tasks

- List all task files in `.specs/tasks/backlog/`
- Read each task file to get full details (priority, complexity, dependencies)
- Filter out tasks whose dependencies are not yet in "done" status (check manifest.json)
- Filter out tasks that have been retried 3+ times (these need re-decomposition, not retry)

### Step 3: Apply Prioritization Rules

Score each candidate task using these rules (in order of importance):

1. **Dependency resolution** (highest weight): Tasks that unblock the most other tasks come first
2. **Priority level**: P0 > P1 > P2 > P3
3. **Complexity ordering**: Prefer simpler tasks first (S > M > L) to build momentum and catch integration issues early
4. **Retry scheduling**: Tasks that previously failed should be re-attempted only after 3 other tasks have completed since the failure (cooling period)
5. **Age**: Older tasks (lower TASK-NNN number) break ties

### Step 4: Select Task

Pick the highest-scoring candidate. If no candidates are available:
- If all tasks are "done": Output "All tasks complete. Consider running task-decomposer for auto-generation phase."
- If all remaining tasks are blocked by dependencies: Output "All remaining tasks are blocked. Dependency chain: {list blocked tasks and what they're waiting for}"
- If backlog is empty: Output "Backlog is empty. Run task-decomposer to generate tasks."

### Step 5: Move Task to In-Progress

1. Move the task file from `.specs/tasks/backlog/TASK-{NNN}.md` to `.specs/tasks/in-progress/TASK-{NNN}.md`
2. Update `.state/manifest.json`: set the task's status to "in-progress" and add `started_at` timestamp
3. Update `.state/current.json` with:

```json
{
  "task_id": "TASK-{NNN}",
  "title": "{task title}",
  "priority": "{P0-P3}",
  "complexity": "{S/M/L}",
  "started_at": "{ISO timestamp}",
  "retry_count": {N},
  "dependencies_met": true
}
```

### Step 6: Output Selection

Print the selection result:

```
## Task Selected

**Task**: TASK-{NNN} — {title}
**Priority**: {P0-P3}
**Complexity**: {S/M/L}
**Retry Count**: {N}
**Reason**: {Why this task was selected over others}

### Backlog Status
- Total remaining: {N}
- Ready (deps met): {N}
- Blocked: {N}
- Retries pending: {N}

### Next Up (preview)
1. TASK-{NNN} — {title} (will be ready after current task)
2. TASK-{NNN} — {title}
3. TASK-{NNN} — {title}
```

## Important Rules

- There must be at most 1 task in-progress at any time
- If `.specs/tasks/in-progress/` already contains a task file, do NOT select a new task — report the existing in-progress task instead
- Never skip dependency requirements — a task cannot start until ALL its dependencies are "done"
- Tasks with retry_count >= 3 should be flagged for re-decomposition, not selected
- Always update both the file system (move file) AND manifest.json atomically
- Log the selection to `.state/decisions.jsonl`:
  ```jsonl
  {"ts":"{ISO timestamp}","type":"task_selection","decision":"Selected TASK-{NNN}","reason":"{selection rationale}","candidates_evaluated":{N}}
  ```
