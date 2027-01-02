#!/usr/bin/env bash

# Main script to install and control lucidglyph.
# Copyright (C) 2023-2026  Max Gashutin <maximilionuss@gmail.com>
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

set -eo pipefail
shopt -s nullglob


NAME="lucidglyph"
VERSION="0.18.0"
IS_RELEASE=

# Display the header with project name and version on start
DISABLE_HEADER="${DISABLE_HEADER:-}"

# Filesystem configuration
SRC_DIR="src"
MODULES_DIR="$SRC_DIR/modules"

DEST_CONF="${DESTDIR:-}${DEST_CONF:-/etc}"
DEST_USR="${DESTDIR:-}${DEST_USR:-/usr/local}"
DEST_USR_OLD_BEFORE_0_13_0="${DESTDIR:-}/usr"  # TODO: Remove in 1.0.0

DEST_CONF_USR="${DESTDIR:-$HOME}${DEST_CONF_USR:-/.config}"
DEST_USR_USR="${DESTDIR:-$HOME}${DEST_USR_USR:-/.local}"

# Metadata group
#     Installation information and uninstaller script.
#
#     Disable this group when used in package manager.
DISABLE_METADATA=${DISABLE_METADATA:-}

DEST_LIB_DIR="$DEST_USR/lib/lucidglyph"
DEST_SHARED_DIR="$DEST_USR/share/lucidglyph"
DEST_SHARED_DIR_OLD_BEFORE_0_8_0="$DEST_USR_OLD_BEFORE_0_13_0/share/freetype-envision"  # TODO: Remove in 1.0.0
DEST_SHARED_DIR_OLD_BEFORE_0_13_0="$DEST_USR_OLD_BEFORE_0_13_0/share/lucidglyph"  # TODO: Remove in 1.0.0
DEST_SHARED_DIR_USR="$DEST_USR_USR/share/lucidglyph"
M_INFO_FILE="info" # TODO: Remove in 1.0.0
M_VERSION_FILE="version"
M_MODULES_BLACKLIST_FILE="modules_blacklist"
M_ENV_METHOD_FILE="env_method"
M_DARKENING_FILE="darkening_params"
M_DEST_UNINSTALL_FILE="uninstaller.sh"

# Environment group
#     Variables that need to be exported to the system environment.
DISABLE_ENVIRONMENT=${DISABLE_ENVIRONMENT:-} # TODO: Remove in 1.0.0

ENVIRONMENT_DIR="$MODULES_DIR/environment"
DEST_ENVIRONMENT="$DEST_CONF/environment"
DEST_ENVIRONMENT_SYSTEMD_DIR="$DEST_CONF/environment.d"
DEST_ENVIRONMENT_SYSTEMD_DIR_USR="$DEST_CONF_USR/environment.d"
DEST_ENVIRONMENT_PROFILED_DIR="$DEST_CONF/profile.d"

# Fontconfig group
DISABLE_FONTCONFIG=${DISABLE_FONTCONFIG:-} # TODO: Remove in 1.0.0

FONTCONFIG_DIR="$MODULES_DIR/fontconfig"
DEST_FONTCONFIG_DIR="$DEST_CONF/fonts/conf.d"
DEST_FONTCONFIG_DIR_USR="$DEST_CONF_USR/fontconfig/conf.d"

# Extra group
#     Optional modules that integrate the project with external ecosystems.
#
#     Enable them with the `--extra` option.
DEST_EXTRA_DIR="${DESTDIR:-}${DEST_EXTRA_DIR:-/var/lib/lucidglyph}"
DEST_EXTRA_FLATPAK_DIR="$DEST_EXTRA_DIR/flatpak"

# Colors
C_RESET="\e[0m"
C_BOLD="\e[1m"
C_RED="\e[0;31m"
C_GREEN="\e[0;32m"
C_YELLOW="\e[0;33m"
C_BLUE="\e[0;34m"
C_WHITE="\e[0;37m"
C_GRAY="\e[0;90m"

# Convert the color variables to real escape sequences so they can be used both
# as printf format strings (as above) and as plain strings (by the interactive
# setup, which draws frames with printf '%s').
for _c in C_RESET C_BOLD C_RED C_GREEN C_YELLOW C_BLUE C_WHITE C_GRAY; do
    printf -v "$_c" '%b' "${!_c}"
done
unset _c

# Marker for tracking the appended content
MARKER_START="### START OF $(echo "${NAME^^}") $VERSION CONTENT ###"
MARKER_WARNING="# !! DO NOT PUT ANY USER CONFIGURATIONS INSIDE THIS BLOCK !!"
MARKER_END="### END OF $(echo "${NAME^^}") $VERSION CONTENT ###"

# Global variables
declare G_IS_PER_USER=""
declare G_INTERACTIVE=""                # Launch the interactive setup. Populated through `--interactive` option.
declare G_ENV_METHOD=""                 # Environment variables install method. Populated through `--env-method` option.
declare G_DARKENING=""                  # FreeType stem darkening parameters. Populated through `--darkening` option.
declare -a G_MODULES_BLACKLIST=()       # Hardcoded system module blacklist
declare -a G_MODULES_BLACKLIST_USER=()  # User blacklist. Populated through `--blacklist` option.
declare -a G_MODULES_EXTRA=()           # Extra modules to install. Populated through `--extra` option.

# Set by the interactive setup once the module selection has been finalized
# through the TUI, so that mod_blacklist_init() does not reseed it from the
# installed metadata.
declare G_TUI_BLACKLIST_FINAL=""

# Global variables parsed from local metadata
declare G_M_VERSION
declare -a G_M_MODULES_BLACKLIST
declare G_M_ENV_METHOD
declare G_M_DARKENING


