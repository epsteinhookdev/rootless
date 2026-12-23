#!/usr/bin/env bash
# Rootless installer for Steam and osu!(lazer)
# Everything goes into your home directory. No sudo needed.
#
# Usage:
#   bash install.sh            # interactive menu
#   bash install.sh steam      # install Steam
#   bash install.sh osu        # install osu!
#   bash install.sh osu-fallback   # osu! without FUSE (if it closes on launch)
#   bash install.sh both       # install both
#   bash install.sh uninstall-osu [-y] [--purge]
#                              # remove all osu!/lazer installs in $HOME
#                              # (--purge also deletes beatmaps/skins/scores)

set -euo pipefail

BIN_DIR="${XDG_BIN_HOME:-$HOME/.local/bin}"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}"
APPS_DIR="$DATA_DIR/applications"
ICON_DIR="$DATA_DIR/icons/hicolor/256x256/apps"

STEAM_DEB_URL="https://repo.steampowered.com/steam/archive/stable/steam_latest.deb"
OSU_APPIMAGE_URL="https://github.com/ppy/osu/releases/latest/download/osu.AppImage"
OSU_ICON_URL="https://raw.githubusercontent.com/ppy/osu/master/assets/lazer.png"

c_info=$'\e[1;34m'; c_ok=$'\e[1;32m'; c_warn=$'\e[1;33m'; c_err=$'\e[1;31m'; c_off=$'\e[0m'
info() { printf '%s==>%s %s\n' "$c_info" "$c_off" "$*"; }
ok()   { printf '%s ok%s %s\n' "$c_ok" "$c_off" "$*"; }
warn() { printf '%s !!%s %s\n' "$c_warn" "$c_off" "$*" >&2; }
die()  { printf '%serr%s %s\n' "$c_err" "$c_off" "$*" >&2; exit 1; }

have() { command -v "$1" >/dev/null 2>&1; }

[ "$(id -u)" -eq 0 ] && die "Don't run this as root. It installs into your home directory."
[ "$(uname -s)" = "Linux" ] || die "Linux only."
[ "$(uname -m)" = "x86_64" ] || die "x86_64 only (Steam and osu! builds are 64-bit x86)."

download() { # url dest
  if have curl; then curl -fL --progress-bar -o "$2" "$1"
  elif have wget; then wget -q --show-progress -O "$2" "$1"
  else die "Need curl or wget."; fi
}

mkdirs() { mkdir -p "$BIN_DIR" "$APPS_DIR" "$ICON_DIR"; }

path_hint() {
  case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *) warn "$BIN_DIR is not in your PATH. Add this to ~/.bashrc:"
       echo "    export PATH=\"$BIN_DIR:\$PATH\"" ;;
  esac
}

refresh_menu() { have update-desktop-database && update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true; }

# ---------- deb extraction without dpkg/root ----------
extract_deb_data() { # deb outdir
  local deb="$1" out="$2" tmp
  tmp="$(mktemp -d)"
  if have dpkg-deb; then
    dpkg-deb -x "$deb" "$out"; rm -rf "$tmp"; return
  elif have bsdtar; then
    (cd "$tmp" && bsdtar -xf "$deb")
  elif have ar; then
    (cd "$tmp" && ar x "$deb")
  elif have python3; then
    python3 - "$deb" "$tmp" <<'PY'
import sys, os
deb, out = sys.argv[1], sys.argv[2]
with open(deb, 'rb') as f:
    assert f.read(8) == b'!<arch>\n', 'not an ar archive'
    while True:
        h = f.read(60)
        if len(h) < 60: break
        name = h[:16].decode().strip().rstrip('/')
        size = int(h[48:58].decode().strip())
        data = f.read(size)
        if size % 2: f.read(1)
        with open(os.path.join(out, os.path.basename(name)), 'wb') as o:
            o.write(data)
PY
  else
    rm -rf "$tmp"; die "Need one of: dpkg-deb, bsdtar, ar, python3 to unpack the Steam package."
  fi
  local data; data="$(ls "$tmp"/data.tar.* 2>/dev/null | head -n1)"
  [ -n "$data" ] || { rm -rf "$tmp"; die "data.tar not found in Steam package."; }
  mkdir -p "$out"; tar -xf "$data" -C "$out"
  rm -rf "$tmp"
}

