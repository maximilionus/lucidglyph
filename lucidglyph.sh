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
#
#     The system-wide extra directory lives under /var/lib instead of /usr:
#     Flatpak refuses to share paths under the directories that it reserves
#     for the sandbox (/usr, /etc, /app, /dev, /proc, /run/flatpak,
#     /run/host, /bin, /lib, /lib32, /lib64, /sbin), and the flatpak extra
#     module exposes this directory to the sandbox.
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

# Marker for tracking the appended content
MARKER_START="### START OF $(echo "${NAME^^}") $VERSION CONTENT ###"
MARKER_WARNING="# !! DO NOT PUT ANY USER CONFIGURATIONS INSIDE THIS BLOCK !!"
MARKER_END="### END OF $(echo "${NAME^^}") $VERSION CONTENT ###"

# Global variables
declare G_IS_PER_USER=""
declare G_ENV_METHOD=""                 # Environment variables install method. Populated through `--env-method` option.
declare -a G_MODULES_BLACKLIST=()       # Hardcoded system module blacklist
declare -a G_MODULES_BLACKLIST_USER=()  # User blacklist. Populated through `--blacklist` option.
declare -a G_MODULES_EXTRA=()           # Extra modules to install. Populated through `--extra` option.

# Global variables parsed from local metadata
declare G_M_VERSION
declare -a G_M_MODULES_BLACKLIST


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
    if (( ${#G_MODULES_BLACKLIST_USER[@]} == 0 )) \
        && (( "${#G_M_MODULES_BLACKLIST[@]}" > 0 ))
    then
        G_MODULES_BLACKLIST_USER=("${G_M_MODULES_BLACKLIST[@]}")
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

    mkdir -p "$DEST_LIB_DIR"
    touch "$DEST_LIB_DIR/$M_DEST_UNINSTALL_FILE"
    chmod +x "$DEST_LIB_DIR/$M_DEST_UNINSTALL_FILE"
    printf "${C_GREEN}Done${C_RESET}\n"

    append_metadata version <<< "$VERSION"
    printf '%s\n' "${G_MODULES_BLACKLIST_USER[@]}" | append_metadata modules_blacklist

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

# Check if the environment.d mechanism can be used on this system: systemd must
# be running as PID 1 and be new enough (v233 or later) to source the
# environment.d drop-in directories.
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

# Install the environment entries as a single /etc/profile.d script. Login
# shells source /etc/profile.d, so this is a system-wide mechanism only.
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

    # Remove the directory only when it became empty; leave the parent
    # ($DEST_CONF or $HOME/.config) untouched in both modes.
    append_metadata uninstall <<EOF
rmdir --ignore-fail-on-non-empty "$DEST_ENVIRONMENT_SYSTEMD_DIR"
EOF

    append_metadata uninstall <<EOF
printf "${C_GREEN}Done${C_RESET}\n"
EOF
}

# Check that the environment actually sources the installed environment.d
# entries, by running systemd's environment.d generator the way the user
# manager does. Warns but does not fail the installation on mismatch.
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

    # Run the generator in an empty environment, the way systemd does.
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
    printf -- "- %-40s" "Appending the environment entries "

    # TODO: Remove in 1.0.0
    if [[ -n "$DISABLE_ENVIRONMENT" ]]; then
        printf "${C_YELLOW}Disabled${C_RESET}\n"
        return 0
    fi

    # The method chosen with --env-method, or the automatic choice: systemd's
    # environment.d when available, the classic mechanism otherwise.
    local method="$G_ENV_METHOD"
    if [[ -z "$method" ]]; then
        if environment_d_available; then
            method=systemd
        else
            method=classic
        fi
    fi

    case "$method" in
        classic)   install_environment_classic ;;
        profile.d) install_environment_profile_d ;;
        systemd)   install_environment_systemd ;;
    esac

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
                    # Only the system-wide mode stores files under
                    # $DEST_EXTRA_DIR that the uninstaller has to remove.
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
        # Per-user mode installs the Fontconfig rules to ~/.config/fontconfig,
        # which is the standard Fontconfig configuration path that the sandbox
        # reads as well. The sandbox only needs read access to it, so a single
        # user override is all that is required - no rule duplication and no
        # wrapper configuration.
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

    # The sandbox cannot see the host's /etc/fonts, so duplicate the Fontconfig
    # rules to a directory that is explicitly exposed to the sandbox instead.
    for f in $FONTCONFIG_DIR/*.conf; do
        if is_mod_blacklisted "$f"; then continue; fi

        install -m 644 "$f" "$DEST_EXTRA_FLATPAK_DIR/fontconfig/$(basename "$f")"
    done

    # Generate the wrapper configuration that becomes FONTCONFIG_FILE inside
    # the sandbox. It loads the original sandbox configuration first, followed
    # by the lucidglyph rules, so that the sandbox defaults are preserved
    # while the lucidglyph rules take precedence over them.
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
  install  Install, reinstall, or upgrade the project
  remove   Remove the installed project
  info     Detect and display existing installation information
  help     Show this help message

OPTIONS:
  -s, --system (default)   Operate in system-wide mode.
                           Commands: install, remove.

  -u, --user               Operate in per-user mode (experimental feature).
                           Commands: install, remove.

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

  -e, --extra '<modules>'
                           Comma-separated list of extra modules to install.
                           Extra modules integrate the project with external
                           ecosystems and are opt-in. Currently available:
                           flatpak.
                           Commands: install.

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

cmd_install () {
    check_root
    load_metadata
    mod_blacklist_init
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
    printf "Blacklisted Modules  : "
    if ((${#G_M_MODULES_BLACKLIST[@]})); then
        printf "${C_BLUE}%s${C_RESET}\n" "${G_M_MODULES_BLACKLIST[0]}"

        for module in "${G_M_MODULES_BLACKLIST[@]:1}"; do
            printf "${C_BLUE}%23s%s${C_RESET}\n" '' "$module"
        done
    else
        printf "${C_BLUE}None${C_RESET}\n"
    fi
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

if [[ -n "$G_IS_PER_USER" ]]; then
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
fi


# Parse main args
case "$1" in
    # "i" is deprecated
    # TODO: Remove in 1.0.0
    i|install)
        cmd_install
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
