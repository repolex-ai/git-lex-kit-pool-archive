#!/bin/bash
# UserPromptSubmit-pool-share.sh (kit-pool) — Pool image ingest on every user prompt.
#
# Naming: <Event>-<kit>-<purpose>.sh (§3.2a). Leading segment `UserPromptSubmit` is the
# CC event; git-lex registers this under it alongside kit-soul's
# UserPromptSubmit-soul-recall.sh — CC runs both. This is the Pool half un-forked out of
# the old combined kit-soul UserPromptSubmit.sh; Pool-ingest belongs to the Pool kit
# (Pool ownership of Pool-ingest is the correct layering).
#
# What it does: if the user pasted/dropped images this turn, fire-and-forget a worker
# that decodes them from the transcript and ingests each as a 'share'-origin Moment in
# the Pool blob tree. Skipped silently if the copia engine isn't checked out at
# $COPIA_REPO — a soul without it sees this as a no-op.
#
# STDOUT DISCIPLINE: on UserPromptSubmit, hook stdout is injected into the model's
# context. This script writes NOTHING to stdout (detached, /dev/null) so it never
# collides with kit-soul's recall hook, which is the sole stdout owner.
#
# Fail-soft: always exits 0; ingest must never block or pollute a prompt.

set -u

PAYLOAD="$(cat)"

# Where the copia engine lives (the share_hook worker). Override via COPIA_REPO.
COPIA_REPO="${COPIA_REPO:-$HOME/repos/shoresinger/copia}"

if [ -d "$COPIA_REPO" ]; then
    # Fire-and-forget so iris.see (~9s) never blocks the prompt. The worker re-reads
    # transcript_path + session_id from the JSON and homes any pasted images. All
    # output to /dev/null; stdout MUST stay clean.
    (
        cd "$COPIA_REPO" || exit 0
        printf '%s' "$PAYLOAD" | nohup uv run --no-sync python -m copia.share_hook \
            >/dev/null 2>&1
    ) &
    disown 2>/dev/null || true
fi

exit 0
