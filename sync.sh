#!/bin/sh
# Keeps this machine's copies of the bot and the Pi repos in step with GitHub (README, "This folder and the
# second machine").
#
#   sh sync.sh status [--no-fetch]   one line per repo: what exists only on this machine, and what it lacks
#   sh sync.sh clone                 clone every repo missing here, then set each one up
#
# Exits 1 if any line of status is not ok, or any clone failed (named at the end).
# Plain POSIX sh: runs in Git Bash on Windows and in the Mac's sh.

here=$(cd "$(dirname "$0")" && pwd)
# Clone the rest the way this repo was cloned: over SSH on the Mac (it has no HTTPS credential for GitHub), over
# HTTPS on the desktop, where the URL keeps "Edsdover@" (the Windows credential manager hangs without it).
origin=$(git -C "$here" remote get-url origin 2>/dev/null)
case $origin in
    */pi.git|*/pi) gh=${origin%/pi*} ;;
    *)             gh="https://Edsdover@github.com/Edsdover" ;;
esac

# <folder, relative to this one> <GitHub repo>
repos='
. pi
../sports-trader sports-trader
alert-agent alert-agent
changelog-watch changelog-watch
feed-capture feed-capture
feed-relay feed-relay
pi-health pi-health
pi-vpn pi-vpn
pmus-relay pmus-relay
'

count() { grep -c . || true; }

is_repo() { [ -e "$1/.git" ]; }

status_one() {
    dir=$1; name=$2; issues=''
    if ! is_repo "$here/$dir"; then
        printf '%-16s MISSING (sh sync.sh clone)\n' "$name"; bad=1; return
    fi
    g="git -C $here/$dir"
    if [ "$fetch" = 1 ] && ! $g fetch --quiet --all --prune 2>/dev/null; then issues="$issues; fetch FAILED, so 'behind' may be stale"; fi

    n=$($g status --porcelain | count)
    [ "$n" -gt 0 ] && issues="$issues; $n uncommitted/untracked"
    n=$($g log --branches --not --remotes --oneline | count)
    [ "$n" -gt 0 ] && issues="$issues; $n commit(s) on no GitHub branch"
    n=$($g stash list | count)
    [ "$n" -gt 0 ] && issues="$issues; $n stash(es)"
    $g rev-parse -q --verify MERGE_HEAD >/dev/null && issues="$issues; MID-MERGE (plain 'git status')"
    if $g rev-parse -q --verify '@{u}' >/dev/null 2>&1; then
        n=$($g rev-list --count 'HEAD..@{u}')
        [ "$n" -gt 0 ] && issues="$issues; $n behind GitHub (pull)"
    else
        issues="$issues; branch $($g branch --show-current) tracks nothing on GitHub"
    fi
    # Extra worktrees: their uncommitted files are invisible from the main folder.
    for wt in $($g worktree list --porcelain | sed -n 's/^worktree //p' | tail -n +2); do
        n=$(git -C "$wt" status --porcelain 2>/dev/null | count)
        issues="$issues; worktree $(basename "$wt") ($n uncommitted)"
    done

    if [ -z "$issues" ]; then
        printf '%-16s ok (%s)\n' "$name" "$($g branch --show-current)"
    else
        printf '%-16s %s\n' "$name" "${issues#; }"; bad=1
    fi
}

clone_one() {
    dir=$1; name=$2; path="$here/$dir"
    if ! is_repo "$path"; then
        echo "== cloning $name into $dir"
        git clone "$gh/$name.git" "$path" || { bad=1; failed="$failed $name"; return; }
    fi
    git -C "$path" config pull.ff only    # a divergent pull refuses instead of opening a merge
    [ "$name" = sports-trader ] && git -C "$path" config core.hooksPath scripts/hooks   # its pre-push tests
}

# Runs "$1 <folder> <repo>" for every repo. A here-document, not a pipe, so the loop runs in this shell and 'bad'
# survives it.
each() {
    while read -r dir name; do [ -n "$dir" ] && "$1" "$dir" "$name"; done <<EOF
$repos
EOF
}

cmd=${1:-status}; fetch=1; [ "${2:-}" = --no-fetch ] && fetch=0
bad=0; failed=''
case $cmd in
    status) each status_one ;;
    clone)  each clone_one
            if [ "$bad" = 0 ]; then echo "Next: each repo's venv, then the secrets this machine needs (README)."
            else echo "FAILED to clone:$failed (git's error above). Fix that and run it again." >&2; fi ;;
    *)      sed -n '4,8p' "$0"; exit 2 ;;
esac
exit $bad