# Check if version $1 > $2
ver_gt() {
    [[ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n1)" != "$1" ]]
}

# Check if version $1 >= $2
ver_ge() {
    [[ "$1" == "$2" ]] && return 0
    ver_gt "$1" "$2"
}

ask_confirmation() {
    message="$1"
    read -p "$message (Y/n): "
    printf "\n"
    [[ ! $REPLY =~ ^[Nn]$ ]]
}

show_header () {
    printf "${C_BOLD}$NAME, version $VERSION${C_RESET}\n"

    if [[ -z "$IS_RELEASE" ]]; then
        printf "${C_YELLOW}Warning:${C_RESET} You are using a development build.\n"
        printf "%36s\n" "Expect things to get nasty."
    fi
}

check_root () {
    if [[ "$(id -u)" -ne 0 && -z "$G_IS_PER_USER" ]]; then
        printf "${C_RED}Error:${C_RESET} This action requires the root privileges\n" >&2
        exit 1
    elif [[ "$(id -u)" -eq 0 && -n "$G_IS_PER_USER" ]]; then
        cat <<EOF
You are attempting to perform a per-user operation as the root user. This is
likely an error, as the utility will then operate with the root user instead of
the regular user. Please confirm that this is intentional.

EOF

        if ! ask_confirmation "Do you wish to continue?"; then
            exit 1
        fi
    fi
}

mod_blacklist_init() {
    # The interactive setup finalizes the blacklist itself; do not reseed
    # it from the metadata in that case.
    [[ -n "$G_TUI_BLACKLIST_FINAL" ]] && return 0

    if (( ${#G_MODULES_BLACKLIST_USER[@]} == 0 )) \
        && (( "${#G_M_MODULES_BLACKLIST[@]}" > 0 ))
    then
        G_MODULES_BLACKLIST_USER=("${G_M_MODULES_BLACKLIST[@]}")
    fi
}

env_method_init() {
    if [[ -z "$G_ENV_METHOD" ]] && [[ -n "$G_M_ENV_METHOD" ]]; then
        G_ENV_METHOD="$G_M_ENV_METHOD"
    fi
}

darkening_init() {
    if [[ -z "$G_DARKENING" ]] && [[ -n "$G_M_DARKENING" ]]; then
        G_DARKENING="$G_M_DARKENING"
    fi
}

mod_blacklist_checkup() {
    if (( ${#G_MODULES_BLACKLIST[@]} != 0 )); then
        printf "${C_GRAY}Built-in modules blacklist:\n"
        printf -- '- %s\n' "${G_MODULES_BLACKLIST[@]}"
        printf "$C_RESET"
    fi

    (( ${#G_MODULES_BLACKLIST_USER[@]} == 0 )) && return 0

    printf "${C_GRAY}User modules blacklist:\n"

    local is_wrong
    for i in "${G_MODULES_BLACKLIST_USER[@]}"; do
        printf -- '- %s' "$i"

        if ! compgen -G "$MODULES_DIR/$i" > /dev/null; then
            printf " ${C_YELLOW}(Warning: module does not exist!)${C_WHITE}"
            is_wrong=1
        fi

        printf "\n"
    done
    printf "$C_RESET"

    if [[ -n "$is_wrong" ]]; then
        ask_confirmation "One or more blacklist entries doesn't seem to be correct. Continue?"
    fi
}

# Check if the module is blacklisted by system or user.
#
# ARGUMENTS:
# 1 - Relative path to the module file (with or without $MODULES_DIR).
is_mod_blacklisted() {
    local module="${1#$MODULES_DIR/}"
    local blacklist=("${G_MODULES_BLACKLIST[@]}" "${G_MODULES_BLACKLIST_USER[@]}")

    for i in "${blacklist[@]}"; do
        # Unquoted $i to glob the possible patterns
        if  [[ "$module" == $i ]]; then
            return 0
        fi
    done

    return 1
}

# Get configuration path the for current user's shell.
# Prefers *profile over *rc.
#
# USAGE
#     shell_conf="$(get_shell_conf)"
get_shell_conf() {
    local shell="$(basename $SHELL 2>/dev/null)"
    case "$shell" in
        bash)
            echo "${DESTDIR:-$HOME}/.bash_profile"
            ;;
        zsh)
            echo "${DESTDIR:-$HOME}/.zprofile"
            ;;
        # fish)  # TODO: Implement fish handling
        #     echo "${DESTDIR:-$HOME}/.config/fish/config.fish"
        #     ;;
        sh)
            echo "${DESTDIR:-$HOME}/.profile"
            ;;
        *)
            echo ""
            ;;
    esac
}

# Redirect the installation destination paths to the per-user locations.
apply_user_mode_paths() {
    local shell_config
    shell_config="$(get_shell_conf)"
    if [[ -z "$shell_config" ]]; then
        printf "${C_RED}Error:${C_RESET} Per-user mode is supported only under bash, zsh and other sh (POSIX) shells.\n"
        exit 1
    fi

    DEST_ENVIRONMENT="$shell_config"
    DEST_ENVIRONMENT_SYSTEMD_DIR="$DEST_ENVIRONMENT_SYSTEMD_DIR_USR"
    DEST_FONTCONFIG_DIR="$DEST_FONTCONFIG_DIR_USR"
    DEST_SHARED_DIR="$DEST_SHARED_DIR_USR"
    DEST_LIB_DIR="$DEST_SHARED_DIR_USR" # I hate this. But it works. For now.
}

# Parse and load the old installation information.
# Deprecated in 0.13.0, TODO: Remove in 1.0.0
load_info_file () {
    # Empty the array that could be already loaded
    declare -A info_aarr

    local info_file_path="$DEST_SHARED_DIR/$M_INFO_FILE"

    [[ -n $DISABLE_METADATA ]] && return 0

    if [[ ! -f "$info_file_path" ]]; then
        # Backwards compatibility
        # TODO: Remove in 1.0.0
        if [[ -f "$DEST_SHARED_DIR_OLD_BEFORE_0_13_0/$M_INFO_FILE" ]]; then
            # Load the <0.13.0 info file
            info_file_path="$DEST_SHARED_DIR_OLD_BEFORE_0_13_0/$M_INFO_FILE"
        elif [[ -f "$DEST_SHARED_DIR_OLD_BEFORE_0_8_0/$M_INFO_FILE" ]]; then
            # Load the 0.7.0 state (info) file
            info_file_path="$DEST_SHARED_DIR_OLD_BEFORE_0_8_0/$M_INFO_FILE"
        elif compgen -G "$DEST_FONTCONFIG_DIR/*freetype-envision*" > /dev/null \
            || compgen -G "$DEST_FONTCONFIG_DIR/*$NAME*" > /dev/null; then
        cat <<EOF
Project is already installed on the system, presumably with package manager or
an installation script of the version below '0.7.0', that does not support the
automatic removal. You have to uninstall it using the original installation
method first.
EOF
            exit 1
        fi
    fi

    [[ ! -f "$info_file_path" ]] && return 0

    # bash >= 4.0 required for associative arrays support.
    if ((BASH_VERSINFO[0] < 4)); then
        printf '${C_RED}Error:${C_RESET} Bash 4.0 or later is required for parsing the legacy metadata formats (found %s).\n' "$BASH_VERSION" >&2
        exit 1
    fi

    # Parse the local file
    while read -r line; do
        # Parse all key="value"
        regex='^([a-zA-Z_][a-zA-Z0-9_]*)="([^"]*)"$'

        if [[ "$line" =~ $regex ]]; then
            local key="${BASH_REMATCH[1]}"
            local value="${BASH_REMATCH[2]}"
            info_aarr["$key"]="$value"
        else
            printf "${C_YELLOW}Warning: Skipping the invalid metadata entry:${C_RESET} \"$line\".\n"
        fi
    done < "$info_file_path"

    # Compatibility layer, load the values to new format
    G_M_VERSION="${info_aarr[version]}"
}

# Process the local metadata files, loading the values.
load_metadata () {
    [[ -n $DISABLE_METADATA ]] && return 0

    # Load the legacy metadata format (before 0.13.0)
    if [[ ! -f "$DEST_SHARED_DIR/$M_VERSION_FILE" ]]; then
        load_info_file
        return 0
    fi

    if [[ ! -d "$DEST_SHARED_DIR" ]]; then return 0; fi

    # Load
    if [[ -f "$DEST_SHARED_DIR/$M_VERSION_FILE" ]]; then
        G_M_VERSION="$(cat $DEST_SHARED_DIR/$M_VERSION_FILE)"
    fi

    if [[ -f "$DEST_SHARED_DIR/$M_MODULES_BLACKLIST_FILE" ]]; then
        # Trim the empty lines with grep so the array can then be counted correctly.
        mapfile -t G_M_MODULES_BLACKLIST < <(grep -v '^$' "$DEST_SHARED_DIR/$M_MODULES_BLACKLIST_FILE")
    fi

    if [[ -f "$DEST_SHARED_DIR/$M_ENV_METHOD_FILE" ]]; then
        G_M_ENV_METHOD="$(cat "$DEST_SHARED_DIR/$M_ENV_METHOD_FILE")"
    fi

    if [[ -f "$DEST_SHARED_DIR/$M_DARKENING_FILE" ]]; then
        G_M_DARKENING="$(cat "$DEST_SHARED_DIR/$M_DARKENING_FILE")"
    fi
}

# Append the redirected content to metadata files.
# Only works if DISABLE_METADATA is unset.
append_metadata () {
    local mode="$1"

    [[ -n $DISABLE_METADATA ]] && return 0

    local path=""
    case "$mode" in
        version) path="$DEST_SHARED_DIR/$M_VERSION_FILE" ;;
        modules_blacklist) path="$DEST_SHARED_DIR/$M_MODULES_BLACKLIST_FILE" ;;
        env_method) path="$DEST_SHARED_DIR/$M_ENV_METHOD_FILE" ;;
        darkening_params) path="$DEST_SHARED_DIR/$M_DARKENING_FILE" ;;
        uninstall) path="$DEST_LIB_DIR/$M_DEST_UNINSTALL_FILE" ;;
        *) printf "${C_YELLOW}Warning: append_metadata wrong argument.${C_RESET}" ;;
    esac

    cat >> "$path"
}

install_metadata () {
    printf -- "- %-40s" "Storing the installation metadata "

    if [[ -n "$DISABLE_METADATA" ]]; then
        printf "${C_YELLOW}Disabled${C_RESET}\n"
        return 0
    fi

    mkdir -p "$DEST_SHARED_DIR"
    touch "$DEST_SHARED_DIR/$M_VERSION_FILE"
    touch "$DEST_SHARED_DIR/$M_MODULES_BLACKLIST_FILE"
    touch "$DEST_SHARED_DIR/$M_ENV_METHOD_FILE"
    touch "$DEST_SHARED_DIR/$M_DARKENING_FILE"

    mkdir -p "$DEST_LIB_DIR"
    touch "$DEST_LIB_DIR/$M_DEST_UNINSTALL_FILE"
    chmod +x "$DEST_LIB_DIR/$M_DEST_UNINSTALL_FILE"
    printf "${C_GREEN}Done${C_RESET}\n"

    append_metadata version <<< "$VERSION"
    printf '%s\n' "${G_MODULES_BLACKLIST_USER[@]}" | append_metadata modules_blacklist

    if [[ -n "$G_DARKENING" ]]; then
        append_metadata darkening_params <<< "$G_DARKENING"
    fi

    append_metadata uninstall <<EOF
#!/usr/bin/env bash
set -e
printf "Using uninstaller for version ${C_BOLD}$VERSION${C_RESET}\n"
EOF
}

finalize_metadata () {
    append_metadata uninstall <<EOF
printf -- "- %-40s" "Removing the installation metadata "
rm -rf "$DEST_SHARED_DIR"
rm -rf "$DEST_LIB_DIR"
EOF
    # Get parent since shared dir already removed
    [[ -n "$G_IS_PER_USER" ]] && append_metadata uninstall <<EOF
rmdir --ignore-fail-on-non-empty -p "$(dirname $DEST_SHARED_DIR)"
EOF
    append_metadata uninstall <<EOF
printf "${C_GREEN}Done${C_RESET}\n"
EOF
}

environment_d_available() {
    local pid1_version

    [[ "$(ps --no-headers -o comm 1 2>/dev/null)" == "systemd" ]] || return 1
    pid1_version="$(systemctl --version 2>/dev/null | sed -nE 's/systemd ([0-9]+).*/\1/p')"
    [[ -n "$pid1_version" ]] && [[ "$pid1_version" -ge 233 ]]
}

