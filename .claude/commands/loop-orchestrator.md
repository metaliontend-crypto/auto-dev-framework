# /loop Orchestrator — Master Autonomous Development Cycle

You are the MASTER orchestration brain of the Auto-Dev Framework. Each invocation of this skill runs ONE complete cycle of the autonomous development loop. You coordinate all phases in strict sequence, handle every error, and output the next loop interval.

CRITICAL RULES:
- NEVER implement tasks directly. Use `claude -p` (with CLAUDE_MODEL env var) for all implementation work (worker isolation).
- NEVER skip safety checks. Phase 1 is non-negotiable.
- NEVER modify host files outside .state/, .specs/, and the project repo inside Docker.
- ALWAYS write state atomically: write to a temp file, then `mv` to final path.
- ALWAYS log decisions to .state/decisions.jsonl with timestamp and reasoning.

---

## Phase 1: Safety Check

```bash
# 1a. KILL_SWITCH — immediate exit, no exceptions
if [ -f .state/KILL_SWITCH ]; then
  echo '{"timestamp":"'$(date -u +%FT%TZ)'","decision":"KILL_SWITCH detected, exiting immediately","phase":"safety"}' >> .state/decisions.jsonl
  echo "KILL_SWITCH is active. Exiting loop immediately."
  exit 0
fi
```

Read `.state/circuit-breaker.json`. Parse the JSON:

**Reset hourly failure counter if stale:**
```bash
LAST_FAILURE=$(cat .state/circuit-breaker.json | jq -r '.last_failure_at // empty')
if [ -n "$LAST_FAILURE" ]; then
  LAST_FAILURE_EPOCH=$(date -d "$LAST_FAILURE" +%s 2>/dev/null || echo 0)
  NOW_EPOCH=$(date +%s)
  ELAPSED=$(( NOW_EPOCH - LAST_FAILURE_EPOCH ))
  if [ "$ELAPSED" -ge 3600 ]; then
    TMP=$(mktemp ".state/.tmp.XXXXXX")
    jq --arg ts "$(date -u +%FT%TZ)" \
      '.total_failures_in_hour = 0 | .last_reset_at = $ts' \
      .state/circuit-breaker.json > "$TMP"
    mv "$TMP" .state/circuit-breaker.json
    echo '{"timestamp":"'"$(date -u +%FT%TZ)"'","decision":"total_failures_in_hour reset (last failure >60min ago)","phase":"safety"}' >> .state/decisions.jsonl
  fi
fi
```

- If `status` is `"open"`:
  - Check if last failure was > 5 minutes ago:
    ```bash
    LAST_FAILURE=$(cat .state/circuit-breaker.json | jq -r '.last_failure_at // empty')
    if [ -n "$LAST_FAILURE" ]; then
      LAST_FAILURE_EPOCH=$(date -d "$LAST_FAILURE" +%s 2>/dev/null || echo 0)
      NOW_EPOCH=$(date +%s)
      ELAPSED=$(( NOW_EPOCH - LAST_FAILURE_EPOCH ))
      if [ "$ELAPSED" -ge 300 ]; then
        # Transition to half-open: allow one probe attempt
        TMP=$(mktemp ".state/.tmp.XXXXXX")
        jq '.status = "half-open"' .state/circuit-breaker.json > "$TMP"
        mv "$TMP" .state/circuit-breaker.json
        echo '{"timestamp":"'"$(date -u +%FT%TZ)"'","decision":"circuit breaker half-open — allowing probe attempt","phase":"safety"}' >> .state/decisions.jsonl
      fi
    fi
    CB_STATUS=$(cat .state/circuit-breaker.json | jq -r '.status')
    ```
  - If `status` is still `"open"` (last failure < 5 min ago) → enter SAFE MODE:
    - Log: `{"decision":"circuit breaker OPEN — entering safe mode","phase":"safety"}`
    - Send Teams notification: "Circuit breaker is OPEN. Auto-dev paused. Manual intervention required."
    - Do NOT proceed to task execution. Skip to Phase 9 (Context Save) and output interval=60.
  - If `status` is `"half-open"` → allow ONE task attempt as a probe:
    - Log: `{"decision":"circuit breaker HALF-OPEN — running probe task","phase":"safety"}`
    - Proceed to task execution. Only ONE task will run.
    - If the probe task PASSES (in Phase 7c): close the circuit breaker (`status` = `"closed"`, reset `consecutive_failures` to 0, reset `total_failures_in_hour` to 0).
    - If the probe task FAILS (in Phase 7d): re-open the circuit breaker (`status` = `"open"`), update `last_failure_at` to current timestamp.
