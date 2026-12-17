# Prisma 3 — música guardada y YouTube sin anuncios

App de iPhone y iPad (SwiftUI, iOS 16+) con dos cosas bien hechas:

| | Cómo funciona |
|---|---|
| **Música** | Tus archivos de audio (MP3, M4A, AAC, WAV, AIFF, FLAC…), importados con **+** desde la app Archivos o copiados desde el ordenador, y, si das permiso, las canciones de la app Música del iPhone. Suenan con `AVPlayer`. |
| **YouTube** | Interfaz propia como Spotify: buscas (API de YouTube Music), tocas y suena; después siguen canciones parecidas (radio). Por debajo, el **reproductor integrado oficial de YouTube en modo de privacidad** (`youtube-nocookie.com`), que no pide anuncios (probado: 0 anuncios en 20 canciones reales, ~1,5–2,5 s por canción). Además, reglas de red de WebKit (`WKContentRuleList`) bloquean servidores de anuncios y rastreadores, como Brave. La app nunca descarga el audio. |

- Sigue sonando con el móvil bloqueado y fuera de la app (modo de audio en segundo plano).
- Controles en la pantalla bloqueada, el Centro de control y los auriculares.
- Cola («A continuación»), aleatorio, repetir, favoritas y escuchado recientemente.
- Ecualizador de 10 bandas con 17 estilos y preamplificador para tu música guardada (botón de ajustes en la pantalla de la canción).
- Al poner una fuente se pausa la otra. Llamadas, Siri y auriculares desconectados se respetan.

## Código

```
MultiPlay/
  App/PrismaApp.swift          arranque, sesión de audio y registro
  Local/LocalLibrary.swift     canciones guardadas (archivos + app Música) y carátulas
  Local/LocalPlayer.swift      reproductor, cola, pantalla bloqueada
  Local/EQTap.swift            ecualizador dentro del reproductor (filtros de 10 bandas)
  Local/SoundSettings.swift    ajustes del ecualizador y estilos
  YouTube/YouTubeSearch.swift  búsqueda y radio (YouTube Music), recientes y favoritas
  YouTube/YouTubePlayer.swift  reproductor: cola, segundo plano, interrupciones
  YouTube/player.html          página con el reproductor integrado de YouTube
  YouTube/player.js            control del reproductor (cola, pantalla bloqueada, pausas)
  YouTube/AdBlock.swift        bloqueo de anuncios y rastreadores (reglas de red)
  UI/                          pestañas, mini reproductor y pantallas
MultiPlayTests/                pruebas (música, player.js en WebKit, búsqueda, y YouTube real)
```

## Compilar

El proyecto se genera con [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`xcodegen`). Sin Mac:

- **Codemagic** (`codemagic.yaml`): pruebas en el simulador y `MultiPlay.ipa` sin firmar.
- **GitHub Actions** (`.github/workflows/build-ios.yml`): lo mismo en un Mac de GitHub.

El `.ipa` sin firmar se instala desde Windows con Impactor o Sideloadly y un Apple ID (con una cuenta gratuita caduca a los 7 días).
