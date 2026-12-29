#!/usr/bin/env bash
# Checks the environment variables an installation sets.
#
# FILE is read with sh in an empty environment, the way a shell reads its
# profile, and each variable from src/modules/environment/ must have the value
# that sh gives it when it reads the module file itself.
#
# Usage: tests/check-environment.sh FILE [EXCLUDED_MODULE...]
#
#   FILE             File that sets the variables, such as /etc/environment
#                    or ~/.profile. A directory is read the way systemd
#                    reads environment.d: every *.conf file inside it, in
#                    lexicographic order.
#   EXCLUDED_MODULE  Environment module that is not installed, as
#                    group/file.conf. Its variables must be unset.

# shellcheck source-path=SCRIPTDIR
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

file="${1:?usage: check-environment.sh FILE [EXCLUDED_MODULE...]}"
shift
# `.` looks up a name without a slash in PATH, not in the current directory.
[[ "$file" == /* ]] || file="$PWD/$file"

# Print variable $2 after sh reads file $1 in an empty environment, or
# nothing if it is unset. `set -a` exports every assignment, as pam_env and
# environment.d do for files without `export`. Commands use absolute paths,
# since the file may set PATH.
sh_bin="$(command -v sh)"
printenv_bin="$(command -v printenv)"
read_var() {
    # shellcheck disable=SC2016 # expanded by the inner sh
    env -i "$sh_bin" -c '
        set -a
        if [ -d "$1" ]; then
            for f in "$1"/*.conf; do
                [ -f "$f" ] && . "$f" >/dev/null 2>&1
            done
        else
            . "$1" >/dev/null 2>&1
        fi
        "$2" "$3"
    ' sh "$1" "$printenv_bin" "$2" || true
}

for module in $(modules environment); do
    keys="$(sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' "$MODULES_DIR/$module")"
    for key in $keys; do
        actual="$(read_var "$file" "$key")"
        if is_excluded "$module" "$@"; then
            expect_eq "$actual" "" "$key unset ($module excluded)"
        else
            expected="$(read_var "$MODULES_DIR/$module" "$key")"
            if [[ -z "$expected" ]]; then
                fail "$key: $module gives it no value"
            else
                expect_eq "$actual" "$expected" "$key"
            fi
        fi
    done
done

finish