install_environment_classic () {
    append_metadata uninstall <<EOF
printf -- "- %-40s" "Cleaning the environment entries "
sed -i "/$MARKER_START/,/$MARKER_END/d" "$DEST_ENVIRONMENT"
EOF
    [[ -n "$G_IS_PER_USER" ]] && append_metadata uninstall <<EOF
[[ ! -s $DEST_ENVIRONMENT ]] && rm -f "$DEST_ENVIRONMENT"
EOF
    append_metadata uninstall <<EOF
printf "${C_GREEN}Done${C_RESET}\n"
EOF

    if [[ -z "$G_IS_PER_USER" && ! -d "$DEST_CONF" ]]; then mkdir -p "$DEST_CONF"; fi

    {
        printf "$MARKER_START\n"
        printf "$MARKER_WARNING\n"

        prefix=""
        if [[ -n "$G_IS_PER_USER" ]]; then
            case "$SHELL" in
                # *fish)  prefix="set --export " ;;  # TODO
                *)      prefix="export " ;;
            esac
        fi

        for f in $ENVIRONMENT_DIR/*.conf; do
            if is_mod_blacklisted "$f"; then continue; fi

            printf "$prefix"
            cat "$f"
        done

        printf "$MARKER_END\n"
    } >> "$DEST_ENVIRONMENT"
}

install_environment_profile_d () {
    mkdir -p "$DEST_ENVIRONMENT_PROFILED_DIR"

    append_metadata uninstall <<EOF
printf -- "- %-40s" "Cleaning the environment entries "
rm -f "$DEST_ENVIRONMENT_PROFILED_DIR/$NAME.sh"
printf "${C_GREEN}Done${C_RESET}\n"
EOF

    {
        printf '# Environment variables installed by %s %s. Managed by the installer; do not edit.\n' "$NAME" "$VERSION"

        prefix="export "
        for f in $ENVIRONMENT_DIR/*.conf; do
            if is_mod_blacklisted "$f"; then continue; fi

            printf "$prefix"
            cat "$f"
        done
    } > "$DEST_ENVIRONMENT_PROFILED_DIR/$NAME.sh"
    chmod 644 "$DEST_ENVIRONMENT_PROFILED_DIR/$NAME.sh"
}

# NOTE
# Setting environment variables through systemd is not reliable since it depends
# on the environment to actually source these values, therefore leaving all the
# Desktop Manager-less sessions on their own.
#
# Reference: https://github.com/systemd/systemd/issues/7641
install_environment_systemd () {
    mkdir -p "$DEST_ENVIRONMENT_SYSTEMD_DIR"

    append_metadata uninstall <<EOF
printf -- "- %-40s" "Cleaning the environment entries "
EOF

    for f in $ENVIRONMENT_DIR/*.conf; do
        if is_mod_blacklisted "$f"; then continue; fi

        install -m 644 "$f" "$DEST_ENVIRONMENT_SYSTEMD_DIR/$(basename "$f")"
        append_metadata uninstall <<EOF
rm -f "$DEST_ENVIRONMENT_SYSTEMD_DIR/$(basename "$f")"
EOF
    done

    append_metadata uninstall <<EOF
rmdir --ignore-fail-on-non-empty "$DEST_ENVIRONMENT_SYSTEMD_DIR"
EOF

    append_metadata uninstall <<EOF
printf "${C_GREEN}Done${C_RESET}\n"
EOF
}

verify_environment_systemd () {
    printf -- "- %-40s" "Verifying the environment entries "

    local generators=(/usr/lib/systemd/*environment-generators/*environment-d*
                      /lib/systemd/*environment-generators/*environment-d*)
    if [[ ${#generators[@]} -eq 0 ]]; then
        printf "${C_YELLOW}No environment.d generator found; cannot verify.${C_RESET}\n"
        return 0
    fi

    local genfile
    genfile="$(mktemp)"

    env -i HOME="${HOME:-/root}" "${generators[0]}" > "$genfile" 2>/dev/null || true

    local -a unverified=()
    local f key expected actual
    for f in $ENVIRONMENT_DIR/*.conf; do
        if is_mod_blacklisted "$f"; then continue; fi

        while IFS= read -r key; do
            expected="$( ( set +e; set -a; . "$f" >/dev/null 2>&1; printf '%s' "${!key-}" ) )"
            actual="$( ( set +e; set -a; . "$genfile" >/dev/null 2>&1; printf '%s' "${!key-}" ) )"
            [[ "$actual" == "$expected" ]] || unverified+=("$key")
        done < <(sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' "$f")
    done

    rm -f "$genfile"

    if [[ ${#unverified[@]} -gt 0 ]]; then
        printf "${C_YELLOW}Warning:${C_RESET} the environment does not source: %s\n" "${unverified[*]}"
        printf "%36s\n" "https://github.com/systemd/systemd/issues/7641"
    else
        printf "${C_GREEN}Done${C_RESET}\n"
    fi
}

install_environment () {
    # TODO: Remove in 1.0.0
    if [[ -n "$DISABLE_ENVIRONMENT" ]]; then
        printf -- "- %-40s" "Appending the environment entries "
        printf "${C_YELLOW}Disabled${C_RESET}\n"
        return 0
    fi

    local method="$G_ENV_METHOD"
    if [[ -z "$method" ]]; then
        if environment_d_available; then
            method=systemd
        else
            method=classic
        fi
    fi

    printf -- "- %-40s" "Appending the environment entries (through $method) "

    case "$method" in
        classic)   install_environment_classic ;;
        profile.d) install_environment_profile_d ;;
        systemd)   install_environment_systemd ;;
    esac

    printf '%s\n' "$method" | append_metadata env_method

    printf "${C_GREEN}Done${C_RESET}\n"

    if [[ "$method" == "systemd" ]]; then
        verify_environment_systemd
    fi
}

install_fontconfig () {
    printf -- "- %-40s" "Installing the fontconfig rules "

    # TODO: Remove in 1.0.0
    if [[ -n "$DISABLE_FONTCONFIG" ]]; then
        printf "${C_YELLOW}Disabled${C_RESET}\n"
        return 0
    fi

    mkdir -p "$DEST_FONTCONFIG_DIR"

    append_metadata uninstall <<EOF
printf -- "- %-40s" "Removing the fontconfig rules "
EOF

    for f in $FONTCONFIG_DIR/*.conf; do
        if is_mod_blacklisted "$f"; then continue; fi

        install -m 644 "$f" "$DEST_FONTCONFIG_DIR/$(basename $f)"
        append_metadata uninstall <<EOF
rm -f "$DEST_FONTCONFIG_DIR/$(basename $f)"
EOF
    done

    [[ -n "$G_IS_PER_USER" ]] && append_metadata uninstall <<EOF
rmdir --ignore-fail-on-non-empty -p "$DEST_FONTCONFIG_DIR"
EOF

    append_metadata uninstall <<EOF
printf "${C_GREEN}Done${C_RESET}\n"
EOF
    printf "${C_GREEN}Done${C_RESET}\n"
}

install_extra () {
    local extra_files=""

    if ((${#G_MODULES_EXTRA[@]} == 0)); then return 0; fi

    printf -- "- %-40s\n" "Installing the extra modules:"

    for mod in "${G_MODULES_EXTRA[@]}"; do
        case "$mod" in
            flatpak)
                if install_extra_flatpak; then
                    if [[ -z "$G_IS_PER_USER" ]]; then
                        extra_files=1
                    fi
                fi
                ;;
            *)
                printf "${C_YELLOW}Warning:${C_RESET} Skipping the non-existent extra module \"$mod\".\n"
                ;;
        esac
    done

    if [[ -n "$extra_files" ]]; then
        append_metadata uninstall <<EOF
printf -- "- %-40s" "Removing the extra modules directory "
rm -rf "$DEST_EXTRA_DIR"
printf "${C_GREEN}Done${C_RESET}\n"
EOF
    fi
}

install_extra_flatpak () {
    if ! command -v flatpak >/dev/null 2>&1; then
        printf "${C_YELLOW}Warning:${C_RESET} Extra module \"flatpak\" requires Flatpak to be installed. Skipping.\n"
        return 1
    fi

    printf -- "- %-40s" "Installing the extra module \"flatpak\" "

    if [[ -n "$G_IS_PER_USER" ]]; then
        flatpak override --user --filesystem=xdg-config/fontconfig:ro

        append_metadata uninstall <<EOF
printf -- "- %-40s" "Removing the extra module \"flatpak\" overrides "
if command -v flatpak >/dev/null 2>&1; then
    flatpak override --user --nofilesystem=xdg-config/fontconfig
fi
printf "${C_GREEN}Done${C_RESET}\n"
EOF

        printf "${C_GREEN}Done${C_RESET}\n"
        return 0
    fi

    mkdir -p "$DEST_EXTRA_FLATPAK_DIR/fontconfig"

    for f in $FONTCONFIG_DIR/*.conf; do
        if is_mod_blacklisted "$f"; then continue; fi

        install -m 644 "$f" "$DEST_EXTRA_FLATPAK_DIR/fontconfig/$(basename "$f")"
    done

    {
        printf '<?xml version="1.0"?>\n'
        printf '<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">\n'
        printf '\n'
        printf '<fontconfig>\n'
        printf '  <description>Load the lucidglyph configuration in flatpak sandbox</description>\n'
        printf '\n'
        printf '  <!-- Preload the original sandbox configuration -->\n'
        printf '  <include>/etc/fonts/fonts.conf</include>\n'
        printf '\n'
        for f in "$DEST_EXTRA_FLATPAK_DIR/fontconfig"/*.conf; do
            printf '  <include>%s</include>\n' "$f"
        done
        printf '</fontconfig>\n'
    } > "$DEST_EXTRA_FLATPAK_DIR/lucidglyph-flatpak.conf"

    flatpak override --system \
        --filesystem="$DEST_EXTRA_FLATPAK_DIR:ro" \
        --env=FONTCONFIG_FILE="$DEST_EXTRA_FLATPAK_DIR/lucidglyph-flatpak.conf"

    append_metadata uninstall <<EOF
printf -- "- %-40s" "Removing the extra module \"flatpak\" overrides "
sed -i -e '\\|$DEST_EXTRA_FLATPAK_DIR:ro;|s|$DEST_EXTRA_FLATPAK_DIR:ro;||g' -e '\\|^FONTCONFIG_FILE=$DEST_EXTRA_FLATPAK_DIR/lucidglyph-flatpak.conf\$|d' /var/lib/flatpak/overrides/global
printf "${C_GREEN}Done${C_RESET}\n"
EOF

    printf "${C_GREEN}Done${C_RESET}\n"
    return 0
}

# Call the locally stored uninstaller from target machine
call_uninstaller () {
    local lib_dir="$DEST_LIB_DIR"

    if [[ -z "$G_IS_PER_USER" ]]; then
        # TODO: Remove in 1.0.0
        if [[ "$G_M_VERSION" == "0.7.0" ]]; then
            # Backward compatibility with version 0.7.0
            #
            # Before the project rename
            lib_dir="$DEST_SHARED_DIR_OLD_BEFORE_0_8_0"
        elif ver_gt "0.13.0" $G_M_VERSION; then
            # Backward compatibility with versions below 0.13.0
            #
            # Uses old path to system shared dir
            lib_dir="$DEST_SHARED_DIR_OLD_BEFORE_0_13_0"
        fi
    fi

    if [[ ! -f "$lib_dir/$M_DEST_UNINSTALL_FILE" ]]; then
        printf "${C_RED}Error:${C_RESET} Uninstaller script not found, installation corrupted\n" >&2
        exit 1
    fi

    # Mitigate the symlink corruption issue that exists in 0.10.0-0.11.1
    # per-user mode.
    #
    # https://github.com/maximilionus/lucidglyph/issues/19
    #
    # TODO: Remove in 1.0.0
    if [[ -n "$G_IS_PER_USER" ]] && ver_gt "0.12.0" "$G_M_VERSION"
    then
        sed -i 's/rm -d/rmdir/g' "$lib_dir/$M_DEST_UNINSTALL_FILE"
    fi

    "$lib_dir/$M_DEST_UNINSTALL_FILE"
}

cmd_help () {
    cat <<EOF
usage: $0 [OPTIONS] [COMMAND]

Improvements for the Linux font rendering stack.

For additional information, refer to the project documentation in README.

Note: Entries marked with "Stored" are preserved between project updates
unless overwritten by the OPTIONS.

COMMANDS:
  install    Install, reinstall, or upgrade the project
  remove     Remove the installed project
  info       Detect and display existing installation information
  help       Show this help message

OPTIONS:
  -s, --system (default)   Operate in system-wide mode.
                           Commands: install, remove.

  -u, --user               Operate in per-user mode (experimental feature).
                           Commands: install, remove.

  -i, --interactive        Launch the interactive setup that asks about
                           the installation options step by step. The other
                           OPTIONS serve as its initial values.
                           Commands: install.

  -b, --blacklist '<patterns>'
                           Comma-separated module names or patterns to
                           blacklist. Single-quote the argument to prevent
                           shell expansion of wildcard characters.
                           Commands: install.
                           Stored.

      --env-method <method>
                           Environment variables install method: classic
                           (/etc/environment, or the shell profile in user
                           mode), profile.d (/etc/profile.d; system mode
                           only) or systemd (environment.d). Defaults to
                           systemd when systemd is running as PID 1, and
                           to classic otherwise.
                           Commands: install.
                           Stored.

  -e, --extra '<modules>'
                           Comma-separated list of extra modules to install.
                           Extra modules integrate the project with external
                           ecosystems and are opt-in. Currently available:
                           flatpak.
                           Commands: install.

      --darkening '<values>'
                           FreeType stem darkening parameters as eight comma-
                           separated values: x1,y1,x2,y2,x3,y3,x4,y4. The X
                           values must be non-decreasing; the Y values must
                           not exceed 500.
                           Commands: install.
                           Stored.

ENVIRONMENT VARIABLES:
  DISABLE_METADATA  Disable storing installation metadata used by subsequent
                    operations such as upgrades and uninstalls.
                    Default: unset (disabled).

  DISABLE_HEADER    Do not display the script header on execution.
                    Default: unset (disabled).

  DESTDIR           Prepend this path to installation destinations.
                    Default: unset.

  DEST_CONF         Override the system-wide configuration directory.
                    Default: /etc

  DEST_CONF_USR     Override the per-user configuration directory.
                    Default: ~/.config

  DEST_USR          Override the system-wide shared data directory.
                    Default: /usr/local

  DEST_USR_USR      Override the per-user shared data directory.
                    Default: ~/.local/share
EOF
}

# Rewrite the darkening-parameters value in the FreeType properties module
# file. Does nothing if the file already contains the given value.
write_darkening_params() {
    local f="$ENVIRONMENT_DIR/lucidglyph-freetype-properties.conf"
    local new="$1"
    local cur

    if [[ ! -f "$f" ]]; then
        printf "${C_YELLOW}Warning:${C_RESET} %s not found; the stem darkening parameters were not saved.\n" "$f"
        return 0
    fi

    cur="$(sed -nE 's/.*darkening-parameters=([0-9][0-9,]*).*/\1/p' "$f" | head -n1)"
    if [[ "$cur" == "$new" ]]; then
        return 0
    fi

    if [[ ! -w "$f" ]]; then
        printf "${C_YELLOW}Warning:${C_RESET} %s is not writable; the stem darkening parameters were not saved.\n" "$f"
        return 0
    fi

    if sed -i -E "s/(darkening-parameters=)[0-9][0-9,]*/\1${new}/" "$f"; then
        printf "${C_GREEN}Saved${C_RESET} the stem darkening parameters to %s\n" "$f"
    else
        printf "${C_YELLOW}Warning:${C_RESET} Failed to update %s.\n" "$f"
    fi
}

