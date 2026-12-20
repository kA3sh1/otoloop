import Foundation
import AVFoundation
import CoreMedia
import UIKit

struct Track: Identifiable, Codable, Equatable {
    var id: UUID
    var fileName: String          // Documents/Music 内のファイル名
    var title: String
    var artist: String
    var duration: Double          // 秒
    var artworkFileName: String?  // Documents/Artwork 内のファイル名
    var addedAt: Date
    // 曲ごとの練習設定
    var speed: Double = 1.0
    var pitchSemitones: Double = 0
    var loopA: Double? = nil
    var loopB: Double? = nil
    var lastPosition: Double = 0
    // フォルダ階層（例: "Mozart/弦楽四重奏"。空文字はルート）とタグ
    var folderPath: String = ""
    var tags: [String] = []

    enum CodingKeys: String, CodingKey {
        case id, fileName, title, artist, duration, artworkFileName, addedAt
        case speed, pitchSemitones, loopA, loopB, lastPosition, folderPath, tags
    }

    init(id: UUID, fileName: String, title: String, artist: String, duration: Double,
         artworkFileName: String?, addedAt: Date, folderPath: String = "", tags: [String] = []) {
        self.id = id; self.fileName = fileName; self.title = title; self.artist = artist
        self.duration = duration; self.artworkFileName = artworkFileName; self.addedAt = addedAt
        self.folderPath = folderPath; self.tags = tags
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        fileName = try c.decode(String.self, forKey: .fileName)
        title = try c.decode(String.self, forKey: .title)
        artist = try c.decode(String.self, forKey: .artist)
        duration = try c.decode(Double.self, forKey: .duration)
        artworkFileName = try c.decodeIfPresent(String.self, forKey: .artworkFileName)
        addedAt = try c.decode(Date.self, forKey: .addedAt)
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1.0
        pitchSemitones = try c.decodeIfPresent(Double.self, forKey: .pitchSemitones) ?? 0
        loopA = try c.decodeIfPresent(Double.self, forKey: .loopA)
        loopB = try c.decodeIfPresent(Double.self, forKey: .loopB)
        lastPosition = try c.decodeIfPresent(Double.self, forKey: .lastPosition) ?? 0
        folderPath = try c.decodeIfPresent(String.self, forKey: .folderPath) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
    }
}

/// 曲ライブラリ。すべて端末内（Documents）に保存し、ネットワークは一切使わない。
@MainActor
final class LibraryStore: ObservableObject {
    @Published var tracks: [Track] = []
    /// 明示的に作られたフォルダ（曲が入っていないものも含む）。パス文字列の配列。
    @Published var folders: [String] = []
    @Published var isImporting = false
    @Published var importMessage: String?

    private let fm = FileManager.default

    var documentsURL: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    var musicURL: URL { documentsURL.appendingPathComponent("Music", isDirectory: true) }
    var artworkURL: URL { documentsURL.appendingPathComponent("Artwork", isDirectory: true) }
    private var libraryFileURL: URL { documentsURL.appendingPathComponent("library.json") }
    private var foldersFileURL: URL { documentsURL.appendingPathComponent("folders.json") }

    init() {
        try? fm.createDirectory(at: musicURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: artworkURL, withIntermediateDirectories: true)
        load()
    }

    func fileURL(for track: Track) -> URL {
        musicURL.appendingPathComponent(track.fileName)
    }

    func artworkImage(for track: Track) -> UIImage? {
        guard let name = track.artworkFileName else { return nil }
        return UIImage(contentsOfFile: artworkURL.appendingPathComponent(name).path)
    }

    // MARK: - 保存 / 読み込み

    private func load() {
        guard let data = try? Data(contentsOf: libraryFileURL),
              let decoded = try? JSONDecoder().decode([Track].self, from: data) else { return }
        // 実ファイルが消えている曲は除外
        tracks = decoded.filter { fm.fileExists(atPath: fileURL(for: $0).path) }
        if let data = try? Data(contentsOf: foldersFileURL),
           let decodedFolders = try? JSONDecoder().decode([String].self, from: data) {
            folders = decodedFolders
        }
    }

    private func saveFolders() {
        if let data = try? JSONEncoder().encode(folders) {
            try? data.write(to: foldersFileURL, options: .atomic)
        }
    }

    // MARK: - フォルダ / タグ

    /// 存在する全フォルダパス（明示フォルダ＋曲のフォルダ＋その親階層）
    var allFolderPaths: [String] {
        var set = Set(folders)
        for track in tracks where !track.folderPath.isEmpty {
            var parts = track.folderPath.split(separator: "/").map(String.init)
            while !parts.isEmpty {
                set.insert(parts.joined(separator: "/"))
                parts.removeLast()
            }
        }
        for folder in folders {
            var parts = folder.split(separator: "/").map(String.init)
            while parts.count > 1 {
                parts.removeLast()
                set.insert(parts.joined(separator: "/"))
            }
        }
        return set.sorted()
    }

    /// 指定フォルダ直下のサブフォルダ名
    func subfolders(of path: String) -> [String] {
        let prefix = path.isEmpty ? "" : path + "/"
        var names = Set<String>()
        for folder in allFolderPaths where folder.hasPrefix(prefix) {
            let rest = String(folder.dropFirst(prefix.count))
            if let first = rest.split(separator: "/").first {
                names.insert(String(first))
            }
        }
        return names.sorted()
    }

