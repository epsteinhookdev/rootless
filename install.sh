#!/usr/bin/env bash
# Rootless installer for Steam and osu!(lazer)
# Everything goes into your home directory. No sudo needed.
#
# Usage:
#   bash install.sh            # interactive menu
#   bash install.sh steam      # install Steam
#   bash install.sh osu        # install osu!
#   bash install.sh both       # install both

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
install_osu() {
  mkdirs
  info "Installing osu!(lazer) AppImage"
  local dir="$DATA_DIR/osu-lazer"
  mkdir -p "$dir"
  download "$OSU_APPIMAGE_URL" "$dir/osu.AppImage.part"
  mv "$dir/osu.AppImage.part" "$dir/osu.AppImage"
  chmod +x "$dir/osu.AppImage"
  download "$OSU_ICON_URL" "$ICON_DIR/osu-lazer.png" 2>/dev/null || warn "Icon download failed (harmless)."

  # Fall back to extract-and-run when FUSE isn't available (common without root)
  { printf '#!/usr/bin/env bash\nAPPIMAGE="%s/osu.AppImage"\n' "$dir"
    cat <<'EOF'
# Use FUSE only if /dev/fuse, fusermount AND libfuse.so.2 all exist; otherwise extract-and-run.
has_fuse2() {
  [ -e /dev/fuse ] || return 1
  command -v fusermount >/dev/null 2>&1 || command -v fusermount3 >/dev/null 2>&1 || return 1
  { /sbin/ldconfig -p 2>/dev/null || ldconfig -p 2>/dev/null; } | grep -q 'libfuse\.so\.2' && return 0
  ls /usr/lib*/libfuse.so.2* /lib*/libfuse.so.2* /usr/lib/*/libfuse.so.2* >/dev/null 2>&1
}
has_fuse2 || export APPIMAGE_EXTRACT_AND_RUN=1
exec "$APPIMAGE" "$@"
EOF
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
  ok "osu! installed. Run: osu (it updates itself)"
}

# ---------- menu ----------
menu() {
  local tty=/dev/tty choice
  [ -r "$tty" ] || die "No terminal for the menu. Pass an option: steam | osu | both"
  cat <<EOF

  Rootless game installer
  -----------------------
  1) Steam
  2) osu!
  3) Both
  q) Quit

EOF
  printf 'Choose [1/2/3/q]: '
  read -r choice < "$tty"
  case "$choice" in
    1) install_steam ;;
    2) install_osu ;;
    3) install_steam; install_osu ;;
    q|Q) exit 0 ;;
    *) die "Invalid choice: $choice" ;;
  esac
}

case "${1:-}" in
  steam|1) install_steam ;;
  osu|2)   install_osu ;;
  both|3)  install_steam; install_osu ;;
  "")      menu ;;
  -h|--help) sed -n '2,10p' "$0" ;;
  *) die "Unknown option: $1 (use steam | osu | both)" ;;
esac
path_hint
