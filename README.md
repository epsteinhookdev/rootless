# rootless

Install **Steam** or **osu!(lazer)** on Linux without root/sudo. Everything goes into `~/.local`.

## Quick install

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/epsteinhookdev/rootless/main/install.sh)
```

You'll get a menu:

```
1) Steam
2) osu!
3) osu! (fallback - no FUSE, use if osu! closes on launch)
4) Steam + osu!
5) Uninstall osu! (all osu!/lazer installs)
```

Skip the menu:

```bash
curl -fsSL https://raw.githubusercontent.com/epsteinhookdev/rootless/main/install.sh | bash -s -- osu    # or: steam / osu-fallback / both / uninstall-osu
```

## How it works

| App | Method | Location |
|-----|--------|----------|
| Steam | Flatpak `--user` if `flatpak` exists, else official Steam bootstrap unpacked from the `.deb` (no dpkg needed) | `~/.local/share/Steam` |
| osu! | Official lazer AppImage (auto-falls back to extract-and-run if FUSE is missing) | `~/.local/share/osu-lazer` |

Launchers go in `~/.local/bin` (`steam`, `osu`) plus app-menu entries.

## Notes

- Native Steam needs your distro's 32-bit graphics drivers. If it won't launch, use Flatpak.
- If `~/.local/bin` isn't in your `PATH`, the script tells you what to add.

## Uninstall

osu!: pick option 5, or

```bash
curl -fsSL https://raw.githubusercontent.com/epsteinhookdev/rootless/main/install.sh | bash -s -- uninstall-osu -y          # keeps beatmaps/skins/scores
curl -fsSL https://raw.githubusercontent.com/epsteinhookdev/rootless/main/install.sh | bash -s -- uninstall-osu -y --purge  # deletes data too
```

It finds osu!/lazer in your home directory (this installer, AppImages in ~/Applications, ~/Downloads, ~/Desktop, AppImageLauncher, user Flatpak, osu-winello), shows the list, and asks before deleting. System-wide installs need root, so it only lists them.

Steam:

```bash
rm -rf ~/.local/share/Steam ~/.local/bin/steam ~/.local/share/applications/steam-rootless.desktop
flatpak uninstall --user com.valvesoftware.Steam   # if installed via Flatpak
```