# ---------- Steam ----------
install_steam_flatpak() {
  info "Installing Steam via Flatpak (--user)"
  flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
  flatpak install --user -y flathub com.valvesoftware.Steam
  cat > "$BIN_DIR/steam" <<'EOF'
#!/usr/bin/env bash
exec flatpak run com.valvesoftware.Steam "$@"
EOF
  chmod +x "$BIN_DIR/steam"
  ok "Steam installed (Flatpak). Run: steam"
}

install_steam_native() {
  info "Installing Steam natively into $DATA_DIR/Steam"
  local tmp; tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' RETURN
  download "$STEAM_DEB_URL" "$tmp/steam.deb"
  extract_deb_data "$tmp/steam.deb" "$tmp/root"

  local boot; boot="$(find "$tmp/root" -name 'bootstraplinux_*.tar.xz' | head -n1)"
  [ -n "$boot" ] || die "Steam bootstrap archive not found in package."

  mkdir -p "$DATA_DIR/Steam"
  tar -xJf "$boot" -C "$DATA_DIR/Steam"

  local icon; icon="$(find "$tmp/root" -path '*256x256*' -name 'steam.png' | head -n1)"
  [ -n "$icon" ] && cp "$icon" "$ICON_DIR/steam.png"

  cat > "$BIN_DIR/steam" <<EOF
#!/usr/bin/env bash
export STEAM_RUNTIME=1
exec "$DATA_DIR/Steam/steam.sh" "\$@"
EOF
  chmod +x "$BIN_DIR/steam"

  cat > "$APPS_DIR/steam-rootless.desktop" <<EOF
[Desktop Entry]
Name=Steam
Comment=Application for managing and playing games on Steam
Exec=$BIN_DIR/steam %U
Icon=steam
Terminal=false
Type=Application
Categories=Network;FileTransfer;Game;
MimeType=x-scheme-handler/steam;x-scheme-handler/steamlink;
EOF
  refresh_menu
  ok "Steam installed. Run: steam (first launch downloads ~300 MB of updates)"
  warn "Native Steam needs 32-bit graphics drivers (i386 Mesa/NVIDIA libs) from your distro."
  warn "If Steam won't start, ask an admin to install them, or install Flatpak and re-run this."
}

install_steam() {
  mkdirs
  if have flatpak; then install_steam_flatpak; else
    warn "Flatpak not found, using native bootstrap instead."
    install_steam_native
  fi
}

# ---------- osu! ----------
# AppImage needs glibc >= 2.34; on older distros use Flatpak (ships its own).
old_glibc() {
  local v; v="$(getconf GNU_LIBC_VERSION 2>/dev/null | awk '{print $2}')"
  [ -n "$v" ] && [ "$(printf '%s\n2.34\n' "$v" | sort -V | head -n1)" != "2.34" ]
}

install_osu_flatpak() {
  info "Old glibc: installing osu! via Flatpak (--user, unofficial Flathub package)"
  flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
  flatpak install --user -y flathub sh.ppy.osu
  printf '#!/usr/bin/env bash\nexec flatpak run sh.ppy.osu "$@"\n' > "$BIN_DIR/osu"
  chmod +x "$BIN_DIR/osu"
  # Flatpak adds its own menu entry; drop the AppImage one
  rm -f "$APPS_DIR/osu-lazer.desktop"
  rm -rf "$DATA_DIR/osu-lazer"
  ok "osu! installed (Flatpak). Run: osu"
}

