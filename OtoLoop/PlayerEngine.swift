import Foundation
import AVFoundation
import MediaPlayer
import UIKit

enum RepeatMode: String, CaseIterable {
    case off, all, one
    var label: String {
        switch self {
        case .off: return "リピートなし"
        case .all: return "全曲リピート"
        case .one: return "1曲リピート"
        }
    }
    var icon: String {
        switch self {
        case .off: return "repeat"
        case .all: return "repeat"
        case .one: return "repeat.1"
        }
    }
}

/// 再生エンジン。
/// AVAudioEngine + AVAudioUnitTimePitch で、速度とピッチを個別に変えながら
/// バックグラウンド再生・ロック画面操作に対応する。ネットワークは使わない。
@MainActor
final class PlayerEngine: ObservableObject {
    @Published var currentTrack: Track?
    @Published var isPlaying = false
    @Published var position: Double = 0
    @Published var speed: Double = 1.0            // 0.25 ... 2.0
    @Published var pitchSemitones: Double = 0     // -12 ... +12
    @Published var loopA: Double?
    @Published var loopB: Double?
    @Published var repeatMode: RepeatMode = .off
    @Published var shuffle = false
    @Published var eqGains: [Double] = [0, 0, 0, 0, 0]  // dB, 60/230/910/3.6k/14k Hz
    @Published var peaks: [Float] = []

    /// 曲が切り替わったとき・設定が変わったときにライブラリへ保存するためのコールバック
    var onTrackSettingsChanged: ((Track) -> Void)?
    /// 次曲・前曲の決定に使う現在の再生リスト
    var playlistProvider: () -> [Track] = { [] }
    var fileURLProvider: (Track) -> URL = { _ in URL(fileURLWithPath: "/dev/null") }
    var artworkProvider: (Track) -> UIImage? = { _ in nil }

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let eq = AVAudioUnitEQ(numberOfBands: 5)

    private var audioFile: AVAudioFile?
    private var sampleRate: Double = 44100
    private var needsSchedule = true
    private var anchorDate = Date()
    private var anchorPosition: Double = 0
    private var scheduleGeneration = 0
    private var timer: Timer?
    private var peaksCache: [UUID: [Float]] = [:]

    var duration: Double { currentTrack?.duration ?? 0 }
    var isABLooping: Bool { loopA != nil && loopB != nil }

