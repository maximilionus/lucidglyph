#!/usr/bin/env bash
# Checks the rendering settings fontconfig resolves with the lucidglyph
# Fontconfig modules installed. Uses the active fontconfig configuration: the
# system one, or the file in FONTCONFIG_FILE.
#
# Needs: fontconfig, DejaVu Sans and a Font Awesome font. The Droid Sans
# Fallback check runs only if that font is installed.
#
# Usage: tests/check-fontconfig.sh [EXCLUDED_MODULE...]
#
#   EXCLUDED_MODULE  Fontconfig module that is not installed, as group/file.conf.
#                    Its checks are skipped, or expect the opposite result
#                    where that can be told apart from the system defaults.

# shellcheck source-path=SCRIPTDIR
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

excluded=("$@")

# Print property $2 of the font fontconfig picks for pattern $1.
prop() { fc-match --format "%{$2}" "$1"; }

enabled() { ! is_excluded "fontconfig/$1" "${excluded[@]}"; }

small='DejaVu Sans:pixelsize=10'
large='DejaVu Sans:pixelsize=16'

expect_eq "$(prop "$small" family)" "DejaVu Sans" "DejaVu Sans is installed"

if enabled 11-lucidglyph-grayscale.conf; then
    # 5 is FC_RGBA_NONE: grayscale antialiasing.
    expect_eq "$(prop "$small" rgba)" 5 "grayscale antialiasing"
else
    skip "grayscale antialiasing (module excluded)"
fi

if enabled 11-lucidglyph-hinting-slight.conf; then
    # The module appends hintslight (1), so it is one of the values even when
    # the system already sets a hint style.
    hintstyle="$(prop "$small" hintstyle)"
    if [[ ",$hintstyle," == *,1,* ]]; then
        pass "slight hinting suggested"
    else
        fail "slight hinting suggested: hintstyle is '$hintstyle'"
    fi
else
    skip "slight hinting (module excluded)"
fi

if enabled 20-lucidglyph-embolden.conf; then
    expect_eq "$(prop "$small" embolden)" True "emboldening below 14px"
else
    expect_ne "$(prop "$small" embolden)" True "no emboldening below 14px (module excluded)"
fi
expect_ne "$(prop "$large" embolden)" True "no emboldening at 14px and above"

if enabled 70-lucidglyph-icon-fonts-auto.conf && enabled 70-lucidglyph-icon-fonts-manual.conf; then
    icon="$(fc-list --format '%{family[0]}\n' | grep -m1 'Awesome' || true)"
    if [[ -z "$icon" ]]; then
        fail "icon fonts: no Font Awesome font installed"
    else
        expect_eq "$(prop "$icon:pixelsize=10" family)" "$icon" "$icon is matched"
        expect_eq "$(prop "$icon:pixelsize=10" hinting)" False "$icon: no hinting"
        expect_ne "$(prop "$icon:pixelsize=10" embolden)" True "$icon: no emboldening"
    fi
else
    skip "icon fonts (module excluded)"
fi

if enabled 70-lucidglyph-droid-sans.conf; then
    # Find the font files in the directories fontconfig scans. Rejected fonts
    # are hidden from fc-list, and may be missing from the font caches too.
    droid="$(
        fc-cache -v 2>/dev/null \
            | sed -n 's|^[[:space:]]*\(/[^:]*\).*|\1|p' \
            | while IFS= read -r dir; do
                [[ -d "$dir" ]] && find "$dir" -name 'DroidSansFallback*' 2>/dev/null
            done || true
    )"
    if [[ -z "$droid" ]]; then
        skip "Droid Sans Fallback rejected (font not installed)"
    else
        expect_eq "$(fc-list 'Droid Sans Fallback' family)" "" "Droid Sans Fallback rejected"
    fi
else
    skip "Droid Sans Fallback (module excluded)"
fi

finish