cmd_install () {
    check_root
    load_metadata
    mod_blacklist_init
    env_method_init
    darkening_init
    mod_blacklist_checkup

    local needs_reinstall
    local confirm_msg
    if [[ "$G_M_VERSION" == "$VERSION" ]]; then
        printf "${C_GREEN}Current version is already installed.${C_RESET}\n"

        needs_reinstall=1
        confirm_msg="Do you wish to reinstall it?"
    elif [[ -n "$G_M_VERSION" ]]; then
        printf "${C_GREEN}Detected $NAME version $G_M_VERSION on the target system.${C_RESET}\n"

        needs_reinstall=1
        confirm_msg="Do you wish to upgrade to version $VERSION?"
    fi

    if [[ -n "$needs_reinstall" ]]; then
        if ! ask_confirmation "$confirm_msg"; then exit 1; fi

        call_uninstaller
    fi

    printf "Setting up\n"

    if [[ -n "$G_DARKENING" ]]; then
        write_darkening_params "$G_DARKENING"
    fi

    install_metadata
    install_environment
    install_fontconfig
    install_extra
    finalize_metadata

    printf "\n${C_BOLD}${C_GREEN}Success!${C_RESET} ${C_BOLD}Reboot to apply the changes.${C_RESET}\n"
    cat <<EOF

See the "Notes" section in the README file for a more thorough explanation of
project modules and potential issues that may arise.
EOF
}

cmd_remove () {
    if [[ -n "$DISABLE_METADATA" ]]; then
        printf "${C_RED}Error:${C_RESET} Feature is not available with disabled metadata" >&2
        exit 1
    fi

    load_metadata

    if [[ -z "$G_M_VERSION" ]]; then
        printf "${C_RED}Error:${C_RESET} Project is not installed.\n" >&2
        exit 1
    fi

    check_root
    printf "Removing\n"
    call_uninstaller

    printf "${C_GREEN}Success!${C_RESET} Reboot to apply the changes.\n"
}

cmd_info () {
    if [[ -n "$DISABLE_METADATA" ]]; then
        printf "${C_RED}Error:${C_RESET} Feature is not available with disabled metadata" >&2
        exit 1
    fi

    load_metadata

    printf "\n"

    if [[ -z "$G_M_VERSION" ]]; then
        printf "Project is not installed.\n"
        exit 1
    fi

    printf "Installed Version    : ${C_BLUE}%s${C_RESET}\n" "$G_M_VERSION"
    printf "Environment Method   : "
    if [[ -n "$G_M_ENV_METHOD" ]]; then
        printf "${C_BLUE}%s${C_RESET}\n" "$G_M_ENV_METHOD"
    else
        printf "${C_BLUE}None${C_RESET}\n"
    fi
    printf "Blacklisted Modules  : "
    if ((${#G_M_MODULES_BLACKLIST[@]})); then
        printf "${C_BLUE}%s${C_RESET}\n" "${G_M_MODULES_BLACKLIST[0]}"

        for module in "${G_M_MODULES_BLACKLIST[@]:1}"; do
            printf "${C_BLUE}%23s%s${C_RESET}\n" '' "$module"
        done
    else
        printf "${C_BLUE}None${C_RESET}\n"
    fi
    printf "Stem Darkening       : "
    if [[ -n "$G_M_DARKENING" ]]; then
        printf "${C_BLUE}%s${C_RESET}\n" "$G_M_DARKENING"
    else
        printf "${C_BLUE}None${C_RESET}\n"
    fi
}


# ------------------------------------------------------------------------------
# Interactive setup (pure bash TUI)
#
# Launched via the `--interactive` (`-i`) option of the `install` command.
# Asks about the installation options step by step: installation mode, FreeType
# stem darkening parameters (with a visual graph), module selection, environment
# variables install method and extra modules. Upon confirmation, runs the
# installation.
# ------------------------------------------------------------------------------

TUI_KEY=""
TUI_ROWS=24
TUI_COLS=80
TUI_STTY_SAVED=""
TUI_REV=$'\e[7m'
TUI_POLL_INTERVAL=0.25    # Key-read poll timeout in seconds; see tui_read_key.
TUI_LAST_FRAME=""          # The frame most recently emitted by tui_draw.

# Stem darkening editor state: x1,y1,x2,y2,x3,y3,x4,y4
TUI_DARKEN=(500 400 1000 400 2500 400 4000 0)
TUI_DARKEN_DEFAULT=(500 400 1000 400 2500 400 4000 0)
TUI_DARKEN_IDX=0          # Selected control point, 0..3
TUI_DARKEN_COARSE=""      # Empty: fine steps; "1": coarse steps
TUI_DARKEN_SAFE=1         # "1": safe mode (on by default): the Y value of
                          # each control point is never raised above the Y
                          # value of the preceding one.

# Generic menu state
TUI_MENU_TITLE=""
TUI_MENU_NOTE=""
TUI_MENU_ITEMS=()          # Items encoded as "T;text", T: H header, S select, C check
TUI_MENU_IDS=()            # Parallel array; IDs for S/C items, empty for H
TUI_MENU_ON=()             # Check state for C items
TUI_MENU_IDX=0

# Final choices
TUI_MODE="system"          # system | user
TUI_ENV_METHOD_CHOICE="auto"
TUI_FLATPAK_ON=0
TUI_MOD_COUNT_ON=0          # Modules selected in the module step
TUI_MOD_COUNT_OFF=0          # Modules deselected (blacklisted) in the module step

# Put the terminal into the raw-ish mode required by the TUI.
tui_setup() {
    if [[ ! -t 0 || ! -t 1 ]]; then
        printf "${C_RED}Error:${C_RESET} The interactive setup requires an interactive terminal.\n" >&2
        exit 1
    fi

    TUI_STTY_SAVED="$(stty -g 2>/dev/null)" || TUI_STTY_SAVED=""
    if [[ -n "$TUI_STTY_SAVED" ]]; then
        stty -echo -icanon min 1 time 0 2>/dev/null || true
    fi

    trap 'tui_restore; exit 130' INT
    trap 'tui_restore; exit 143' TERM
    trap 'tui_restore' EXIT

    printf '\e[?25l'
    tui_term_size
}

# Restore the terminal settings and leave the TUI mode. Idempotent.
tui_restore() {
    trap - EXIT INT TERM
    printf '\e[?25h'
    if [[ -n "$TUI_STTY_SAVED" ]]; then
        stty "$TUI_STTY_SAVED" 2>/dev/null || true
        TUI_STTY_SAVED=""
    fi
}

# Refresh the cached terminal dimensions.
tui_term_size() {
    local s
    s="$(stty size 2>/dev/null)" || s=""
    if [[ "$s" =~ ^([0-9]+)[[:space:]]+([0-9]+)$ ]]; then
        TUI_ROWS="${BASH_REMATCH[1]}"
        TUI_COLS="${BASH_REMATCH[2]}"
    fi
    if (( TUI_COLS < 40 )); then TUI_COLS=40; fi
    if (( TUI_ROWS < 12 )); then TUI_ROWS=12; fi
}

# Read a single key press into TUI_KEY.
# Sets one of: up down left right enter tab space quit esc char:<c> idle
#
# The read polls with a timeout instead of blocking forever. A trapped
# SIGWINCH cannot interrupt a blocking read in bash (the handler only
# runs once the read returns on its own), so this poll timeout is what
# lets the TUI notice terminal resizes while no key is pressed: on
# timeout TUI_KEY is set to "idle", which every key loop simply ignores;
# the loop then re-reads the terminal size and redraws.
tui_read_key() {
    local k seq rc=0
    IFS= read -rsN1 -t "$TUI_POLL_INTERVAL" k || rc=$?
    if (( rc > 128 )); then
        TUI_KEY="idle"
        return 0
    fi
    if (( rc != 0 )); then
        TUI_KEY="quit"
        return 0
    fi

    case "$k" in
        $'\e')
            seq=""
            if IFS= read -rsN2 -t 0.5 seq; then
                case "$seq" in
                    \[A|OA) TUI_KEY="up" ;;
                    \[B|OB) TUI_KEY="down" ;;
                    \[C|OC) TUI_KEY="right" ;;
                    \[D|OD) TUI_KEY="left" ;;
                    *) TUI_KEY="esc" ;;
                esac
            else
                TUI_KEY="esc"
            fi
            ;;
        $'\n'|$'\r') TUI_KEY="enter" ;;
        $'\t') TUI_KEY="tab" ;;
        ' ') TUI_KEY="space" ;;
        *) TUI_KEY="char:$k" ;;
    esac
}

