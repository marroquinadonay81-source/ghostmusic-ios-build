![GhostMusic](docs/images/ghostmusic-banner.jpg)

# 👻 GhostMusic

![Versión](https://img.shields.io/badge/versión-1.8.1-7c4dff)
![Plataformas](https://img.shields.io/badge/plataformas-Android%20%7C%20iPhone%20%7C%20Windows%20%7C%20Linux-blue)
![Flutter](https://img.shields.io/badge/hecho%20con-Flutter-02569B?logo=flutter&logoColor=white)
![Licencia](https://img.shields.io/badge/licencia-BSD--2--Clause-green)

**GhostMusic** es un reproductor de música para **Android, iPhone, PC (Windows) y Linux**,
con el estilo de las apps grandes de streaming pero con identidad propia: buscás
cualquier canción, la escuchás al instante, la descargás para oírla sin internet y
organizás tu biblioteca, todo con un diseño cuidado, temas, letras sincronizadas y
un fantasmita con audífonos como mascota.


---

## ✨ Qué tiene

### 🎧 Escuchar
- **Busca y reproduce** cualquier canción, álbum, artista o playlist.
- **Modo HiFi / FLAC**: cuando hay una versión sin pérdida (lossless) disponible,
  la app la prioriza y muestra la calidad real (bits y kHz). Si no hay, suena la
  mejor versión normal, sin cortes.
- **Descargas para escuchar sin internet**, con portada y letra guardadas.
- **Crossfade** y transiciones suaves entre canciones.
- **Canvas y modo Video**: un fragmento del video musical de fondo o el video
  oficial completo.
- Funciona en **segundo plano** y con controles en la pantalla de bloqueo.

### 📚 Tu música
- **Biblioteca** con playlists en cuadrícula, favoritos, descargas y carpetas.
- **Música local**: también reproduce los archivos que ya tenés en el equipo.
- **Sincronización con YouTube Music** (opcional): tus playlists y "Me gusta"
  iguales en iPhone, Android y PC.
- **Importar playlists** desde otras apps.

### 🎤 Letras
- **Letras sincronizadas** línea por línea, con la línea que suena resaltada.
- **Ajustes de la letra**: sincronía, alineación, romanización y traducción.
- **Compartir líneas** de la letra como imagen.

### 👥 Con amigos
- **Escuchar juntos**: los dos escuchan la misma canción al mismo tiempo.
- **Playlists compartidas**: lo que uno agrega o quita le aparece al otro.
- **Compartir con la canción** (iPhone): la carátula con 30 segundos de la
  canción sonando, lista para WhatsApp o Instagram.

### 🎨 A tu gusto
- **Temas** (incluidos Pixel Ghost y Ghost-Ball), color de la app y efectos
  (color, sombra, cristal) con **vista previa**.
- **Varios reproductores** y estilos de mini reproductor (barra, cápsula,
  flotante).
- **Barra de navegación flotante** abajo, en celular y en PC.
- Foto o ícono de perfil, fondo personalizado y tipo de letra.

### 🤖 Extras
- **Ghost AI**: un asistente que te recomienda música y arma listas.
- **Audio Lab** (Android): ecualizador de 10 bandas, bajos, sonido 3D, volumen
  extra, escenarios, velocidad y tono.
- **Recap** del año con lo que más escuchaste.
- **Integración con Live**: tu audiencia puede pedir canciones en vivo.
- **Novedades** en cada versión: al actualizar, la app te cuenta qué mejoró y qué
  se arregló.

---

## 📱 Plataformas

| Plataforma | Formato | Cómo se instala |
|---|---|---|
| **Android** | APK (arm64) | Se instala directo en el teléfono |
| **iPhone** | IPA | Se compila en GitHub Actions y se instala con Sideloadly |
| **PC (Windows)** | Instalador `.exe` o versión portable | Se instala como cualquier programa |
| **Linux** | AppImage, `.tar.gz` o compilado en Arch | Ver [Arch Linux](#arch-linux-instalar-compilando) |

Todas las versiones salen del **mismo código**.

---

## 🛠️ Compilar

Necesitás [Flutter](https://flutter.dev) instalado.

```bash
flutter pub get
flutter analyze

# Android (solo arm64, pesa menos)
flutter build apk --release --target-platform android-arm64

# Windows
flutter build windows --release
```

La versión de **iPhone** se compila sola en **GitHub Actions** cada vez que se
sube el código (ver `.github/workflows`), y deja la IPA en los *Artifacts* de la
compilación.

---

## Arch Linux: instalar compilando

Para Arch y sus derivadas (CachyOS, Omarchy, EndeavourOS, Manjaro...). Copiá todo este bloque, pegalo en la terminal y dale Enter. Instala lo que falte, compila GhostMusic en tu equipo y te lo deja en el menú con su ícono. Te va a pedir tu contraseña para instalar los paquetes.

<details>
<summary><b>Ver el instalador</b></summary>

```bash
mkdir -p "$HOME/.local/bin"
cat << 'EOF' > "$HOME/.local/bin/install-ghostmusic"
#!/usr/bin/env bash
set -euo pipefail

REPO_URL="https://github.com/marroquinadonay81-source/ghostmusic-ios-build.git"
BUILD_DIR="/tmp/ghostmusic-build"
INSTALL_DIR="$HOME/.local/opt/ghostmusic"
DESKTOP_FILE="$HOME/.local/share/applications/ghostmusic.desktop"

echo "==> Verificando dependencias del sistema en Arch Linux..."
pacman_pkgs=(git base-devel clang cmake ninja gtk3 mpv libsecret jsoncpp
  sqlite libayatana-appindicator libnotify desktop-file-utils)
missing_pkgs=()
for pkg in "${pacman_pkgs[@]}"; do
  if ! pacman -Qi "$pkg" >/dev/null 2>&1; then
    missing_pkgs+=("$pkg")
  fi
done
if [ "${#missing_pkgs[@]}" -gt 0 ]; then
  echo "==> Instalando paquetes faltantes: ${missing_pkgs[*]}"
  sudo pacman -S --needed "${missing_pkgs[@]}"
fi

# Flutter: si tu Arch no lo trae en sus repositorios, se saca del AUR.
if ! command -v flutter >/dev/null 2>&1; then
  if pacman -Si flutter >/dev/null 2>&1; then
    sudo pacman -S --needed flutter
  elif command -v yay >/dev/null 2>&1; then
    yay -S --needed flutter-bin
  elif command -v paru >/dev/null 2>&1; then
    paru -S --needed flutter-bin
  else
    echo "Falta Flutter. Instalalo desde https://docs.flutter.dev/install y volve a correr esto."
    exit 1
  fi
  hash -r
fi

echo "==> Clonando repositorio..."
rm -rf "$BUILD_DIR"
git clone --depth 1 "$REPO_URL" "$BUILD_DIR"
cd "$BUILD_DIR"

echo "==> Compilando GhostMusic (la primera vez tarda unos minutos)..."
[ -d linux ] || flutter create --platforms=linux --project-name ghost_music .
flutter pub get
flutter build linux --release

echo "==> Instalando en $INSTALL_DIR..."
pkill -x ghost_music 2>/dev/null || true
mkdir -p "$INSTALL_DIR"
rm -rf "${INSTALL_DIR:?}"/*
cp -a "$BUILD_DIR/build/linux/x64/release/bundle/"* "$INSTALL_DIR/"

echo "==> Instalando iconos..."
ICON_SRC="$INSTALL_DIR/data/flutter_assets/assets/icons/4.0x/ghost_icon.png"
if [ ! -f "$ICON_SRC" ]; then
  ICON_SRC="$INSTALL_DIR/data/flutter_assets/assets/icons/ghost_icon.png"
fi
if [ -f "$ICON_SRC" ]; then
  for size in 32x32 48x48 64x64 128x128 256x256 512x512; do
    mkdir -p "$HOME/.local/share/icons/hicolor/${size}/apps"
    cp "$ICON_SRC" "$HOME/.local/share/icons/hicolor/${size}/apps/ghostmusic.png"
  done
  gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" 2>/dev/null || true
fi

echo "==> Creando el acceso directo..."
mkdir -p "$HOME/.local/share/applications"
cat << DESKTOP_EOF > "$DESKTOP_FILE"
[Desktop Entry]
Name=GhostMusic
Comment=Reproductor de musica nativo
Path=${INSTALL_DIR}
Exec=env LD_PRELOAD=/usr/lib/libgcc_s.so.1 ${INSTALL_DIR}/ghost_music
Icon=ghostmusic
Type=Application
Categories=AudioVideo;Music;Player;
StartupWMClass=ghost_music
Terminal=false
DESKTOP_EOF
update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true

cd "$HOME"
rm -rf "$BUILD_DIR"
echo "==> Listo, GhostMusic ya esta en tu menu."
EOF
chmod +x "$HOME/.local/bin/install-ghostmusic"
"$HOME/.local/bin/install-ghostmusic"
```

</details>

### Actualizar

Pegá este bloque una sola vez. Cuando salga otra versión, abrí la terminal y escribí `update-ghostmusic`.

<details>
<summary><b>Ver el actualizador</b></summary>

```bash
mkdir -p "$HOME/.local/bin"
cat << 'EOF' > "$HOME/.local/bin/update-ghostmusic"
#!/usr/bin/env bash
set -euo pipefail

rm -rf /tmp/ghostmusic-build
git clone --depth 1 https://github.com/marroquinadonay81-source/ghostmusic-ios-build.git /tmp/ghostmusic-build
cd /tmp/ghostmusic-build
[ -d linux ] || flutter create --platforms=linux --project-name ghost_music .
flutter pub get
flutter build linux --release

pkill -x ghost_music 2>/dev/null || true
mkdir -p "$HOME/.local/opt/ghostmusic"
rm -rf "$HOME/.local/opt/ghostmusic"/*
cp -a /tmp/ghostmusic-build/build/linux/x64/release/bundle/* "$HOME/.local/opt/ghostmusic/"

ICON_SRC="$HOME/.local/opt/ghostmusic/data/flutter_assets/assets/icons/4.0x/ghost_icon.png"
[ -f "$ICON_SRC" ] || ICON_SRC="$HOME/.local/opt/ghostmusic/data/flutter_assets/assets/icons/ghost_icon.png"
if [ -f "$ICON_SRC" ]; then
  for size in 32x32 48x48 64x64 128x128 256x256 512x512; do
    mkdir -p "$HOME/.local/share/icons/hicolor/${size}/apps"
    cp "$ICON_SRC" "$HOME/.local/share/icons/hicolor/${size}/apps/ghostmusic.png"
  done
fi

gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" 2>/dev/null || true
update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true

cd "$HOME"
rm -rf /tmp/ghostmusic-build
echo "GhostMusic actualizado correctamente."
EOF
chmod +x "$HOME/.local/bin/update-ghostmusic"
"$HOME/.local/bin/update-ghostmusic"
```

</details>

> Si la terminal no reconoce `update-ghostmusic`, correlo así: `~/.local/bin/update-ghostmusic`

¿No querés compilar? Bajá el AppImage o el .tar.gz, que ya vienen listos.

**Contribución de: R0dro0** 🐧

---

## 📂 Estructura

```
lib/
├── core/            # tema, colores, utilidades
├── features/
│   ├── music/       # búsqueda, reproductor, biblioteca, letras, ajustes
│   ├── sound/       # HiFi, Audio Lab, escuchar juntos, compartir
│   ├── personalize/ # perfil, novedades, ajustes con vista previa
│   ├── themes/      # temas visuales
│   └── ai/          # Ghost AI
└── services/        # reproducción, descargas, sincronización
```

---

## ⚠️ Aviso

GhostMusic **no guarda ni distribuye música**. Las canciones se reproducen desde
servicios externos y cada usuario es responsable de respetar los derechos de
autor y las condiciones de uso de esos servicios.

## 📄 Licencia

Distribuido bajo la licencia **BSD-2-Clause**. Ver [`LICENSE`](LICENSE) y
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).
