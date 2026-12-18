import AVFoundation
import Speech

/// Búsqueda por voz: «pon Despacito», «Shakira», «música para conducir»… Sirve en la app, en el modo
/// conducción y en CarPlay (usa el micrófono del coche si está conectado). La música se pausa mientras
/// escucha y, si no entiende nada, vuelve a sonar.
final class VoiceSearch: ObservableObject {
    static let shared = VoiceSearch()

    enum State: Equatable {
        case idle
        case listening
        case searching
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var transcript = ""

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var finishWork: DispatchWorkItem?
    private var completion: ((String?) -> Void)?
    private var resumeSource: Activity.Source?
    private var tapInstalled = false

    var isListening: Bool { state == .listening }

    /// Escucha y devuelve lo que se dijo, ya limpio («pon X» → «X»), o nil.
    func listen(_ done: @escaping (String?) -> Void) {
        guard state != .listening else { return }
        completion = done
        transcript = ""
        authorize { [weak self] ok in
            guard let self else { return }
            if ok { self.begin() } else {
                self.fail("Permite el micrófono y el reconocimiento de voz a Prisma en Ajustes de iOS.")
            }
        }
    }

    /// Escucha, busca y pone lo encontrado (con canciones parecidas después).
    func listenAndPlay(onResult: ((String?) -> Void)? = nil) {
        listen { [weak self] text in
            guard let self, let text else { onResult?(nil); return }
            self.search(text, play: true) { _ in onResult?(text) }
        }
    }

    /// Busca en YouTube y, con `play`, empieza a sonar el primer resultado seguido del resto.
    func search(_ text: String, play: Bool, done: (([YouTubeSong]) -> Void)? = nil) {
        state = .searching
        SearchHistory.shared.add(text)
        Task { @MainActor in
            let found = (try? await YouTubeSearch.search(text)) ?? []
            self.state = .idle
            if play {
                if found.isEmpty {
                    YouTubePlayer.shared.announce("No encontré «\(text)»")
                    self.resumePrevious()
                } else {
                    YouTubePlayer.shared.play(found, startAt: 0)
                    YouTubePlayer.shared.announce("Sonando «\(found[0].title)»")
                }
            }
            Log.add("Búsqueda por voz «\(text)»: \(found.count) canciones")
            done?(found)
        }
    }

    func cancel() { finish(cancelled: true) }

    // MARK: - Lo que se dice → búsqueda

    private static let prefixes = ["oye siri", "oye prisma", "por favor", "quiero escuchar", "quiero oír", "quiero oir",
                                   "ponme", "pon", "reproduce", "reproducir", "toca", "tócame", "escuchar",
                                   "busca", "buscar", "play", "la canción", "canción", "música de", "algo de"]
    private static let suffixes = ["en prisma", "por favor", "gracias", "en youtube"]

    /// «Pon Despacito de Luis Fonsi, por favor» → «Despacito de Luis Fonsi».
    static func cleanQuery(_ spoken: String) -> String {
        var text = spoken.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        var changed = true
        while changed {
            changed = false
            for prefix in prefixes {
                if let range = text.range(of: prefix, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) {
                    let rest = text[range.upperBound...]
                    guard rest.isEmpty || rest.first == " " || rest.first == "," else { continue }
                    text = String(rest).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
                    changed = true
                }
            }
            for suffix in suffixes {
                if let range = text.range(of: suffix, options: [.caseInsensitive, .diacriticInsensitive, .anchored, .backwards]) {
                    text = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
                    changed = true
                }
            }
        }
        return text
    }

    // MARK: - Micrófono

    private func authorize(_ done: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            guard status == .authorized else { DispatchQueue.main.async { done(false) }; return }
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                DispatchQueue.main.async { done(granted) }
            }
        }
    }

    private func begin() {
        let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "es-ES"))
        guard let recognizer, recognizer.isAvailable else {
            fail("El reconocimiento de voz no está disponible ahora. Prueba con conexión a internet.")
            return
        }
        pausePlayback()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: [.allowBluetooth])
            try session.setActive(true)
        } catch {
            fail("No se pudo usar el micrófono: \(error.localizedDescription)")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .search
        self.request = request
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail("No hay micrófono disponible.")
            return
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        tapInstalled = true
        engine.prepare()
        do { try engine.start() } catch {
            fail("No se pudo usar el micrófono: \(error.localizedDescription)")
            return
        }
        state = .listening
        Log.add("Escuchando búsqueda por voz")
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.state == .listening else { return }
                if let result {
                    self.transcript = result.bestTranscription.formattedString
                    // Termina tras una pausa al hablar (o al momento si ya es definitivo).
                    self.scheduleFinish(after: result.isFinal ? 0 : 1.4)
                } else if error != nil {
                    self.finish(cancelled: false)
                }
            }
        }
        scheduleFinish(after: 8)   // si no dice nada
    }

    private func scheduleFinish(after seconds: Double) {
        finishWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.finish(cancelled: false) }
        finishWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func stopAudio() {
        finishWork?.cancel()
        finishWork = nil
        if engine.isRunning { engine.stop() }
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        AudioSessionSetup.activate()   // vuelve al modo «reproducción»
    }

    private func finish(cancelled: Bool) {
        guard state == .listening else { return }
        stopAudio()
        state = .idle
        let text = Self.cleanQuery(transcript)
        let done = completion
        completion = nil
        if cancelled || text.isEmpty {
            resumePrevious()
            done?(nil)
        } else {
            resumeSource = nil
            done?(text)
        }
    }

    private func fail(_ message: String) {
        if state == .listening { stopAudio() } else { AudioSessionSetup.activate() }
        state = .failed(message)
        Log.add("Búsqueda por voz: \(message)")
        resumePrevious()
        let done = completion
        completion = nil
        done?(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if case .failed = self?.state { self?.state = .idle }
        }
    }

    private func pausePlayback() {
        if YouTubePlayer.shared.isPlaying || YouTubePlayer.shared.isBuffering {
            resumeSource = .youtube
            YouTubePlayer.shared.pause()
        } else if LocalPlayer.shared.isPlaying {
            resumeSource = .local
            LocalPlayer.shared.pause(fade: 0.01)
        } else {
            resumeSource = nil
        }
    }

    private func resumePrevious() {
        switch resumeSource {
        case .youtube: YouTubePlayer.shared.resume()
        case .local: LocalPlayer.shared.play()
        case nil: break
        }
        resumeSource = nil
    }
}
