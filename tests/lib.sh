# shellcheck shell=bash
# Helpers shared by the test scripts. Source this file, do not run it.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODULES_DIR="$ROOT/src/modules"

failures=0

pass() { printf 'ok    %s\n' "$*"; }
skip() { printf 'skip  %s\n' "$*"; }
fail() {
    printf 'FAIL  %s\n' "$*" >&2
    failures=$((failures + 1))
}

# Exit with an error if any check failed.
finish() {
    if ((failures)); then
        printf '%d check(s) failed\n' "$failures" >&2
        exit 1
    fi
}

# Check that $1 equals $2. $3 describes the check.
expect_eq() {
    if [[ "$1" == "$2" ]]; then
        pass "$3"
    else
        fail "$3: expected '$2', got '$1'"
    fi
}

# Check that $1 differs from $2. $3 describes the check.
expect_ne() {
    if [[ "$1" != "$2" ]]; then
        pass "$3"
    else
        fail "$3: got '$1'"
    fi
}

# Print the module IDs (group/file.conf) of a module group.
modules() {
    local f
    for f in "$MODULES_DIR/$1"/*.conf; do
        printf '%s\n' "${f#"$MODULES_DIR/"}"
    done
}

# Return success if module $1 is in the remaining arguments.
is_excluded() {
    local module="$1" excluded
    shift
    for excluded in "$@"; do
        [[ "$module" == "$excluded" ]] && return 0
    done
    return 1
}