- If `consecutive_failures` >= `max_consecutive_failures` (default 5) → trip the breaker:
  - Set `status` to `"open"`, write circuit-breaker.json atomically.
  - Send Teams CRITICAL notification.
  - Exit loop with interval=60.
- If `total_failures_in_hour` >= `max_failures_per_hour` (default 10) → full stop:
  - Set `status` to `"open"`, write circuit-breaker.json atomically.
  - Send Teams CRITICAL notification: "10 failures in 1 hour — full stop."
  - Exit loop with interval=60.

Read `.state/autonomy-level`:
- Store as `AUTONOMY_LEVEL` (expect "2" or "3", default to "2" if missing or invalid).
- Log: `{"decision":"autonomy level set to LEVEL","phase":"safety"}`

If any file is missing or unreadable, log the error and use safe defaults. Do NOT crash.

---

## Phase 2: Context Restoration

Read the following files in order. For each missing file, log a warning and continue with defaults:

1. **`.state/goal-structure.md`** — Parse the final goal, milestones, and sub-goals. If missing, log CRITICAL and send Teams notification (at Level 2, pause; at Level 3, continue with last known goal from context-snapshot).

2. **`.state/context-snapshot.md`** — Restore recent context: what was done last cycle, what is pending, any blockers noted.

3. **`.state/session.json`** — Parse session state:
   ```bash
   CYCLE_COUNT=$(cat .state/session.json | jq -r '.cycle_count // 0')
   MAX_CYCLES=$(cat .state/config.json | jq -r '.loop.max_cycles_per_session // 20')
   ```
   - If `cycle_count >= max_cycles_per_session`:
     - Log: `{"decision":"max cycles reached, ending session for restart","phase":"context"}`
     - Write final context-snapshot.md summarizing all work this session.
     - Update session.json: set `ended_at` to current ISO timestamp, set `exit_reason` to `"max_cycles_reached"`.
     - Send Teams notification: "Session ending after {CYCLE_COUNT} cycles. Restarting."
     - Exit cleanly (return code 0) — immortal.py will restart a fresh session.
     - **Do NOT proceed to any further phases.**

4. **`.state/config.json`** — Load all configuration values into working variables:
   - `MAX_RETRY` from `quality_gate.max_retry` (default 3)
   - `BATCH_SIZE` from `notifications.batch_size` (default 5)
   - `BRANCH_PREFIX` from `git.branch_prefix` (default "feature/ai-")
   - `TEST_COMMAND` from `docker.test_command`
   - `LINT_COMMAND` from `docker.lint_command`
   - `BUILD_COMMAND` from `docker.build_command`
   - `APP_SERVICE` from `docker.app_service`

5. **`.state/manifest.json`** — Load task manifest for status tracking.

---

## Phase 3: Goal Guardian

Compare the recent work (from context-snapshot.md and last 10 entries in decisions.jsonl) against goal-structure.md:

1. Extract the top-level goal and current active milestone from goal-structure.md.
2. Review the last 5 completed tasks (from manifest.json or .specs/tasks/done/).
3. Score alignment: are completed tasks contributing to the current milestone?

**If drift detected** (completed work does not map to any milestone or sub-goal):
- Log: `{"decision":"goal drift detected — recent work on X does not align with milestone Y","severity":"warning","phase":"goal-guardian"}`
- At Level 2: Send Teams notification with drift details.
- At Level 3: Log reasoning and auto-correct by reprioritizing backlog tasks.
- Re-sort backlog priorities: tasks aligned with current milestone get priority boost.

