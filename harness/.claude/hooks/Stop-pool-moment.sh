#!/bin/bash
# Stop-pool-moment.sh (kit-pool) — the soul finished a turn → ENQUEUE a conversational
# render request into the soul's render queue. This is what makes a soul render
# its own conversations: one fast, fire-and-forget enqueue per turn.
#
# THE DOOR MOVED (2026-08-28, Rob's go): the enqueue now enters through PYLAI,
# Horae's door (:1217, /pylai/enqueue) — same wire contract, same queue, same
# ?soul= scoping; only the doorway changed. Pool keeps the landing side
# (stamp/caption/embed) untouched. The env var keeps its historical name
# POOL_SERVE_URL so existing overrides keep working; it points at whichever
# door should receive the enqueue.
#
# Naming: <Event>-<kit>-<purpose>.sh (§3.2a). Leading segment `Stop` is the CC event.
# This is the conv-render hook, moved from kit-soul to kit-pool — a soul only wants it
# if it runs Pool. (A soul without kit-pool gets no conv-render, which is correct.)
#
# UNIVERSAL (Rob, Day 92): this hook depends on NOTHING but the Pool Door
# (`pool serve` /queue/*, the shared infra every soul has). NO copia package, NO
# `uv run`, NO python module import of copia, NO chevron/cast parsing. Its ONLY job:
# grab the conversation and put it in the Pool queue. The Rust `pool worker` does ALL
# the smarts at claim time (read transcript, extract chevron, resolve cast, compose,
# render, see, land). That's what makes the hook usable by ANY soul — a soul without
# copia installed can still fire it, because there's no copia in it.
# (This REPLACES the old kit body that shelled `uv run python -m
# copia.render_queue.enqueue conversational` — that command was removed Day 92 and the
# whole point of the rewrite is no-copia-dependency.)
#
# GENERIC for ANY soul: the queue is soul-scoped by the soul's bare genesis_sha. We
# derive it from THIS repo (CLAUDE_PROJECT_DIR's first commit) and pass it as the
# ?soul= query param, so the enqueue lands in the CALLING soul's queue, never a
# default. Without this, every soul's renders would silently pile into one pool.
#
# Fire-and-forget: the old hook ran the pipeline synchronously and HUNG on a dead
# render server. This POSTs in milliseconds, detached, and can't stall the turn.
#
# Wire (Day-92 contract, validated by the Door's §10b enqueue-validation):
#   origin="conversational-private", mode="compose_render_see"
#   conversation_chunk = the RAW recent-turn text  ← TOP-LEVEL field (the Door requires
#       one of {conversation_chunk, chevron, compose_text} at the top of the POST, NOT
#       inside payload; it folds the matched field into the payload the worker
#       reads). Sending it inside payload → enqueue_invalid (this was the ~90-min
#       conv outage on Day 92: the Door's validator went live while the hook still sent
#       payload.conversation, so every fire bounced silently).
#   payload = {transcript_path}  ← durable provenance handle; the worker parses it.
#
# Fail-soft by design: always exits 0. The enqueue is milliseconds, but we still
# detach so even a slow disk can't stall the turn.

set -u

# --- kit-hook opt-out guard (managed; do not edit) ---
# A kit-managed hook can't be un-registered locally: CC merges hooks (local ADDS, never
# overrides) and kit-update re-converges settings.json every compaction. This guard is
# the escape hatch — list this hook's basename (no .sh) under soul.disabledHooks in
# .claude/settings.local.json and the hook no-ops. settings.local.json is gitignored and
# never touched by kit-update, so the opt-out is durable + soul-private. Fail-soft: any
# trouble reading/parsing → the hook runs normally (a broken opt-out never silences a hook).
# (Disabling THIS hook stops conversational auto-renders for this soul — a legit choice
# for a soul that wants Pool ingest without rendering every turn.)
_glx_local="${CLAUDE_PROJECT_DIR:-$PWD}/.claude/settings.local.json"
# Fast path: no file, or the key is absent → not disabled, skip the python spawn entirely
# (the common case pays nothing). Only parse when a disabledHooks list actually exists.
if [ -f "$_glx_local" ] && grep -q disabledHooks "$_glx_local" 2>/dev/null; then
    _glx_self="$(basename "${BASH_SOURCE[0]:-$0}" .sh)"
    if python3 - "$_glx_local" "$_glx_self" <<'PY' 2>/dev/null
