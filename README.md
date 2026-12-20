# Prisma 3 — tu música guardada y Unlimited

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

### Novedades 3.13
- **Revisión de seguridad** (12 puntos): sin claves en el código ni en el historial; todo por HTTPS; el reproductor web no puede llevarse a otra página, abrir otras apps ni ventanas, y solo acepta mensajes de Prisma y de YouTube; límite de peticiones a YouTube; nombres de archivos importados saneados y borrado limitado a la carpeta de música; carátulas solo por https y con tamaño máximo.

### Novedades 3.12
- **Karaoke en todas las vistas**: el casete tiene ahora su propia tecla de karaoke (antes estaba dentro del menú del color). Probado que el botón abre el karaoke en Moderno, Casete, CD y Minimalista, de pie y de costado.

### Novedades 3.11
- **Velocidad del disco** en el reproductor de CD: de quieto a turbo, desde el botón del velocímetro o en Ajustes.
- **Voz del DJ**: elige sola la voz de mujer de Colombia (o la latina más parecida) de mejor calidad que haya en el iPhone, habla frase a frase con pausas y con expresiones colombianas.
- **CarPlay**: si la app arranca desde el coche con el iPhone bloqueado, el reproductor de YouTube se coloca en una ventana propia para poder cargar y sonar; activa el audio antes de pedir que suene e insiste más antes de saltar una canción.
- El **registro** se guarda en el iPhone (sobrevive a que iOS cierre la app) para poder enviarlo tras un viaje.

### Novedades 3.10
- **Reproductor de CD**: el disco, con la carátula impresa, gira bajo la tapa transparente (arranca y frena poco a poco); se gira con el dedo para moverse por la canción, se toca para pausar y OPEN levanta la tapa y muestra la cola. Pantalla LCD azul y teclas plateadas en el canto. De pie y de costado.
- **Minimalista**: negro puro, carátula, título, una línea de progreso y tres controles; deslizar a los lados cambia de canción.
- Un menú en cada reproductor para cambiar entre Moderno, Casete retro, CD y Minimalista.

### Novedades 3.9
- **DJ** en Unlimited (y en CarPlay): una sesión sin fin elegida a partir de lo que escuchaste hace poco (pesa más cuanto más reciente) y de lo que te gusta. Mezcla canciones nuevas con alguna favorita cada pocas, aprende de lo que saltas, dice por qué pone cada canción y tiene tres rumbos: Lo de siempre, Equilibrado y Descubrir. Con la voz del DJ presenta algunas canciones bajando un momento la música.

### Novedades 3.8
- Casete en **Negro OLED** (rojo, neón, verde y oro): carcasa y pantalla en negro puro, con el color de contraste en el logotipo, la pantalla y lo que está encendido.
- Nuevos acabados: Atardecer, Menta y Champán.

### Novedades 3.7.1
- Casete más grande, como un walkman de verdad: la ventana con la cinta ocupa casi todo el aparato y las teclas grandes salen por el canto (a la derecha de pie, arriba de costado). La pantalla lleva el volumen dentro.
- Cover Flow más grande: de pie la carátula ocupa casi todo el ancho; de costado usa todo el alto con la barra y los datos encima.

### Novedades 3.7
- **Unlimited**: la pestaña de música por internet (antes «YouTube») cambia de nombre.
- **Karaoke** en Unlimited (botón del micrófono en el reproductor, o en el menú del casete): letra sincronizada a pantalla completa que avanza sola, la línea que toca iluminada con una barra de progreso, cuenta atrás antes de empezar, tocar una línea salta a ese punto, ajuste de sincronía (±0,5 s) y «Bajar la voz» (resta el centro de la mezcla y conserva los graves). Letras de LRCLIB (base de datos abierta; solo se envían título, artista y duración).
- **Cover Flow y casete en horizontal**: gira el móvil y ocupan todo el ancho. El casete de costado pone la cinta acostada, la pantalla en medio y las teclas a la derecha. El resto de la app sigue en vertical.

### Novedades 3.6 (fluidez con YouTube)
- Las pantallas con listas ya no se redibujan con cada segundo de la canción (antes las dos pestañas enteras se volvían a dibujar una vez por segundo con YouTube y cuatro con tu música, y unas ocho veces seguidas al tocar una canción).
- Al tocar una canción, la orden llega primero al reproductor; el historial y los gustos se guardan en segundo plano.
- Las canciones parecidas (radio) se piden cuando la canción ya suena, para no competir con su arranque.
- Si una canción se queda parada al cargar, se empuja a los 2,5 s y a los 6 s (antes se esperaban 12 s para reiniciar).
- «Ya suena» se detecta al instante, y las conexiones con YouTube se abren de antemano.

