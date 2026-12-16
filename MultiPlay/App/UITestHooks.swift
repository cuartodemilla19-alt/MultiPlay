#if DEBUG
import AVFoundation
import UIKit

/// Escenarios para las pruebas de interfaz del simulador (solo en compilaciones de desarrollo,
/// nunca en el IPA). Se activan con argumentos de arranque, p. ej. `-mpScenario web`.
enum UITestHooks {
    private static var arguments: [String] { ProcessInfo.processInfo.arguments }

    static func value(_ key: String) -> String? {
        guard let i = arguments.firstIndex(of: key), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    static func runScenarioIfNeeded() {
        guard let scenario = value("-mpScenario") else { return }
        if scenario.hasSuffix("Like") { AudioRouter.shared.setFeedbackCommandsEnabled(true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { start(scenario) }
    }

    private static let videoID = "dQw4w9WgXcQ"

    private static func start(_ scenario: String) {
        switch scenario {
        case "native", "nativeLike":
            // Audio del propio proceso: dos canciones importadas (como las copiadas al iPhone).
            let dir = LibraryStore.musicDirectory
            for name in ["Prueba nativa.wav", "Segunda nativa.wav"] {
                let url = dir.appendingPathComponent(name)
                if !FileManager.default.fileExists(atPath: url.path) { try? toneWAV(seconds: 60).write(to: url) }
            }
            LibraryStore.shared.reload()
            playImportedWhenReady(attempts: 40)
        case "web", "webLike", "webAnchor":
            // Audio producido por WebKit (como YouTube): una página con un reproductor falso
            // que imita al de YouTube y suena con un tono.
            if scenario == "webAnchor" { NowPlayingAnchor.shared.forceEnabled = true }
            let yt = YouTubeController.shared
            yt.webView.loadHTMLString(fakeYouTubePage,
                                      baseURL: URL(string: "https://m.youtube.com/watch?v=\(videoID)"))
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                let song = MediaItem(kind: .youtube, ref: videoID, title: "Prueba web", artist: "Prisma", duration: 60)
                let other = MediaItem(kind: .youtube, ref: "kJQP7kiw5Fk", title: "Siguiente web", artist: "Prisma", duration: 60)
                Player.shared.play([song, other], from: "Prueba")
            }
        default:
            break
        }
    }

    /// Espera a que la biblioteca lea los archivos y reproduce las canciones de prueba.
    private static func playImportedWhenReady(attempts: Int) {
        let items = LibraryStore.shared.tracks
            .filter { $0.title.localizedCaseInsensitiveContains("nativa") }
            .map(MediaItem.init(track:))
        if items.count >= 2 || attempts <= 0 {
            Player.shared.play(items, from: "Prueba")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { playImportedWhenReady(attempts: attempts - 1) }
    }

    static func toneWAV(seconds: Int) -> Data {
        let rate = 22_050
        let count = rate * seconds
        var data = Data()
        func append<T>(_ v: T) { withUnsafeBytes(of: v) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + count * 2).littleEndian)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16).littleEndian)
        append(UInt16(1).littleEndian); append(UInt16(1).littleEndian)
        append(UInt32(rate).littleEndian); append(UInt32(rate * 2).littleEndian)
        append(UInt16(2).littleEndian); append(UInt16(16).littleEndian)
        data.append(contentsOf: Array("data".utf8)); append(UInt32(count * 2).littleEndian)
        var samples = [Int16](repeating: 0, count: count)
        for i in 0..<count {
            samples[i] = Int16(2500 * sin(2 * Double.pi * 440 * Double(i) / Double(rate)))
        }
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    /// Página que imita a m.youtube.com/watch: un <video> con un tono y un "movie_player"
    /// con la misma interfaz que usa la app (playVideo, pauseVideo, seekTo, getVideoData…).
    private static let fakeYouTubePage = """
    <!doctype html><html><head><meta name="viewport" content="width=device-width"><title>Prueba web - YouTube</title></head>
    <body style="background:#000"><div id="movie_player"><video id="v" playsinline loop></video></div>
    <script>
    (function(){
      var sr=22050, n=sr*60, buf=new ArrayBuffer(44+n*2), dv=new DataView(buf);
      function s(o,t){for(var i=0;i<t.length;i++)dv.setUint8(o+i,t.charCodeAt(i));}
      s(0,'RIFF');dv.setUint32(4,36+n*2,true);s(8,'WAVEfmt ');dv.setUint32(16,16,true);
      dv.setUint16(20,1,true);dv.setUint16(22,1,true);dv.setUint32(24,sr,true);dv.setUint32(28,sr*2,true);
      dv.setUint16(32,2,true);dv.setUint16(34,16,true);s(36,'data');dv.setUint32(40,n*2,true);
      for(var i=0;i<n;i++)dv.setInt16(44+i*2,Math.round(2500*Math.sin(2*Math.PI*523*i/sr)),true);
      var v=document.getElementById('v');
      v.src=URL.createObjectURL(new Blob([buf],{type:'audio/wav'}));
      var p=document.getElementById('movie_player'), id='\(videoID)';
      p.getVideoData=function(){return {video_id:id,title:'Prueba web',author:'MultiPlay'};};
      p.playVideo=function(){var r=v.play();if(r&&r.catch)r.catch(function(){});};
      p.pauseVideo=function(){v.pause();};
      p.seekTo=function(t){v.currentTime=t;};
      p.loadVideoById=function(o){id=(o&&o.videoId)||id;v.currentTime=0;p.playVideo();};
      p.cueVideoById=function(o){id=(o&&o.videoId)||id;v.currentTime=0;};
      p.getPlayerState=function(){return v.paused?2:1;};
      p.setPlaybackRate=function(r){v.playbackRate=r;};
    })();
    </script></body></html>
    """
}
#endif