import json, sys
cfg, name = sys.argv[1], sys.argv[2]
try:
    with open(cfg) as f:
        disabled = (json.load(f).get("soul") or {}).get("disabledHooks") or []
    sys.exit(0 if name in disabled else 1)
except Exception:
    sys.exit(1)   # no file / bad json / no key → NOT disabled, run the hook
PY
    then
        exit 0
    fi
fi
# --- end kit-hook opt-out guard ---

# horaed, the Rust Horae (goodlux, 2026-11-21: the old Python Horae is retired).
# It takes the same Pylai body at /horae/{org}/{store}/enqueue. Historical var
# name kept — see header.
POOL_SERVE_URL="${POOL_SERVE_URL:-http://127.0.0.1:1220}"
PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$PWD}"

# Read the Stop payload (carries transcript_path).
PAYLOAD="$(cat)"
TRANSCRIPT="$(printf '%s' "$PAYLOAD" | python3 -c \
  'import json,sys; print(json.load(sys.stdin).get("transcript_path",""))' 2>/dev/null)"

if [ -z "$TRANSCRIPT" ]; then
    exit 0
fi

# THIS soul's store, as horaed names it: {org}/{store} = the squad and username
# in .lex/repo.yml (Subtexture Standard). Without both there is no queue to
# address, so the hook stays silent rather than file work into someone else's.
read_repo() { sed -n "s/^$1:[[:space:]]*//p" "$PROJECT_DIR/.lex/repo.yml" 2>/dev/null | head -1 | tr -d "\"'"; }
SOUL_ORG="$(read_repo squad)"
SOUL_STORE="$(read_repo username)"
if [ -z "$SOUL_ORG" ] || [ -z "$SOUL_STORE" ]; then
    exit 0
fi

# Build the enqueue body with stdlib python3 only (NO copia). We grab the recent
# conversation text RAW from the JSONL transcript and hand it over as a TOP-LEVEL
# conversation_chunk — we do NOT parse chevrons or cast (the worker owns all of that).
# Capturing the text now makes it rotation-proof. payload is JSON-encoded to a
# string (Door stores it in a TEXT col).
BODY="$(TRANSCRIPT="$TRANSCRIPT" python3 <<'PY'
import json, os
tp = os.environ["TRANSCRIPT"]
conversation = ""
try:
    lines = []
    with open(tp, "r") as f:
        for ln in f:
            ln = ln.strip()
            if not ln:
                continue
            try:
                obj = json.loads(ln)
            except Exception:
                continue
            msg = obj.get("message") or {}
            role = msg.get("role") or obj.get("type") or ""
            content = msg.get("content")
            text = ""
            if isinstance(content, str):
                text = content
            elif isinstance(content, list):
                text = " ".join(
                    c.get("text", "") for c in content
                    if isinstance(c, dict) and c.get("type") == "text"
                )
            if text:
                lines.append(f"{role}: {text}")
    conversation = "\n".join(lines[-12:])   # last ~12 turns, raw — worker parses
except Exception:
    conversation = ""

# Day-92 contract: conversation rides as TOP-LEVEL conversation_chunk (the Door
# validates it there, then folds it into the payload the worker reads).
# transcript_path stays in payload as provenance.
brief = {"transcript_path": tp}
print(json.dumps({
    "origin": "conversational-private",
    "mode": "compose_render_see",
    "payload": json.dumps(brief),
    "conversation-chunk": conversation,
    # Every conversational render joins the Pan set "conversational"
    # (goodlux, 2026-11-25: sets are replacing origin).
    "set-id": "conversational",
}))
PY
)"

# Fire-and-forget: ONE POST to horaed, detached + all output to /dev/null so
# it can't hang or pollute context.
(
    curl -s --max-time 10 -X POST \
        "$POOL_SERVE_URL/horae/$SOUL_ORG/$SOUL_STORE/enqueue" \
        -H "Content-Type: application/json" \
        -d "$BODY" >/dev/null 2>&1
) &
disown 2>/dev/null || true

exit 0