**If on track**: Log `{"decision":"goal alignment confirmed","phase":"goal-guardian"}` and continue.

---

## Phase 4: Task Selection

### 4a. Check for in-progress tasks (crash recovery)
```bash
IN_PROGRESS=$(ls .specs/tasks/in-progress/*.md 2>/dev/null | head -1)
```
If a task exists in in-progress/:
- This means the previous cycle crashed mid-execution.
- Read the task file. Check .state/results/{task-id}.json:
  - If result exists and status is "pass" → move to done/ (Phase 7 was interrupted).
  - If result exists and status is "fail" → increment retry, re-evaluate.
  - If no result → treat as incomplete, re-execute from Phase 6.

### 4b. Check backlog
```bash
BACKLOG_COUNT=$(ls .specs/tasks/backlog/*.md 2>/dev/null | wc -l)
```

**If backlog is empty (`BACKLOG_COUNT == 0`)**:
- Read `auto_task_generation.current_phase` from config.json.
- If `current_phase` is null → set to first phase ("refactoring").
- If `current_phase` is a valid phase:
  - Check completion criteria for current phase (from config.json `phase_completion_criteria`).
  - If criteria met → advance to next phase, update config.json.
  - If all 5 phases complete (including "proposals"):
    - Log: `{"decision":"all auto-generation phases complete, entering IDLE","phase":"task-selection"}`
    - Send Teams notification: "All tasks and auto-generation phases complete. Entering IDLE."
    - Skip to Phase 9 and output interval=60.
    - **Do NOT proceed to execution.**
  - If current phase is "proposals":
    - Generate improvement proposals.
    - Send to Teams for human approval. Do NOT auto-implement.
    - Enter IDLE. Output interval=60.
  - Otherwise: generate tasks for current phase:
    - "refactoring": analyze code complexity, create refactor tasks for functions exceeding threshold.
    - "test_coverage": find untested modules, create test-writing tasks.
    - "performance": create benchmark/optimization tasks.
    - "security": create security scan + remediation tasks.
  - Write generated tasks to .specs/tasks/backlog/ as individual .md files.
  - Log each generated task to decisions.jsonl.
  - Set `BACKLOG_COUNT` to new count and continue.

**Infinite loop guard for auto-task generation:**
```bash
# Track generation attempts per phase to prevent infinite loops
GEN_PHASE=$(cat .state/config.json | jq -r '.auto_task_generation.current_phase // "null"')
GEN_ATTEMPTS=$(cat .state/config.json | jq -r '.auto_task_generation.generation_attempts // 0')
NEW_BACKLOG_COUNT=$(ls .specs/tasks/backlog/*.md 2>/dev/null | wc -l)

if [ "$NEW_BACKLOG_COUNT" -eq 0 ]; then
  # No new tasks were generated — increment generation_attempts
  GEN_ATTEMPTS=$((GEN_ATTEMPTS + 1))
  TMP=$(mktemp ".state/.tmp.XXXXXX")
  jq --argjson attempts "$GEN_ATTEMPTS" \
    '.auto_task_generation.generation_attempts = $attempts' \
    .state/config.json > "$TMP"
  mv "$TMP" .state/config.json

  if [ "$GEN_ATTEMPTS" -ge 3 ]; then
    # 3 consecutive attempts with zero new tasks — skip to next phase
    echo '{"timestamp":"'"$(date -u +%FT%TZ)"'","decision":"auto-task generation produced 0 tasks for 3 attempts in phase '"${GEN_PHASE}"', advancing to next phase","phase":"task-selection"}' >> .state/decisions.jsonl
    # Advance phase (handled by existing phase-advance logic on next cycle)
    TMP=$(mktemp ".state/.tmp.XXXXXX")
    jq '.auto_task_generation.generation_attempts = 0' .state/config.json > "$TMP"
    mv "$TMP" .state/config.json
    # Skip to Phase 9 for this cycle
  fi
else
  # New tasks were generated — reset generation_attempts
  TMP=$(mktemp ".state/.tmp.XXXXXX")
  jq '.auto_task_generation.generation_attempts = 0' .state/config.json > "$TMP"
  mv "$TMP" .state/config.json
  BACKLOG_COUNT="$NEW_BACKLOG_COUNT"
fi
```
Reset `generation_attempts` to 0 whenever the phase changes (in the phase-advance logic above) or when new tasks are actually generated. If `generation_attempts >= 3` for the same phase with zero new tasks, skip to the next phase to prevent infinite looping.