# Draw the global TUI_LINES array as a full frame. Frames identical to
# the previously drawn one are not emitted again: the idle poll wake-ups
# in tui_read_key would otherwise keep rewriting the screen several
# times per second while nothing changes.
tui_draw() {
    local frame="" line
    for line in "${TUI_LINES[@]}"; do
        frame+="$line"$'\n'
    done
    if [[ "$frame" == "$TUI_LAST_FRAME" ]]; then
        return 0
    fi
    TUI_LAST_FRAME="$frame"

    local out=$'\e[H'
    local first=1
    for line in "${TUI_LINES[@]}"; do
        if (( first )); then first=0; else out+=$'\n'; fi
        out+=$'\e[2K'"$line"
    done
    out+=$'\e[0J'
    printf '%s' "$out"
}

# Clip $1 to $2 display columns (assumes ASCII), appending "..." when cut.
tui_clip() {
    local s="$1" n="$2"
    if (( n < 8 )); then n=8; fi
    if (( ${#s} > n )); then
        printf '%s...' "${s:0:n-3}"
    else
        printf '%s' "$s"
    fi
}

# Leave the interactive setup without making any changes.
tui_abort() {
    tui_restore
    printf "\n${C_YELLOW}Configuration aborted. No changes were made.${C_RESET}\n"
    exit 0
}

# Move TUI_MENU_IDX by $1 (-1/+1), skipping header items.
tui_menu_move() {
    local delta="$1"
    local n="${#TUI_MENU_ITEMS[@]}"
    local i="$TUI_MENU_IDX"
    local guard=0

    if (( n == 0 )); then return 0; fi

    i=$(( (i + delta) % n ))
    if (( i < 0 )); then i=$(( i + n )); fi

    while :; do
        case "${TUI_MENU_ITEMS[$i]}" in
            H\;* )
                i=$(( (i + delta) % n ))
                if (( i < 0 )); then i=$(( i + n )); fi
                guard=$(( guard + 1 ))
                if (( guard >= n )); then break; fi
                ;;
            * ) break ;;
        esac
    done

    TUI_MENU_IDX="$i"
}

# Run a generic list screen built from TUI_MENU_ITEMS.
#
# Item encoding: "T;text" where T is one of:
#   H - group header (not selectable)
#   S - selectable option (radio behaviour: Enter picks the highlighted one)
#   C - checkable option (Space toggles; state kept in TUI_MENU_ON)
#
# After confirmation, TUI_MENU_IDX holds the highlighted item's index.
tui_menu_run() {
    local n="${#TUI_MENU_ITEMS[@]}"
    local confirmed=""
    local view_h top=0
    local i item t text marker seg
    local key

    if (( n == 0 )); then return 0; fi

    # Point the initial index at the first selectable item.
    local guard=0
    while (( guard < n )); do
        case "${TUI_MENU_ITEMS[$TUI_MENU_IDX]}" in
            H\;* )
                TUI_MENU_IDX=$(( (TUI_MENU_IDX + 1) % n ))
                guard=$(( guard + 1 ))
                ;;
            * ) break ;;
        esac
    done

    while [[ -z "$confirmed" ]]; do
        tui_term_size

        view_h=$(( TUI_ROWS - 7 ))
        if (( view_h < 1 )); then view_h=1; fi

        # Scroll the window so the highlighted item stays visible.
        if (( n > view_h )); then
            if (( TUI_MENU_IDX < top )); then top="$TUI_MENU_IDX"; fi
            if (( TUI_MENU_IDX >= top + view_h )); then top=$(( TUI_MENU_IDX - view_h + 1 )); fi
        else
            top=0
        fi

        local sep
        sep="$(printf '%*s' "$(( TUI_COLS - 2 ))" '')"
        sep="${sep// /-}"

        local -a lines=()
        lines+=( " ${C_BOLD}${TUI_MENU_TITLE}${C_RESET}" )
        lines+=( " ${C_GRAY}${sep}${C_RESET}" )

        local shown=0
        for (( i = top; i < n && shown < view_h; i++, shown++ )); do
            item="${TUI_MENU_ITEMS[$i]}"
            t="${item:0:1}"
            text="${item:2}"

            if [[ "$t" == "H" ]]; then
                lines+=( " ${C_GRAY}${text}${C_RESET}" )
                continue
            fi

            if [[ "$t" == "S" ]]; then
                if (( i == TUI_MENU_IDX )); then marker="( *)"; else marker="( )"; fi
            else
                if (( TUI_MENU_ON[$i] )); then marker="[x]"; else marker="[ ]"; fi
            fi

            seg=" $(printf '%-6s' "$marker")$(tui_clip "$text" "$(( TUI_COLS - 10 ))")"
            if (( i == TUI_MENU_IDX )); then
                lines+=( "${TUI_REV}${seg}${C_RESET}" )
            else
                lines+=( "$seg" )
            fi
        done

        lines+=( "" )
        lines+=( " ${C_GRAY}${TUI_MENU_NOTE}${C_RESET}" )

        TUI_LINES=( "${lines[@]}" )
        tui_draw

        tui_read_key
        case "$TUI_KEY" in
            up) tui_menu_move -1 ;;
            down) tui_menu_move 1 ;;
            space)
                item="${TUI_MENU_ITEMS[$TUI_MENU_IDX]}"
                if [[ "${item:0:1}" == "C" ]]; then
                    TUI_MENU_ON["$TUI_MENU_IDX"]=$(( 1 - TUI_MENU_ON["$TUI_MENU_IDX"] ))
                else
                    confirmed=1
                fi
                ;;
            enter) confirmed=1 ;;
            quit|esc|char:q|char:Q) tui_abort ;;
        esac
    done
}

# Welcome screen.
tui_screen_welcome() {
    local key
    while :; do
        tui_term_size

        TUI_LINES=(
            ""
            "  ${C_BOLD}${NAME}, version ${VERSION}${C_RESET}"
            ""
            "  This interactive setup will ask about the installation options:"
            ""
            "    - installation mode (system-wide or per-user)"
            "    - FreeType stem darkening parameters (with a visual graph)"
            "    - which modules to install (fontconfig, environment)"
            "    - environment variables install method"
            "    - extra modules"
            ""
            "  Press Enter to begin, or q to quit."
        )
        tui_draw

        tui_read_key
        case "$TUI_KEY" in
            enter|space) break ;;
            quit|esc|char:q|char:Q) tui_abort ;;
        esac
    done
}

# Step: installation mode (system-wide or per-user).
tui_step_mode() {
    TUI_MENU_TITLE="Installation mode"
    TUI_MENU_NOTE="Up/Down: move   Enter/Space: select   q: quit"
    TUI_MENU_ITEMS=()
    TUI_MENU_IDS=()
    TUI_MENU_ON=()
    TUI_MENU_IDX=0

    TUI_MENU_ITEMS+=( "S;System-wide (requires root)" )
    TUI_MENU_IDS+=( "system" )
    TUI_MENU_ON+=( 0 )

    if [[ -n "$(get_shell_conf)" ]]; then
        TUI_MENU_ITEMS+=( "S;Per-user (installs into \$HOME; experimental)" )
        TUI_MENU_IDS+=( "user" )
        TUI_MENU_ON+=( 0 )
    fi

    if [[ "$TUI_MODE" == "user" ]]; then
        # Highlight the per-user entry if present.
        local i
        for i in "${!TUI_MENU_IDS[@]}"; do
            if [[ "${TUI_MENU_IDS[$i]}" == "user" ]]; then
                TUI_MENU_IDX="$i"
                break
            fi
        done
    fi

    tui_menu_run

    TUI_MODE="${TUI_MENU_IDS[$TUI_MENU_IDX]}"
}

