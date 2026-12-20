import SwiftUI

@main
struct OtoLoopApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var player = PlayerEngine()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(player)
                .onAppear {
                    let store = library
                    player.playlistProvider = { [weak store] in
                        store?.tracks.sorted { $0.addedAt < $1.addedAt } ?? []
                    }
                    player.fileURLProvider = { [weak store] track in
                        store?.fileURL(for: track) ?? URL(fileURLWithPath: "/dev/null")
                    }
                    player.artworkProvider = { [weak store] track in
                        store?.artworkImage(for: track)
                    }
                    player.onTrackSettingsChanged = { [weak store] track in
                        store?.update(track)
                    }
                }
                .onOpenURL { url in
                    // 他のアプリの共有・「開く」から音声ファイルを受け取る
                    library.importFiles([url])
                }
        }
    }
}
