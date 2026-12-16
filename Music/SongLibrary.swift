import Foundation
import Combine

/// 歌曲库列表项：只描述文件本身，不涉及任何播放状态。
struct LibraryItem: Identifiable, Equatable {
    var id: String { url.path }

    let url: URL
    var displayName: String
    var fileSize: Int64
    var modifiedAt: Date
    var isFavorite: Bool
}

/// 本地歌曲库：扫描指定目录得到音频文件列表，支持搜索与收藏。
@MainActor
final class SongLibrary: ObservableObject {
    /// 可入库的音频扩展名。播放器能解码的格式有限，宁可少收也别让用户点开才报错。
    private static let audioExtensions: Set<String> = [
        "wav", "mp3", "m4a", "aac", "aiff", "aif", "caf", "flac"
    ]

    private enum Key {
        static let favoriteIDs = "library.favoriteIDs"
    }

    private let defaults: UserDefaults
    private let fileManager: FileManager

    @Published private(set) var items: [LibraryItem] = []
    @Published var searchText: String = ""
    @Published var favoritesOnly: Bool = false
    @Published private(set) var favoriteIDs: Set<String> = []

    init(directory: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.fileManager = .default
        favoriteIDs = Set(defaults.stringArray(forKey: Key.favoriteIDs) ?? [])
        if let directory {
            scan(directory: directory)
        }
    }

    // MARK: - 扫描

    /// 扫描目录及其下一层子目录里的音频文件。
    ///
    /// 目录不存在或没有读取权限时只是得到空列表，不抛出异常：
    /// 错误提示由上层界面负责，这里只提供数据。
    func scan(directory: URL) {
        let urls = collectAudioURLs(in: directory)
        items = urls
            .map { makeItem(for: $0) }
            .sorted { lhs, rhs in
                let order = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
                if order != .orderedSame { return order == .orderedAscending }
                return lhs.url.path < rhs.url.path
            }
    }

    /// 按关键字与收藏开关过滤后的列表。
    var filteredItems: [LibraryItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            if favoritesOnly && !item.isFavorite { return false }
            guard !query.isEmpty else { return true }
            return item.displayName.localizedCaseInsensitiveContains(query)
                || item.url.lastPathComponent.localizedCaseInsensitiveContains(query)
        }
    }

    // MARK: - 收藏

    func toggleFavorite(_ item: LibraryItem) {
        let id = item.id
        let isFavorite: Bool
        if favoriteIDs.contains(id) {
            favoriteIDs.remove(id)
            isFavorite = false
        } else {
            favoriteIDs.insert(id)
            isFavorite = true
        }
        persistFavorites()
        if let index = items.firstIndex(where: { $0.id == id }) {
            items[index].isFavorite = isFavorite
        }
    }

    func isFavorite(_ item: LibraryItem) -> Bool {
        favoriteIDs.contains(item.id)
    }

    /// 收藏以路径记录，换目录或文件移动后旧记录自然失效，不需要额外清理。
    private func persistFavorites() {
        defaults.set(favoriteIDs.sorted(), forKey: Key.favoriteIDs)
    }

    // MARK: - 文件收集

    /// 只读取文件属性（大小、修改时间），不解码音频内容：
    /// 音频解析属于播放器的职责，库这里若也去读内容会让大目录扫描慢一个数量级。
    private func collectAudioURLs(in directory: URL) -> [URL] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isDirectoryKey]
        var result: [URL] = []
        var pending: [URL] = [directory]

        // 只下探一层子目录：更深层的目录多半是备份或素材，递归会让扫描耗时不可控。
        var depth = 0
        while depth < 2, !pending.isEmpty {
            var next: [URL] = []
            for root in pending {
                let contents = (try? fileManager.contentsOfDirectory(
                    at: root,
                    includingPropertiesForKeys: keys,
                    options: []
                )) ?? []
                for url in contents {
                    guard !isHidden(url) else { continue }
                    let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    if isDirectory {
                        next.append(url)
                        continue
                    }
                    guard Self.audioExtensions.contains(url.pathExtension.lowercased()) else { continue }
                    result.append(url)
                }
            }
            pending = next
            depth += 1
        }
        return result
    }

    /// 以点开头的都是隐藏文件，.DS_Store 也属于其中。
    private func isHidden(_ url: URL) -> Bool {
        url.lastPathComponent.hasPrefix(".")
    }

    private func makeItem(for url: URL) -> LibraryItem {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        return LibraryItem(
            url: url,
            displayName: url.deletingPathExtension().lastPathComponent,
            fileSize: Int64(values?.fileSize ?? 0),
            modifiedAt: values?.contentModificationDate ?? Date(timeIntervalSince1970: 0),
            isFavorite: favoriteIDs.contains(url.path)
        )
    }
}
