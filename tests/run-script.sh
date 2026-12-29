#!/usr/bin/env bash
# Installs lucidglyph with lucidglyph.sh, runs the checks on the result, then
# removes it and checks that nothing is left behind. Also installs once with a
# blacklisted module.
#
# This changes the machine it runs on. Run it only in a throwaway container
# or VM: it refuses to start unless LUCIDGLYPH_TEST_INSTALL=1 is set.
# tests/run-container.sh sets up a container and runs it.
#
# Usage: tests/run-script.sh system|user
#
#   system  System-wide install. Run as root.
#   user    Per-user install (--user). Run as a regular user. Uses ~/.profile
#           for the environment variables, or environment.d on systemd.

# shellcheck source-path=SCRIPTDIR
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mode="${1:-}"
if [[ "${LUCIDGLYPH_TEST_INSTALL:-}" != 1 ]]; then
    echo "Refusing to run: this installs lucidglyph on this machine." >&2
    echo "Set LUCIDGLYPH_TEST_INSTALL=1 to run it in a throwaway environment." >&2
    exit 1
fi

case "$mode" in
system)
    [[ "$(id -u)" -eq 0 ]] || { echo "system mode needs root" >&2; exit 1; }
    args=()
    env_file=/etc/environment
    watched=(/etc/environment /etc/fonts /usr/local)
    ;;
user)
    [[ "$(id -u)" -ne 0 ]] || { echo "user mode needs a regular user" >&2; exit 1; }
    args=(--user)
    env_file="$HOME/.profile"
    watched=("$HOME")
    # The script picks the profile file from SHELL.
    export SHELL=/bin/sh
    ;;
*)
    echo "usage: run-script.sh system|user" >&2
    exit 1
    ;;
esac

# The installer passes the environment variables through systemd's
# environment.d when systemd is PID 1 (v233 or later); check those files
# in that case. The check mirrors environment_d_available in lucidglyph.sh.
if [[ "$(ps --no-headers -o comm 1 2>/dev/null)" == "systemd" ]] && \
   [[ "$(systemctl --version 2>/dev/null | sed -nE 's/systemd ([0-9]+).*/\1/p')" -ge 233 ]]; then
    case "$mode" in
        system)
            env_file=/etc/environment.d
            watched+=(/etc/environment.d)
            ;;
        user)
            env_file="$HOME/.config/environment.d"
            ;;
    esac
fi

embolden=fontconfig/20-lucidglyph-embolden.conf
blacklist='fontconfig/*embolden*'

# Print every path under the watched paths with a checksum for files, so two
# snapshots differ if anything was added, removed or changed. Font caches are
# left out: fc-match may update them. A watched path may not exist before the
# install, e.g. /etc/environment.d: find fails on it, but that must not stop
# the snapshot under `set -euo pipefail`.
snapshot() {
    { find "${watched[@]}" -path '*/fontconfig/cache' -prune -o -path "$HOME/.cache" -prune -o -print 2>/dev/null || true; } \
        | sort \
        | while IFS= read -r path; do
            if [[ -f "$path" && ! -L "$path" ]]; then
                printf '%s %s\n' "$(cksum < "$path")" "$path"
            else
                printf '%s\n' "$path"
            fi
        done
}

lucidglyph() {
    DISABLE_HEADER=1 "$ROOT/lucidglyph.sh" "${args[@]}" "$@" < /dev/null > /dev/null
}

checks() {
    "$ROOT/tests/check-fontconfig.sh" "$@" || failures=$((failures + 1))
    "$ROOT/tests/check-environment.sh" "$env_file" || failures=$((failures + 1))
}

expect_removed() {
    local after
    after="$(snapshot)"
    if [[ "$after" == "$before" ]]; then
        pass "remove: nothing left behind"
    else
        fail "remove: files differ from before the install:"
        diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") >&2 || true
    fi
}

before="$(snapshot)"

echo "## $mode: install"
lucidglyph install
checks
echo "## $mode: remove"
lucidglyph remove
expect_removed

echo "## $mode: install with --blacklist '$blacklist'"
lucidglyph install --blacklist "$blacklist"
checks "$embolden"
echo "## $mode: remove"
lucidglyph remove
expect_removed

finish
