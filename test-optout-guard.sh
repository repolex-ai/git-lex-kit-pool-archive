#!/bin/bash
# test-optout-guard.sh — regression test for the kit-hook opt-out guard (§3.2c of the
# Soul Identity & Kit Convergence spec) on kit-pool's hooks.
#
# kit-pool's hooks (Stop-pool-moment, UserPromptSubmit-pool-share) are fire-and-forget
# with external side effects (curl / uv run), so we don't exercise their bodies here.
# Instead we assert (a) every shipped pool hook carries the guard sentinels, and (b) the
# guard's early-exit path actually fires when a hook's basename is disabled — proven by
# extracting the guard block from the real script and running it standalone against a
# fixture settings.local.json. (The full behavioral matrix — enabled/disabled/fail-soft
# on a stdout-producing hook — is covered by git-lex-kit-soul/test-optout-guard.sh; the
# guard block is byte-identical across all six kit hooks.)
#
# Run: `bash test-optout-guard.sh` from the kit repo root. Exit 0 = pass. Not installed
# into soul repos.

set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
HOOKS="$HERE/harness/.claude/hooks"
FAIL=0
pass() { printf '  ok   %s\n' "$1"; }
fail() { printf '  FAIL %s\n' "$1"; FAIL=1; }

TD="$(mktemp -d)"; trap 'rm -rf "$TD"' EXIT
mkdir -p "$TD/.claude/hooks"

echo "guard presence in every shipped pool hook:"
for h in "$HOOKS"/*.sh; do
    n="$(basename "$h")"
    if grep -q 'kit-hook opt-out guard (managed' "$h" && grep -q 'end kit-hook opt-out guard' "$h"; then
        pass "$n carries the opt-out guard"
    else
        fail "$n MISSING the opt-out guard"
    fi
done

# Behavioral: build a minimal hook = (guard extracted from the REAL Stop hook) + a marker.
# If disabled, the guard's `exit 0` fires before the marker prints.
echo "guard early-exit fires when disabled (extracted from Stop-pool-moment.sh):"
SRC="$HOOKS/Stop-pool-moment.sh"
PROBE="$TD/.claude/hooks/Stop-pool-moment.sh"
{
    echo '#!/bin/bash'
    echo 'set -u'
    # Extract the guard block (inclusive of both sentinel lines) from the real script.
    sed -n '/kit-hook opt-out guard (managed/,/end kit-hook opt-out guard/p' "$SRC"
    echo 'echo POOL_HOOK_RAN'
} > "$PROBE"
chmod +x "$PROBE"

run() { echo '{}' | CLAUDE_PROJECT_DIR="$TD" bash "$PROBE" 2>/dev/null; }
set_local() { printf '%s' "$1" > "$TD/.claude/settings.local.json"; }

rm -f "$TD/.claude/settings.local.json"
[ "$(run)" = "POOL_HOOK_RAN" ] && pass "enabled → body runs" || fail "enabled → body runs"

set_local '{"soul":{"disabledHooks":["Stop-pool-moment"]}}'
[ -z "$(run)" ] && pass "disabled → early exit, body skipped" || fail "disabled → early exit, body skipped"

set_local '{ not json'
[ "$(run)" = "POOL_HOOK_RAN" ] && pass "malformed JSON → fail-soft, body runs" || fail "malformed JSON → fail-soft, body runs"

echo
if [ "$FAIL" -eq 0 ]; then echo "ALL PASS"; else echo "FAILURES ABOVE"; fi
exit "$FAIL"
