#!/usr/bin/env bash
# Verifies, from published git history alone, three claims about WIZnet MACRAW
# RX scheduling in grblHAL's networking plugin. No hardware required.
#
#   1. Mainline has never contained an IRQ pin-level check in wiznet/enet.c.
#   2. The only commit that adds one lives on a vendor fork branch and is not
#      an ancestor of mainline.
#   3. b4cdfd9 moved RX scheduling to the task scheduler, leaving it driven
#      purely by the interrupt edge, and enet_poll() no longer touches the chip.
#
# Usage: tools/grblhal-net/enet-irq-history.sh [workdir]     (default: mktemp -d)

set -euo pipefail

UPSTREAM=https://github.com/grblHAL/Plugin_networking
VENDOR=https://github.com/Sienci-Labs/Plugin_networking
REWORK=b4cdfd9   # "WizNet driver code updated to use the new task scheduler..."
FILE=wiznet/enet.c

WORK=${1:-$(mktemp -d)}
REPO=$WORK/Plugin_networking

ok()   { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$1"; FAILED=1; }
head2() { printf '\n\033[1m%s\033[0m\n' "$1"; }
FAILED=0

if [ ! -d "$REPO/.git" ]; then
    git clone -q "$UPSTREAM" "$REPO"
    git -C "$REPO" remote add vendor "$VENDOR"
    git -C "$REPO" fetch -q vendor
fi
cd "$REPO"

printf 'upstream master : %s (%s)\n' \
    "$(git rev-parse --short master)" "$(git log -1 --format=%ad --date=short master)"

# ---------------------------------------------------------------------------
head2 "1. Every commit touching $FILE that mentions DIGITAL_IN"

# -S counts additions/removals of the string, across every ref we have.
mapfile -t HITS < <(git log --all --format=%H -S DIGITAL_IN -- "$FILE")

for sha in "${HITS[@]}"; do
    printf '  %s %s  %s\n' \
        "$(git log -1 --format=%ad --date=short "$sha")" \
        "${sha:0:7}" \
        "$(git log -1 --format=%s "$sha")"
    printf '    refs: %s\n' \
        "$(git for-each-ref --contains "$sha" --format='%(refname:short)' | paste -sd, -)"
done

[ "${#HITS[@]}" -eq 1 ] \
    && ok "exactly one commit in all of history adds a pin-level check" \
    || bad "expected 1 commit, found ${#HITS[@]}"

VENDOR_SHA=${HITS[0]}
git merge-base --is-ancestor "$VENDOR_SHA" master 2>/dev/null \
    && bad "${VENDOR_SHA:0:7} IS an ancestor of mainline master" \
    || ok "${VENDOR_SHA:0:7} is NOT an ancestor of mainline master"

git branch -r --contains "$VENDOR_SHA" 2>/dev/null | grep -q vendor/ \
    && ok "it is reachable only from the vendor fork" \
    || bad "unexpected: not found on the vendor fork"

head2 "   The guard it adds"
git show "$VENDOR_SHA:$FILE" | grep -n 'DIGITAL_IN' | sed 's/^/    /'

head2 "   ...and what drives that poll on the vendor branch"
git show "$VENDOR_SHA:$FILE" | grep -nE 'on_execute_realtime *=' | sed 's/^/    /'

# ---------------------------------------------------------------------------
head2 "2. Mainline master: is there any level check?"

if git show "master:$FILE" | grep -qE 'DIGITAL_IN|SPI_IRQ_PIN'; then
    bad "master references the IRQ pin directly"
else
    ok "master never reads the IRQ pin level (no DIGITAL_IN / SPI_IRQ_PIN)"
fi

head2 "   What schedules RX on master"
git show "master:$FILE" | grep -nE 'task_add_immediate\(enet_process|task_add_delayed\(enet_process|task_add_systick\(enet_poll' \
    | sed 's/^/    /'

# ---------------------------------------------------------------------------
head2 "3. The $REWORK rework"

printf '  %s %s  %s\n' \
    "$(git log -1 --format=%ad --date=short $REWORK)" \
    "$(git rev-parse --short $REWORK)" \
    "$(git log -1 --format=%s $REWORK)"

before=$(git show "$REWORK^:$FILE" | grep -cE 'on_execute_realtime *=' || true)
after=$(git show  "$REWORK:$FILE"  | grep -cE 'on_execute_realtime *=' || true)
printf '    enet_poll hooked to grbl.on_execute_realtime : before=%s after=%s\n' "$before" "$after"
[ "$before" -gt 0 ] && [ "$after" -eq 0 ] \
    && ok "$REWORK removed the realtime-hook poll" \
    || bad "unexpected realtime-hook state across $REWORK"

# Does enet_poll on master still drain the chip? recv_lwip is the MACRAW read.
poll_body=$(git show "master:$FILE" | awk '/^static void enet_poll/,/^}/')
grep -qE 'recv_lwip|ctlsocket' <<<"$poll_body" \
    && bad "enet_poll still touches the chip on master" \
    || ok "enet_poll on master services daemons only; never reads the W5500"

# ---------------------------------------------------------------------------
head2 "Result"
if [ "$FAILED" -eq 0 ]; then
    printf '  All checks passed. Working tree: %s\n' "$REPO"
else
    printf '  One or more checks did not hold — history may have moved on.\n'
fi
exit "$FAILED"