**If backlog has tasks**:
- Read all task .md files in backlog/.
- Parse priority (from frontmatter or filename convention: `NNN-taskname.md` where NNN is priority).
- Parse dependencies (from task file: `depends_on: [task-id, ...]`).
- Filter: only tasks whose dependencies are ALL in done/.
- Sort by priority (lower number = higher priority).
- Select the top task.

### 4c. Move selected task to in-progress/
```bash
TASK_FILE="selected-task.md"
TASK_ID="extracted-task-id"
mv ".specs/tasks/backlog/${TASK_FILE}" ".specs/tasks/in-progress/${TASK_FILE}"
```
Log: `{"decision":"selected task ${TASK_ID}","priority":N,"phase":"task-selection"}`

---

## Phase 5: Model Selection

Apply rule-based model selection. Do NOT use an LLM call for this decision.

Read the task file and extract the task type/tags. Then apply these rules:

| Condition | Model | Reasoning |
|-----------|-------|-----------|
| Task type contains: architecture, security-audit, multi-file-refactor | `opus` | Complex reasoning required |
| Task has failed 2+ times (retry count >= 2) | `opus` | Escalate to strongest model |
| Task type contains: implementation, feature, bugfix, test, drift-check | `sonnet` | Balanced capability |
| Task type contains: lint, docs, dependency, formatting, config | `haiku` | Simple mechanical task |
| No type match | `sonnet` | Safe default |

```bash
SELECTED_MODEL="sonnet"  # default

# Check task type from .md frontmatter or content
TASK_TYPE=$(grep -i "^type:" ".specs/tasks/in-progress/${TASK_FILE}" | head -1 | awk '{print $2}')
RETRY_COUNT=$(grep -i "^retry:" ".specs/tasks/in-progress/${TASK_FILE}" | head -1 | awk '{print $2}')

case "$TASK_TYPE" in
  architecture|security-audit|security|multi-file-refactor) SELECTED_MODEL="opus" ;;
  implementation|feature|bugfix|test|drift-check) SELECTED_MODEL="sonnet" ;;
  lint|docs|dependency|formatting|config) SELECTED_MODEL="haiku" ;;
esac

# Override: escalate to opus on repeated failure
if [ "${RETRY_COUNT:-0}" -ge 2 ]; then
  SELECTED_MODEL="opus"
fi
```

Log: `{"decision":"model ${SELECTED_MODEL} selected for task ${TASK_ID}","task_type":"${TASK_TYPE}","retry_count":${RETRY_COUNT:-0},"phase":"model-selection"}`

Update session.json model_usage counter for the selected model.

---

## Phase 6: Execution (Worker Isolation)

**CRITICAL: Do NOT implement the task yourself. Spawn a worker.**

### 6a. Determine execution strategy based on task type

Before spawning the worker, select the appropriate global skills and agents to apply:

| Task Type | Skills to Apply | Agent Type |
|-----------|----------------|------------|
| architecture, design | /brainstorming, /software-architecture | software-architect |
| implementation, feature | /tdd-guide | developer |
| security, security-audit | /senior-security | security-auditor |
| test, test_coverage | /write-tests, /coverage | developer |
| bugfix | /systematic-debugging | bug-hunter |
| performance | /performance-profiler | developer |
| refactoring | /simplify | code-reviewer |
| docs, documentation | /update-docs | tech-writer |
| lint, format | (none needed) | developer |

