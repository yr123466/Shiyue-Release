import AVFoundation
import SwiftUI
import NaturalLanguage

@MainActor final class Narration: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    struct Cue: Equatable {
        let chapter:Int
        let range:NSRange
        let place:Place
    }
    @Published private(set) var cue:Cue?
    @Published private(set) var paused = false
    @Published private(set) var deadline:Date?
    @Published var failure:String?
    private let player = AVSpeechSynthesizer()
    private var current:AVSpeechUtterance?
    private var source:Document?
    private var cleanup = Cleanup()
    private var chapter = 0
    private var text:RenderText?
    private var offset = 0
    private var clock:Task<Void,Never>?
    private var audioActive = false
    private let defaults = UserDefaults.standard
    var playing:Bool { cue != nil }

    override init() {
        super.init()
        player.delegate = self
        NotificationCenter.default.addObserver(self,selector:#selector(interrupted(_:)),name:AVAudioSession.interruptionNotification,object:nil)
    }
    @objc private func interrupted(_ notification:Notification) {
        if let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
           type == AVAudioSession.InterruptionType.began.rawValue, playing { stop() }
    }
    func start(document:Document,at place:Place,cleanup:Cleanup,minutes:Int) {
        stop()
        self.source = document
        self.cleanup = cleanup
        chapter = place.chapter
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback,mode:.spokenAudio)
            try session.setActive(true)
            audioActive = true
            let rendered = try RenderText(document.chapters[chapter],cleanup)
            text = rendered
            offset = rendered.location(place)
            setTimer(minutes)
            try advance()
        } catch { stop(); failure = error.localizedDescription }
    }
    func setTimer(_ minutes:Int) {
        clock?.cancel()
        deadline = minutes == 0 ? nil : Date().addingTimeInterval(Double(minutes*60))
        guard minutes > 0 else { return }
        clock = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(minutes*60)) } catch { return }
            self?.stop()
        }
    }
    func toggle() {
        if paused { if player.continueSpeaking() { paused = false } }
        else if player.pauseSpeaking(at:.immediate) { paused = true }
    }
    func stop() {
        current = nil
        clock?.cancel()
        clock = nil
        deadline = nil
        source = nil
        text = nil
        cue = nil
        paused = false
        player.stopSpeaking(at:.immediate)
        if audioActive {
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
            audioActive = false
        }
    }
    private func advance() throws {
        guard let source else { return }
        if let deadline, Date() >= deadline { stop(); return }
        while let rendered = text {
            let value = rendered.body as NSString
            if offset >= value.length || rendered.spans.isEmpty {
                chapter += 1
                guard chapter < source.chapters.count else { stop(); return }
                text = try RenderText(source.chapters[chapter],cleanup)
                offset = 0
                continue
            }
            let span = NarrationSlice.next(in:value,from:offset)
            let words = value.substring(with:span).trimmed
            offset = NSMaxRange(span)
            if words.isEmpty { continue }
            let part = AVSpeechUtterance(string:words)
            let speed = defaults.double(forKey:"speechSpeed")
            part.rate = min(AVSpeechUtteranceMaximumSpeechRate,max(AVSpeechUtteranceMinimumSpeechRate,
                AVSpeechUtteranceDefaultSpeechRate * Float(speed > 0 ? speed : 1)))
            let selected = defaults.string(forKey:"speechVoice") ?? ""
            if !selected.isEmpty, let voice = AVSpeechSynthesisVoice(identifier:selected) { part.voice = voice }
            else {
                let language = NLLanguageRecognizer.dominantLanguage(for:words)?.rawValue ?? "zh-CN"
                part.voice = AVSpeechSynthesisVoice(language:language.hasPrefix("zh") ? "zh-CN" : language)
            }
            current = part
            cue = Cue(chapter:chapter,range:span,place:rendered.place(chapter:chapter,at:span.location))
            player.speak(part)
            return
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didFinish utterance:AVSpeechUtterance) {
        let identity = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self,let current = self.current,ObjectIdentifier(current) == identity else { return }
            do { try self.advance() } catch { self.stop(); self.failure = error.localizedDescription }
        }
    }
}

struct NarrationSettings:View {
    @ObservedObject var speaker:Narration
    var begin:()->Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("speechVoice") private var voice = ""
    @AppStorage("speechSpeed") private var speed = 1.0
    @AppStorage("speechSleep") private var minutes = 0
    @State private var voices = [AVSpeechSynthesisVoice]()
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    Picker("音色",selection:$voice) {
                        Text("自动识别语言").tag("")
                        ForEach(voices,id:\.identifier) { v in
                            Text(v.name + " · " + v.language).tag(v.identifier)
                        }
                    }
                    HStack {
                        Text("语速")
                        Slider(value:$speed,in:0.5...1.8,step:0.1)
                        Text(String(format:"%.1f×",speed)).monospacedDigit()
                    }
                    Picker("定时关闭",selection:$minutes) {
                        Text("不定时").tag(0)
                        ForEach([5,10,15,20,30,45,60,90],id:\.self) { Text("\($0) 分钟").tag($0) }
                    }.onChange(of:minutes) { _, n in if speaker.playing { speaker.setTimer(n) } }
                    if let end = speaker.deadline { LabeledContent("结束时间",value:end.formatted(date:.omitted,time:.shortened)) }
                } footer: { Text("语速和音色从下一句生效。可在系统辅助功能中下载更多声音。退出阅读器会停止朗读。") }
                if speaker.playing {
                    Button(speaker.paused ? "继续朗读" : "暂停朗读") { speaker.toggle() }
                    Button("停止朗读",role:.destructive) { speaker.stop(); dismiss() }
                }
                Button(speaker.playing ? "从当前位置重新开始" : "从当前位置朗读") { dismiss(); begin() }
            }.navigationTitle("语音朗读").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.confirmationAction) { Button("完成") { dismiss() } } }
                .onAppear {
                    voices = AVSpeechSynthesisVoice.speechVoices().sorted { a,b in
                        if a.language.hasPrefix("zh") != b.language.hasPrefix("zh") { return a.language.hasPrefix("zh") }
                        return (a.language,a.name) < (b.language,b.name)
                    }
                }
        }
    }
}
