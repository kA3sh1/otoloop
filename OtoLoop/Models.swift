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
}

/// 曲ライブラリ。すべて端末内（Documents）に保存し、ネットワークは一切使わない。
@MainActor
final class LibraryStore: ObservableObject {
    @Published var tracks: [Track] = []
    @Published var isImporting = false
    @Published var importMessage: String?

    private let fm = FileManager.default

    var documentsURL: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    var musicURL: URL { documentsURL.appendingPathComponent("Music", isDirectory: true) }
    var artworkURL: URL { documentsURL.appendingPathComponent("Artwork", isDirectory: true) }
    private var libraryFileURL: URL { documentsURL.appendingPathComponent("library.json") }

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

    func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        isImporting = true
        importMessage = nil
        Task {
            var added = 0
            for url in urls {
                if await importOne(url) { added += 1 }
            }
            isImporting = false
            importMessage = added > 0 ? "\(added)曲を取り込みました" : "取り込める曲がありませんでした"
            save()
        }
    }

    private func importOne(_ source: URL) async -> Bool {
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

        tracks.append(Track(id: id, fileName: fileName, title: title, artist: artist,
                            duration: duration, artworkFileName: artworkName, addedAt: Date()))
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
