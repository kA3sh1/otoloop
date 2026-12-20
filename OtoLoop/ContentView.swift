import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerEngine
    @State private var showingImporter = false
    @State private var showingPlayer = false
    @State private var searchText = ""

    private var visibleTracks: [Track] {
        let sorted = library.tracks.sorted { $0.addedAt < $1.addedAt }
        guard !searchText.isEmpty else { return sorted }
        return sorted.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) ||
            $0.artist.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.tracks.isEmpty {
                    emptyState
                } else {
                    trackList
                }
            }
            .navigationTitle("音ループ")
            .searchable(text: $searchText, prompt: "曲名・アーティスト")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingImporter = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("曲を取り込む")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if player.currentTrack != nil {
                    miniPlayer
                }
            }
            .fileImporter(isPresented: $showingImporter,
                          allowedContentTypes: [.audio],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    library.importFiles(urls)
                }
            }
            .sheet(isPresented: $showingPlayer) {
                PlayerView()
                    .environmentObject(library)
                    .environmentObject(player)
            }
            .overlay {
                if library.isImporting {
                    ProgressView("取り込み中…")
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "music.note.list")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("まだ曲がありません")
                .font(.headline)
            Text("ファイルアプリやGoogleドライブから\nMP3などを取り込むと、オフラインで再生できます。")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("曲を取り込む") { showingImporter = true }
                .buttonStyle(.borderedProminent)
        }
        .padding()
    }

    private var trackList: some View {
        List {
            ForEach(visibleTracks) { track in
                Button {
                    if player.currentTrack?.id == track.id {
                        showingPlayer = true
                    } else {
                        player.load(track, autoplay: true)
                        showingPlayer = true
                    }
                } label: {
                    HStack(spacing: 12) {
                        artworkView(for: track, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .lineLimit(1)
                                .foregroundStyle(.primary)
                            if !track.artist.isEmpty {
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        if player.currentTrack?.id == track.id {
                            Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                                .foregroundStyle(.tint)
                        }
                        Text(formatTime(track.duration))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { offsets in
                for i in offsets { library.delete(visibleTracks[i]) }
            }
        }
        .listStyle(.plain)
    }

    private var miniPlayer: some View {
        Button {
            showingPlayer = true
        } label: {
            HStack(spacing: 12) {
                if let track = player.currentTrack {
                    artworkView(for: track, size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title).lineLimit(1).font(.subheadline.weight(.medium))
                        Text("\(formatTime(player.position)) / \(formatTime(player.duration))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    player.togglePlay()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2)
                        .frame(width: 44, height: 44)
                }
                Button {
                    player.advance(auto: false)
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    func artworkView(for track: Track, size: CGFloat) -> some View {
        if let image = library.artworkImage(for: track) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.secondary.opacity(0.2))
                Image(systemName: "music.note")
                    .foregroundStyle(.secondary)
            }
            .frame(width: size, height: size)
        }
    }
}

// MARK: - プレイヤー画面

struct PlayerView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerEngine
    @Environment(\.dismiss) var dismiss
    @State private var showingEQ = false
    @State private var scrubbing: Double? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if let track = player.currentTrack {
                        artworkLarge(track)
                        VStack(spacing: 4) {
                            Text(track.title)
                                .font(.title3.weight(.semibold))
                                .multilineTextAlignment(.center)
                            if !track.artist.isEmpty {
                                Text(track.artist).foregroundStyle(.secondary)
                            }
                        }
                    }

                    waveform
                    timeLabels
                    transportControls
                    loopControls
                    speedControls
                    pitchControls
                }
                .padding()
            }
            .navigationTitle("再生中")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("閉じる") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("EQ") { showingEQ = true }
                }
            }
            .sheet(isPresented: $showingEQ) {
                EQView().environmentObject(player)
            }
        }
    }

    @ViewBuilder
    private func artworkLarge(_ track: Track) -> some View {
        if let image = library.artworkImage(for: track) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 280, maxHeight: 280)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .shadow(radius: 8)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.secondary.opacity(0.15))
                Image(systemName: "music.note")
                    .font(.system(size: 72))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 240, height: 240)
        }
    }

    private var waveform: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let progress = player.duration > 0
                ? CGFloat((scrubbing ?? player.position) / player.duration) : 0
            ZStack(alignment: .leading) {
                HStack(alignment: .center, spacing: 1) {
                    ForEach(Array(player.peaks.enumerated()), id: \.offset) { _, peak in
                        Capsule()
                            .fill(Color.secondary.opacity(0.45))
                            .frame(width: max(1, width / 240 - 1),
                                   height: max(2, CGFloat(peak) * 56))
                    }
                }
                .frame(width: width, height: 64)
                Rectangle()
                    .fill(Color.accentColor.opacity(0.25))
                    .frame(width: width * progress, height: 64)
                // AB区間の表示
                if let a = player.loopA, let b = player.loopB, player.duration > 0 {
                    Rectangle()
                        .fill(Color.orange.opacity(0.30))
                        .frame(width: width * CGFloat((b - a) / player.duration), height: 64)
                        .offset(x: width * CGFloat(a / player.duration))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let ratio = min(max(0, value.location.x / width), 1)
                        scrubbing = Double(ratio) * player.duration
                    }
                    .onEnded { value in
                        let ratio = min(max(0, value.location.x / width), 1)
                        player.seek(to: Double(ratio) * player.duration)
                        scrubbing = nil
                    }
            )
        }
        .frame(height: 64)
    }

    private var timeLabels: some View {
        HStack {
            Text(formatTime(scrubbing ?? player.position))
            Spacer()
            if player.isABLooping, let a = player.loopA, let b = player.loopB {
                Text("AB \(formatTime(a)) – \(formatTime(b))")
                    .foregroundStyle(.orange)
            }
            Spacer()
            Text(formatTime(player.duration))
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
    }

    private var transportControls: some View {
        HStack(spacing: 28) {
            Button { player.shuffle.toggle() } label: {
                Image(systemName: "shuffle")
                    .foregroundStyle(player.shuffle ? Color.accentColor : Color.secondary)
            }
            Button { player.previous() } label: {
                Image(systemName: "backward.fill").font(.title)
            }
            Button { player.skip(by: -10) } label: {
                Image(systemName: "gobackward.10").font(.title2)
            }
            Button { player.togglePlay() } label: {
                Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 64))
            }
            Button { player.skip(by: 10) } label: {
                Image(systemName: "goforward.10").font(.title2)
            }
            Button { player.advance(auto: false) } label: {
                Image(systemName: "forward.fill").font(.title)
            }
            Button {
                switch player.repeatMode {
                case .off: player.repeatMode = .all
                case .all: player.repeatMode = .one
                case .one: player.repeatMode = .off
                }
            } label: {
                Image(systemName: player.repeatMode.icon)
                    .foregroundStyle(player.repeatMode == .off ? Color.secondary : Color.accentColor)
            }
        }
    }

    private var loopControls: some View {
        HStack(spacing: 12) {
            Button {
                player.setLoopA()
            } label: {
                Label(player.loopA.map { "A \(formatTime($0))" } ?? "A点",
                      systemImage: "a.circle")
            }
            .buttonStyle(.bordered)
            .tint(player.loopA == nil ? .secondary : .orange)

            Button {
                player.setLoopB()
            } label: {
                Label(player.loopB.map { "B \(formatTime($0))" } ?? "B点",
                      systemImage: "b.circle")
            }
            .buttonStyle(.bordered)
            .tint(player.loopB == nil ? .secondary : .orange)

            if player.loopA != nil || player.loopB != nil {
                Button("解除") { player.clearLoop() }
                    .buttonStyle(.bordered)
            }
        }
    }

    private var speedControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("速度").font(.subheadline.weight(.medium))
                Spacer()
                Text(String(format: "%.2f×", player.speed))
                    .font(.subheadline.monospacedDigit())
                Button("1.00×") { player.setSpeed(1.0) }
                    .font(.caption)
            }
            Slider(value: Binding(get: { player.speed },
                                  set: { player.setSpeed($0) }),
                   in: 0.25...2.0, step: 0.01)
            HStack {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5], id: \.self) { preset in
                    Button(String(format: "%.2f×", preset)) { player.setSpeed(preset) }
                        .font(.caption)
                        .buttonStyle(.bordered)
                        .tint(abs(player.speed - preset) < 0.005 ? .accentColor : .secondary)
                    if preset != 1.5 { Spacer() }
                }
            }
        }
    }

    private var pitchControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("ピッチ").font(.subheadline.weight(.medium))
                Spacer()
                Text(player.pitchSemitones == 0 ? "±0" :
                     String(format: "%+.0f 半音", player.pitchSemitones))
                    .font(.subheadline.monospacedDigit())
                Button("リセット") { player.setPitch(0) }
                    .font(.caption)
            }
            Slider(value: Binding(get: { player.pitchSemitones },
                                  set: { player.setPitch($0.rounded()) }),
                   in: -12...12, step: 1)
        }
    }
}

// MARK: - EQ

struct EQView: View {
    @EnvironmentObject var player: PlayerEngine
    @Environment(\.dismiss) var dismiss
    private let labels = ["60", "230", "910", "3.6k", "14k"]

    var body: some View {
        NavigationStack {
            Form {
                ForEach(0..<5, id: \.self) { band in
                    VStack(alignment: .leading) {
                        HStack {
                            Text("\(labels[band]) Hz")
                            Spacer()
                            Text(String(format: "%+.0f dB", player.eqGains[band]))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: Binding(get: { player.eqGains[band] },
                                              set: { player.setEQGain(band: band, gain: $0) }),
                               in: -12...12, step: 1)
                    }
                }
                Button("すべて0に戻す") {
                    for band in 0..<5 { player.setEQGain(band: band, gain: 0) }
                }
            }
            .navigationTitle("イコライザー")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }
}