# install_osu [normal|fallback]
#   normal   - runs the AppImage directly (needs FUSE 2)
#   fallback - always uses extract-and-run (no FUSE needed, slower start)
install_osu() {
  local mode="${1:-normal}"
  mkdirs
  if old_glibc; then
    have flatpak || die "glibc is older than 2.34 and Flatpak is missing; the osu! AppImage can't run here."
    install_osu_flatpak; return
  fi
  info "Installing osu!(lazer) AppImage ($mode mode)"
  local dir="$DATA_DIR/osu-lazer"
  mkdir -p "$dir"
  download "$OSU_APPIMAGE_URL" "$dir/osu.AppImage.part"
  mv "$dir/osu.AppImage.part" "$dir/osu.AppImage"
  chmod +x "$dir/osu.AppImage"
  download "$OSU_ICON_URL" "$ICON_DIR/osu-lazer.png" 2>/dev/null || warn "Icon download failed (harmless)."

  {
    echo '#!/usr/bin/env bash'
    [ "$mode" = fallback ] && echo 'export APPIMAGE_EXTRACT_AND_RUN=1'
    printf 'exec "%s/osu.AppImage" "$@"\n' "$dir"
  } > "$BIN_DIR/osu"
  chmod +x "$BIN_DIR/osu"

  cat > "$APPS_DIR/osu-lazer.desktop" <<EOF
[Desktop Entry]
Name=osu!
Comment=Rhythm is just a *click* away
Exec=$BIN_DIR/osu %U
Icon=osu-lazer
Terminal=false
Type=Application
Categories=Game;
MimeType=application/x-osu-beatmap-archive;application/x-osu-skin-archive;x-scheme-handler/osu;
StartupWMClass=osu!
EOF
  refresh_menu
  ok "osu! installed ($mode). Run: osu"
  [ "$mode" = normal ] && info "If it closes instantly, re-run and pick 'osu! (fallback)'."
  return 0
}

# ---------- osu! uninstall ----------
ask_yn() { # prompt -> 0 if yes. No terminal = no.
  local a=""
  { : < /dev/tty; } 2>/dev/null || return 1
  printf '%s [y/N]: ' "$1"; read -r a < /dev/tty || return 1
  case "$a" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}

