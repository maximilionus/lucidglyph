#!/usr/bin/env bash
# Checks the format of the module files in src/modules/.
#
# Environment modules: one assignment per line, `KEY=value`, `KEY="value"` or
# `KEY='value'`. Empty lines and `#` comments are allowed. No `export`, no
# variable or command expansion. The script, the Nix modules, pam_env and
# systemd's environment.d all read these files, and only this subset means the
# same thing to all of them.
#
# Fontconfig modules: valid against the fontconfig DTD. The DTD path is taken
# from FONTCONFIG_DTD, default /usr/share/xml/fontconfig/fonts.dtd.
#
# Needs: xmllint (libxml2).
#
# Usage: tests/lint-modules.sh

# shellcheck source-path=SCRIPTDIR
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

dtd="${FONTCONFIG_DTD:-/usr/share/xml/fontconfig/fonts.dtd}"
assignment='^[A-Za-z_][A-Za-z0-9_]*=("[^"$`\\]*"|'"'"'[^'"'"']*'"'"'|[^"'"'"'$`\\[:space:]]*)$'

for module in $(modules environment); do
    ok=1
    lineno=0
    while IFS= read -r line || [[ -n "$line" ]]; do
        lineno=$((lineno + 1))
        [[ -z "$line" || "$line" == \#* ]] && continue
        if [[ ! "$line" =~ $assignment ]]; then
            fail "$module:$lineno: expected KEY=value, got: $line"
            ok=
        fi
    done < "$MODULES_DIR/$module"
    [[ -n "$ok" ]] && pass "$module"
done

if [[ ! -f "$dtd" ]]; then
    fail "fontconfig DTD not found: $dtd (set FONTCONFIG_DTD)"
else
    for module in $(modules fontconfig); do
        # --nowarning hides the warning about the unresolvable DOCTYPE URN;
        # the DTD given with --dtdvalid is still applied.
        if output="$(xmllint --noout --nonet --nowarning --dtdvalid "$dtd" "$MODULES_DIR/$module" 2>&1)"; then
            pass "$module"
        else
            fail "$module: $output"
        fi
    done
fi

finish
