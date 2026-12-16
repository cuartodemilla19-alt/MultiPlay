# MultiPlay — reproductor iOS con CarPlay

App de iPhone (SwiftUI) que reproduce música de varias fuentes y funciona en CarPlay:

| Fuente | Cómo funciona | En CarPlay |
|---|---|---|
| **Memoria interna** | Importas MP3/M4A/FLAC/WAV/AIFF… con el botón **+** (Archivos, iCloud Drive, USB) o los copias desde el Finder/iTunes. Se guardan en la app y suenan con `AVPlayer`. | Lista de canciones, aleatorio y pantalla "Ahora suena" |
| **YouTube / YouTube Music** | Navegador interno (`WKWebView`) con bloqueador de anuncios como Brave: reglas de red nativas de WebKit + scripts que quitan los anuncios del reproductor y saltan los que se cuelan. | Play/pausa, siguiente, anterior y tus **favoritos** (★) |
| **SoundCloud** | Pega un enlace: suena con el reproductor oficial para webs de SoundCloud (Widget API). | Dentro de tus playlists |
| **Radio en directo** | Miles de emisoras de [radio-browser.info](https://www.radio-browser.info) con `AVPlayer`. | Pestaña Radio |
| **Enlaces** | MP3/M4A/AAC/FLAC/streams HTTP pegados desde Buscar o Tu biblioteca. | Dentro de tus playlists |
| **Spotify** | Spotify iOS SDK (App Remote): controla la app oficial de Spotify. | Controles y playlists "Para ti" |

Los botones del volante, los auriculares y la pantalla de bloqueo controlan siempre la fuente activa. Al reproducir una fuente se pausan las demás.

## Funciones (v2)

Un solo reproductor (`Core/Player.swift`) con una cola que mezcla todas las fuentes:

- **Playlists propias mezcladas**: canciones del iPhone, YouTube, SoundCloud, radios y enlaces en la misma lista. Se pueden fijar en Inicio, renombrar y reordenar.
- **YouTube como YouTube Music**: selector **Canción / Vídeo** en «Ahora suena». El reproductor se deja precargado al abrir la app y al buscar, y cambia de canción sin recargar la página.
- **Reproducción automática**: al acabar la cola sigue con canciones parecidas (la radio de YouTube Music). También puedes pedir «Radio de esta canción».
- **Ecualizador de 10 bandas** (31 Hz–16 kHz) con 18 presets, presets propios, preamplificador, balance, mono y limitador. Va en un `MTAudioProcessingTap` con filtros biquad. En YouTube hay un modo experimental con Web Audio.
- **Velocidad** de 0,5× a 2× sin cambiar el tono de la voz.
- **Letras sincronizadas** gratis ([LRCLIB](https://lrclib.net)): la línea actual se resalta y, si tocas una línea, la canción salta a ese punto.
- **Estadísticas cuando quieras**: minutos por día, canciones y artistas más escuchados.
- **Temporizador para dormir**: por minutos o al acabar la canción.
- **Control y privacidad**:
  - Ocultar canciones para que no suenen en listas, en aleatorio ni en la radio.
  - Borrar el historial, las búsquedas o las estadísticas.
  - Todo se guarda solo en el iPhone.
- **Aleatorio de verdad**: no repite hasta acabar la lista; al quitarlo se vuelve al orden original.
- La app recuerda la última canción y la posición al volver a abrirla.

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

## CarPlay (requiere cuenta de pago y aprobación de Apple)

iOS solo muestra una app en CarPlay si está firmada con el permiso `com.apple.developer.carplay-audio`, y ese permiso **solo lo concede Apple a cuentas de desarrollador de pago**. Con una cuenta gratuita (Impactor / Sideloadly) es imposible: el código de CarPlay ya está en la app, pero iOS no lo activará.

Pasos, cuando quieras hacerlo:

1. Únete al **Apple Developer Program** (99 USD/año) en <https://developer.apple.com/programs/>.
2. Solicita el permiso **CarPlay Audio** en <https://developer.apple.com/contact/carplay/>. Apple puede tardar semanas y no garantiza la aprobación.
3. En *Certificates, IDs & Profiles → Identifiers* crea un App ID propio (por ejemplo `com.tunombre.multiplay`). Cuando Apple apruebe, activa ahí la capacidad **CarPlay Audio**.
4. En **App Store Connect → Apps** crea una app nueva con ese bundle ID.
5. En **App Store Connect → Usuarios y acceso → Integraciones → App Store Connect API** genera una clave con rol **Administrador** y descarga el `.p8`.
6. En GitHub, *Settings → Secrets and variables → Actions*, crea estos secretos:
   - `APPLE_TEAM_ID`: tu Team ID (10 caracteres).
   - `APP_BUNDLE_ID`: el bundle ID del paso 3.
   - `ASC_KEY_ID` y `ASC_ISSUER_ID`: aparecen junto a la clave.
   - `ASC_KEY_P8_BASE64`: el `.p8` en base64. Se obtiene en PowerShell con
     `[Convert]::ToBase64String([IO.File]::ReadAllBytes("AuthKey_XXXX.p8"))`.
7. Pestaña **Actions → TestFlight (firmado, con CarPlay) → Run workflow**. Mientras Apple no apruebe CarPlay, desmarca la casilla *Incluir CarPlay*.
8. Instala **TestFlight** en el iPhone y desde ahí MultiPlay. Al conectar el iPhone al coche, MultiPlay aparecerá en CarPlay.

Con TestFlight cada versión dura **90 días**, sin el límite de 7 días de la cuenta gratuita. Para probar CarPlay sin cuenta de pago solo queda el simulador de Xcode en un Mac.

## Spotify

1. Crea una app en <https://developer.spotify.com/dashboard>.
   - Redirect URI: `multiplay://spotify-callback`
   - iOS bundle ID: el mismo que en `project.yml`
   - Marca **iOS SDK** entre las APIs que vas a usar.
2. Añade el SDK al proyecto en Xcode con *File → Add Package Dependencies…* → `https://github.com/spotify/ios-sdk`, o arrastra `SpotifyiOS.xcframework` desde los releases del repositorio. Si lo añades como framework, márcalo como *Embed & Sign*.
3. Pon tu Client ID en `MultiPlay/Spotify/SpotifyController.swift` (`clientID`).

Sin el SDK la app compila igual, y la pestaña Spotify muestra estas instrucciones.

**Limitación:** el audio de Spotify solo lo reproduce la app oficial de Spotify. MultiPlay hace de control remoto. Spotify tiene su propia app de CarPlay, que suele ser la forma más cómoda de usarlo en el coche.

## YouTube: búsqueda y reproducción nativas

- **Buscar** consulta la API interna de YouTube Music (`YouTubeSearch.swift`, filtro «Canciones»), sin abrir el navegador, con sugerencias mientras escribes. Los filtros Vídeos y Radio buscan en YouTube normal y en radio-browser.
- Al elegir una canción, el WebView de m.youtube.com, oculto detrás de la interfaz, hace de reproductor. Al abrir la app se carga en pausa y en silencio («en espera»), así la primera canción empieza enseguida. Las siguientes cambian con `movie_player.loadVideoById`, sin recargar la página.
- En modo **Vídeo**, el mismo WebView se muestra en «Ahora suena» con una hoja de estilo que deja solo el reproductor.
- La cola, el modo aleatorio y la repetición son de la app. **Me gusta**, **Escuchado recientemente** y las playlists se guardan en `Application Support/library.json` y aparecen en Inicio, en Tu biblioteca y en CarPlay.
- Si YouTube no consigue reproducir algo (vídeo no disponible, sin conexión…), «Ahora suena» lo explica en lugar de quedarse en blanco y, si es posible, pasa a la siguiente.
- El aviso de cookies de la UE se rechaza automáticamente, como hace Brave.
- La pestaña **YouTube** sigue siendo el navegador completo, para tu cuenta, tus listas, etc.

## YouTube: bloqueo de anuncios

Archivos en `MultiPlay/YouTube/`:

- `AdBlockRules.swift`: lista `WKContentRuleList`, el mismo motor que usan Brave y los bloqueadores de Safari. Bloquea dominios de anuncios y rastreo (doubleclick, googlesyndication…) y rutas de anuncios de YouTube, y oculta banners con CSS.
- `YouTubeScripts.swift`:
  - **Bloqueo fuerte** (activado por defecto, se desactiva en el menú ⋯): elimina `adPlacements`, `adSlots` y `playerAds` de los datos del reproductor antes de que YouTube los lea. Lo hace en todas las vías por las que llegan (JSON.parse, fetch, XHR y los datos incrustados en la página), como el filtro *json-prune* de uBlock Origin.
  - Si se cuela algún anuncio, lo silencia, lo acelera ×16, lo adelanta al final y pulsa "Omitir". También quita el aviso anti-bloqueador.
  - Hace que la página parezca siempre visible y con foco. Si iOS pausa el vídeo al bloquear la pantalla, lo reanuda; es la misma técnica que la reproducción en segundo plano de Brave.
  - Expone siguiente/anterior y envía título, artista y carátula a la pantalla de bloqueo y a CarPlay.
- `WebViewParking.swift`: mantiene el navegador dentro de la ventana aunque cambies de pestaña, para que WebKit no lo detenga.
- La barra superior de la pestaña YouTube muestra cuántos anuncios se han bloqueado.

Si cambias las reglas, sube la versión en `AdBlockRules.identifier` (`-v2`, `-v3`…) para que se vuelvan a compilar.

### Limitaciones de YouTube (importante)

- **CarPlay no permite vídeo ni webs.** En el coche YouTube funciona solo como audio, controlado desde la lista de CarPlay. La página vive en el iPhone.
- **Pantalla bloqueada:** la música de la Biblioteca suena siempre en segundo plano. En YouTube, iOS pausa los vídeos web al bloquear y la app los reanuda automáticamente. Si en alguna versión de iOS se quedara en pausa, pulsa ▶ en la pantalla de bloqueo.
- **YouTube cambia a menudo** su web y su forma de servir anuncios (algunos ya van insertados en el propio stream). Cuando deje de funcionar, habrá que actualizar las reglas y los selectores, igual que hacen Brave y uBlock.
- **App Store:** una app que bloquea anuncios de YouTube y reproduce su audio en segundo plano incumple los Términos de servicio de YouTube y casi seguro sería rechazada en la revisión. Este proyecto está pensado para **uso personal**: instálalo desde Xcode o TestFlight interno. La alternativa oficial es YouTube Premium.

## Estructura

```
MultiPlay/
├── project.yml                  ← configuración del proyecto (XcodeGen)
└── MultiPlay/
    ├── App/          MultiPlayApp, AppState (pestañas, avisos, diálogos), AudioRouter (motor activo, comandos remotos)
    ├── Core/         MediaItem, Player (cola única), NativeEngine (AVPlayer), UserLibrary (playlists, Me gusta,
    │                 estadísticas), AudioEffects + EQTap (ecualizador)
    ├── Local/        Track, LibraryStore (canciones, álbumes, artistas), ArtworkCache
    ├── Sources/      SoundCloudPlayer, OnlineSources (radios, enlaces, letras)
    ├── YouTube/      YouTubeController (motor + navegador), YouTubeSearch, AdBlockRules, YouTubeScripts
    ├── Spotify/      SpotifyController (App Remote, opcional con #if canImport)
    ├── CarPlay/      CarPlaySceneDelegate (pestañas + Ahora suena)
    └── UI/           Inicio, Buscar, Tu biblioteca, colecciones, Ahora suena, mini reproductor, navegador YouTube
```

## Ideas para seguir

- Más fuentes: podcasts o un servidor propio como Jellyfin, Navidrome o Plex.
- Importar playlists de Spotify (requiere su API web con inicio de sesión).
