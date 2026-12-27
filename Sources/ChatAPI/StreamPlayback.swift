import SwiftUI
import QuartzCore

struct LiveFrame {
    var text = ""
    var thought = ""
    var seconds: Int?
    var searching = false
    var drawing = false
    var imageStatus: String?
    var generatedArtwork = false
    var creatingFile = false
    var files: [ReplyFile] = []
    var images: [Data] = []
    var searchLabel = "正在搜索网页"
    var blocks: [AnswerBlock] = []
    var trail: [Int] = []
    var planning: String?
    var considering = false
    var waiting: Bool { text.isEmpty || searching || considering }
}

@MainActor
private final class PlaybackTarget: NSObject {
    weak var owner: StreamPlayback?

    @objc func tick(_ link: CADisplayLink) {
        guard let owner else { link.invalidate(); return }
        owner.display(link)
    }
}

// One publisher for the active assistant row. Receiving a packet does not invalidate
// the chat history, input controls or the rest of the screen.
@MainActor
final class StreamPlayback: ObservableObject {
    @Published private(set) var frame = LiveFrame()
    private var clock: CADisplayLink?
    private var lastFrame: CFTimeInterval?
    private var letterCredit: Double = 0
    private var fadeCredit: Double = 0
    private var dirty = false
    private var document = LiveDocument()
    private var considering = false
    private var backlog = ""
    private var notes = ""
    private var received = 0
    private var started = ContinuousClock.now
    private var firstText: Int?
    private var searching = false
    private var sources: [Citation] = []
    private var closing = false
    private var smooth = true
    private var elapsed: Int { max(0,Int(started.duration(to:.now).components.seconds)) }

    func begin(smooth: Bool) {
        clear()
        self.smooth = smooth && !UIAccessibility.isReduceMotionEnabled
        started = .now
    }

    func plan(_ label: String) {
        frame.planning = label
    }

    func generatingImage(_ status: String) {
        var next = frame
        next.planning = nil
        next.imageStatus = status
        next.generatedArtwork = true
        next.drawing = true
        frame = next
    }

    func startSearch(_ engine: SearchEngine) {
        searching = true
        frame.searchLabel = engine == .google ? "正在搜索 Google" : "Google 暂不可用，正在搜索 Bing"
        frame.searching = true
    }

    func endSearch(_ results: [Citation]) {
        // Do not attribute time spent loading search results to model thinking.
        started = .now
        receive(Wire.Part(searching:false,sources:results))
    }

    func receive(_ packet: Wire.Part) {
        dirty = true
        if let creating = packet.creatingFile { frame.creatingFile = creating }
        if !packet.files.isEmpty { frame.files = packet.files }
        if let drawing = packet.drawing {
            if drawing { frame.generatedArtwork = true }
            frame.drawing = drawing
        }
        for data in packet.images where !frame.images.contains(data) && frame.images.count < 4 {
            frame.images.append(data)
            frame.drawing = false
            frame.imageStatus = nil
        }
        if let active = packet.searching {
            searching = active
            considering = !active
        }
        for item in packet.sources where !sources.contains(where:{ $0.url == item.url }) {
            sources.append(item)
        }
        if !packet.thought.isEmpty {
            notes += packet.thought
            considering = true
        }
        if !packet.piece.isEmpty {
            if !packet.piece.trimmed.isEmpty {
                if firstText == nil || considering { firstText = elapsed }
                considering = false
            }
            backlog += packet.piece
            received += packet.piece.count
        }
        guard clock == nil else { return }
        let target = PlaybackTarget()
        target.owner = self
        let displayLink = CADisplayLink(target:target,selector:#selector(PlaybackTarget.tick(_:)))
        // Let iOS pick the actual refresh rate, including during touch tracking.
        displayLink.preferredFrameRateRange = CAFrameRateRange(minimum:30,maximum:120,preferred:60)
        displayLink.add(to:.main,forMode:.common)
        clock = displayLink
    }

    private func stopClock() {
        clock?.invalidate()
        clock = nil
        lastFrame = nil
        fadeCredit = 0
        letterCredit = 0
    }

    fileprivate func display(_ link: CADisplayLink) {
        guard link === clock else { return }
        let now = link.targetTimestamp
        let elapsed = min(0.05,max(0.001,now - (lastFrame ?? link.timestamp)))
        lastFrame = now
        // Track elapsed time rather than counting frames on 60/90/120 Hz displays.
        // Small network bursts ease in. A growing queue shortens the catch-up time.
        if !backlog.isEmpty {
            let target = closing ? 0.042 : 0.115
            letterCredit += elapsed * max(52,Double(received)/target)
            if frame.text.isEmpty { letterCredit = max(1,letterCredit) }
        }
        fadeCredit += elapsed * 60
        let age = Int(fadeCredit)
        fadeCredit -= Double(age)
        let canAppend = !backlog.isEmpty && (!smooth || letterCredit >= 1)
        if dirty || canAppend || (age > 0 && !frame.trail.isEmpty) {
            advance(age:age)
        }
        if backlog.isEmpty { letterCredit = 0 }
        if backlog.isEmpty && frame.trail.isEmpty && !dirty { stopClock() }
    }

    private func advance(age: Int = 0,immediate: Bool = false) {
        dirty = false
        var next = frame
        if !notes.isEmpty {
            next.thought += notes
            notes = ""
        }
        next.searching = searching
        next.seconds = firstText
        next.considering = considering
        next.trail = immediate ? [] : frame.trail.compactMap { $0 + age < 7 ? $0 + age : nil }
        if !backlog.isEmpty && (immediate || !smooth || letterCredit >= 1) {
            let step = max(1,Int(letterCredit))
            let complete = immediate || !smooth || received <= step || received > 8192
            let chunk = complete ? backlog[...] : backlog.prefix(step)
            let count = chunk.count
            letterCredit = max(0,letterCredit - Double(count))
            next.text.append(contentsOf:chunk)
            if !immediate {
                next.blocks = document.append(chunk)
                if smooth {
                    next.trail.insert(contentsOf:repeatElement(0,count:min(count,11)),at:0)
                    next.trail = Array(next.trail.prefix(11))
                }
            }
            if complete { backlog = ""; received = 0 }
            else {
                backlog.removeFirst(count)
                received = max(0,received - count)
            }
        }
        frame = next
    }

    func settle() async throws {
        closing = true
        let deadline = ContinuousClock.now.advanced(by:.milliseconds(380))
        while clock != nil && ContinuousClock.now < deadline {
            try await Task.sleep(for:.milliseconds(16))
        }
        try Task.checkCancellation()
    }

    func finish(_ original: Turn) -> Turn {
        stopClock()
        advance(immediate:true)
        var completed = original
        completed.text = frame.text
        if !frame.thought.trimmed.isEmpty { completed.thought = frame.thought.trimmed }
        let time = firstText ?? elapsed
        if frame.planning == nil && !frame.generatedArtwork && !(completed.searchedWeb == true && sources.isEmpty) &&
            (completed.thought != nil || time >= 5) {
            completed.thinkingSeconds = time
        }
        completed.sources = sources.isEmpty ? nil : sources
        completed.outputFiles = frame.files.isEmpty ? nil : frame.files
        completed.generatedImages = frame.images.isEmpty ? nil : frame.images
        return completed
    }

    func clear() {
        stopClock()
        dirty = false
        backlog = ""; received = 0; notes = ""
        document = LiveDocument()
        firstText = nil; sources = []; searching = false; considering = false
        closing = false
        frame = LiveFrame()
    }
}
