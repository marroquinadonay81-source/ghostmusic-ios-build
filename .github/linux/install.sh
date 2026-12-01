#!/usr/bin/env bash
# GhostMusic para Linux - instalador.
#   ./install.sh               instala librerías + GhostMusic (en tu usuario)
#   ./install.sh --desinstalar quita GhostMusic
# Funciona en Ubuntu, Debian, Linux Mint, Pop!_OS, Fedora, Arch, Manjaro,
# EndeavourOS y parecidos.
set -euo pipefail

APP_DIR="$HOME/.local/opt/ghostmusic"
BIN_DIR="$HOME/.local/bin"
DESKTOP_DIR="$HOME/.local/share/applications"
ICON_DIR="$HOME/.local/share/icons/hicolor/512x512/apps"
RELEASE_URL="https://github.com/marroquinadonay81-source/ghostmusic-ios-build/releases/download/linux-latest/GhostMusic-linux-x64.tar.gz"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

say() { printf '\n\033[1;35m👻 %s\033[0m\n' "$*"; }

if [[ "${1:-}" == "--desinstalar" || "${1:-}" == "--uninstall" ]]; then
  say "Quitando GhostMusic..."
  rm -rf "$APP_DIR"
  rm -f "$BIN_DIR/ghostmusic" "$DESKTOP_DIR/ghostmusic.desktop" "$ICON_DIR/ghostmusic.png"
  command -v update-desktop-database >/dev/null && update-desktop-database "$DESKTOP_DIR" || true
  say "Listo. (Tu música y ajustes quedan en ~/.local/share por si volvés.)"
  exit 0
fi

# ---------------------------------------------------------------- librerías
apt_one() {
  # Prueba cada nombre hasta que uno se instale (cambian según la versión).
  for pkg in "$@"; do
    if sudo apt-get install -y "$pkg" >/dev/null 2>&1; then
      echo "  ✓ $pkg"
      return 0
    fi
  done
  echo "  ✗ no se pudo instalar: $*"
}

say "Instalando las librerías que necesita GhostMusic (te va a pedir tu contraseña)..."
if command -v pacman >/dev/null; then
  # Arch, Manjaro, EndeavourOS...
  sudo pacman -S --needed --noconfirm gtk3 mpv libsecret jsoncpp sqlite \
    zenity xdg-utils xdg-user-dirs libayatana-appindicator gnome-keyring || true
elif command -v apt-get >/dev/null; then
  # Ubuntu, Debian, Mint, Pop!_OS...
  sudo apt-get update
  apt_one libgtk-3-0t64 libgtk-3-0
  apt_one libmpv2 libmpv1
  apt_one libsecret-1-0
  apt_one libjsoncpp25 libjsoncpp26 libjsoncpp24 libjsoncpp1
  apt_one libsqlite3-0
  apt_one libayatana-appindicator3-1
  apt_one zenity
  apt_one xdg-utils
  apt_one gnome-keyring
elif command -v dnf >/dev/null; then
  # Fedora (mpv viene de RPM Fusion).
  sudo dnf install -y gtk3 libsecret jsoncpp sqlite-libs zenity xdg-utils \
    libayatana-appindicator-gtk3 || true
  if ! sudo dnf install -y mpv-libs; then
    echo "  Para mpv activá RPM Fusion: https://rpmfusion.org/Configuration"
  fi
elif command -v zypper >/dev/null; then
  sudo zypper install -y gtk3 libmpv2 libsecret-1-0 libjsoncpp25 \
    libsqlite3-0 zenity xdg-utils || true
else
  echo "No reconocí tu distribución. Instalá a mano: gtk3, mpv (libmpv),"
  echo "libsecret, jsoncpp, sqlite y zenity."
fi

# ---------------------------------------------------------------- GhostMusic
SRC="$HERE"
if [[ ! -x "$SRC/ghostmusic/ghostmusic" ]]; then
  say "Bajando la versión más nueva de GhostMusic..."
  TMP="$(mktemp -d)"
  curl -fL --progress-bar -o "$TMP/ghostmusic.tar.gz" "$RELEASE_URL"
  tar -xzf "$TMP/ghostmusic.tar.gz" -C "$TMP"
  SRC="$TMP/GhostMusic"
fi

say "Copiando GhostMusic..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR" "$BIN_DIR" "$DESKTOP_DIR" "$ICON_DIR"
cp -r "$SRC/ghostmusic/." "$APP_DIR/"
chmod +x "$APP_DIR/ghostmusic"
ln -sf "$APP_DIR/ghostmusic" "$BIN_DIR/ghostmusic"
cp "$SRC/ghostmusic.png" "$ICON_DIR/ghostmusic.png"
sed "s|^Exec=.*|Exec=$APP_DIR/ghostmusic %U|; s|^Icon=.*|Icon=$ICON_DIR/ghostmusic.png|" \
  "$SRC/ghostmusic.desktop" > "$DESKTOP_DIR/ghostmusic.desktop"
chmod +x "$DESKTOP_DIR/ghostmusic.desktop"
command -v update-desktop-database >/dev/null && update-desktop-database "$DESKTOP_DIR" || true
command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -q "$HOME/.local/share/icons/hicolor" || true

say "¡Listo! Buscá GhostMusic en el menú de aplicaciones o escribí: ghostmusic"
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) echo "  (Si 'ghostmusic' no se encuentra, cerrá y abrí la terminal.)" ;;
esac