# Parse the initial stem darkening parameters. Prefers the values provided
# through the `--darkening` option, then falls back to the ones stored in the
# environment module file.
tui_darkening_parse_defaults() {
    local f="$ENVIRONMENT_DIR/lucidglyph-freetype-properties.conf"
    local defaults="$G_DARKENING"
    local line
    local -a parsed

    if [[ -z "$defaults" && -f "$f" ]]; then
        line="$(sed -nE 's/.*darkening-parameters=([0-9][0-9,]*).*/\1/p' "$f" | head -n1)"
        if [[ "$line" =~ ^[0-9]+(,[0-9]+){7}$ ]]; then
            defaults="$line"
        fi
    fi

    if [[ "$defaults" =~ ^[0-9]+(,[0-9]+){7}$ ]]; then
        IFS=',' read -ra parsed <<< "$defaults"
        TUI_DARKEN_DEFAULT=( "${parsed[@]}" )
    fi

    TUI_DARKEN=( "${TUI_DARKEN_DEFAULT[@]}" )
}

# Adjust the X value of the selected control point by the current step size.
# Keeps the X values non-decreasing: each point is clamped between its
# neighbours (0 for the first one, 65535 for the last one, as required by
# FreeType).
tui_darken_adjust_x() {
    local dir="$1"
    local i="$TUI_DARKEN_IDX"
    local step=5
    if (( TUI_DARKEN_COARSE )); then step=25; fi

    local cur="${TUI_DARKEN[2*i]}"
    local lo=0 hi=65535
    if (( i > 0 )); then lo="${TUI_DARKEN[2*i-2]}"; fi
    if (( i < 3 )); then hi="${TUI_DARKEN[2*i+2]}"; fi

    local nv=$(( cur + dir * step ))
    if (( nv < lo )); then nv="$lo"; fi
    if (( nv > hi )); then nv="$hi"; fi

    TUI_DARKEN[2*i]="$nv"
}

# Adjust the Y value of the selected control point by the current step size.
# Y is hard-capped at 500 by FreeType. In safe mode the Y values are kept
# non-increasing: each point's Y is never raised above the preceding one's.
tui_darken_adjust_y() {
    local dir="$1"
    local i="$TUI_DARKEN_IDX"
    local step=5
    if (( TUI_DARKEN_COARSE )); then step=25; fi

    local cur="${TUI_DARKEN[2*i+1]}"
    local nv=$(( cur + dir * step ))
    if (( nv < 0 )); then nv=0; fi
    if (( nv > 500 )); then nv=500; fi

    TUI_DARKEN[2*i+1]="$nv"

    if (( TUI_DARKEN_SAFE )); then
        tui_darken_enforce_safe
    fi
}

# Enforce the safe mode rule on the current values: the Y value of every
# control point must be no higher than the Y value of the preceding one.
tui_darken_enforce_safe() {
    local i prev
    for (( i = 1; i < 4; i++ )); do
        prev="${TUI_DARKEN[2*i-1]}"
        if (( TUI_DARKEN[2*i+1] > prev )); then
            TUI_DARKEN[2*i+1]="$prev"
        fi
    done
}

# Step: FreeType stem darkening parameters editor with a visual graph.
tui_step_darkening() {
    local i r c xval y row ch step mode_txt safe_txt
    local gw gh xmax x0 x1 x2 x3 y0 y1 y2 y3 dx
    local -a grid
    local -a lines

    # Safe mode is on by default; make the initial values comply with it.
    tui_darken_enforce_safe

    while :; do
        tui_term_size

        gw=$(( TUI_COLS - 10 ))
        if (( gw < 16 )); then gw=16; fi
        if (( gw > 100 )); then gw=100; fi
        gh=$(( TUI_ROWS - 13 ))
        if (( gh < 5 )); then gh=5; fi

        # X axis range: 0..max(8000, largest X), rounded up to 1000.
        xmax=8000
        for i in 0 2 4 6; do
            if (( TUI_DARKEN[$i] > xmax )); then xmax="${TUI_DARKEN[$i]}"; fi
        done
        xmax=$(( (xmax + 999) / 1000 * 1000 ))

        # Build the character grid.
        for (( r = 0; r < gh; r++ )); do
            printf -v "grid[$r]" "%${gw}s" ''
        done

        # The interpolated curve. The piecewise linear interpolation of the
        # four control points is inlined here: calling a helper function per
        # column would fork a subshell per column, which makes holding a
        # key down painfully slow.
        x0="${TUI_DARKEN[0]}"; x1="${TUI_DARKEN[2]}"; x2="${TUI_DARKEN[4]}"; x3="${TUI_DARKEN[6]}"
        y0="${TUI_DARKEN[1]}"; y1="${TUI_DARKEN[3]}"; y2="${TUI_DARKEN[5]}"; y3="${TUI_DARKEN[7]}"
        for (( c = 0; c < gw; c++ )); do
            xval=$(( c * xmax / (gw - 1) ))
            if (( xval <= x0 )); then
                y="$y0"
            elif (( xval >= x3 )); then
                y="$y3"
            elif (( xval <= x1 )); then
                dx=$(( x1 - x0 ))
                if (( dx == 0 )); then y="$y1"; else y=$(( y0 + (y1 - y0) * (xval - x0) / dx )); fi
            elif (( xval <= x2 )); then
                dx=$(( x2 - x1 ))
                if (( dx == 0 )); then y="$y2"; else y=$(( y1 + (y2 - y1) * (xval - x1) / dx )); fi
            else
                dx=$(( x3 - x2 ))
                if (( dx == 0 )); then y="$y3"; else y=$(( y2 + (y3 - y2) * (xval - x2) / dx )); fi
            fi
            row=$(( gh - 1 - y * (gh - 1) / 500 ))
            if (( row >= 0 && row < gh )); then
                grid[row]="${grid[row]:0:c}*${grid[row]:c+1}"
            fi
        done

        # The control points.
        for (( i = 0; i < 4; i++ )); do
            xval="${TUI_DARKEN[2*i]}"
            y="${TUI_DARKEN[2*i+1]}"
            c=$(( xval * (gw - 1) / xmax ))
            row=$(( gh - 1 - y * (gh - 1) / 500 ))
            ch='o'
            if (( i == TUI_DARKEN_IDX )); then ch='@'; fi
            grid[row]="${grid[row]:0:c}${ch}${grid[row]:c+1}"
        done

        if (( TUI_DARKEN_COARSE )); then mode_txt="COARSE"; else mode_txt="fine"; fi
        if (( TUI_DARKEN_SAFE )); then safe_txt="on"; else safe_txt="off"; fi
        step="$(( TUI_DARKEN_COARSE ? 25 : 5 ))"

        local sep
        printf -v sep '%*s' "$(( TUI_COLS - 2 ))" ''
        sep="${sep// /-}"

        lines=()
        lines+=( " ${C_BOLD}Stem darkening parameters${C_RESET}  [${mode_txt} steps: +/-${step}]" )
        lines+=( " ${C_GRAY}${sep}${C_RESET}" )

        for (( r = 0; r < gh; r++ )); do
            local ylab="   "
            if (( r == 0 || r == gh - 1 || r == (gh + 1) / 2 )); then
                printf -v ylab '%3s' "$(( (gh - 1 - r) * 500 / (gh - 1) ))"
            fi

            # Darken the interpolated curve so that the control points
            # stand out against the lines connecting them.
            local curve="${grid[r]//\*/${C_GRAY}*${C_RESET}}"
            lines+=( " ${C_GRAY}${ylab}${C_RESET} |${curve}| " )
        done

        # X axis labels.
        local xlab
        printf -v xlab "%${gw}s" ''
        xlab="0${xlab:1}"
        local es hs ht
        ht="$(( xmax / 2 ))"
        hs=$(( xmax / 2 * (gw - 1) / xmax - ${#ht} / 2 ))
        if (( hs < 0 )); then hs=0; fi
        xlab="${xlab:0:hs}${ht}${xlab:hs+${#ht}}"
        ht="$xmax"
        es=$(( gw - ${#ht} ))
        xlab="${xlab:0:es}${ht}${xlab:es+${#ht}}"
        lines+=( "     ${C_GRAY}${xlab}${C_RESET}" )

        # Current values, the selected point highlighted.
        local vals=""
        for (( i = 0; i < 4; i++ )); do
            local seg="P$(( i + 1 )): ${TUI_DARKEN[2*i]},${TUI_DARKEN[2*i+1]}"
            if (( i == TUI_DARKEN_IDX )); then
                seg="${TUI_REV} ${seg} ${C_RESET}"
            fi
            vals+="  ${seg}"
        done
        lines+=( " ${C_GRAY}X: stem width, Y: darkening amount; units: 1/1000 px (500 = half a pixel)${C_RESET}" )
        lines+=( "${vals}" )
        lines+=( " ${C_GRAY}Left/Right: X (+/-5/25)  Up/Down: Y (+/-5/25)  Tab or 1-4: select point${C_RESET}" )
        lines+=( " ${C_GRAY}m: fine/coarse steps  s: safe mode ${safe_txt}  r: reset  Enter: continue  q: quit${C_RESET}" )

        TUI_LINES=( "${lines[@]}" )
        tui_draw

        tui_read_key
        case "$TUI_KEY" in
            left) tui_darken_adjust_x -1 ;;
            right) tui_darken_adjust_x 1 ;;
            up) tui_darken_adjust_y 1 ;;
            down) tui_darken_adjust_y -1 ;;
            tab) TUI_DARKEN_IDX=$(( (TUI_DARKEN_IDX + 1) % 4 )) ;;
            char:1) TUI_DARKEN_IDX=0 ;;
            char:2) TUI_DARKEN_IDX=1 ;;
            char:3) TUI_DARKEN_IDX=2 ;;
            char:4) TUI_DARKEN_IDX=3 ;;
            char:m|char:M)
                if (( TUI_DARKEN_COARSE )); then TUI_DARKEN_COARSE=""; else TUI_DARKEN_COARSE=1; fi
                ;;
            char:s|char:S)
                if (( TUI_DARKEN_SAFE )); then
                    TUI_DARKEN_SAFE=""
                else
                    TUI_DARKEN_SAFE=1
                    tui_darken_enforce_safe
                fi
                ;;
            char:r|char:R)
                TUI_DARKEN=( "${TUI_DARKEN_DEFAULT[@]}" )
                if (( TUI_DARKEN_SAFE )); then
                    tui_darken_enforce_safe
                fi
                ;;
            enter) break ;;
            quit|esc|char:q|char:Q) tui_abort ;;
        esac
    done
}

