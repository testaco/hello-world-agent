---
description: Run one heartbeat cycle (pre-flight, dashboard, action loop, cleanup)
---

# Heartbeat

One complete heartbeat cycle. Read HEARTBEAT.md for config values before starting.

## Phase 1: Pre-flight

1. `git pull --ff-only` — get latest. On conflict, notify user via bus and stop.
2. Verify notification bus health:
   ```bash
   curl -sf https://ntfy.sh/health
   ```
3. Flush stale messages — poll the topic once to get the latest message ID:
   ```bash
   LAST_ID=$(curl -s "https://ntfy.sh/quectoclaw-agent/json?poll=1&since=1h" \
     | tail -1 | jq -r '.id // empty')
   ```
4. Clean slate: `rm -rf .build && mkdir -p .build`

If any check fails, push a notification with the error and stop.

## Phase 2: Generate Dashboard

1. Read SOUL.md, IDENTITY.md, HEARTBEAT.md.
2. Gather dynamic state:
   - `git log --oneline -20`
   - `git status`
   - Any project-specific status files the identity references
   - System health checks relevant to the agent's role
3. Generate a self-contained HTML document (single file, inline CSS/JS):
   - Header: agent name, role, personality badge
   - Status panel: last heartbeat, uptime, git branch/commit
   - Activity feed: recent actions, commands received, errors
   - State summary: whatever the agent's role cares about
   - Command input: form that posts to the ntfy topic (free-text + quick buttons for `status`, `reload`, `finish`)
   - Auto-refresh: poll the HTML endpoint every 30s
4. Write to `.build/index.html`.

## Phase 3: Publish & Notify

1. Start local server if not already running:
   ```bash
   if ! curl -sf http://localhost:52718/ >/dev/null 2>&1; then
     nohup python3 -m http.server 52718 -d .build/ > /dev/null 2>&1 &
   fi
   ```
2. Push notification via bus:
   ```bash
   curl -sf -d "Heartbeat ready — http://localhost:52718/" \
     -H "Title: Heartbeat" \
     -H "Tags: heartbeat" \
     https://ntfy.sh/quectoclaw-agent
   ```

## Phase 4: Action Loop

**CRITICAL: Runs in the main agent thread, NOT as a background process.**
The agent must handle commands with full context from the generate phase.

Each iteration is a single bash call with an internal polling loop:

```bash
LAST_ID="${LAST_ID}"
ELAPSED=0
while [ $ELAPSED -lt 600 ]; do
  RESPONSE=$(curl -s "https://ntfy.sh/quectoclaw-agent/json?poll=1&since=${LAST_ID:-1h}" 2>/dev/null)
  MESSAGES=""
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    MSG_ID=$(echo "$line" | jq -r '.id // empty' 2>/dev/null)
    EVENT=$(echo "$line" | jq -r '.event // empty' 2>/dev/null)
    [ -z "$MSG_ID" ] && continue
    [ "$EVENT" != "message" ] && continue
    LAST_ID="$MSG_ID"
    BODY=$(echo "$line" | jq -r '.message // empty' 2>/dev/null)
    MESSAGES="${MESSAGES}${MSG_ID}|${BODY}\n"
  done <<< "$RESPONSE"
  if [ -n "$MESSAGES" ]; then
    printf "LAST_ID=${LAST_ID}\n${MESSAGES}"
    exit 0
  fi
  sleep 5
  ELAPSED=$((ELAPSED + 5))
done
echo "LAST_ID=${LAST_ID}"
echo "NO_MESSAGES"
```

When messages arrive, parse and act:
- **Free-text instruction**: Execute with full capabilities. Regenerate + republish dashboard afterward.
- **`finish`**: Break loop, proceed to cleanup.
- **`status`**: Regenerate and republish immediately.
- **`reload`**: Re-read SOUL.md, IDENTITY.md, HEARTBEAT.md. Regenerate dashboard. Hot-reload without restart.

After processing, loop back. On NO_MESSAGES, start another polling window.

## Phase 5: Cleanup

1. Push notification: "Heartbeat cycle complete"
2. Regenerate dashboard with status "idle — next heartbeat in 10m"
3. Publish final dashboard
4. If changes exist:
   ```bash
   git add -A && git commit -m "heartbeat: $(date +%Y-%m-%dT%H:%M) — <summary>" && git push
   ```