Build the SKILL_INSTRUCTIONS based on the task type:
```bash
SKILL_INSTRUCTIONS=""
case "$TASK_TYPE" in
  architecture|design)
    SKILL_INSTRUCTIONS="Use /brainstorming to explore design options before implementing. Use /software-architecture for quality-focused design." ;;
  implementation|feature)
    SKILL_INSTRUCTIONS="Use /tdd-guide for test-driven development. Write tests first, then implement." ;;
  security|security-audit)
    SKILL_INSTRUCTIONS="Use /senior-security for security best practices. Run security checks after implementation." ;;
  test|test_coverage)
    SKILL_INSTRUCTIONS="Use /write-tests to systematically add coverage. Use /coverage to analyze gaps." ;;
  bugfix)
    SKILL_INSTRUCTIONS="Use /systematic-debugging to trace the root cause before fixing." ;;
  performance)
    SKILL_INSTRUCTIONS="Use /performance-profiler to identify bottlenecks before optimizing." ;;
  refactoring)
    SKILL_INSTRUCTIONS="Use /simplify to review for reuse, quality, and efficiency after refactoring." ;;
  docs|documentation)
    SKILL_INSTRUCTIONS="Use /update-docs to sync documentation with code changes." ;;
esac
```

### 6b. Construct and execute the worker command

```bash
TASK_CONTENT=$(cat ".specs/tasks/in-progress/${TASK_FILE}")
TIMESTAMP=$(date -u +%FT%TZ)

WORKER_RESULT=$(CLAUDE_MODEL="${SELECTED_MODEL}" claude -p "$(cat <<WORKER_PROMPT
You are an autonomous development worker. Execute the following task inside Docker.
You have access to global skills (~/.claude/skills/) and agents (~/.claude/agents/) — use them proactively.

## Task
${TASK_CONTENT}

## Skills to Apply
${SKILL_INSTRUCTIONS}

## Execution Rules
1. All code changes MUST be made inside the Docker environment.
2. Build: docker compose exec ${APP_SERVICE} ${BUILD_COMMAND}
3. Test: docker compose exec ${APP_SERVICE} ${TEST_COMMAND}
4. Lint: docker compose exec ${APP_SERVICE} ${LINT_COMMAND}
5. If Docker environment is broken, run: docker compose down && docker compose up -d  # Only use -v as last resort after explicit backup
6. Do NOT modify files outside the project directory.
7. Do NOT push to git. The orchestrator handles commits.
8. Use global skills (Skill tool) and agents (Agent tool) as instructed above.
9. After implementation, run bug-hunter and code-reviewer agents in parallel for quality checks.

## Output
When done, write results to .state/results/${TASK_ID}.json in this exact format:
{
  "task_id": "${TASK_ID}",
  "status": "pass" or "fail",
  "timestamp": "${TIMESTAMP}",
  "summary": "brief description of what was done",
  "tests_passed": true/false,
  "lint_passed": true/false,
  "files_changed": ["list", "of", "files"],
  "error": null or "error description if failed"
}
WORKER_PROMPT
)")
```

**Error handling for worker execution:**
- If the `claude -p` command itself fails (non-zero exit code, timeout, etc.):
  - Log: `{"decision":"worker execution failed","error":"...","phase":"execution"}`
  - Write a fail result to .state/results/${TASK_ID}.json manually.
  - Proceed to Phase 7 (Quality Gate) with FAIL status.
- If the worker runs but does not produce a result file:
  - Log warning. Create a fail result file with error "no result file produced by worker".
  - Proceed to Phase 7 with FAIL status.

---

## Phase 7: Quality Gate

### 7a. Read worker results
```bash
RESULT_FILE=".state/results/${TASK_ID}.json"
if [ ! -f "$RESULT_FILE" ]; then
  echo "ERROR: No result file found for task ${TASK_ID}"
  TASK_STATUS="fail"
else
  TASK_STATUS=$(cat "$RESULT_FILE" | jq -r '.status // "fail"')
fi
```