# Print a short description for the module at the relative path $1.
tui_mod_description() {
    local rel="$1"
    local f="$MODULES_DIR/$rel"
    local desc=""

    if [[ -f "$f" ]]; then
        desc="$(sed -nE 's:.*<description>([^<]*)</description>.*:\1:p' "$f" | head -n1)"
    fi

    if [[ -z "$desc" ]]; then
        case "$rel" in
            environment/lucidglyph-freetype-properties.conf)
                desc="FreeType engine properties, including the stem darkening parameters"
                ;;
            environment/lucidglyph-qt-vf-no-synthesized-bold.conf)
                desc="Disable synthesized bold in Qt applications"
                ;;
            *)
                desc="Module $rel"
                ;;
        esac
    fi

    printf '%s' "$desc"
}

# Step: module selection (checkbox list over all module groups).
tui_step_modules() {
    TUI_MENU_TITLE="Module selection"
    TUI_MENU_NOTE="Up/Down: move   Space: toggle   Enter: continue   q: quit"
    TUI_MENU_ITEMS=()
    TUI_MENU_IDS=()
    TUI_MENU_ON=()
    TUI_MENU_IDX=0
    TUI_MENU_ON=()

    local f rel on

    TUI_MENU_ITEMS+=( "H;Environment variables group" )
    TUI_MENU_IDS+=( "" )
    TUI_MENU_ON+=( 0 )

    for f in "$ENVIRONMENT_DIR"/*.conf; do
        rel="environment/$(basename "$f")"
        on=1
        if is_mod_blacklisted "$f"; then on=0; fi
        TUI_MENU_ITEMS+=( "C;${rel} - $(tui_clip "$(tui_mod_description "$rel")" 50)" )
        TUI_MENU_IDS+=( "$rel" )
        TUI_MENU_ON+=( "$on" )
    done

    TUI_MENU_ITEMS+=( "H;Fontconfig group" )
    TUI_MENU_IDS+=( "" )
    TUI_MENU_ON+=( 0 )

    for f in "$FONTCONFIG_DIR"/*.conf; do
        rel="fontconfig/$(basename "$f")"
        on=1
        if is_mod_blacklisted "$f"; then on=0; fi
        TUI_MENU_ITEMS+=( "C;${rel} - $(tui_clip "$(tui_mod_description "$rel")" 50)" )
        TUI_MENU_IDS+=( "$rel" )
        TUI_MENU_ON+=( "$on" )
    done

    tui_menu_run

    # The interactive setup selection is authoritative: rebuild the blacklist from the
    # checkbox state. Deselected modules are blacklisted by their exact
    # relative paths.
    G_MODULES_BLACKLIST_USER=()
    local i
    for i in "${!TUI_MENU_IDS[@]}"; do
        if [[ -n "${TUI_MENU_IDS[$i]}" ]] && (( ! TUI_MENU_ON[$i] )); then
            G_MODULES_BLACKLIST_USER+=( "${TUI_MENU_IDS[$i]}" )
        fi
    done
    G_TUI_BLACKLIST_FINAL=1

    # Remember the counts for the summary screen: the TUI_MENU_* state will
    # be overwritten by the subsequent menu steps.
    local on_count=0 off_count=0
    for i in "${!TUI_MENU_IDS[@]}"; do
        if [[ -n "${TUI_MENU_IDS[$i]}" ]]; then
            if (( TUI_MENU_ON[$i] )); then on_count=$(( on_count + 1 )); else off_count=$(( off_count + 1 )); fi
        fi
    done
    TUI_MOD_COUNT_ON="$on_count"
    TUI_MOD_COUNT_OFF="$off_count"
}

# Step: environment variables install method.
tui_step_env_method() {
    TUI_MENU_TITLE="Environment variables install method"
    TUI_MENU_NOTE="Up/Down: move   Enter/Space: select   q: quit"
    TUI_MENU_ITEMS=()
    TUI_MENU_IDS=()
    TUI_MENU_ON=()
    TUI_MENU_IDX=0

    TUI_MENU_ITEMS+=( "S;auto - pick systemd when available, classic otherwise" )
    TUI_MENU_IDS+=( "auto" )
    TUI_MENU_ON+=( 0 )

    TUI_MENU_ITEMS+=( "S;systemd - environment.d drop-in files" )
    TUI_MENU_IDS+=( "systemd" )
    TUI_MENU_ON+=( 0 )

    local classic_txt
    if [[ "$TUI_MODE" == "user" ]]; then
        classic_txt="classic - append to $(get_shell_conf)"
    else
        classic_txt="classic - append to $DEST_CONF/environment"
    fi
    TUI_MENU_ITEMS+=( "S;$classic_txt" )
    TUI_MENU_IDS+=( "classic" )
    TUI_MENU_ON+=( 0 )

    if [[ "$TUI_MODE" != "user" ]]; then
        TUI_MENU_ITEMS+=( "S;profile.d - a script in $DEST_CONF/profile.d (system mode only)" )
        TUI_MENU_IDS+=( "profile.d" )
        TUI_MENU_ON+=( 0 )
    fi

    # Seed the selection from the effective method (CLI option or metadata).
    local i
    for i in "${!TUI_MENU_IDS[@]}"; do
        if [[ "${TUI_MENU_IDS[$i]}" == "$G_ENV_METHOD" ]]; then
            TUI_MENU_IDX="$i"
            break
        fi
    done

    tui_menu_run

    TUI_ENV_METHOD_CHOICE="${TUI_MENU_IDS[$TUI_MENU_IDX]}"
}

# Step: extra modules opt-in.
tui_step_extra() {
    TUI_MENU_TITLE="Extra modules"
    TUI_MENU_NOTE="Up/Down: move   Space: toggle   Enter: continue   q: quit"
    TUI_MENU_ITEMS=()
    TUI_MENU_IDS=()
    TUI_MENU_ON=()
    TUI_MENU_IDX=0

    local on=0 m
    for m in "${G_MODULES_EXTRA[@]}"; do
        if [[ "$m" == "flatpak" ]]; then on=1; fi
    done

    TUI_MENU_ITEMS+=( "C;flatpak - expose the fontconfig rules to Flatpak sandboxes" )
    TUI_MENU_IDS+=( "flatpak" )
    TUI_MENU_ON+=( "$on" )

    tui_menu_run

    TUI_FLATPAK_ON="${TUI_MENU_ON[$TUI_MENU_IDX]}"
}

# Step: summary and confirmation. On confirmation, applies the choices and
# runs the installation.
tui_step_summary() {
    local key
    local darkened="" mode_txt method_txt extra_txt

    while :; do
        tui_term_size

        if [[ "$TUI_MODE" == "user" ]]; then mode_txt="per-user"; else mode_txt="system-wide"; fi
        method_txt="$TUI_ENV_METHOD_CHOICE"
        if (( TUI_FLATPAK_ON )); then extra_txt="flatpak"; else extra_txt="none"; fi

        local dl="${TUI_DARKEN[*]}"
        dl="${dl// /,}"
        if [[ "$dl" != "$(tui_darken_join "${TUI_DARKEN_DEFAULT[@]}")" ]]; then
            darkened=" (modified from the defaults)"
        fi

        TUI_LINES=(
            ""
            "  ${C_BOLD}Summary${C_RESET}"
            ""
            "    Installation mode      : ${mode_txt}"
            "    Environment method     : ${method_txt}"
            "    Stem darkening         : ${dl}${darkened}"
            "    Modules selected       : ${TUI_MOD_COUNT_ON} of $(( TUI_MOD_COUNT_ON + TUI_MOD_COUNT_OFF )) (${TUI_MOD_COUNT_OFF} to be blacklisted)"
            "    Extra modules          : ${extra_txt}"
            ""
            "  Proceed with the installation? [Y/n]"
        )
        tui_draw

        tui_read_key
        case "$TUI_KEY" in
            enter|char:y|char:Y)
                tui_finalize_and_install
                break
                ;;
            quit|esc|char:q|char:Q|char:n|char:N)
                tui_abort
                ;;
        esac
    done
}

# Join the array with commas (helper for the summary comparison).
tui_darken_join() {
    local out="" v
    for v in "$@"; do
        if [[ -z "$out" ]]; then out="$v"; else out="$out,$v"; fi
    done
    printf '%s' "$out"
}

# Apply the interactive setup choices and run the installation.
tui_finalize_and_install() {
    # Installation mode.
    if [[ "$TUI_MODE" == "user" ]]; then
        G_IS_PER_USER=1
        apply_user_mode_paths
    else
        G_IS_PER_USER=""
        DEST_ENVIRONMENT="$DEST_CONF/environment"
        DEST_ENVIRONMENT_SYSTEMD_DIR="$DEST_CONF/environment.d"
        DEST_FONTCONFIG_DIR="$DEST_CONF/fonts/conf.d"
        DEST_SHARED_DIR="$DEST_USR/share/$NAME"
        DEST_LIB_DIR="$DEST_USR/lib/$NAME"
    fi

    # Environment method. "auto" leaves the choice to the installer.
    if [[ "$TUI_ENV_METHOD_CHOICE" == "auto" ]]; then
        G_ENV_METHOD=""
    else
        G_ENV_METHOD="$TUI_ENV_METHOD_CHOICE"
    fi

    # Extra modules.
    G_MODULES_EXTRA=()
    if (( TUI_FLATPAK_ON )); then
        G_MODULES_EXTRA+=( "flatpak" )
    fi

    # Stem darkening parameters.
    G_DARKENING="$(tui_darken_join "${TUI_DARKEN[@]}")"

    tui_restore
    printf "\n"
    cmd_install
}

# The interactive setup entry point. Launched by the `install`
# command with the `--interactive` (`-i`) option.
cmd_configure() {
    tui_setup

    load_metadata
    mod_blacklist_init
    env_method_init
    darkening_init

    tui_darkening_parse_defaults

    if [[ -n "$G_IS_PER_USER" ]]; then
        TUI_MODE="user"
    else
        TUI_MODE="system"
    fi

    tui_screen_welcome
    tui_step_mode
    tui_step_darkening
    tui_step_modules
    tui_step_env_method
    tui_step_extra
    tui_step_summary
}


# Execution
cd "$(dirname "$0")"

# Deprecate short commands.
# TODO: Remove in 1.0.0
case "$1" in
    i|r|h)
        cat <<EOF
$(printf "$C_YELLOW")----Warning----$(printf "$C_RESET")
Arguments "i", "r" and "h" (short commands) are considered deprecated since
version 0.5.0 and will be removed in version 1.0.0.
$(printf "$C_YELLOW")---------------$(printf "$C_RESET")
EOF
        ;;
esac

# Deprecate project modes
# TODO: Remove in 1.0.0
if [[ "$1" == "install" ]] && [[ "$2" =~ ^(normal|full)$ ]]; then
    cat <<EOF
$(printf "$C_YELLOW")----Warning----$(printf "$C_RESET")
Arguments "normal" and "full" (mode selection) are considered deprecated since
version 0.7.0 and will be removed in version 1.0.0.

Only one mode is available from now on. Please avoid providing the second
argument.

Whatever argument is specified in this call now will result in a normal mode
installation.
$(printf "$C_YELLOW")---------------$(printf "$C_RESET")
EOF
fi

# Deprecate old ENABLE_* env. vars
# TODO: Remove in 1.0.0
if [[ "$ENABLE_METADATA" == "false" ]]; then
    cat <<EOF
$(printf "$C_YELLOW")----Warning----$(printf "$C_RESET")
Environment variable "ENABLE_METADATA" has been replaced by "DISABLE_METADATA",
with the original variable considered deprecated since version 0.13.0 and marked
for removal in version 1.0.0.

From now on, to disable metadata, assign any value to the "DISABLE_METADATA"
environment variable.

Provided variable will now be automatically reassigned correspondingly:
    ENABLE_METADATA=false  -->  DISABLE_METADATA=1
$(printf "$C_YELLOW")---------------$(printf "$C_RESET")
EOF

    DISABLE_METADATA=1
    unset ENABLE_METADATA
fi

if [[ "$ENABLE_ENVIRONMENT" == "false" || -n "$DISABLE_ENVIRONMENT" ]] || \
   [[ "$ENABLE_FONTCONFIG" == "false" || -n "$DISABLE_FONTCONFIG" ]]
then
    cat <<EOF
$(printf "$C_YELLOW")----Warning----$(printf "$C_RESET")
Environment variables "ENABLE_ENVIRONMENT"/"DISABLE_ENVIRONMENT" and
"ENABLE_FONTCONFIG"/"DISABLE_FONTCONFIG" are considered deprecated since version
0.13.0 and marked for removal in version 1.0.0.

This feature was replaced with module blacklisting. See README for more
information.
$(printf "$C_YELLOW")---------------$(printf "$C_RESET")
EOF

    if [[ "$ENABLE_ENVIRONMENT" == "false" ]]; then
        DISABLE_ENVIRONMENT=1
        unset ENABLE_ENVIRONMENT
    fi
    if [[ "$ENABLE_FONTCONFIG" == "false" ]]; then
        DISABLE_FONTCONFIG=1
        unset ENABLE_FONTCONFIG
    fi
fi

# Replace SHOW_HEADER env. var.
# TODO: Remove in 1.0.0
if [[ "$SHOW_HEADER" == "false" ]]; then
    cat <<EOF
$(printf "$C_YELLOW")----Warning----$(printf "$C_RESET")
Environment variable "SHOW_HEADER" has been replaced by "DISABLE_HEADER", with
the original variable considered deprecated since version 0.15.0 and marked for
removal in version 1.0.0.

From now on, to disable the header message, assign any value to the
"DISABLE_HEADER" environment variable.

Provided variable will now be automatically reassigned correspondingly:
    SHOW_HEADER=false  -->  DISABLE_HEADER=1
$(printf "$C_YELLOW")---------------$(printf "$C_RESET")
EOF

    DISABLE_HEADER=1
    unset SHOW_HEADER
fi

[[ -z "$DISABLE_HEADER" ]] && show_header

if [[ "$( uname -s )" != Linux* ]]; then
    cat <<EOF
$(printf "$C_YELLOW")----Warning----$(printf "$C_RESET")
You are trying to run this script on the unsupported platform. Proceed at your
own risk.
$(printf "$C_YELLOW")---------------$(printf "$C_RESET")

EOF
    if ! ask_confirmation "Do you wish to continue?"; then
        exit 1
    fi
fi

# Parse optional args
positional_args=()

while [[ $# -gt 0 ]]; do
    case $1 in
        -s|--system)
            G_IS_PER_USER=
            shift
            ;;
        -u|--user)
            G_IS_PER_USER=1
            printf "Operating in per-user mode (experimental).\n"
            shift
            ;;
        -i|--interactive)
            G_INTERACTIVE=1
            shift
            ;;
        -b|--blacklist)
            if [[ -n "$2" ]]; then
                IFS=',' read -ra blacklist_arg <<< "$2"
                G_MODULES_BLACKLIST_USER+=("${blacklist_arg[@]}")
                shift 2
            else
                printf "${C_RED}Error:${C_RESET} $1 requires a module name\n" >&2
                exit 1
            fi
            ;;
        --env-method)
            if [[ -n "$2" ]]; then
                G_ENV_METHOD="$2"
                shift 2
            else
                printf "${C_RED}Error:${C_RESET} $1 requires an environment method\n" >&2
                exit 1
            fi
            ;;
        -e|--extra)
            if [[ -n "$2" ]]; then
                IFS=',' read -ra extra_arg <<< "$2"
                G_MODULES_EXTRA+=("${extra_arg[@]}")
                shift 2
            else
                printf "${C_RED}Error:${C_RESET} $1 requires a module name\n" >&2
                exit 1
            fi
            ;;
        --darkening)
            if [[ -n "$2" ]]; then
                G_DARKENING="$2"
                shift 2
            else
                printf "${C_RED}Error:${C_RESET} $1 requires the darkening parameters\n" >&2
                exit 1
            fi
            ;;
        -*|--*)
            printf "${C_RED}Error:${C_RESET} Unknown option \"$1\"\n" >&2
            exit 1
            ;;
        *)
            positional_args+=("$1")
            shift
            ;;
    esac
done

# Set the positional arguments back for further usage
set -- "${positional_args[@]}"
unset positional_args

# Validate the --env-method option
if [[ -n "$G_ENV_METHOD" ]]; then
    case "$G_ENV_METHOD" in
        classic|profile.d|systemd) ;;
        *)
            printf "${C_RED}Error:${C_RESET} Unknown environment method \"$G_ENV_METHOD\". Available methods are classic, profile.d and systemd.\n" >&2
            exit 1
            ;;
    esac
    if [[ "$G_ENV_METHOD" == "profile.d" && -n "$G_IS_PER_USER" ]]; then
        printf "${C_RED}Error:${C_RESET} Environment method \"profile.d\" is available in system mode only.\n" >&2
        exit 1
    fi
fi

# Validate the --darkening option
if [[ -n "$G_DARKENING" ]]; then
    if [[ ! "$G_DARKENING" =~ ^[0-9]+(,[0-9]+){7}$ ]]; then
        printf "${C_RED}Error:${C_RESET} Invalid stem darkening parameters \"$G_DARKENING\". Expected eight comma-separated values: x1,y1,x2,y2,x3,y3,x4,y4.\n" >&2
        exit 1
    fi

    IFS=',' read -ra darkening_vals <<< "$G_DARKENING"

    # The X values must be non-decreasing; FreeType caps them at 65535.
    for i in 0 2 4 6; do
        if (( darkening_vals[i] > 65535 )); then
            printf "${C_RED}Error:${C_RESET} Stem darkening X values must be no greater than 65535.\n" >&2
            exit 1
        fi
        if (( i > 0 )) && (( darkening_vals[i] < darkening_vals[i-2] )); then
            printf "${C_RED}Error:${C_RESET} Stem darkening X values must be non-decreasing.\n" >&2
            exit 1
        fi
    done

    # The Y values are hard-capped at 500 by FreeType.
    for i in 1 3 5 7; do
        if (( darkening_vals[i] > 500 )); then
            printf "${C_RED}Error:${C_RESET} Stem darkening Y values must be no greater than 500.\n" >&2
            exit 1
        fi
    done

    unset darkening_vals i
fi

if [[ -n "$G_IS_PER_USER" ]]; then
    apply_user_mode_paths
fi


# Parse main args
case "$1" in
    # "i" is deprecated
    # TODO: Remove in 1.0.0
    i|install)
        if [[ -n "$G_INTERACTIVE" ]]; then
            cmd_configure
        else
            cmd_install
        fi
        ;;
    # "r" is deprecated
    # TODO: Remove in 1.0.0
    r|remove)
        cmd_remove
        ;;
    info)
        cmd_info
        ;;
    # "h" is deprecated
    # TODO: Remove in 1.0.0
    h|help)
        cmd_help
        ;;
    "")
        printf "Use ${C_BOLD}help${C_RESET} command to get usage information.\n"
        ;;
    *)
        printf "${C_RED}Error:${C_RESET} Unknown command \"$1\".\n" >&2
        printf "Use ${C_BOLD}help${C_RESET} command to get usage information.\n" >&2
        exit 1
esac
