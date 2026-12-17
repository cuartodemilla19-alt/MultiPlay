# Prisma 3 — música guardada y YouTube sin anuncios

App de iPhone y iPad (SwiftUI, iOS 16+) con dos cosas bien hechas:

| | Cómo funciona |
|---|---|
| **Música** | Tus archivos de audio (MP3, M4A, AAC, WAV, AIFF, FLAC…), importados con **+** desde la app Archivos o copiados desde el ordenador, y, si das permiso, las canciones de la app Música del iPhone. Suenan con `AVPlayer`. |
| **YouTube** | La web móvil de YouTube dentro de la app, con bloqueo de anuncios como Brave: reglas de red nativas de WebKit (`WKContentRuleList`), reglas visuales y un script que quita los anuncios de la respuesta del reproductor (json-prune) y salta los que se cuelan. |

- Sigue sonando con el móvil bloqueado y fuera de la app (modo de audio en segundo plano).
- Controles en la pantalla bloqueada, el Centro de control y los auriculares.
- Al poner una fuente se pausa la otra. Llamadas, Siri y auriculares desconectados se respetan.

## Código

```
MultiPlay/
  App/PrismaApp.swift          arranque, sesión de audio y registro
  Local/LocalLibrary.swift     canciones guardadas (archivos + app Música) y carátulas
  Local/LocalPlayer.swift      reproductor, cola, pantalla bloqueada
  YouTube/AdBlock.swift        bloqueo de anuncios y script de la página
  YouTube/YouTubeBrowser.swift navegador de YouTube, segundo plano e interrupciones
  UI/                          pestañas, mini reproductor y pantallas
MultiPlayTests/                pruebas (reproductor, importación, bloqueo y script de la página)
```

## Compilar

El proyecto se genera con [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`xcodegen`). Sin Mac:

- **Codemagic** (`codemagic.yaml`): pruebas en el simulador y `MultiPlay.ipa` sin firmar.
- **GitHub Actions** (`.github/workflows/build-ios.yml`): lo mismo en un Mac de GitHub.

El `.ipa` sin firmar se instala desde Windows con Impactor o Sideloadly y un Apple ID (con una cuenta gratuita caduca a los 7 días).