### Novedades 3.5
- **Casete a pantalla completa**, como un aparato de verdad: ventana con la cinta de pie, teclas grandes en el lateral (PLAY se queda hundido) y en medio la pantalla LCD con la canción (título que se desplaza, artista, tiempo, vúmetro, barra para avanzar y contador). Las bobinas giran con física real (la pequeña gira más rápido, el motor arranca y frena), FF / REW mantenidos bobinan, EJECT con la cinta parada abre la puerta y deja elegir otra canción. Vibración en todos los controles. Nuevo acabado Rosa.
- **Cover Flow más fluido**: el carrusel solo redibuja lo que se mueve, carátulas reducidas y descomprimidas fuera del hilo principal, vecinas cargadas por adelantado, efecto goma en los extremos.
- **Sugerencias mientras escribes** en YouTube: búsquedas propuestas, artistas y canciones que suenan con un toque.

### Novedades 3.4
- **Cover Flow**: tus álbumes como carátulas en 3D con reflejo (botón de las carátulas en Música y YouTube, o Ajustes → Apariencia). Desliza para pasar, toca la del centro para darle la vuelta y ver sus canciones. Tu música se agrupa por la etiqueta de álbum (o la carpeta); YouTube, por el álbum de tus Me gusta, listas y lo escuchado.
- **Vista casete retro**: el reproductor a pantalla completa como un reproductor de casete portátil: la cinta gira mientras suena y sus bobinas se vacían y se llenan según avanza la canción; pantalla LCD (pista, tiempo, barra para avanzar), teclas mecánicas (PLAY se queda hundido), contador de cinta, volumen y cuatro acabados. Se activa con el icono de la cinta en el reproductor o en Ajustes → Apariencia.
- CarPlay: «Álbumes» en Tu música.

### Novedades 3.3
- **Para ti**: sugerencias según tus gustos. Parte de tus Me gusta, de lo que más escuchas y de lo último que pusiste; pide a YouTube Music canciones parecidas y quita lo que ya conoces, lo que sueles saltar y lo marcado «No me interesa». «Tu mezcla» y estanterías «Porque te gusta…» y «Más de…».
- **Me gusta** en todas partes: tu música y YouTube, reproductor, mini reproductor, modo conducción y CarPlay («Ahora suena»).
- **Buscar en el coche**: por voz (micrófono del coche o del iPhone), búsquedas recientes y estilos de un toque. En CarPlay, pestañas Para ti, Buscar, Biblioteca y Tu música. (Apple no permite teclado en CarPlay a las apps de música.)
- **Listas propias**, **Lo que más escuchas** (canciones y artistas) y **gestos** (doble toque en la carátula = Me gusta; deslizar = cambiar de canción).

### Novedades 3.2
- **No se pausa al salir de la app ni al bloquear**: iOS a veces pausa el vídeo antes de avisar a la app; ahora se detecta (visibilidad real de la página + comprobación en la app) y vuelve a sonar al momento. «Solo audio» quita la pista de vídeo para que iOS lo trate como música.
- **Ajustes** (pestaña nueva): fundido entre canciones (0–12 s), pausa/play suaves, volumen uniforme, mono y balance; calidad de YouTube (ahorro de datos / automática / alta), solo audio, seguir con canciones parecidas; seguir donde lo dejaste, pausar al desconectar; temporizador; conducción.
- **Fundido entre canciones** de tu música: dos reproductores que se cruzan con potencia constante.
- **Volumen uniforme**: lleva cada canción a un nivel parecido (sube las bajas, baja las altas) con limitador.
- **Temporizador**: 5–90 min o «al acabar la canción»; tu música baja el volumen poco a poco antes de parar.
- **Seguir donde lo dejaste**: al abrir, la última canción en pausa y en el mismo segundo.
- **Modo conducción**: botones enormes, texto grande, deslizar para cambiar de canción, pantalla encendida; se puede abrir solo al conectar al coche.
- **CarPlay**: listas «Inicio» (YouTube) y «Tu música» y «Ahora suena» con aleatorio y repetir. Las listas en la pantalla del coche necesitan el permiso `com.apple.developer.carplay-audio` (cuenta de pago + aprobación de Apple); con la firma gratuita Prisma suena por el coche y se controla desde «Ahora suena» y el volante.

## Código

```
MultiPlay/
  App/PrismaApp.swift          arranque, sesión de audio y registro
  App/AppSettings.swift        ajustes (fundido, calidad, conducción…)
  App/SleepTimer.swift         temporizador y fundidos de volumen
  App/PlaybackMemory.swift     seguir donde lo dejaste
  App/Taste.swift              Me gusta, lo más escuchado, búsquedas, listas y Para ti
  App/VoiceSearch.swift        búsqueda por voz
  App/Albums.swift             álbumes para el Cover Flow
  UI/CoverFlowView.swift       Cover Flow
  UI/CassettePlayerView.swift  vista casete retro
  CarPlay/                     listas y «Ahora suena» de CarPlay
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