uninstall_osu() {
  local purge=0 yes=0 arg
  for arg in "$@"; do
    case "$arg" in --purge) purge=1 ;; -y|--yes) yes=1 ;; esac
  done

  info "Looking for osu! / osu!lazer installs in your home directory"
  local -a targets=() data=() p
  add() { for p in "$@"; do { [ -e "$p" ] || [ -L "$p" ]; } && targets+=("$p"); done; return 0; }
  add_data() { for p in "$@"; do [ -e "$p" ] && data+=("$p"); done; return 0; }

  shopt -s nullglob nocaseglob
  # This installer + manual AppImage installs
  add "$DATA_DIR/osu-lazer" "$BIN_DIR"/osu "$BIN_DIR"/osu-lazer* "$BIN_DIR"/osu.AppImage "$BIN_DIR"/osu\!*
  add "$HOME/Applications"/osu*.AppImage "$HOME/.local/share/AppImage"/osu*.AppImage \
      "$HOME/Downloads"/osu*.AppImage "$HOME/Desktop"/osu*.AppImage "$HOME"/osu*.AppImage
  # Menu entries + icons (ours, AppImageLauncher/appimaged, flatpak exports)
  add "$APPS_DIR"/osu*.desktop "$APPS_DIR"/appimagekit*osu*.desktop "$APPS_DIR"/sh.ppy.osu*.desktop \
      "$HOME/Desktop"/osu*.desktop
  while IFS= read -r -d '' p; do targets+=("$p"); done < <(
    find "$DATA_DIR/icons" \( -iname 'osu-lazer*' -o -iname 'osu!*' -o -iname 'appimagekit*osu*' \) -print0 2>/dev/null)
  # osu! stable via osu-winello / wine wrappers
  add "$BIN_DIR"/osu-wine "$DATA_DIR/osuconfig" "$DATA_DIR/wineprefixes/osu-wineprefix"
  add "$HOME/.cache"/osu*
  # User data (beatmaps, skins, scores) - only with confirmation or --purge
  add_data "$DATA_DIR/osu" "$HOME/.var/app/sh.ppy.osu" "$DATA_DIR/osu-wine"
  shopt -u nullglob nocaseglob

  # Flatpak (user)
  local flat_user=0
  if have flatpak && flatpak info --user sh.ppy.osu >/dev/null 2>&1; then flat_user=1; fi

  if [ ${#targets[@]} -eq 0 ] && [ ${#data[@]} -eq 0 ] && [ $flat_user -eq 0 ]; then
    ok "No osu! installs found in your home directory."
  else
    [ $flat_user -eq 1 ] && echo "  flatpak (user): sh.ppy.osu"
    for p in "${targets[@]}"; do echo "  $p"; done
    [ ${#data[@]} -gt 0 ] && { echo "  data (kept unless you say yes / --purge):"; for p in "${data[@]}"; do echo "    $p"; done; }

    if [ $yes -eq 1 ] || ask_yn "Remove the installs listed above?"; then
      pkill -x 'osu!' 2>/dev/null || true
      pgrep -f 'osu\.AppImage' >/dev/null 2>&1 && pkill -f 'osu\.AppImage' 2>/dev/null || true
      [ $flat_user -eq 1 ] && { flatpak uninstall --user -y sh.ppy.osu && ok "removed flatpak sh.ppy.osu" || warn "flatpak uninstall failed"; }
      for p in "${targets[@]}"; do rm -rf -- "$p" && ok "removed $p" || warn "couldn't remove $p"; done
      if [ ${#data[@]} -gt 0 ] && { [ $purge -eq 1 ] || ask_yn "Also delete osu! DATA (beatmaps, skins, scores)? This can't be undone."; }; then
        for p in "${data[@]}"; do rm -rf -- "$p" && ok "removed $p" || warn "couldn't remove $p"; done
      fi
      refresh_menu
    else
      info "Nothing removed."
    fi
  fi

  # System-wide installs need root - report only
  local -a sys=()
  for p in /usr/bin/osu-lazer /usr/bin/osu /usr/local/bin/osu /opt/osu* /opt/osu-lazer /usr/share/applications/osu*.desktop; do
    [ -e "$p" ] && sys+=("$p")
  done
  have flatpak && flatpak info --system sh.ppy.osu >/dev/null 2>&1 && sys+=("flatpak (system): sh.ppy.osu")
  have snap && snap list 2>/dev/null | grep -qi '^osu' && sys+=("snap: osu")
  if [ ${#sys[@]} -gt 0 ]; then
    warn "These are system-wide and need root to remove (use your package manager):"
    for p in "${sys[@]}"; do echo "    $p" >&2; done
  fi
  return 0
}

# ---------- menu ----------
menu() {
  local tty=/dev/tty choice
  [ -r "$tty" ] || die "No terminal for the menu. Pass an option: steam | osu | osu-fallback | both | uninstall-osu"
  cat <<EOF

  Rootless game installer
  -----------------------
  1) Steam
  2) osu!
  3) osu! (fallback - no FUSE, use if osu! closes on launch)
  4) Steam + osu!
  5) Uninstall osu! (all osu!/lazer installs)
  q) Quit

EOF
  printf 'Choose [1-5/q]: '
  read -r choice < "$tty"
  case "$choice" in
    1) install_steam ;;
    2) install_osu normal ;;
    3) install_osu fallback ;;
    4) install_steam; install_osu normal ;;
    5) uninstall_osu; exit 0 ;;
    q|Q) exit 0 ;;
    *) die "Invalid choice: $choice" ;;
  esac
}

case "${1:-}" in
  steam|1)                     install_steam ;;
  osu|2)                       install_osu normal ;;
  osu-fallback|osu-fall|3)     install_osu fallback ;;
  both|4)                      install_steam; install_osu normal ;;
  uninstall-osu|uninstall|5)   shift; uninstall_osu "$@"; exit 0 ;;
  "")                          menu ;;
  -h|--help)                   sed -n '2,13p' "$0" ;;
  *) die "Unknown option: $1 (use steam | osu | osu-fallback | both | uninstall-osu)" ;;
esac
path_hint
