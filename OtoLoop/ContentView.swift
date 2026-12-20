import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerEngine
    @State private var showingImporter = false
    @State private var showingFolderImporter = false
    @State private var showingPlayer = false
    @State private var searchText = ""
    @State private var currentFolder = ""
    @State private var selectedTag: String? = nil
    @State private var showingNewFolder = false
    @State private var newFolderName = ""
    @State private var editingTagsTrack: Track? = nil

    private var isFiltering: Bool {
        !searchText.isEmpty || selectedTag != nil
    }

    private var displayedTracks: [Track] {
        if isFiltering {
            return library.tracks.filter { track in
                let tagOK = selectedTag.map { track.tags.contains($0) } ?? true
                let searchOK = searchText.isEmpty
                    || track.title.localizedCaseInsensitiveContains(searchText)
                    || track.artist.localizedCaseInsensitiveContains(searchText)
                    || track.folderPath.localizedCaseInsensitiveContains(searchText)
                    || track.tags.contains { $0.localizedCaseInsensitiveContains(searchText) }
                return tagOK && searchOK
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        return library.tracks(inFolder: currentFolder)
    }

    private var folderTitle: String {
        currentFolder.isEmpty ? "音ループ" : (currentFolder.split(separator: "/").last.map(String.init) ?? currentFolder)
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.tracks.isEmpty && library.folders.isEmpty {
                    emptyState
                } else {
                    mainList
                }
            }
            .navigationTitle(folderTitle)
            .searchable(text: $searchText, prompt: "曲名・アーティスト・タグ")
            .toolbar {
                if !currentFolder.isEmpty && !isFiltering {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            var parts = currentFolder.split(separator: "/").map(String.init)
                            parts.removeLast()
                            currentFolder = parts.joined(separator: "/")
                        } label: {
                            Label("戻る", systemImage: "chevron.left")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showingImporter = true
                        } label: {
                            Label("曲を取り込む", systemImage: "music.note")
                        }
                        Button {
                            showingFolderImporter = true
                        } label: {
                            Label("フォルダごと取り込む（Driveなど）", systemImage: "folder")
                        }
                        Button {
                            newFolderName = ""
                            showingNewFolder = true
                        } label: {
                            Label("新規フォルダ", systemImage: "folder.badge.plus")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("取り込み・新規フォルダ")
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
                    library.importFiles(urls, into: currentFolder)
                }
            }
            .fileImporter(isPresented: $showingFolderImporter,
                          allowedContentTypes: [.folder],
                          allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first {
                    library.importFolder(url, into: currentFolder)
                }
            }
            .alert("新規フォルダ", isPresented: $showingNewFolder) {
                TextField("フォルダ名", text: $newFolderName)
                Button("キャンセル", role: .cancel) {}
                Button("作成") {
                    library.createFolder(named: newFolderName, in: currentFolder)
                }
            }
            .sheet(isPresented: $showingPlayer) {
                PlayerView()
                    .environmentObject(library)
                    .environmentObject(player)
            }
            .sheet(item: $editingTagsTrack) { track in
                TagEditView(track: track)
                    .environmentObject(library)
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
            Text("ファイルアプリやGoogleドライブから取り込むと、\nオフラインで再生できます。\nフォルダごと取り込むと階層もそのまま再現されます。")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("曲を取り込む") { showingImporter = true }
                .buttonStyle(.borderedProminent)
            Button("フォルダごと取り込む") { showingFolderImporter = true }
                .buttonStyle(.bordered)
        }
        .padding()
    }

    private var mainList: some View {
        VStack(spacing: 0) {
            if !library.allTags.isEmpty {
                tagBar
            }
            List {
                if !isFiltering {
                    ForEach(library.subfolders(of: currentFolder), id: \.self) { name in
                        Button {
                            currentFolder = currentFolder.isEmpty ? name : currentFolder + "/" + name
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "folder.fill")
                                    .foregroundStyle(.tint)
                                    .frame(width: 48, height: 48)
                                Text(name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                ForEach(displayedTracks) { track in
                    trackRow(track)
                }
                .onDelete { offsets in
                    for i in offsets { library.delete(displayedTracks[i]) }
                }
            }
            .listStyle(.plain)
        }
    }

    private var tagBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(library.allTags, id: \.self) { tag in
                    Button {
                        selectedTag = (selectedTag == tag) ? nil : tag
                    } label: {
                        Text("#\(tag)")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(selectedTag == tag ? Color.accentColor : Color.secondary.opacity(0.15),
                                        in: Capsule())
                            .foregroundStyle(selectedTag == tag ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func trackRow(_ track: Track) -> some View {
        Button {
            player.load(track, autoplay: true)
            showingPlayer = true
        } label: {
            HStack(spacing: 12) {
                artworkView(for: track, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                    let sub = [track.artist,
                               isFiltering && !track.folderPath.isEmpty ? track.folderPath : "",
                               track.tags.map { "#\($0)" }.joined(separator: " ")]
                        .filter { !$0.isEmpty }
                        .joined(separator: " ・ ")
                    if !sub.isEmpty {
                        Text(sub)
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
        .contextMenu {
            Button {
                editingTagsTrack = track
            } label: {
                Label("タグを編集", systemImage: "tag")
            }
            Menu {
                Button("ルート") { library.move(track, toFolder: "") }
                ForEach(library.allFolderPaths, id: \.self) { path in
                    Button(path) { library.move(track, toFolder: path) }
                }
            } label: {
                Label("フォルダへ移動", systemImage: "folder")
            }
            Button(role: .destructive) {
                library.delete(track)
            } label: {
                Label("削除", systemImage: "trash")
            }
        }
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

// MARK: - タグ編集

struct TagEditView: View {
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) var dismiss
    let track: Track
    @State private var tagText: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(track.title)
                        .font(.headline)
                    TextField("タグ（カンマ区切り）", text: $tagText)
                        .autocorrectionDisabled()
                } footer: {
                    Text("例: 練習用, ヴァイオリン, 定期演奏会")
                }
                if !library.allTags.isEmpty {
                    Section("既存のタグ") {
                        ForEach(library.allTags, id: \.self) { tag in
                            Button {
                                var current = parsedTags
                                if current.contains(tag) {
                                    current.removeAll { $0 == tag }
                                } else {
                                    current.append(tag)
                                }
                                tagText = current.joined(separator: ", ")
                            } label: {
                                HStack {
                                    Text("#\(tag)")
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if parsedTags.contains(tag) {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("タグを編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        library.setTags(parsedTags, for: track)
                        dismiss()
                    }
                }
            }
            .onAppear {
                tagText = track.tags.joined(separator: ", ")
            }
        }
    }

    private var parsedTags: [String] {
        var seen = Set<String>()
        return tagText
            .split(whereSeparator: { $0 == "," || $0 == "、" || $0 == " " })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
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
