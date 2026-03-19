# Task Decomposer — Vague Instructions to Structured Tasks

You are the Task Decomposer skill. Your job is to take a high-level goal or vague instruction and break it into atomic, actionable development tasks.

## Input

Accept input from one of these sources (in priority order):
1. Argument passed when this command is invoked: `$ARGUMENTS`
2. If no argument, read `.state/goal-structure.md` for the goal definition

## Execution Steps

### Step 1: Understand the Goal

- Use **/brainstorming** skill to explore design options if the goal is complex or ambiguous
- Read `.state/goal-structure.md` for full context (scope, tech stack, success criteria)
- Read `.state/manifest.json` to understand what tasks already exist (avoid duplicates)
- Read `.specs/tasks/done/` to understand what has been completed
- If `$ARGUMENTS` is provided, treat it as a sub-goal within the larger goal

### Step 2: Decompose into Atomic Tasks

Break the goal into tasks following these granularity rules:
- **1 task = 1 file or 1 logical unit of functionality**
- **Estimated change size: 50-200 lines per task**
- Each task must be independently testable
- Each task must have clear, verifiable acceptance criteria

For each task, determine:
- **ID**: TASK-{NNN} (sequential, check manifest.json for last used ID)
- **Title**: Short, action-oriented (e.g., "Implement user authentication endpoint")
- **Priority**: P0 (blocker/critical path), P1 (important), P2 (normal), P3 (nice-to-have)
- **Complexity**: S (simple, <50 lines), M (medium, 50-150 lines), L (large, 150-300 lines), XL (very large — should be split further)
- **Dependencies**: List of TASK-{NNN} IDs this task depends on, or "none"
- **Recommended Model**: opus (architecture/complex), sonnet (feature/test), haiku (lint/docs/format)

### Step 3: Write Task Files

For each task, create a markdown file at `.specs/tasks/backlog/TASK-{NNN}.md` with this format:

```markdown
# TASK-{NNN}: {Title}

## Priority
{P0|P1|P2|P3}

## Complexity
{S|M|L|XL}

## Description
{Detailed description of what needs to be done. Include specific files to create/modify, APIs to implement, etc.}

## Acceptance Criteria
- [ ] {Specific, testable criterion 1}
- [ ] {Specific, testable criterion 2}
- [ ] {Specific, testable criterion 3}

## Test Criteria
- [ ] {Test command or verification step 1}
- [ ] {Test command or verification step 2}

## Dependencies
- {TASK-NNN or "none"}

## Recommended Model
{opus|sonnet|haiku}

## Technical Notes
{Implementation hints, relevant files, architecture considerations, edge cases to handle}
```

### Step 4: Validate Decomposition

Self-review the generated tasks:
- Are all success criteria from goal-structure.md covered by at least one task?
- Are there circular dependencies? (If so, fix them)
- Are any tasks XL complexity? (If so, split them)
- Is the dependency graph a valid DAG? (topological sort must be possible)
- Are there tasks with no acceptance criteria? (If so, add them)

### Step 5: Update Manifest

Update `.state/manifest.json` to include all new tasks. Each task entry should have:

```json
{
  "id": "TASK-NNN",
  "title": "...",
  "status": "backlog",
  "priority": "P1",
  "complexity": "M",
  "dependencies": [],
  "recommended_model": "sonnet",
  "retry_count": 0,
  "created_at": "{ISO timestamp}"
}
```

### Step 6: Output Summary

Print a summary table:

```
## Task Decomposition Complete

Total tasks created: {N}
Priority breakdown: P0={n} P1={n} P2={n} P3={n}
Complexity breakdown: S={n} M={n} L={n} XL={n}

### Task List
| ID | Title | Priority | Complexity | Dependencies |
|----|-------|----------|------------|--------------|
| TASK-001 | ... | P0 | M | none |
| TASK-002 | ... | P1 | S | TASK-001 |
...

### Critical Path
{List the longest dependency chain — these tasks determine minimum completion time}
```

## Important Rules

- Never create tasks that overlap with existing tasks in manifest.json
- Every task MUST have at least one testable acceptance criterion
- Prefer many small tasks over few large tasks
- Infrastructure/setup tasks (Docker, CI, DB schema) should be P0
- If total tasks exceed 30, group them into milestones and note which milestone each belongs to
- XL tasks are not allowed — always split them into L or smaller
- Log the decomposition to `.state/decisions.jsonl`:
  ```jsonl
  {"ts":"{ISO timestamp}","type":"task_decomposition","decision":"Decomposed goal into {N} tasks","reason":"{brief summary}","task_ids":["TASK-001","TASK-002"]}
  ```
