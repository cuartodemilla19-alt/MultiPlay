# MultiPlay — reproductor iOS con CarPlay

App de iPhone (SwiftUI) que reproduce música de varias fuentes y funciona en CarPlay:

| Fuente | Cómo funciona | En CarPlay |
|---|---|---|
| **Memoria interna** | Importas MP3/M4A/FLAC/WAV/AIFF… con el botón **+** (Archivos, iCloud Drive, USB) o los copias desde el Finder/iTunes. Se guardan en la app y suenan con `AVPlayer`. | Lista de canciones, aleatorio y pantalla "Ahora suena" |
| **YouTube / YouTube Music** | Navegador interno (`WKWebView`) con bloqueador de anuncios como Brave: reglas de red nativas de WebKit + scripts que quitan los anuncios del reproductor y saltan los que se cuelan. | Play/pausa, siguiente, anterior y tus **favoritos** (★) |
| **Spotify** | Spotify iOS SDK (App Remote): controla la app oficial de Spotify. | Controles y playlists "Para ti" |

Los botones del volante, los auriculares y la pantalla de bloqueo controlan siempre la fuente activa. Al reproducir una fuente se pausan las demás.

## Requisitos

- Un **Mac** con Xcode 15 o posterior. No se pueden compilar apps de iOS en Windows: si solo tienes Windows, necesitas un Mac, un Mac en la nube (MacinCloud, etc.) o un servicio de CI como Codemagic o Xcode Cloud.
- iOS 16 o posterior.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) para generar el `.xcodeproj`.

## Puesta en marcha

```bash
brew install xcodegen
cd MultiPlay
xcodegen            # genera MultiPlay.xcodeproj, Info.plist y el archivo de entitlements
open MultiPlay.xcodeproj
```

1. En `project.yml` cambia `PRODUCT_BUNDLE_IDENTIFIER` y pon tu `DEVELOPMENT_TEAM`, y vuelve a ejecutar `xcodegen`.
2. Ejecuta en el simulador de iPhone.
3. **Probar CarPlay en el simulador:** menú *I/O → External Displays → CarPlay*.

## Compilar e instalar desde Windows (sin Mac)

Este repositorio incluye `.github/workflows/build-ios.yml`, que compila la app en un Mac de GitHub y genera un `.ipa` sin firmar.

