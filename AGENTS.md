# AGENTS.md — put this desktop on a new PC

This file is for an AI agent (and for a human who wants the short path).
Read it first. Then follow the steps in order.

## The goal

A fresh CachyOS (or Arch) machine should end up with the same desktop as the
owner's: Hyprland with Lua config, the Quickshell illogical-impulse shell,
the repo's extra scripts, user services, fonts and system rules.

The repo does **not** contain personal data, accounts, passwords, wallpapers
or machine hardware files. Those stay local. See "What cannot be copied" at
the end.

## Rules for the agent

1. Clone the repo to `~/hyprland`. Use that path. The live config symlinks and
   several docs assume it.
2. Run commands as the normal user, **not** root, except where this file shows
   `sudo`. Do not run `sudo bash install.sh` before the normal `./install.sh`.
3. Never overwrite a file in `~/.config` by hand. `./install.sh` links the
   repo into `~/.config` and keeps a timestamped backup of anything in the way.
4. If a command fails, stop and fix that step. Do not skip a step to make the
   remaining ones pass.
5. After the install, run the checks below and show the result to the user.
   A reboot is needed once, because udev, libinput and kernel modules reload
   only at boot.

## Steps, in order

### 1. Base system

Needs an Arch-family system (CachyOS, Arch, EndeavourOS) with Hyprland 0.56
or newer (Lua config era) and Quickshell. The easy base is end-4's
dots-hyprland:

```bash
git clone https://github.com/end-4/dots-hyprland ~/dots-hyprland
cd ~/dots-hyprland && ./setup install
```

Do not start Hyprland from this repo's config before the base exists: the
shell and the base layers are not in this repo.

### 2. This repo

```bash
git clone https://github.com/MatrixZockt/matrix-dotfiles ~/hyprland
cd ~/hyprland
make deps-dry     # optional: show what will be installed
make deps         # repo packages + 4 AUR fonts (uses pacman and paru)
./install.sh      # link .config/* into ~/.config, copy extras, enable user units
sudo ./install.sh # system files: extras/etc, extras/lib, systemd units, polkit, sbin helpers
make reload       # reload Hyprland with this config
make check        # must print: no config errors
make verify       # checks symlinks, binaries, fonts and units
```

If `make deps` fails because `paru` is missing, install `paru` from the
CachyOS/Arch repos first, or build the AUR fonts by hand.

If `sudo ./install.sh` asks for a password, it cannot run unattended. Ask the
user to type it, then run the command again. The script never prompts by
itself; it skips root steps with a note.

### 3. Reboot

Reboot once so udev rules, sysctl, libinput quirks and module options apply.
After the reboot run `make verify` again and open the desktop.

## Optional extras (not installed by default)

- `extras/optional/` holds the local llama-server unit and the dictation
  units. Copy them only if the user asks for local AI or dictation. The
  commands are in the README ("Optional extras").
- Wallpapers are not shipped. The selector starts empty; the user adds their
  own.

## Checking the result

`make verify` runs `scripts/verify-install.sh`. It checks:

- the repo lives at `~/hyprland` and key `~/.config` entries are symlinks into it
- runtime binaries exist (`qs`, `hyprctl`, `cliphist`, `matugen`, `cava`, ...)
- the four config fonts are visible to `fc-list`
- the repo's user units and timers are enabled
- helper scripts are in `~/.local/bin`
- `hyprctl configerrors` is empty (only when a Hyprland session is running)

Also useful: `make status` (git state) and `systemctl --user --failed`.

## What cannot be copied from the repo

These are deliberately not in git. Tell the user if they matter:

- **Accounts and app data:** Thunderbird, Discord, Brave/Chrome, WhatsApp,
  Claude, Freebuff, Signal, etc. Log in on the new PC and sync or restore from
  a backup.
- **Secrets:** API keys, tokens, `.env` files, SSH keys, keyrings, Bitwarden
  vaults.
- **Wallpapers and third-party art.**
- **Machine-specific files:** the laptop's speaker helper
  (`/usr/local/sbin/razer-blade-speakers`), the swap file and `/etc/fstab`
  layout, btrfs snapshots/limine settings, kernel parameters, backup drives
  and paths under `/var/backups`.
- **Per-machine state written by the shell at runtime:**
  `config.json`, lock-screen wallpaper pair, monitor/workspace files, startup
  app list, task manager and usage history. The shell recreates defaults on
  first run.
- **Some installed packages that are not in `make deps`:** `make deps` covers
  what the config calls directly. If the user wants the same extra apps
  (Discord, Brave, WhatsApp wrapper, Spotify, etc.), install them separately.

## How the repo is organized

| Path | What it is |
|---|---|
| `.config/hypr/` | Hyprland Lua config. `custom/` is the owner's layer; base is `hyprland/`. |
| `.config/quickshell/ii/` | Quickshell illogical-impulse shell and its scripts. |
| `.config/illogical-impulse/` | Shell settings and translations (live `config.json` is local). |
| `.config/wireplumber/` | PipeWire/WirePlumber audio rules. |
| `extras/bin/` | Helper scripts installed to `~/.local/bin`. |
| `extras/applications/`, `extras/icons/` | Desktop entries and icons. |
| `extras/systemd/user/` | User services, timers and slices installed by `./install.sh`. |
| `extras/etc/`, `extras/lib/`, `extras/sbin/` | System files installed by `sudo ./install.sh`. |
| `extras/optional/` | Not installed. Copy by hand if wanted. |
| `docs/FEATURES.md` | What every feature does and the file that implements it. |
| `docs/KEYBINDS.md` | Keybind cheat sheet. |
| `install.sh` | Idempotent installer. `--dry-run` shows the plan. |
| `scripts/install-deps.sh` | Package and font installer. |
| `scripts/verify-install.sh` | Post-install check (`make verify`). |

## Making changes later

Edit files in `~/hyprland` (they are live through the symlinks), then:

```bash
make reload                  # apply Hyprland changes
make save m="what changed"   # commit
make push                    # push to GitHub (only when the user asks)
```
