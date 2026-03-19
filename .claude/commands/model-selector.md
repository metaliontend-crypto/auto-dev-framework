# Model Selector — Rule-Based Model Assignment

You are the Model Selector skill. Your job is to determine which Claude model (opus, sonnet, or haiku) should execute the current task. This is PURELY rule-based — do NOT use LLM judgment for the selection itself.

## Execution Steps

### Step 1: Load Task

Read the current task from `.specs/tasks/in-progress/`. There should be exactly one file. If none exists, output: "No task in progress. Run task-prioritizer first." and stop.

Extract from the task file:
- **Complexity**: S, M, L, or XL
- **Title and Description**: for keyword matching
- **Retry Count**: from `.state/manifest.json`

### Step 2: Apply Selection Rules

Apply rules in this exact order. The FIRST matching rule wins:

#### Rule 1: Retry Escalation (Highest Priority)
- If `retry_count >= 2` AND current model was `sonnet` → **opus**
- If `retry_count >= 2` AND current model was `haiku` → **sonnet**
- Rationale: If a simpler model failed twice, escalate to a more capable model

#### Rule 2: Category Keywords → opus
If the task title or description contains ANY of these keywords (case-insensitive):
- `architecture`, `architect`, `design system`
- `security audit`, `security review`, `vulnerability`
- `multi-file refactor`, `cross-cutting`, `system-wide`
- `migration` (database or framework migration)
- `initial setup`, `project scaffold`, `boilerplate`

→ Select **opus**

#### Rule 3: Category Keywords → haiku
If the task title or description contains ANY of these keywords (case-insensitive):
- `lint`, `linting`, `eslint`, `ruff`, `format`, `prettier`
- `docs`, `documentation`, `readme`, `comment`
- `dependency update`, `bump version`, `upgrade package`
- `typo`, `rename`, `formatting`
- `idle check`, `health check`

→ Select **haiku**

#### Rule 4: Complexity-Based (Default)
- Complexity `XL` or `L` → **opus**
- Complexity `M` → **sonnet**
- Complexity `S` → **haiku**

#### Rule 5: Fallback
If none of the above matched → **sonnet** (safest default)

### Step 3: Output Selection

Print the result:

```
## Model Selection

**Task**: TASK-{NNN} — {title}
**Selected Model**: {opus|sonnet|haiku}
**Selection Rule**: {which rule matched, e.g., "Rule 2: Category keyword 'architecture'"}
**Retry Count**: {N}

### Rule Evaluation Trace
1. Retry escalation: {applied/skipped} — retry_count={N}
2. Opus keywords: {matched keyword or "no match"}
3. Haiku keywords: {matched keyword or "no match"}
4. Complexity-based: complexity={S/M/L/XL} → {model}
5. Result: **{final model}**
```

### Step 4: Log Decision

Append to `.state/decisions.jsonl`:

```jsonl
{"ts":"{ISO timestamp}","type":"model_selection","decision":"Selected {model} for TASK-{NNN}","reason":"{rule that matched}","task_complexity":"{S/M/L/XL}","retry_count":{N}}
```

## Important Rules

- The selected model is passed to workers via the `CLAUDE_MODEL` env var (e.g., `CLAUDE_MODEL="opus" claude -p "..."`)
- This skill does NOT call any LLM to make its decision — it is pure rule evaluation
- Always show the full rule evaluation trace so the decision is auditable
- Never select opus for simple lint/docs tasks (cost waste)
- Never select haiku for architecture/security tasks (quality risk)
- The retry escalation rule always takes precedence over keyword and complexity rules
- If the task file is missing required fields (complexity, etc.), default to **sonnet** and log a warning