1. Crea un repositorio en GitHub y sube **el contenido de esta carpeta** (`project.yml`, `MultiPlay/`, `.github/` en la raíz).
2. Pestaña **Actions** → *Build iOS (IPA sin firmar)* → **Run workflow**. Tarda unos 5–10 minutos.
3. Al terminar, descarga el artifact **MultiPlay-ipa** (un zip que contiene `MultiPlay.ipa`).
4. Instala [Sideloadly](https://sideloadly.io) en Windows, junto con iTunes e iCloud en su versión de escritorio de apple.com (no la de Microsoft Store).
5. Conecta el iPhone por cable, arrastra el `.ipa` a Sideloadly e inicia sesión con tu Apple ID. Sideloadly firma la app e instala.
6. En el iPhone ve a *Ajustes → General → VPN y gestión de dispositivos* y confía en tu certificado. En iOS 16 o posterior activa también *Ajustes → Privacidad y seguridad → Modo de desarrollador*.

Límites:
- **Apple ID gratuito:** la app caduca a los **7 días** (vuelve a instalarla con Sideloadly) y puedes tener como máximo 3 apps instaladas así.
- **Sin CarPlay:** el `.ipa` sin firmar no lleva entitlements. CarPlay solo funcionará firmando con una cuenta de desarrollador de pago que tenga el permiso de CarPlay aprobado. El resto (biblioteca, YouTube, Spotify, audio en segundo plano) sí funciona.
- **Coste de GitHub Actions:** gratis en repositorios **públicos**. En los privados, los minutos de macOS consumen tu cuota 10 veces más rápido (unas 200 compilaciones-minuto al mes con el plan gratuito).

Alternativas: alquilar un Mac en la nube (MacinCloud, AWS EC2 Mac, Scaleway) y usar Xcode por escritorio remoto, o Codemagic, que tiene plan gratuito y puede firmar y subir a TestFlight si tienes cuenta de pago.

## CarPlay: permiso de Apple

Las apps de audio para CarPlay necesitan el entitlement `com.apple.developer.carplay-audio`:

- **En el simulador** funciona sin aprobación.
- **En un iPhone y un coche reales** tienes que solicitarlo en <https://developer.apple.com/contact/carplay/>. Necesitas una cuenta de Apple Developer de pago (99 USD al año). Con una cuenta gratuita, la firma falla mientras el entitlement esté en el proyecto. Para probar la app sin CarPlay en tu iPhone, quita esa línea de `project.yml`.

## Spotify

1. Crea una app en <https://developer.spotify.com/dashboard>.
   - Redirect URI: `multiplay://spotify-callback`
   - iOS bundle ID: el mismo que en `project.yml`
   - Marca **iOS SDK** entre las APIs que vas a usar.
2. Añade el SDK al proyecto en Xcode con *File → Add Package Dependencies…* → `https://github.com/spotify/ios-sdk`, o arrastra `SpotifyiOS.xcframework` desde los releases del repositorio. Si lo añades como framework, márcalo como *Embed & Sign*.
3. Pon tu Client ID en `MultiPlay/Spotify/SpotifyController.swift` (`clientID`).

Sin el SDK la app compila igual, y la pestaña Spotify muestra estas instrucciones.

**Limitación:** el audio de Spotify solo lo reproduce la app oficial de Spotify. MultiPlay hace de control remoto. Spotify tiene su propia app de CarPlay, que suele ser la forma más cómoda de usarlo en el coche.

## YouTube: bloqueo de anuncios

Archivos en `MultiPlay/YouTube/`:

- `AdBlockRules.swift`: lista `WKContentRuleList`, el mismo motor que usan Brave y los bloqueadores de Safari. Bloquea dominios de anuncios y rastreo (doubleclick, googlesyndication…) y rutas de anuncios de YouTube, y oculta banners con CSS.
- `YouTubeScripts.swift`:
  - Elimina `adPlacements` y `playerAds` de las respuestas del reproductor antes de que YouTube las lea, como hace el filtro *json-prune* de uBlock Origin.
  - Si se cuela algún anuncio, lo silencia, lo adelanta al final y pulsa "Omitir".
  - Hace que la página parezca siempre visible, para que no se pause al bloquear la pantalla.
  - Expone siguiente/anterior y envía título, artista y carátula a la pantalla de bloqueo y a CarPlay.

Si cambias las reglas, sube la versión en `AdBlockRules.identifier` (`-v2`, `-v3`…) para que se vuelvan a compilar.

### Limitaciones de YouTube (importante)

- **CarPlay no permite vídeo ni webs.** En el coche YouTube funciona solo como audio, controlado desde la lista de CarPlay. La página vive en el iPhone.
- **Reproducción en segundo plano:** el script de visibilidad y el modo de audio en segundo plano suelen bastar, pero iOS puede suspender WebKit en algunas versiones. Si se corta, deja la app abierta en la pestaña YouTube o usa Picture-in-Picture.
- **YouTube cambia a menudo** su web y su forma de servir anuncios (algunos ya van insertados en el propio stream). Cuando deje de funcionar, habrá que actualizar las reglas y los selectores, igual que hacen Brave y uBlock.
- **App Store:** una app que bloquea anuncios de YouTube y reproduce su audio en segundo plano incumple los Términos de servicio de YouTube y casi seguro sería rechazada en la revisión. Este proyecto está pensado para **uso personal**: instálalo desde Xcode o TestFlight interno. La alternativa oficial es YouTube Premium.

## Estructura

```
MultiPlay/
├── project.yml                  ← configuración del proyecto (XcodeGen)
└── MultiPlay/
    ├── App/          MultiPlayApp.swift, AudioRouter.swift (fuente activa, comandos remotos, Now Playing)
    ├── Local/        Track, LibraryStore (importar/escanear), LocalPlayer (AVPlayer + cola)
    ├── YouTube/      YouTubeController (WKWebView), AdBlockRules, YouTubeScripts
    ├── Spotify/      SpotifyController (App Remote, opcional con #if canImport)
    ├── CarPlay/      CarPlaySceneDelegate (pestañas + Ahora suena)
    └── UI/           RootView + mini reproductor, LibraryView, YouTubeView, SpotifyView
```

## Ideas para seguir

- Añadir la biblioteca de la app Música (`MPMediaQuery`). Solo sirve para canciones sin DRM: lo de Apple Music no se puede reproducir con `AVPlayer`.
- Listas de reproducción propias y modo aleatorio/repetir persistente.
- Más fuentes: radios por internet (streams HTTP con `AVPlayer`), podcasts o un servidor propio como Jellyfin, Navidrome o Plex.
