import Foundation
import Combine

/// 整机配置快照：音量、监听开关、效果参数、音准修正与设备选择。
///
/// 与「效果预设」的区别：预设只存效果链参数，配置存的是整套使用状态。
struct AppConfiguration: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var voiceGain: Float
    var backingGain: Float
    var masterGain: Float
    var isMonitoring: Bool
    var effectParameters: [String: Float]
    var pitchEnabled: Bool
    var pitchRoot: Int
    var pitchIsMinor: Bool
    var pitchCorrectionCents: Float
    var inputDeviceUID: String?
    var outputDeviceUID: String?
    var createdAt: Date
}

/// 配置的本地存储：Application Support/MacKTV/Configurations.json。
@MainActor
final class ConfigurationStore: ObservableObject {
    enum StoreError: LocalizedError {
        case emptyName
        case duplicateName
        case configurationNotFound
        case duplicateIdentifier
        case corruptedFile
        case ioFailure(String)

        var errorDescription: String? {
            switch self {
            case .emptyName: return "配置名称不能为空。"
            case .duplicateName: return "已存在同名配置。"
            case .configurationNotFound: return "找不到该配置。"
            case .duplicateIdentifier: return "导入的数据里存在重复的配置。"
            case .corruptedFile: return "配置文件已损坏，无法读取。"
            case .ioFailure(let message): return "配置文件读写失败：\(message)"
            }
        }
    }

    private struct FileContent: Codable {
        var version: Int
        var configurations: [AppConfiguration]
    }

    private static let fileFormatVersion = 1

    @Published private(set) var configurations: [AppConfiguration] = []

    private let directory: URL
    private let fileURL: URL

    init(directory: URL? = nil) throws {
        let resolved = directory ?? Self.defaultDirectory()
        self.directory = resolved
        fileURL = resolved.appendingPathComponent("Configurations.json")

        if !FileManager.default.fileExists(atPath: resolved.path) {
            try FileManager.default.createDirectory(at: resolved, withIntermediateDirectories: true)
            configurations = []
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let content = try JSONDecoder().decode(FileContent.self, from: data)
            configurations = Self.sorted(content.configurations)
        } catch {
            throw StoreError.corruptedFile
        }
    }

    // MARK: - 操作

    func save(_ configuration: AppConfiguration) throws {
        let trimmed = configuration.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.emptyName }
        guard !configurations.contains(where: { $0.name == trimmed && $0.id != configuration.id }) else {
            throw StoreError.duplicateName
        }
        var normalized = configuration
        normalized.name = trimmed
        var list = configurations.filter { $0.id != normalized.id }
        list.append(normalized)
        let next = Self.sorted(list)
        try persist(next)
        configurations = next
    }

    func rename(id: UUID, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.emptyName }
        guard !configurations.contains(where: { $0.name == trimmed && $0.id != id }) else {
            throw StoreError.duplicateName
        }
        guard let index = configurations.firstIndex(where: { $0.id == id }) else {
            throw StoreError.configurationNotFound
        }
        var next = configurations
        next[index].name = trimmed
        try persist(next)
        configurations = next
    }

    func delete(id: UUID) throws {
        let next = configurations.filter { $0.id != id }
        try persist(next)
        configurations = next
    }

    func configuration(id: UUID) throws -> AppConfiguration {
        guard let configuration = configurations.first(where: { $0.id == id }) else {
            throw StoreError.configurationNotFound
        }
        return configuration
    }

    func exportAll() throws -> Data {
        try JSONEncoder().encode(FileContent(version: Self.fileFormatVersion, configurations: configurations))
    }

    func importAll(_ data: Data) throws {
        let content = try JSONDecoder().decode(FileContent.self, from: data)
        var seenIdentifiers = Set<UUID>()
        var seenNames = Set<String>()
        for configuration in content.configurations {
            guard seenIdentifiers.insert(configuration.id).inserted else {
                throw StoreError.duplicateIdentifier
            }
            guard seenNames.insert(configuration.name).inserted else {
                throw StoreError.duplicateName
            }
        }
        try persist(content.configurations)
        configurations = Self.sorted(content.configurations)
    }

    // MARK: - 内部

    private func persist(_ list: [AppConfiguration]) throws {
        do {
            if !FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let content = FileContent(version: Self.fileFormatVersion, configurations: list)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(content).write(to: fileURL, options: .atomic)
        } catch {
            throw StoreError.ioFailure(error.localizedDescription)
        }
    }

    private static func sorted(_ list: [AppConfiguration]) -> [AppConfiguration] {
        list.sorted { lhs, rhs in
            if lhs.createdAt == rhs.createdAt { return lhs.id.uuidString < rhs.id.uuidString }
            return lhs.createdAt < rhs.createdAt
        }
    }

    private static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("MacKTV", isDirectory: true)
    }
}
