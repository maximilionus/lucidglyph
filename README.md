## About
Improvements for the Linux font rendering stack.

Includes tweaks for FreeType, Fontconfig, and other components. See
[Details](#details) for what is tweaked, and [Notes](#notes) for post-install
recommendations and known issues with possible workarounds.

**What it does?**
- Improves clarity of medium and small fonts.
- Ensures consistent rendering across displays with varying pixel densities.
- Keeps system components and fonts intact. Only rendering tweaks.

Visual comparison is available on the project's
[wiki page](https://github.com/maximilionus/lucidglyph/wiki/Comparison).

> Note that this project is just a collection of tweaks that reflect the
> author's vision of how font rendering should look.
>
> Some of the rendering stack features used here are still experimental or not
> supported by some Linux desktop environments, software, or GUI libraries, so
> correct rendering cannot be guaranteed in some cases.


## Usage
### Install
Make sure the following components are present:
- FreeType version `2.7` or later is required.
    - version `2.15.0` is recommended for correct rendering of some fonts *(see
      [#20](https://github.com/maximilionus/lucidglyph/issues/20))*.
- Fontconfig version `2.2.98` or later is required.

Download the latest release from
[the releases page](https://github.com/maximilionus/lucidglyph/releases/latest)
_(Assets - Source code)_ and unpack it.

Open a terminal in the unpacked directory and run the command below with
elevated permissions:

```sh
sudo ./lucidglyph.sh install
```

> See [User mode](#user-mode) for per-user installation.

Then reboot to apply the changes.

### Remove
Run the same command with elevated permissions:

```sh
sudo ./lucidglyph.sh remove
```

Then reboot to apply the changes.

### Upgrade
Follow the [Install](#install) steps; the script will ask for confirmation
before upgrading.

### Configure
Run the interactive configuration wizard:

```sh
sudo ./lucidglyph.sh install --interactive
```

The wizard asks about the installation options step by step: the installation
mode (system-wide or per-user), the FreeType stem darkening parameters (with
a visual graph; adjust the control points with the arrow keys), which modules
to install, the environment variables install method and the extra modules.
Upon confirming the summary, the installation runs right away.

The stem darkening editor has a safe mode (on by default; toggle it with the
`s` key) that keeps the curve's Y values non-increasing: the Y value of each
control point is never allowed to exceed the Y value of the preceding one.

The other [OPTIONS](#usage) can be passed alongside the `--interactive` (`-i`)
flag; they serve as the wizard's initial values.

### Nix
Use the NixOS module on NixOS, or the Home Manager module on other
distributions.

Add the flake to your inputs:
```nix
inputs.lucidglyph.url = "github:maximilionus/lucidglyph";
```

> Append a release tag to the URL (`github:maximilionus/lucidglyph/<tag>`) to
> get updates only on new releases. Releases up to `0.16.1` do not include the
> flake.

NixOS:
```nix
{ inputs, ... }:
{
  imports = [ inputs.lucidglyph.nixosModules.default ];
  fonts.lucidglyph.enable = true;
}
```

Home Manager:
```nix
{ inputs, ... }:
{
  imports = [ inputs.lucidglyph.homeModules.default ];
  fonts.lucidglyph.enable = true;
}
```

Without flakes, import `nix/nixos.nix` or `nix/home.nix` from a copy of this
repository.

Modules are excluded with the `exclude` option, which takes module names from
the [Blacklist](#blacklist) section, without glob patterns:
```nix
fonts.lucidglyph.exclude = [ "fontconfig/11-lucidglyph-grayscale.conf" ];
```

The Home Manager module installs the Fontconfig rules to
`~/.config/fontconfig/conf.d`, the same directory as the [User Mode](#user-mode)
install, so the [Flatpak](#flatpak) notes apply to it too.

Reboot to apply the changes.

### User Mode
> **Warning**
>
> Experimental feature - expect things not to work as intended. User feedback is
> greatly appreciated.

User mode installs the project for the current user only, without elevated
privileges (sudo) or system-wide changes.

To activate it, pass the `--user` (or `-u`) argument when running the main
script:
```sh
./lucidglyph.sh --user [COMMAND]
```

### Blacklist
Specific modules can be blacklisted individually to disable the corresponding
parts of the project.

Pass comma-separated module names or glob patterns to the `--blacklist` (`-b`)
option when calling the `install` command. The blacklist is automatically
preserved between updates. Provide patterns as literal strings (single quotes)
to prevent shell expansion of wildcard characters.

You can find the module names in the `src/modules/` directory.

For example, to skip these two modules:
- `src/modules/environment/lucidglyph-freetype-properties.conf`
- `src/modules/fontconfig/11-lucidglyph-grayscale.conf`

```sh
sudo ./lucidglyph.sh install \
    -b 'environment/*freetype-properties*,fontconfig/*grayscale*'
```

### Environment Method
Environment variables are installed through systemd's
[environment.d](https://www.freedesktop.org/software/systemd/man/environment.d.html)
on systemd systems, which the installer detects automatically; on other
systems, the classic mechanism is used (`/etc/environment`, or the shell
profile in [User Mode](#user-mode)). See
[Environment Variables](#environment-variables) for details.

To pick the method explicitly, pass it to the `--env-method` option when
running the `install` command:
- `classic` - `/etc/environment` in system mode, the shell profile in user
  mode.
- `profile.d` - `/etc/profile.d/lucidglyph.sh`; system mode only.
- `systemd` - environment.d drop-in files.

```sh
sudo ./lucidglyph.sh install --env-method classic
```

The chosen method is preserved between project updates: subsequent
installations reuse it unless `--env-method` is provided again.

### Stem Darkening
The FreeType stem darkening parameters can be set manually with the `--darkening`
option when calling the `install` command. It takes eight comma-separated
values — the `x1,y1,x2,y2,x3,y3,x4,y4` control points of the darkening curve
(see the [FreeType documentation](https://freetype.org/freetype2/docs/reference/ft2-properties.html)).

```sh
sudo ./lucidglyph.sh install --darkening '500,400,1000,400,2500,400,4000,0'
```

The X values must be non-decreasing; the Y values must not exceed 500.

The chosen parameters are preserved between project updates: subsequent
installations reuse them unless `--darkening` is provided again.

Alternatively, adjust the curve interactively with the `install
--interactive` wizard (see [Configure](#configure)).

### Extra Modules
Extra modules are optional add-ons that integrate the project with external
ecosystems. They are opt-in: pass a comma-separated list of module names to
the `--extra` (`-e`) option when calling the `install` command. Unknown module
names are skipped with a warning.

For example, to install the `flatpak` extra module:
```sh
sudo ./lucidglyph.sh install --extra flatpak
```

Currently available:
- `flatpak` - exposes the Fontconfig rules to Flatpak sandboxes. In system
  mode, the rules are duplicated to a dedicated directory that is exposed to
  every sandbox; in per-user mode, the sandbox is granted read access to
  `~/.config/fontconfig`. See the [Flatpak](#flatpak) note.


## Notes
### Font Recommendations
These tables are subjective suggestions - lucidglyph does not enforce any font
substitution on its own.

Recommended:
| Serif      | Sans-serif           | Monospace        |
| :--------- | :------------------  | :--------------- |
| Noto Serif | Inter / Adwaita Sans | DejaVu Sans Mono |
|            | Noto Sans            | MesloLG / Menlo  |
|            |                      | JetBrains Mono   |

Not recommended:
> Generally not recommended due to poor legibility and improper geometry at
> small sizes after stem-darkening _(see [Details](#details))_.

| Serif      | Sans-serif           | Monospace        |
| :--------- | :------------------  | :--------------- |
|            |  Cantarell           |                  |


### Font Hinting
This project does not force hinting settings - it only suggests the "Slight"
hinting style if no other option is set.


### Flatpak
Flatpak apps run in a sandbox with strict permissions, and package maintainers
do not always grant access to configuration directories. After a
[per-user](#user-mode) install, font rendering may therefore differ between
system and Flatpak software.

To check whether a package can read the per-user font configuration directory,
replace `<PACKAGE-ID>` with the package name and run:
```sh
flatpak run --command=sh <PACKAGE-ID> \
    -c '[ ! -r "$HOME/.config/fontconfig" ] && echo "Access Denied"'
```

If it prints "Access Denied", manually allow the sandbox to access that
directory (read-only is sufficient).

For this package only:
```sh
flatpak override --user --filesystem=xdg-config/fontconfig:ro <PACKAGE-ID>
```

Or as a global override for all Flatpak software:
```sh
flatpak override --user --filesystem=xdg-config/fontconfig:ro
```

> Be careful: global overrides may break some Flatpak software.

To revert the change for a single package:
```sh
flatpak override --user --nofilesystem=xdg-config/fontconfig <PACKAGE-ID>
```

Or to reset all permissions for the package (this also removes the entry from
`~/.local/share/flatpak/overrides/`):
```
flatpak override --user --reset <PACKAGE-ID>
```

The optional `flatpak` extra module ([`--extra`](#extra-modules)) automates
this. In system-wide mode, it installs the Fontconfig rules to a dedicated
directory (`/var/lib/lucidglyph/flatpak`, which Flatpak does not reserve) that
is exposed to every Flatpak sandbox, and creates a global override that points
`FONTCONFIG_FILE` to a wrapper configuration. The wrapper loads the sandbox's
original configuration first, followed by the lucidglyph rules, so that the
sandbox defaults are preserved. In per-user mode, the rules already live in
`~/.config/fontconfig`, so the extra module only grants the sandbox read access
to that directory through a user override.


### Chromium
Starting with version 133 (February 2025), Chromium replaced FreeType with
Fontations as its font system, using the Skrifa library for rendering.

Skrifa currently lacks stem-darkening support[^1], which is a crucial part of
lucidglyph _(see [Details](#details))_.

In Chromium `139.0.7258`, the flag that previously switched back to the FreeType
rendering backend was removed[^2], with one of the contributors stating that
they _"...no longer intend to carry the FreeType support."_[^3]

Nothing more can be done here until the Fontations stack supports the required
functionality. Until then, consider switching to a non-Chromium-based browser or
using scaling and zoom features.

For software still based on older Chromium versions, you can switch to FreeType
rendering in several ways:

**Command Line**  
Launch the software with the `--disable-features` flag:

```sh
$ <software> --disable-features=FontationsFontBackend
```

**Manual**  
1. Open this link: `chrome://flags/#enable-fontations-backend`.
2. Set the flag to `Disabled`.
3. Restart the browser by closing the window.

You can track the progress in [issue #18](https://github.com/maximilionus/lucidglyph/issues/18).


### GNOME
GNOME uses grayscale anti-aliasing by default, but some distributions switch it
to sub-pixel, which makes font rendering look incorrect with the tweaks from
this project.

To check the setting and restore grayscale anti-aliasing:
```bash
[[ "$(gsettings get org.gnome.desktop.interface font-antialiasing)" != "'grayscale'" ]] \
    && gsettings set org.gnome.desktop.interface font-antialiasing grayscale
```

To revert to the system default:
```bash
gsettings reset org.gnome.desktop.interface font-antialiasing
```


### KDE Plasma
Vanilla Plasma follows Fontconfig rules, including the anti-aliasing settings,
but a regression in the KDE text rendering stack overrides them with incorrect
anti-aliasing settings when fractional scaling is used.

The issue is already tracked on the KDE bug tracker[^4] but still requires
manual intervention.

To fix it:
1. Open the System Settings
2. Go to the "Appearance & Style" - "Text & Fonts"
3. Ensure that "Sub-pixel rendering" is set to "None"


### Kitty Terminal
With light themes _(dark text on a light background)_, Kitty may discard most
of the applied stem-darkening _(see [Details](#details))_ due to gamma
correction. The glyphs will look noticeably thin.

To fix this, append this modified
[`text_composition_strategy`](https://sw.kovidgoyal.net/kitty/conf/#opt-kitty.text_composition_strategy)
parameter to your Kitty configuration:

```conf
text_composition_strategy 1.7 0
```

> Increase or decrease the value `1.7` to make the emboldening effect stronger
> or weaker, respectively.


### Sway Window Manager
Sway does not respect the global font anti-aliasing setting, so sub-pixel
anti-aliasing is used instead of grayscale.

To fix it, append the following to your window manager configuration:

```conf
output * subpixel none
```

For a detailed explanation, see the `sway-output` man page:

```shell
man --pager='less -p "output <name> subpixel"' sway-output
```


### Environment Variables
When systemd is running as PID 1 (version `233` or later), the environment
variable modules are installed as
[environment.d](https://www.freedesktop.org/software/systemd/man/environment.d.html)
drop-in files:

- System mode: `/etc/environment.d`
- [User mode](#user-mode): `~/.config/environment.d`

Otherwise the classic mechanism is used: `/etc/environment` in system mode, and
the shell profile (`~/.profile`, `~/.bash_profile`, ...) in user mode.

The systemd user manager sources these files for the processes it starts, so log
out and back in to apply the changes. Sessions that are not started by the user
manager, such as a TTY login on a system without a display manager, do not
inherit them _(see
[systemd#7641](https://github.com/systemd/systemd/issues/7641))_.

To pick the install method explicitly, see
[Environment Method](#environment-method).


## Details
- Environment variables:
   - FreeType stem-darkening for the `autofitter` (including custom darkening
     values), `type1`, `t1cid` and `cff` drivers. Improves the visibility of
     medium and small fonts, especially on low-PPI displays.
     [Basics Article](https://freetype.org/freetype2/docs/hinting/text-rendering-general.html)
     and
     [Usage Documentation](https://freetype.org/freetype2/docs/reference/ft2-properties.html#no-stem-darkening).

   - Disables synthesized bold fonts in Qt-based software due to an issue that
     makes bold glyphs appear heavy in variable fonts.
     Reports:
     [Red Hat Bugzilla](https://bugzilla.redhat.com/show_bug.cgi?id=2179854),
     [Fedora Tracker](https://pagure.io/fedora-kde/SIG/issue/461),
     [Qt Report](https://bugreports.qt.io/browse/QTBUG-112136).

- Rules for Fontconfig:
   - Enforces grayscale anti-aliasing (disables sub-pixel) so that
     stem-darkening works properly.

   - Suggests the "Slight" hinting style, which preserves the original geometry
     while keeping fonts legible. Only applied when the system has no hinting
     configuration of its own.

   - Additional emboldening at very small glyph sizes, supplementing FreeType
     stem-darkening via Fontconfig's built-in emboldening. Some software may
     not support this feature.

   - Automatic icon-type font detection: disables Fontconfig emboldening and
     hinting for such fonts to prevent over-emboldening.

   - Manual icon-type font detection for specific fonts, supplementing the
     automatic mode. Same goal, targeted approach.

   - Rejects the "Droid Sans" family for Japanese and Chinese characters in
     favor of other fonts: stem-darkening does not suit this typeface and causes
     over-emboldening.


[^1]: https://github.com/googlefonts/fontations/issues/1407
[^2]: https://chromiumdash.appspot.com/commit/2fc1ae192a45eb6f1716e232dd1626317f8d299e
[^3]: https://github.com/googlefonts/fontations/pull/1496#issuecomment-3004330901
[^4]: https://bugs.kde.org/show_bug.cgi?id=501715