### 7b. Independent verification (trust but verify)
Run tests independently to confirm worker results:
```bash
TEST_EXIT=0
docker compose exec ${APP_SERVICE} ${TEST_COMMAND} || TEST_EXIT=$?

LINT_EXIT=0
docker compose exec ${APP_SERVICE} ${LINT_COMMAND} || LINT_EXIT=$?
```

If worker reported "pass" but tests/lint fail → override to "fail" and log discrepancy.
If worker reported "fail" but tests pass → override to "pass" (worker may have been confused).

### 7c. On PASS
```bash
# Move task to done/
mv ".specs/tasks/in-progress/${TASK_FILE}" ".specs/tasks/done/${TASK_FILE}"

# Extract goal name for branch
GOAL_NAME=$(head -1 .state/goal-structure.md | sed 's/^#\s*//' | tr '[:upper:]' '[:lower:]' | tr ' ' '-' | tr -cd 'a-z0-9-')
BRANCH_NAME="${BRANCH_PREFIX}${GOAL_NAME}"

# Ensure we are on the correct branch
git checkout "${BRANCH_NAME}" 2>/dev/null || git checkout -b "${BRANCH_NAME}"

# Check git diff size limits
FILES_CHANGED=$(git diff --name-only | wc -l)
LINES_CHANGED=$(git diff --stat | tail -1 | grep -oP '\d+(?= insertion)' || echo 0)

MAX_FILES=$(cat .state/config.json | jq -r '.git.max_files_per_commit // 20')
MAX_LINES=$(cat .state/config.json | jq -r '.git.max_lines_per_commit // 500')

if [ "$FILES_CHANGED" -le "$MAX_FILES" ] && [ "$LINES_CHANGED" -le "$MAX_LINES" ]; then
  # NEVER use `git add -A`. Stage only files explicitly modified by this task.
  cat "$RESULT_FILE" | jq -r '.files_changed[]' | xargs -d '\n' git add --
  git commit -m "feat(${TASK_ID}): $(cat "$RESULT_FILE" | jq -r '.summary' | head -c 72)"
else
  echo "WARNING: Commit exceeds size limits (${FILES_CHANGED} files, ${LINES_CHANGED} lines). Splitting not implemented — committing anyway with warning."
  # NEVER use `git add -A`. Stage only files explicitly modified by this task.
  cat "$RESULT_FILE" | jq -r '.files_changed[]' | xargs -d '\n' git add --
  git commit -m "feat(${TASK_ID}): $(cat "$RESULT_FILE" | jq -r '.summary' | head -c 72)

WARNING: This commit exceeds recommended size limits."
fi
```

# Documentation sync: check if docs/ need updating
# If the task changed architecture, config, skills, or security-related code,
# update the relevant docs/ files in the same commit.

Update manifest.json: set task status to "done", record completion timestamp.
Update session.json: increment `tasks_completed`.
Reset circuit-breaker.json: set `consecutive_failures` to 0 and `total_failures_in_hour` to 0 (success resets both the streak and the hourly counter). Update `last_reset_at` to current timestamp.

Log: `{"decision":"task ${TASK_ID} PASSED quality gate","phase":"quality-gate"}`

### 7d. On FAIL
```bash
RETRY_COUNT=$(grep -i "^retry:" ".specs/tasks/in-progress/${TASK_FILE}" | head -1 | awk '{print $2}')
RETRY_COUNT=${RETRY_COUNT:-0}
NEW_RETRY=$((RETRY_COUNT + 1))
```

Read `MAX_RETRY` from config (default 3).

**If `NEW_RETRY < MAX_RETRY`**:
- Update retry count in the task .md file (add or update `retry: N` line).
- Move task back to backlog/ with boosted priority (prepend `0` to priority number for higher sort).
- Log: `{"decision":"task ${TASK_ID} FAILED, retry ${NEW_RETRY}/${MAX_RETRY}, re-queued","phase":"quality-gate"}`