    init() {
        let freqs: [Float] = [60, 230, 910, 3600, 14000]
        for (i, band) in eq.bands.enumerated() {
            band.filterType = .parametric
            band.frequency = freqs[i]
            band.bandwidth = 1.0
            band.gain = 0
            band.bypass = false
        }
        engine.attach(playerNode)
        engine.attach(timePitch)
        engine.attach(eq)
        engine.connect(playerNode, to: timePitch, format: nil)
        engine.connect(timePitch, to: eq, format: nil)
        engine.connect(eq, to: engine.mainMixerNode, format: nil)

        setupAudioSession()
        setupRemoteCommands()
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleInterruption),
            name: AVAudioSession.interruptionNotification, object: nil)
    }

    // MARK: - オーディオセッション（バックグラウンド再生）

    private func setupAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        if type == .began, isPlaying {
            pause()
        }
    }

    // MARK: - 読み込み・再生

    func load(_ track: Track, autoplay: Bool) {
        saveSettingsOfCurrent()
        currentTrack = track
        speed = track.speed
        pitchSemitones = track.pitchSemitones
        loopA = track.loopA
        loopB = track.loopB
        position = min(track.lastPosition, max(0, track.duration - 1))
        applySpeedPitch()
        applyEQ()

        do {
            audioFile = try AVAudioFile(forReading: fileURLProvider(track))
            sampleRate = audioFile?.processingFormat.sampleRate ?? 44100
        } catch {
            audioFile = nil
        }
        playerNode.stop()
        scheduleGeneration += 1
        needsSchedule = true
        isPlaying = false
        peaks = peaksCache[track.id] ?? []
        if peaks.isEmpty { computePeaks(for: track) }
        updateNowPlaying()
        if autoplay { play() }
    }

    func play() {
        guard currentTrack != nil, audioFile != nil else { return }
        setupAudioSession()
        if !engine.isRunning { try? engine.start() }
        if needsSchedule {
            scheduleSegment(from: position)
        }
        playerNode.play()
        isPlaying = true
        anchorDate = Date()
        anchorPosition = position
        startTimer()
        updateNowPlaying()
    }

    func pause() {
        position = currentPosition()
        playerNode.pause()
        isPlaying = false
        stopTimer()
        saveSettingsOfCurrent()
        updateNowPlaying()
    }

    func togglePlay() { isPlaying ? pause() : play() }

    func seek(to seconds: Double) {
        let target = min(max(0, seconds), max(0, duration - 0.05))
        position = target
        playerNode.stop()
        scheduleGeneration += 1
        needsSchedule = true
        if isPlaying {
            if !engine.isRunning { try? engine.start() }
            scheduleSegment(from: target)
            playerNode.play()
            anchorDate = Date()
            anchorPosition = target
        }
        updateNowPlaying()
    }

    func skip(by delta: Double) { seek(to: currentPosition() + delta) }

    // MARK: - 区間スケジュール

    private func segmentEnd(from start: Double) -> Double {
        if isABLooping, let b = loopB, b > start { return b }
        return duration
    }

    private func scheduleSegment(from start: Double) {
        guard let file = audioFile else { return }
        let end = segmentEnd(from: start)
        let startFrame = AVAudioFramePosition(start * sampleRate)
        let frameCount = AVAudioFrameCount(max(0, (end - start) * sampleRate))
        guard frameCount > 0 else { return }
        scheduleGeneration += 1
        let generation = scheduleGeneration
        playerNode.scheduleSegment(file, startingFrame: startFrame, frameCount: frameCount,
                                   at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, generation == self.scheduleGeneration else { return }
                self.segmentFinished()
            }
        }
        needsSchedule = false
    }

    private func segmentFinished() {
        if isABLooping, let a = loopA {
            // AB区間を繰り返す
            position = a
            needsSchedule = true
            scheduleSegment(from: a)
            if isPlaying {
                playerNode.play()
                anchorDate = Date()
                anchorPosition = a
            }
            updateNowPlaying()
            return
        }
        // 曲の終わり
        if repeatMode == .one, let track = currentTrack {
            position = 0
            needsSchedule = true
            scheduleSegment(from: 0)
            playerNode.play()
            anchorDate = Date()
            anchorPosition = 0
            updateNowPlaying()
            return
        }
        advance(auto: true)
    }

    // MARK: - 次曲・前曲

    func advance(auto: Bool) {
        let list = playlistProvider()
        guard let current = currentTrack, !list.isEmpty else { stopAtEnd(); return }
        if shuffle, list.count > 1 {
            var next = list.randomElement()!
            while next.id == current.id { next = list.randomElement()! }
            load(next, autoplay: true)
            return
        }
        guard let idx = list.firstIndex(where: { $0.id == current.id }) else { stopAtEnd(); return }
        let nextIdx = idx + 1
        if nextIdx < list.count {
            load(list[nextIdx], autoplay: true)
        } else if repeatMode == .all || !auto {
            load(list[0], autoplay: true)
        } else {
            stopAtEnd()
        }
    }

    func previous() {
        if currentPosition() > 3 { seek(to: 0); return }
        let list = playlistProvider()
        guard let current = currentTrack,
              let idx = list.firstIndex(where: { $0.id == current.id }) else { seek(to: 0); return }
        let prev = list[(idx - 1 + list.count) % list.count]
        load(prev, autoplay: isPlaying)
    }

    private func stopAtEnd() {
        isPlaying = false
        position = 0
        needsSchedule = true
        stopTimer()
        saveSettingsOfCurrent()
        updateNowPlaying()
    }

    // MARK: - 速度・ピッチ・ABループ・EQ

    func setSpeed(_ value: Double) {
        position = currentPosition()
        speed = min(max(0.25, value), 2.0)
        applySpeedPitch()
        anchorDate = Date()
        anchorPosition = position
        saveSettingsOfCurrent()
        updateNowPlaying()
    }

    func setPitch(_ semitones: Double) {
        pitchSemitones = min(max(-12, semitones), 12)
        applySpeedPitch()
        saveSettingsOfCurrent()
    }

    private func applySpeedPitch() {
        timePitch.rate = Float(speed)
        timePitch.pitch = Float(pitchSemitones * 100)  // cents
    }

    func setLoopA() {
        loopA = currentPosition()
        if let b = loopB, let a = loopA, b <= a { loopB = nil }
        saveSettingsOfCurrent()
    }

    func setLoopB() {
        let now = currentPosition()
        if let a = loopA, now > a {
            loopB = now
            saveSettingsOfCurrent()
            seek(to: a)  // 区間の頭からループ開始
        } else {
            loopA = now
            loopB = nil
            saveSettingsOfCurrent()
        }
    }

    func clearLoop() {
        loopA = nil
        loopB = nil
        saveSettingsOfCurrent()
        // 区間スケジュールを曲末までに戻す
        seek(to: currentPosition())
    }

    func setEQGain(band: Int, gain: Double) {
        guard eqGains.indices.contains(band) else { return }
        eqGains[band] = min(max(-12, gain), 12)
        applyEQ()
    }

    private func applyEQ() {
        for (i, band) in eq.bands.enumerated() where eqGains.indices.contains(i) {
            band.gain = Float(eqGains[i])
        }
    }

    // MARK: - 位置

    func currentPosition() -> Double {
        guard isPlaying else { return position }
        let elapsed = Date().timeIntervalSince(anchorDate) * speed
        return min(anchorPosition + elapsed, duration)
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.position = self.currentPosition()
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func saveSettingsOfCurrent() {
        guard var track = currentTrack else { return }
        track.speed = speed
        track.pitchSemitones = pitchSemitones
        track.loopA = loopA
        track.loopB = loopB
        track.lastPosition = currentPosition()
        currentTrack = track
        onTrackSettingsChanged?(track)
    }

    // MARK: - ロック画面・イヤホン操作

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlay() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.advance(auto: false) }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            if let e = event as? MPChangePlaybackPositionCommandEvent {
                Task { @MainActor in self?.seek(to: e.positionTime) }
            }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let track = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyPlaybackDuration: track.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentPosition(),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? speed : 0,
        ]
        if let image = artworkProvider(track) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: - 波形

    private func computePeaks(for track: Track) {
        let url = fileURLProvider(track)
        let id = track.id
        Task.detached(priority: .utility) {
            let bins = 240
            var result = [Float](repeating: 0, count: bins)
            if let file = try? AVAudioFile(forReading: url) {
                let totalFrames = file.length
                let framesPerBin = max(1, totalFrames / Int64(bins))
                let format = file.processingFormat
                let capacity: AVAudioFrameCount = 65536
                if let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) {
                    var frameIndex: Int64 = 0
                    while file.framePosition < totalFrames {
                        do { try file.read(into: buffer) } catch { break }
                        guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
                        let stride = max(1, Int(framesPerBin) / 400)
                        var i = 0
                        while i < Int(buffer.frameLength) {
                            let bin = min(bins - 1, Int((frameIndex + Int64(i)) / framesPerBin))
                            let v = abs(channels[0][i])
                            if v > result[bin] { result[bin] = v }
                            i += stride
                        }
                        frameIndex += Int64(buffer.frameLength)
                    }
                }
            }
            let peaks = result
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.peaksCache[id] = peaks
                if self.currentTrack?.id == id { self.peaks = peaks }
            }
        }
    }
}
