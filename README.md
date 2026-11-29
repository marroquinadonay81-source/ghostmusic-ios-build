# 👻 GhostMusic

![Versión](https://img.shields.io/badge/versión-1.6.10-7c4dff)
![Plataformas](https://img.shields.io/badge/plataformas-Android%20%7C%20iPhone%20%7C%20Windows-blue)
![Flutter](https://img.shields.io/badge/hecho%20con-Flutter-02569B?logo=flutter&logoColor=white)
![Licencia](https://img.shields.io/badge/licencia-BSD--2--Clause-green)

**GhostMusic** es un reproductor de música para **Android, iPhone y PC (Windows)**,
con el estilo de las apps grandes de streaming pero con identidad propia: buscás
cualquier canción, la escuchás al instante, la descargás para oírla sin internet y
organizás tu biblioteca, todo con un diseño cuidado, temas, letras sincronizadas y
un fantasmita con audífonos como mascota.

![GhostMusic en PC](docs/images/ghostmusic-pc.png)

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

Las tres versiones salen del **mismo código**.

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