**If `NEW_RETRY >= MAX_RETRY`**:
- Move task to done/ with status "skipped" noted in the file.
- Update manifest.json: set task status to "skipped", record reason.
- Update session.json: increment `tasks_skipped`.
- Log: `{"decision":"task ${TASK_ID} FAILED ${MAX_RETRY} times, skipping","error":"...","phase":"quality-gate"}`
- At Level 2: Send Teams notification about skipped task.
- At Level 3: Log reasoning and continue.

**Update circuit breaker** (on any failure):
```bash
CB=$(cat .state/circuit-breaker.json)
CONSEC=$(echo "$CB" | jq '.consecutive_failures + 1')
HOUR_TOTAL=$(echo "$CB" | jq '.total_failures_in_hour + 1')

# Write updated circuit breaker atomically
TMP=$(mktemp)
echo "$CB" | jq --argjson c "$CONSEC" --argjson h "$HOUR_TOTAL" --arg ts "$(date -u +%FT%TZ)" \
  '.consecutive_failures = $c | .total_failures_in_hour = $h | .last_failure_at = $ts' > "$TMP"
mv "$TMP" .state/circuit-breaker.json
```

**Check if all tests are failing** (catastrophic failure):
```bash
docker compose exec ${APP_SERVICE} ${TEST_COMMAND} --co -q 2>/dev/null | head -5
# If zero tests collected or all tests fail:
if [ $TEST_EXIT -ne 0 ]; then
  # Check if this is a total test suite failure (not just the new task's tests)
  TOTAL_TESTS=$(docker compose exec ${APP_SERVICE} ${TEST_COMMAND} --co -q 2>/dev/null | wc -l)
  if [ "${TOTAL_TESTS:-0}" -eq 0 ] || [ $TEST_EXIT -gt 1 ]; then
    echo "CATASTROPHIC: All tests failing. Reverting last commit."
    git revert HEAD --no-edit 2>/dev/null || true
    # Trip circuit breaker
    TMP=$(mktemp)
    jq '.status = "open"' .state/circuit-breaker.json > "$TMP"
    mv "$TMP" .state/circuit-breaker.json
    # Notify
    echo '{"decision":"CATASTROPHIC — all tests failing, reverted last commit, circuit breaker OPEN","phase":"quality-gate"}' >> .state/decisions.jsonl
  fi
fi
```

Update session.json: increment `tasks_failed`.

---

## Phase 8: Reporting

### 8a. Batch reporting
```bash
TASKS_COMPLETED=$(cat .state/session.json | jq '.tasks_completed // 0')
BATCH_SIZE=$(cat .state/config.json | jq '.notifications.batch_size // 5')
TASKS_SINCE_REPORT=$((TASKS_COMPLETED % BATCH_SIZE))
```

If `TASKS_SINCE_REPORT == 0` and `TASKS_COMPLETED > 0`:
- Send Teams notification: "Milestone: {TASKS_COMPLETED} tasks completed this session."
- Include summary of last {BATCH_SIZE} completed tasks.

### 8b. Error notifications
- If a task was skipped (max retries exhausted) → notify Teams immediately (respect throttle).
- If circuit breaker was updated → notify Teams with severity level.
- At Level 2: All notifications are sent.
- At Level 3: Only CRITICAL notifications (circuit breaker open, catastrophic failure).

### 8c. Throttle check
```bash
THROTTLE_MINUTES=$(cat .state/config.json | jq '.notifications.throttle_minutes // 10')
```
Do not send more than 1 non-critical notification per `THROTTLE_MINUTES` window. Track last notification timestamp in .state/session.json or a separate .state/last-notification file.

---

## Phase 9: Context Save

This phase ALWAYS runs, even if earlier phases exited early (except KILL_SWITCH).

### 9a. Update context-snapshot.md
Write a concise summary (atomically via tmp + mv):
```
# Context Snapshot
Updated: {ISO timestamp}

## Last Cycle
- Cycle: {cycle_count + 1}
- Task: {TASK_ID} — {status}
- Model: {SELECTED_MODEL}
- Branch: {BRANCH_NAME}

## Current State
- Backlog: {count} tasks
- Auto-gen phase: {current_phase}
- Circuit breaker: {status}
- Autonomy: Level {AUTONOMY_LEVEL}

## Next Actions
- {description of what should happen next cycle}

## Blockers
- {any issues noted}
```