    func tracks(inFolder path: String) -> [Track] {
        tracks.filter { $0.folderPath == path }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func createFolder(named name: String, in parent: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "／")
        guard !trimmed.isEmpty else { return }
        let path = parent.isEmpty ? trimmed : parent + "/" + trimmed
        if !folders.contains(path) {
            folders.append(path)
            saveFolders()
        }
    }

    var allTags: [String] {
        Array(Set(tracks.flatMap { $0.tags })).sorted()
    }

    func setTags(_ tags: [String], for track: Track) {
        var updated = track
        updated.tags = tags
        update(updated)
    }

    func move(_ track: Track, toFolder path: String) {
        var updated = track
        updated.folderPath = path
        update(updated)
    }

    func save() {
        if let data = try? JSONEncoder().encode(tracks) {
            try? data.write(to: libraryFileURL, options: .atomic)
        }
    }

    func update(_ track: Track) {
        if let i = tracks.firstIndex(where: { $0.id == track.id }) {
            tracks[i] = track
            save()
        }
    }

    func delete(_ track: Track) {
        try? fm.removeItem(at: fileURL(for: track))
        if let name = track.artworkFileName {
            try? fm.removeItem(at: artworkURL.appendingPathComponent(name))
        }
        tracks.removeAll { $0.id == track.id }
        save()
    }

    // MARK: - 取り込み

    func importFiles(_ urls: [URL], into folderPath: String = "") {
        guard !urls.isEmpty else { return }
        isImporting = true
        importMessage = nil
        Task {
            var added = 0
            for url in urls {
                if await importOne(url, folderPath: folderPath) { added += 1 }
            }
            isImporting = false
            importMessage = added > 0 ? "\(added)曲を取り込みました" : "取り込める曲がありませんでした"
            save()
        }
    }

    /// フォルダごと取り込む。Googleドライブ等のフォルダを選ぶと、
    /// 中の階層をそのままフォルダとして再現して全曲取り込む。
    func importFolder(_ folderURL: URL, into basePath: String = "") {
        isImporting = true
        importMessage = nil
        Task {
            let scoped = folderURL.startAccessingSecurityScopedResource()
            defer { if scoped { folderURL.stopAccessingSecurityScopedResource() } }
            let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "flac", "ogg", "aiff", "caf"]
            var targets: [(url: URL, folder: String)] = []
            if let enumerator = fm.enumerator(at: folderURL,
                                              includingPropertiesForKeys: [.isRegularFileKey],
                                              options: [.skipsHiddenFiles]) {
                for case let fileURL as URL in enumerator {
                    guard audioExtensions.contains(fileURL.pathExtension.lowercased()) else { continue }
                    let relativeDir = fileURL.deletingLastPathComponent().path
                        .replacingOccurrences(of: folderURL.path, with: "")
                        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    let folderName = folderURL.lastPathComponent
                    var parts = [basePath, folderName, relativeDir].filter { !$0.isEmpty }
                    let path = parts.joined(separator: "/")
                    targets.append((fileURL, path))
                    _ = parts
                }
            }
            var added = 0
            for target in targets {
                if await importOne(target.url, folderPath: target.folder) { added += 1 }
            }
            isImporting = false
            importMessage = added > 0 ? "\(added)曲を取り込みました" : "取り込める曲がありませんでした"
            save()
        }
    }

    private func importOne(_ source: URL, folderPath: String = "") async -> Bool {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let id = UUID()
        let ext = source.pathExtension.isEmpty ? "mp3" : source.pathExtension.lowercased()
        let fileName = "\(id.uuidString).\(ext)"
        let dest = musicURL.appendingPathComponent(fileName)

        do {
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.copyItem(at: source, to: dest)
        } catch {
            return false
        }

        // メタデータ（タイトル・アーティスト・ジャケット・長さ）
        let asset = AVURLAsset(url: dest)
        var title = source.deletingPathExtension().lastPathComponent
        var artist = ""
        var artworkName: String? = nil
        let duration = CMTimeGetSeconds(asset.duration)

        for item in asset.commonMetadata {
            switch item.commonKey {
            case .commonKeyTitle:
                if let s = item.stringValue, !s.isEmpty { title = s }
            case .commonKeyArtist:
                if let s = item.stringValue { artist = s }
            case .commonKeyArtwork:
                if let data = item.dataValue, let image = UIImage(data: data),
                   let jpeg = image.jpegData(compressionQuality: 0.85) {
                    let name = "\(id.uuidString).jpg"
                    try? jpeg.write(to: artworkURL.appendingPathComponent(name))
                    artworkName = name
                }
            default:
                break
            }
        }

        guard duration.isFinite, duration > 0 else {
            try? fm.removeItem(at: dest)
            return false
        }

        // 同じフォルダに同名・ほぼ同じ長さの曲があれば重複としてスキップ
        if tracks.contains(where: { $0.folderPath == folderPath && $0.title == title
            && abs($0.duration - duration) < 1.0 }) {
            try? fm.removeItem(at: dest)
            return false
        }
        tracks.append(Track(id: id, fileName: fileName, title: title, artist: artist,
                            duration: duration, artworkFileName: artworkName, addedAt: Date(),
                            folderPath: folderPath))
        return true
    }
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded())
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
    return String(format: "%d:%02d", m, s)
}
