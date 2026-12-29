## About
Improvements for the Linux font rendering stack.

Includes tweaks for FreeType, Fontconfig, and other components. See
[Details](#details) for more information, and [Notes](#notes) for the list of
after-install recommendations and known issues with their possible mitigations.

**What it does?**
- Improves clarity of medium and small fonts.
- Ensures consistent rendering across displays with varying pixel densities.
- Keeps system components and fonts intact. Only rendering tweaks.

Visual comparison is available on the project's
[wiki page](https://github.com/maximilionus/lucidglyph/wiki/Comparison).

> Note that this project is just a collection of tweaks that reflect the
> author's vision on how font rendering should look like.
>
> Due to the nature of the rendering stack features used in this project being
> still experimental or even completely not supported by most of the Linux
> desktop environments (like proper gamma correction and blending), correct
> rendering cannot be guaranteed in some cases.


## Usage
### Install
Ensure that the components listed below are present in the system:
- FreeType version `2.7` or later is required.
    - version `2.15.0` is recommended for correct rendering of some fonts *(see
      [#20](https://github.com/maximilionus/lucidglyph/issues/20))*.
- Fontconfig version `2.2.98` or later is required.

Download the latest release from
[the releases page](https://github.com/maximilionus/lucidglyph/releases/latest)
_(Assets - Source code)_ and unpack it.

Open the terminal in the unpacked directory and execute the command below with
elevated permissions:

```sh
sudo ./lucidglyph.sh install
```

> See [User mode](#user-mode) for per-user installation.

Then reboot to apply the changes.

### Remove
Use the same script from the section above with elevated permissions:

```sh
sudo ./lucidglyph.sh remove
```

Then reboot to apply the changes.

### Upgrade
Follow the steps from the [Install](#install) section above and the script will
request user confirmation to allow the upgrade.

### User Mode
> **Warning**
>
> Experimental feature, expect things not to work as intended. User feedback is
> greatly appreciated.

User mode allows the project to be installed for the current user only, without
any need for elevated privileges (sudo) or system-wide changes.

To activate this mode, pass the `--user` (or `-u`) argument on main script run:
```sh
./lucidglyph.sh --user [COMMAND]
```

### Blacklist
Specific modules can be blacklisted individually, disabling the desired parts
of the project.

The blacklist should be provided through the `--blacklist` (`-b`) option when
calling the `install` command and will be automatically preserved between
updates. One `--blacklist` option can hold only one module name or glob pattern
provided in literal string format (single quotes).

You can get the names of the modules by inspecting the contents of the
`src/modules/` directory.

The below example will prevent modules from being installed in the respective
order:
- `src/modules/environment/lucidglyph-freetype-properties.conf`
- `src/modules/fontconfig/11-lucidglyph-grayscale.conf`

```sh
sudo ./lucidglyph.sh install \
    -b 'environment/*freetype-properties*' \
    -b 'fontconfig/*grayscale*'
```

### Nix
The repository is a flake with a NixOS module and a Home Manager module. Both
read the same `src/modules/` files that the script installs.

Use the NixOS module on NixOS. Use the Home Manager module on other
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

Modules are excluded with the `exclude` option, which takes the module names
from the [Blacklist](#blacklist) section without glob patterns:
```nix
fonts.lucidglyph.exclude = [ "fontconfig/11-lucidglyph-grayscale.conf" ];
```

The Home Manager module installs the Fontconfig rules to
`~/.config/fontconfig/conf.d`, the same directory as the [User Mode](#user-mode)
install, so the [Flatpak](#flatpak) notes apply to it too. It sets the
environment variables through `home.sessionVariables` for login shells and
`~/.config/environment.d` for graphical sessions started by systemd.

Log out and back in, or reboot, to apply the changes.


## Notes
### Font Recommendations
Below are two tables of fonts that are recommended (and not) for use with this
project. These are subjective and opinionated suggestions - lucidglyph does not
enforce any font substitution on its own.

Recommended:
| Serif      | Sans-serif           | Monospace        |
| :--------- | :------------------  | :--------------- |
| Noto Serif | Inter / Adwaita Sans | DejaVu Sans Mono |
|            | Noto Sans            | MesloLG / Menlo  |
|            |                      | JetBrains Mono   |

Not recommended:
> Fonts from this table are generally not recommended for usage due to poor
> legibility and improper geometry at small sizes after stem-darkening _(see
> [Details](#details))_.

| Serif      | Sans-serif           | Monospace        |
| :--------- | :------------------  | :--------------- |
|            |  Cantarell           |                  |


### Font Hinting
This project does not assign the hinting settings forcefully, only "suggesting"
the system to use the "Slight" hinting if no other option is set. This is the
intended behavior since hinting settings are usually really taste-dependent, so
the final choice was left to the end user.


### Flatpak
Flatpak provides a sandboxed environment for any software run through it, which
implies having a strict set of permissions. If the package maintainer fails to
configure the permissions properly, which is not a rare case, access to some
directories with important configuration files may be restricted.

After the [per-user](#user-mode) install, if you start noticing the differences
in font rendering between system and Flatpak software:

Execute the command below to check if the sandbox of the specific package has
access to the per-user font configuration directory. Replace `<PACKAGE-ID>` with
the real package name:
```sh
flatpak run --command=sh <PACKAGE-ID> \
    -c '[ ! -r "$HOME/.config/fontconfig" ] && echo "Access Denied"'
```

If the command above outputs "Access Denied" then you will have to manually
allow the sandbox to access the specified directory (read-only mode is
sufficient).

This can be done either for this specific package:
```sh
flatpak override --user --filesystem=xdg-config/fontconfig:ro <PACKAGE-ID>
```

Or create a global override that will affect all Flatpak software:
```sh
flatpak override --user --filesystem=xdg-config/fontconfig:ro
```

> Be careful since creating global overrides may brake some Flatpak software.

To revert this specific change, execute:
```sh
flatpak override --user --nofilesystem=xdg-config/fontconfig <PACKAGE-ID>
```

Alternatively, reset all the package permissions to defaults, also cleaning the
entry from `~/.local/share/flatpak/overrides/`, by executing:
```
flatpak override --user --reset <PACKAGE-ID>
```


### Chromium
Starting from version 133 (February 2025), Chromium now uses the self-written
replacement for FreeType called Fontations, as a new font system, with Skrifa
library being responsible for rendering in it.

Skrifa currently lacks any stem-darkening support[^1], which is one of the
crucial parts of the lucidglyph project _(see [Details](#details))_.

In Chromium `139.0.7258` the flag that was previously used to turn back the
FreeType rendering backend was completely removed[^2] with one of the
contributors stating that they _"...no longer intend to carry the FreeType
support."_[^3].

There's nothing more I can do here until the Fontations stack matures enough to
support the required functionality other than suggest switching your browser of
choice to any non-chromium-based one or make use of scaling and zoom features.

For the software that is still based on older Chromium versions, you can switch
to FreeType rendering in several ways:

**Command Line**  
Launch the software with the `--disable-features` flag:

```sh
$ <software> --disable-features=FontationsFontBackend
```

**Manual**  
1. Open this link: `chrome://flags/#enable-fontations-backend`.
2. Set the flag to `Disabled`.
3. Restart the browser by closing the window.

You can track the detailed progress on this issue
[here](https://github.com/maximilionus/lucidglyph/issues/18).


### GNOME
While GNOME does use the grayscale anti-aliasing method by default, there are a
few Linux distributions that change this setting to the sub-pixel method,
making the font rendering appear incorrect after the tweaks from this project.

To verify if the font anti-aliasing is configured properly:
1. Open the terminal.
2. Execute the command below to check and set the grayscale font anti-aliasing:
   ```bash
   [[ "$(gsettings get org.gnome.desktop.interface font-antialiasing)" != "'grayscale'" ]] \
       && gsettings set org.gnome.desktop.interface font-antialiasing grayscale
   ```

To revert the changes to a system defaults just execute this command:
```bash
gsettings reset org.gnome.desktop.interface font-antialiasing
```


### KDE Plasma
By default, the vanilla Plasma desktop environment does follow the Fontconfig
rules, including the anti-aliasing settings, but in some cases this behavior
gets overwritten, causing an improper font rendering due to misconfigured
anti-aliasing parameters.

The problem arises due to a regression in the KDE Plasma text rendering stack,
which forces an incorrect configuration when fractional scaling is used.

This issue is already being tracked[^4] on the KDE tracker but still requires a
manual intervention.

To fix it:
1. Open the System Settings
2. Go to the "Appearance & Style" - "Text & Fonts"
3. Ensure that "Sub-pixel rendering" is set to "None"


### Kitty Terminal
Rendering of some fonts dark (foreground) on light (background) _(aka light
themes)_ in Kitty may discard most of the applied stem-darkening _(see
[Details](#details))_ due to the nature of gamma correction. The lack of
darkening is easily visually detectable by very thin-appearing glyphs.

To remedy this issue, append this modified
[`text_composition_strategy`](https://sw.kovidgoyal.net/kitty/conf/#opt-kitty.text_composition_strategy)
parameter to Kitty's user configuration file:

```conf
text_composition_strategy 1.7 0
```

> Decrease or increase the value `1.7` to decrease or increase the emboldening
> effect, respectively.


### Sway Window Manager
Sway Window Manager does not respect global font anti-aliasing settings,
resulting in subpixel anti-aliasing being used instead of grayscale.

To remedy this issue, append the following content to your window manager
configuration file:

```conf
output * subpixel none
```

For a more detailed explanation of this entry, please refer to the official
SwayWM man page:

```shell
man --pager='less -p "output <name> subpixel"' sway-output
```


## Details
- Environment variables:
   - FreeType stem-darkening for `autofitter` (including custom darkening
     values), `type1`, `t1cid` and `cff` drivers. This feature improves
     visibility of the medium and small-sized fonts. Especially helpful on the
     low pixel density (LowPPI) outputs.
     [Basics Article](https://freetype.org/freetype2/docs/hinting/text-rendering-general.html)
     and
     [Usage Documentation](https://freetype.org/freetype2/docs/reference/ft2-properties.html#no-stem-darkening).

   - Disable synthesized bold fonts in Qt-based software. There is an issue
     that causes bold glyphs to appear heavy in variable fonts.
     Reports:
     [Red Hat Bugzilla](https://bugzilla.redhat.com/show_bug.cgi?id=2179854),
     [Fedora Tracker](https://pagure.io/fedora-kde/SIG/issue/461),
     [Qt Report](https://bugreports.qt.io/browse/QTBUG-112136).

- Rules for Fontconfig:
   - Enforce grayscale anti-aliasing (disable sub-pixel). Grayscale
     anti-aliasing should be enforced in the system to make the stem-darkening
     from the above work properly.

   - Suggest the client to use the "Slight" font hinting style, which is the
     preferred style for both preserving the original geometry and providing
     legibility. Only applied if the target system misses any hinting
     configuration.

   - Additional emboldening. This rule supplements the main FreeType
     stem-darkening on very small glyph sizes by utilizing the built-in
     emboldening feature of Fontconfig. There is a significant chance that some
     software may not support this feature.

   - Automatic icon-type font detection. Switches off the Fontconfig emboldening
     and hinting for such fonts to prevent glyphs from stem-darkening
     "over-emboldening".

   - Manual icon-type font detection that temporarily supplements the automatic
     mode. Same goal, targeted approach.

   - Reject usage of "Droid Sans" family for Japanese and Chinese characters
     and force the environment to use other fonts. Stem-darkening does not work
     well with this typeface, causing characters over-emboldening.


[^1]: https://github.com/googlefonts/fontations/issues/1407
[^2]: https://chromiumdash.appspot.com/commit/2fc1ae192a45eb6f1716e232dd1626317f8d299e
[^3]: https://github.com/googlefonts/fontations/pull/1496#issuecomment-3004330901
[^4]: https://bugs.kde.org/show_bug.cgi?id=501715
