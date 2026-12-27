import AVFoundation
import Speech
import SwiftUI

@MainActor
final class SpeechBox: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var recording = false
    @Published var speaking = false
    @Published var problem: String?
    private let engine = AVAudioEngine()
    private let narrator = AVSpeechSynthesizer()
    private var operation: SFSpeechRecognitionTask?
    private var sessionID: UUID?
    private var installedTap = false
    private var recognizer: SFSpeechRecognizer?

    override init() {
        super.init()
        narrator.delegate = self
    }

    func toggle(_ assign: @escaping (String) -> Void) {
        if recording { stopRecording(); return }
        stopAll()
        let token = UUID()
        sessionID = token
        recording = true
        Task {
            let permitted = await AVAudioApplication.requestRecordPermission()
            guard sessionID == token else { return }
            guard permitted else { report("请在系统设置中允许ChatAPI访问麦克风。"); return }
            let speechAllowed = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in continuation.resume(returning:status == .authorized) }
            }
            guard sessionID == token else { return }
            guard speechAllowed else { report("请在系统设置中允许语音识别。"); return }
            guard let service = SFSpeechRecognizer(locale:Locale(identifier:"zh-CN")), service.isAvailable else {
                report("当前无法使用中文语音识别。"); return
            }
            recognizer = service
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.record,mode:.measurement,options:[])
                try session.setActive(true)
                let request = SFSpeechAudioBufferRecognitionRequest()
                request.shouldReportPartialResults = true
                request.requiresOnDeviceRecognition = service.supportsOnDeviceRecognition
                let input = engine.inputNode
                let format = input.outputFormat(forBus:0)
                guard format.sampleRate > 0, format.channelCount > 0 else { report("没有可用的录音设备。"); return }
                input.installTap(onBus:0,bufferSize:1024,format:format) { buffer,_ in request.append(buffer) }
                installedTap = true
                engine.prepare()
                try engine.start()
                operation = service.recognitionTask(with:request) { [weak self = self] result,error in
                    let text = result?.bestTranscription.formattedString
                    let final = result?.isFinal ?? false
                    Task { @MainActor in
                        guard let self, self.sessionID == token else { return }
                        if let text { assign(text) }
                        if error != nil || final {
                            self.stopRecording()
                            if error != nil && text == nil { self.problem = "语音识别已结束，请重试或直接输入文字。" }
                        }
                    }
                }
            } catch { report("录音启动失败，请检查权限和音频设备。") }
        }
    }

    private func report(_ text: String) { stopRecording(); problem = text }

    func stopRecording() {
        sessionID = nil
        guard recording || installedTap else { return }
        engine.stop()
        if installedTap { engine.inputNode.removeTap(onBus:0); installedTap = false }
        operation?.cancel()
        operation = nil; recognizer = nil; recording = false
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
    }

    func read(_ text: String) {
        if speaking { stopAll(); return }
        stopRecording()
        guard !text.isEmpty else { return }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playback,mode:.spokenAudio)
            try audio.setActive(true)
            let line = AVSpeechUtterance(string:text)
            line.voice = AVSpeechSynthesisVoice(language:"zh-CN")
            speaking = true
            narrator.speak(line)
        } catch { problem = "暂时无法朗读，请检查音频设备。" }
    }

    func stopAll() {
        stopRecording()
        if speaking {
            narrator.stopSpeaking(at:.immediate)
            speaking = false
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.stopAll() }
    }
}
