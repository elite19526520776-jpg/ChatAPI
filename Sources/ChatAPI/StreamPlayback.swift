import SwiftUI

struct LiveFrame {
    var text = ""
    var thought = ""
    var seconds: Int?
    var searching = false
    var searchLabel = "正在搜索网页"
    var blocks: [AnswerBlock] = []
    var trail: [Int] = []
    var considering = false
    var waiting: Bool { text.isEmpty || searching || considering }
}

// One publisher for the active assistant row. Receiving a packet does not invalidate
// the chat history, input controls or the rest of the screen.
@MainActor
final class StreamPlayback: ObservableObject {
    @Published private(set) var frame = LiveFrame()
    private var clock: Task<Void,Never>?
    private var document = LiveDocument()
    private var considering = false
    private var backlog = ""
    private var notes = ""
    private var received = 0
    private var started = ContinuousClock.now
    private var firstText: Int?
    private var packetVersion: UInt = 0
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
        packetVersion &+= 1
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
        clock = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let version = self.packetVersion
                self.advance()
                do { try await Task.sleep(for:.milliseconds(24)) } catch { return }
                if version == self.packetVersion && self.backlog.isEmpty && self.frame.trail.isEmpty {
                    self.clock = nil
                    return
                }
            }
        }
    }

    private func advance(immediate: Bool = false) {
        var next = frame
        if !notes.isEmpty {
            next.thought += notes
            notes = ""
        }
        next.searching = searching
        next.seconds = firstText
        next.considering = considering
        next.trail = immediate ? [] : frame.trail.compactMap { $0 < 6 ? $0 + 1 : nil }
        if !backlog.isEmpty {
            let step = max(1,(received + 7) / (closing ? 3 : 9))
            let complete = immediate || !smooth || received <= step || received > 4096
            let chunk = complete ? backlog[...] : backlog.prefix(step)
            let count = chunk.count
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
        clock?.cancel()
        clock = nil
        advance(immediate:true)
        var completed = original
        completed.text = frame.text
        if !frame.thought.trimmed.isEmpty { completed.thought = frame.thought.trimmed }
        let time = firstText ?? elapsed
        if !(completed.searchedWeb == true && sources.isEmpty) && (completed.thought != nil || time >= 5) {
            completed.thinkingSeconds = time
        }
        completed.sources = sources.isEmpty ? nil : sources
        return completed
    }

    func clear() {
        clock?.cancel()
        clock = nil
        backlog = ""; received = 0; notes = ""
        document = LiveDocument()
        firstText = nil; sources = []; searching = false; considering = false
        closing = false
        frame = LiveFrame()
    }
}
