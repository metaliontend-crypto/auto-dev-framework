# Quality Gate — Task Completion Evaluation

You are the Quality Gate skill. Your job is to evaluate whether a completed task meets quality standards and decide whether to PASS or FAIL it.

## Execution Steps

### Step 1: Load Context

Read the following files:
- `.state/current.json` — get the current task ID
- `.specs/tasks/in-progress/TASK-{NNN}.md` — get acceptance criteria and test criteria
- `.state/results/TASK-{NNN}.json` — get execution results from docker-dev
- `.state/config.json` — get quality thresholds
- `.state/circuit-breaker.json` — current failure counts
- `.state/manifest.json` — task metadata including retry count

If no task is in progress or no results file exists, output: "No task results to evaluate." and stop.

### Step 2: Run Quality Checks

Execute each check via Docker (use `docker compose exec`):

#### Check 1: Tests (REQUIRED)
```bash
docker compose exec {service} {test_command}
```
- PASS: Exit code 0, all tests pass
- FAIL: Any test failure

#### Check 2: Lint (REQUIRED)
```bash
docker compose exec {service} {lint_command}
```
- PASS: Exit code 0, zero errors (warnings are acceptable)
- FAIL: Any lint error

#### Check 3: Type Check (RECOMMENDED)
```bash
docker compose exec {service} {type_check_command}
```
- PASS: Exit code 0
- WARN: Non-zero exit but only minor issues
- Skip if no type_check_command configured

#### Check 4: Coverage (RECOMMENDED)
```bash
docker compose exec {service} {coverage_command}
```
- PASS: Coverage >= target (from config.json, default 80%)
- WARN: Coverage < target but > target - 10%
- Skip if no coverage_command configured

#### Check 5: Acceptance Criteria (REQUIRED)
- Read the task's acceptance criteria from the task markdown file
- For each criterion, verify it has been met based on:
  - Test results
  - File changes (check git diff)
  - Command outputs
- All acceptance criteria must be satisfied for PASS

#### Check 6: Documentation Sync (RECOMMENDED)
- If the task changed behavior documented in `docs/`, verify docs are updated
- Check: `git diff --name-only` for files in `docs/` matching the scope of changes
- WARN: Code changed behavior but no docs updated
- Skip if task is lint/format/dependency-only

### Step 3: Calculate Overall Result

```
PASS requirements:
  - ALL required checks pass
  - ALL acceptance criteria met

FAIL conditions:
  - ANY required check fails
  - ANY acceptance criterion not met

WARN (pass with notes):
  - Required checks pass but recommended checks have warnings
```

### Step 4: Handle PASS

If the task PASSES:

1. Move task file: `.specs/tasks/in-progress/TASK-{NNN}.md` → `.specs/tasks/done/TASK-{NNN}.md`
2. Update `.state/manifest.json`: set status to "done", add `completed_at` timestamp
3. Clear `.state/current.json` (set to empty/null task)
4. Reset consecutive failure counter in `.state/circuit-breaker.json` to 0
5. Prepare a git commit:
   ```bash
   # NEVER use git add -A. Stage only files from the task's files_changed list.
   cat .state/results/TASK-{NNN}.json | jq -r '.files_changed[]' | xargs git add --
   git commit -m "feat(TASK-{NNN}): {task title}"
   ```
   Follow commit conventions: feat/fix/refactor/test/docs/chore based on task type
6. Output the result summary

### Step 5: Handle FAIL

If the task FAILS:

1. Increment `retry_count` in `.state/manifest.json` for this task
2. Increment `consecutive_failures` in `.state/circuit-breaker.json`
3. Update `total_failures_in_hour` in circuit-breaker.json
4. Log failure details to `.state/results/TASK-{NNN}-attempt-{N}.json`

Decide next action based on retry count:
- **retry_count < 3**: Move task back to backlog, keep it eligible for retry
  - Move file: `.specs/tasks/in-progress/TASK-{NNN}.md` → `.specs/tasks/backlog/TASK-{NNN}.md`
  - Update manifest status to "backlog" with incremented retry_count
- **retry_count >= 3**: Mark as "skipped"
  - Move file: `.specs/tasks/in-progress/TASK-{NNN}.md` → `.specs/tasks/done/TASK-{NNN}.md`
  - Update manifest status to "skipped"
  - Log to decisions.jsonl: task skipped after 3 failures

5. Clear `.state/current.json`
6. Check circuit breaker thresholds:
   - If consecutive_failures >= 5: Set circuit breaker to "open", signal CRITICAL
   - If total_failures_in_hour >= 10: Set circuit breaker to "open", signal FULL STOP

### Step 6: Output Report

```
## Quality Gate Report

**Task**: TASK-{NNN} — {title}
**Result**: PASS | FAIL
**Attempt**: {retry_count + 1}

### Check Results
| Check | Status | Detail |
|-------|--------|--------|
| Tests | PASS/FAIL | {N} passed, {N} failed |
| Lint | PASS/FAIL | {N} errors, {N} warnings |
| Type Check | PASS/WARN/SKIP | {detail} |
| Coverage | PASS/WARN/SKIP | {N}% (target: {N}%) |
| Acceptance | PASS/FAIL | {N}/{N} criteria met |
| Doc Sync | PASS/WARN/SKIP | {detail} |

### Action Taken
- {Moved to done / Returned to backlog for retry / Skipped after max retries}

### Circuit Breaker Status
- Consecutive failures: {N}/{max}
- Hourly failures: {N}/{max}
- Status: closed | open
```

### Step 7: Log Decision

Append to `.state/decisions.jsonl`:

```jsonl
{"ts":"{ISO timestamp}","type":"quality_gate","decision":"{PASS|FAIL} for TASK-{NNN}","reason":"{summary of check results}","retry_count":{N},"checks":{"tests":"{pass/fail}","lint":"{pass/fail}","acceptance":"{pass/fail}"}}
```

## Important Rules

- NEVER pass a task that has failing required checks — quality standards are non-negotiable
- NEVER modify test files to make them pass — that defeats the purpose
- If all tests in the project start failing (not just the task's tests), trigger `git revert HEAD` and set circuit breaker to "open"
- Always run checks inside Docker via `docker compose exec`
- Keep result files for audit trail — never delete them
- The git commit should only happen AFTER all checks pass, never before
