import AVFoundation
import Speech

/// Распознавание словацкой речи для упражнений «Произнесите вслух».
///
/// Важно для стабильности: формат микрофона читается только ПОСЛЕ того, как аудиосессия
/// переключена в режим записи, и каждый раз на новом AVAudioEngine. Иначе iOS отдаёт
/// пустой формат (0 Гц, 0 каналов), и installTap мгновенно закрывает приложение.
final class SpeechRecognizer: ObservableObject {
    @Published var transcript = ""
    @Published var isRecording = false
    @Published var error: String?

    private static let locale = Locale(identifier: "sk-SK")
    private var recognizer: SFSpeechRecognizer?
    private var engine: AVAudioEngine?
    private var tapInstalled = false
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var autoStop: DispatchWorkItem?
    private var starting = false

    /// Поддерживает ли устройство распознавание словацкого.
    static var isSupported: Bool {
        SFSpeechRecognizer(locale: locale)?.isAvailable ?? false
    }

    deinit {
        autoStop?.cancel()
        task?.cancel()
        releaseEngine()
    }

    func toggle() {
        if isRecording {
            stop()
        } else {
            start()
        }
    }

    func start() {
        guard !starting, !isRecording else { return }
        starting = true
        error = nil
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    self.starting = false
                    self.error = "Нет доступа к распознаванию речи. Разрешите его в Настройках → Slovíčko."
                    return
                }
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    DispatchQueue.main.async {
                        self.starting = false
                        if granted {
                            self.begin()
                        } else {
                            self.error = "Нет доступа к микрофону. Разрешите его в Настройках → Slovíčko."
                        }
                    }
                }
            }
        }
    }

    private func begin() {
        if recognizer == nil {
            recognizer = SFSpeechRecognizer(locale: Self.locale)
        }
        guard let recognizer, recognizer.isAvailable else {
            error = "Распознавание словацкого сейчас недоступно (нужен интернет)."
            return
        }
        // На всякий случай убираем остатки прошлой записи и глушим озвучку.
        task?.cancel()
        task = nil
        releaseEngine()
        Speech.shared.stop()

        // 1. Сначала переключаем аудиосессию в режим записи…
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .measurement,
                                    options: [.duckOthers, .defaultToSpeaker, .allowBluetooth])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            fail("Не удалось включить микрофон.")
            return
        }
        guard session.isInputAvailable else {
            fail("Микрофон недоступен.")
            return
        }

        // 2. …и только потом создаём движок и читаем формат входа.
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail("Не удалось получить звук с микрофона. Попробуйте ещё раз.")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak request] buffer, _ in
            request?.append(buffer)
        }
        self.engine = engine
        self.request = request
        tapInstalled = true

        engine.prepare()
        do {
            try engine.start()
        } catch {
            releaseEngine()
            self.request = nil
            fail("Не удалось начать запись.")
            return
        }

        transcript = ""
        isRecording = true
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let result {
                    self.transcript = result.bestTranscription.formattedString
                    if result.isFinal { self.stop() }
                }
                if error != nil && self.isRecording {
                    self.stop()
                }
            }
        }

        // Не держим микрофон дольше 10 секунд.
        let work = DispatchWorkItem { [weak self] in self?.stop() }
        autoStop = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
    }

    func stop() {
        autoStop?.cancel()
        autoStop = nil
        guard isRecording || engine != nil || request != nil || task != nil else { return }
        request?.endAudio()
        releaseEngine()
        task?.finish()
        task = nil
        request = nil
        if isRecording {
            isRecording = false
        }
        restorePlayback()
    }

    // MARK: - Вспомогательное

    private func fail(_ message: String) {
        error = message
        isRecording = false
        restorePlayback()
    }

    private func releaseEngine() {
        guard let engine else { return }
        if engine.isRunning {
            engine.stop()
        }
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
        }
        tapInstalled = false
        self.engine = nil
    }

    /// Возвращаем режим воспроизведения для озвучки.
    private func restorePlayback() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
    }
}