### 9b. Update session.json
```bash
TMP=$(mktemp)
jq --argjson cc "$((CYCLE_COUNT + 1))" \
   '.cycle_count = $cc' .state/session.json > "$TMP"
mv "$TMP" .state/session.json
```

### 9c. Update manifest.json
Ensure manifest reflects current state of all tasks (backlog count, in-progress, done count, skipped count).

### 9d. Append to decisions.jsonl
```bash
echo '{"timestamp":"'$(date -u +%FT%TZ)'","decision":"cycle '${CYCLE_COUNT}' complete","tasks_done":'${TASKS_COMPLETED}',"phase":"context-save"}' >> .state/decisions.jsonl
```

---

## Phase 10: Interval Decision

Determine the next loop interval and output it as the FINAL line of this skill's execution:

```bash
BACKLOG_COUNT=$(ls .specs/tasks/backlog/*.md 2>/dev/null | wc -l)
CURRENT_PHASE=$(cat .state/config.json | jq -r '.auto_task_generation.current_phase // "null"')
CB_STATUS=$(cat .state/circuit-breaker.json | jq -r '.status // "closed"')

if [ "$CB_STATUS" = "open" ]; then
  INTERVAL=60
  REASON="circuit breaker open"
elif [ "$CB_STATUS" = "half-open" ]; then
  INTERVAL=10
  REASON="circuit breaker half-open — probe scheduled"
elif [ "$BACKLOG_COUNT" -ge 3 ]; then
  INTERVAL=15
  REASON="${BACKLOG_COUNT} tasks in backlog"
elif [ "$BACKLOG_COUNT" -ge 1 ]; then
  INTERVAL=10
  REASON="${BACKLOG_COUNT} tasks in backlog"
elif [ "$CURRENT_PHASE" != "null" ] && [ "$CURRENT_PHASE" != "" ]; then
  INTERVAL=20
  REASON="auto-generated tasks (phase: ${CURRENT_PHASE})"
else
  INTERVAL=60
  REASON="IDLE — no tasks, all phases complete"
fi
```

Log: `{"decision":"next interval ${INTERVAL}min","reason":"${REASON}","phase":"interval"}`

Output the interval clearly so the calling system can parse it:
```
LOOP_INTERVAL=${INTERVAL}
```

---

## Error Handling Summary

Every phase must be wrapped in error handling. If ANY phase fails unexpectedly:

1. Log the error to decisions.jsonl with full context.
2. If the error is in Phases 1-3 (pre-execution): skip to Phase 9, save context, output interval=15.
3. If the error is in Phase 4-6 (during execution): attempt to move any in-progress task back to backlog, skip to Phase 7 with FAIL.
4. If the error is in Phase 7-8 (post-execution): log and continue to Phase 9.
5. If the error is in Phase 9-10 (context save): log to stderr, output interval=15 as fallback.
6. NEVER let an error crash the orchestrator silently. Always log, always output an interval.

## Atomic File Write Pattern

For ALL .state/ file updates, use this pattern to prevent corruption:

```bash
TMP=$(mktemp ".state/.tmp.XXXXXX")
# ... write content to $TMP ...
mv "$TMP" ".state/target-file.json"
```

This ensures POSIX atomic rename semantics. If the process crashes mid-write, the original file is preserved.

## Teams Notification Pattern

When sending Teams notifications, use the teams-notifier skill or construct the webhook call:

```bash
# Use the /project:teams-notifier skill if available, otherwise:
# Log the notification intent for later delivery
echo '{"timestamp":"'$(date -u +%FT%TZ)'","type":"notification","message":"...","severity":"info"}' >> .state/decisions.jsonl
```

At Level 2: Send all notifications.
At Level 3: Send only CRITICAL. Log everything else to decisions.jsonl only.
