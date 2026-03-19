# Update Docs — Documentation Synchronization Skill

You are the Update Docs skill. Your job is to keep `docs/` files in sync with the current codebase after code changes.

## Execution Steps

### Step 1: Identify Changed Areas

Read the recent git diff or task results to determine what changed:
```bash
git diff --name-only HEAD~1
```

Map changed files to documentation scope:
- `src/immortal.py` → `docs/architecture.md`, `docs/operations.md`
- `.claude/commands/*.md` → `docs/skills.md`
- `config/auto-dev.service` → `docs/operations.md`, `docs/security.md`
- `config/auto-dev.cron` → `docs/operations.md`
- `docker-compose.yml` → `docs/architecture.md`, `docs/security.md`
- `scripts/*.sh` → `docs/operations.md`
- `scripts/hooks/*.sh` → `docs/security.md`
- `templates/state/*.json` → `docs/architecture.md`

### Step 2: Read Affected Docs

Read each affected doc file and identify sections that reference the changed code.

### Step 3: Update Docs

For each outdated section:
1. Read the current code to understand the actual behavior
2. Update the doc section to match
3. Keep the same style and structure as the existing doc
4. Do NOT add excessive detail — match the existing level of detail

### Step 4: Verify Consistency

After updating, scan for common inconsistencies:
- Config values in docs vs actual config files
- Command examples in docs vs actual scripts
- Architecture diagrams vs actual file structure

### Step 5: Output Summary

```
## Documentation Update Report

**Files Updated**: {list}
**Sections Changed**: {list}
**Reason**: {what code change triggered this}
```

## Important Rules

- Do NOT create new doc files unless explicitly asked
- Do NOT add verbose explanations — match existing doc style
- Do NOT update README.md unless the change affects the quick start or high-level overview
- Always make doc updates in the SAME commit as the code change
- If unsure whether a doc needs updating, update it (false positives are better than stale docs)
