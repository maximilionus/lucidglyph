#!/usr/bin/env bash
# Runs all tests inside a throwaway Debian, Fedora or Arch Linux container:
# installs the test dependencies, lints the modules, then tests the script in
# system mode as root, in system mode with the profile.d environment method,
# and in per-user mode as a new regular user.
#
# CI runs this in each container. To run it locally with Docker:
#
#   docker run --rm -v "$PWD:/src:ro" debian:stable /src/tests/run-container.sh
#
# Images: debian:stable, fedora:latest, archlinux:latest (x86_64 only).
#
# Usage: tests/run-container.sh

set -euo pipefail

src="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ ! -f /.dockerenv && -z "${CI:-}" ]]; then
    echo "Refusing to run outside a container: this installs packages and lucidglyph." >&2
    exit 1
fi

# shellcheck source=/dev/null # present at run time in the container
. /etc/os-release
echo "# $PRETTY_NAME"
case "$ID" in
debian)
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq fontconfig fonts-dejavu-core fonts-font-awesome \
        fonts-droid-fallback libxml2-utils > /dev/null
    ;;
fedora)
    dnf install -y -q fontconfig dejavu-sans-fonts fontawesome-fonts-all \
        google-droid-sans-fonts libxml2 shadow-utils util-linux > /dev/null
    ;;
arch)
    # The download sandbox fails in some containers; it is not needed here.
    pacman -Syu --noconfirm --needed --disable-sandbox -q fontconfig ttf-dejavu \
        ttf-font-awesome libxml2 > /dev/null
    ;;
*)
    echo "Unsupported distribution: $ID" >&2
    exit 1
    ;;
esac
echo "# $(fc-match --version 2>&1)"

# Work on a copy that the test user can read, without touching the source.
work=/tmp/lucidglyph
rm -rf "$work"
cp -r "$src" "$work"
chmod -R a+rX "$work"

echo "# Lint"
"$work/tests/lint-modules.sh"

echo "# System mode"
LUCIDGLYPH_TEST_INSTALL=1 "$work/tests/run-script.sh" system

echo "# System mode, profile.d environment method"
LUCIDGLYPH_TEST_INSTALL=1 "$work/tests/run-script.sh" system profile.d

echo "# Per-user mode"
id lucidglyph-test > /dev/null 2>&1 || useradd -m lucidglyph-test
home="$(getent passwd lucidglyph-test | cut -d: -f6)"
runuser -u lucidglyph-test -- env -i HOME="$home" PATH="$PATH" LUCIDGLYPH_TEST_INSTALL=1 \
    "$work/tests/run-script.sh" user
