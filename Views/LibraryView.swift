import SwiftUI
import AppKit

/// 歌曲库：本地目录扫描、搜索、收藏，双击直接播放。
struct LibraryView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: SongLibrary

    var body: some View {
        SectionCard(title: "歌曲库", systemImage: "music.note.list") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button {
                        chooseDirectory()
                    } label: {
                        Label("选择歌曲目录", systemImage: "folder")
                    }
                    Spacer()
                    Toggle("只看收藏", isOn: $library.favoritesOnly)
                        .toggleStyle(.checkbox)
                        .font(.callout)
                }

                if library.items.isEmpty {
                    Text("还没有扫描过歌曲目录。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    TextField("搜索歌曲", text: $library.searchText)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(library.filteredItems) { item in
                                HStack(spacing: 8) {
                                    Button {
                                        model.loadSong(url: item.url)
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: model.player.song?.url == item.url ? "speaker.wave.2" : "play.circle")
                                                .font(.caption)
                                            Text(item.displayName)
                                                .lineLimit(1)
                                            Spacer()
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .font(.callout)

                                    Button {
                                        library.toggleFavorite(item)
                                    } label: {
                                        Image(systemName: item.isFavorite ? "star.fill" : "star")
                                            .foregroundStyle(item.isFavorite ? Color.yellow : Color.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help(item.isFavorite ? "取消收藏" : "收藏")
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    .frame(height: 180)

                    Text("共 \(library.items.count) 首，筛选后 \(library.filteredItems.count) 首")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "选择歌曲目录"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        library.scan(directory: url)
    }
}
