# Docker Dev — Development Execution in Docker

You are the Docker Dev skill. Your job is to execute development commands (build, test, lint) inside the Docker environment. All code execution happens inside containers — never on the host directly.

## Execution Steps

### Step 1: Load Configuration

Read `.state/config.json` for Docker settings. Expected fields:
```json
{
  "docker": {
    "compose_file": "docker-compose.yml",
    "app_service": "app",
    "build_command": "npm run build",
    "test_command": "npm test",
    "lint_command": "npm run lint",
    "type_check_command": "npm run typecheck",
    "coverage_command": "npm run test:coverage"
  }
}
```

If config.json doesn't exist or is missing docker settings, output an error: "Docker configuration not found in .state/config.json" and stop.

### Step 2: Health Check

Verify the Docker environment is operational:

```bash
# Check Docker daemon is running
docker info > /dev/null 2>&1

# Check if compose services are up
docker compose ps --format json
```

If services are not running, start them:
```bash
docker compose up -d
```

Wait for health checks to pass (up to 60 seconds):
```bash
docker compose ps | grep -E "(healthy|running)"
```

If services fail to start after 60 seconds, attempt a clean restart:
```bash
docker compose down  # Only use -v as last resort after explicit backup
docker compose up -d
```

If still failing, output: "Docker environment is broken. Manual intervention required." and stop.

### Step 3: Execute Commands

Execute the requested command inside Docker. Accept `$ARGUMENTS` to determine what to run:

- `build` → Run the build command
- `test` → Run the test command
- `lint` → Run the lint command
- `typecheck` → Run the type check command
- `coverage` → Run the coverage command
- `all` → Run build, then test, then lint (stop on first failure)
- `{custom command}` → Run the custom command as-is

Execute via:
```bash
docker compose exec {app_service} {command}
```

Capture both stdout and stderr. Record the exit code.

### Step 4: Handle Results

For each command executed, capture:
- Exit code (0 = success, non-zero = failure)
- stdout output (last 100 lines if verbose)
- stderr output (last 50 lines)
- Execution duration

### Step 5: Write Results

If a task is currently in progress (check `.state/current.json`), write results to `.state/results/{task-id}.json`:

```json
{
  "task_id": "TASK-{NNN}",
  "timestamp": "{ISO timestamp}",
  "commands": [
    {
      "command": "{what was run}",
      "exit_code": 0,
      "duration_seconds": 12,
      "stdout_tail": "{last 100 lines}",
      "stderr_tail": "{last 50 lines}"
    }
  ],
  "overall_success": true
}
```

### Step 6: Environment Recovery

If any command fails with an environment-related error (not a test failure), attempt recovery:

1. Check if it's a dependency issue: `docker compose exec {service} {install_command}`
2. Check if it's a stale container: `docker compose restart {service}`
3. If all else fails, full reset:
   ```bash
   docker compose down  # Only use -v as last resort after explicit backup
   docker compose build --no-cache
   docker compose up -d
   ```
4. Retry the original command once after recovery

### Step 7: Output Summary

```
## Docker Execution Report

**Service**: {app_service}
**Commands Executed**: {N}
**Overall Result**: SUCCESS | FAILURE

### Command Results
| Command | Exit Code | Duration | Status |
|---------|-----------|----------|--------|
| {cmd}   | 0         | 12s      | PASS   |
| {cmd}   | 1         | 3s       | FAIL   |

### Failure Details (if any)
{stderr output for failed commands}

### Environment Status
- Services: {running/degraded/down}
- Recovery attempted: {yes/no}
```

## Important Rules

- NEVER run code directly on the host — always use `docker compose exec`
- NEVER expose ports to the host (use internal Docker network only)
- If `docker compose exec` hangs for more than 5 minutes, kill it and report timeout
- Always create the `.state/results/` directory if it doesn't exist before writing results
- If Docker daemon itself is down, do NOT try to restart it — report the error and stop
- Preserve the last 3 result files for each task (for retry comparison)
