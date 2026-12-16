import Foundation
import Combine

/// 一组人声效果的参数快照。
///
/// 参数字段用通用字典承载：存储层不感知具体有哪些效果器参数，
/// 后续接入 EQ / 混响 / 变调等效果器时无需改动持久化结构。
struct EffectPreset: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var parameters: [String: Float]
    var createdAt: Date
}

/// 预设管理对外暴露的错误，便于界面按情况给出中文提示。
enum EffectPresetStoreError: LocalizedError, Equatable {
    case emptyName
    case duplicateName(String)
    case presetNotFound
    case duplicateIdentifier
    case corruptedFile
    case ioFailure(String)

    var errorDescription: String? {
        switch self {
        case .emptyName:
            return "预设名称不能为空"
        case .duplicateName(let name):
            return "已存在同名预设“\(name)”"
        case .presetNotFound:
            return "找不到指定的预设"
        case .duplicateIdentifier:
            return "导入的数据中存在重复的预设标识"
        case .corruptedFile:
            return "预设文件内容损坏，无法解析"
        case .ioFailure(let reason):
            return "预设文件读写失败：\(reason)"
        }
    }
}

/// 人声效果预设的存储中枢：负责增删改查与 JSON 文件的持久化。
@MainActor
final class EffectPresetStore: ObservableObject {
    /// presets 为当前全部预设，按 createdAt 升序
    @Published private(set) var presets: [EffectPreset]

    private static let fileName = "presets.json"
    private static let fileFormatVersion = 1

    private let directory: URL

    /// 落盘文件的顶层结构，带版本号以便后续调整格式时仍能识别旧文件。
    private struct PresetFile: Codable {
        var version: Int
        var presets: [EffectPreset]
    }

    init(directory: URL? = nil) throws {
        let resolved = directory ?? Self.defaultDirectory()
        self.directory = resolved
        self.presets = []
        try Self.ensureDirectory(resolved)
        self.presets = try Self.readPresets(at: Self.fileURL(in: resolved))
    }

    // MARK: - 增删改查

    /// 新建预设并立即落盘。
    @discardableResult
    func save(name: String, parameters: [String: Float]) throws -> EffectPreset {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw EffectPresetStoreError.emptyName
        }
        guard !presets.contains(where: { $0.name == trimmed }) else {
            throw EffectPresetStoreError.duplicateName(trimmed)
        }
        let preset = EffectPreset(id: UUID(), name: trimmed, parameters: parameters, createdAt: Date())
        let next = Self.sorted(presets + [preset])
        try persist(next)
        presets = next
        return preset
    }

    /// 重命名。改名成自身当前的名字视为无操作，只有与其它预设撞名才算错误。
    func rename(id: UUID, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw EffectPresetStoreError.emptyName
        }
        guard let index = presets.firstIndex(where: { $0.id == id }) else {
            throw EffectPresetStoreError.presetNotFound
        }
        guard !presets.contains(where: { $0.id != id && $0.name == trimmed }) else {
            throw EffectPresetStoreError.duplicateName(trimmed)
        }
        var next = presets
        next[index].name = trimmed
        try persist(next)
        presets = next
    }

    /// 删除。
    func delete(id: UUID) throws {
        guard presets.contains(where: { $0.id == id }) else {
            throw EffectPresetStoreError.presetNotFound
        }
        let next = presets.filter { $0.id != id }
        try persist(next)
        presets = next
    }

    /// 读出指定预设的参数。
    func parameters(for id: UUID) throws -> [String: Float] {
        guard let preset = presets.first(where: { $0.id == id }) else {
            throw EffectPresetStoreError.presetNotFound
        }
        return preset.parameters
    }

    /// 覆盖已有预设的参数。
    func update(id: UUID, parameters: [String: Float]) throws {
        guard let index = presets.firstIndex(where: { $0.id == id }) else {
            throw EffectPresetStoreError.presetNotFound
        }
        var next = presets
        next[index].parameters = parameters
        try persist(next)
        presets = next
    }

    // MARK: - 导入导出

    /// 导出全部预设为 JSON 数据。
    func exportAll() throws -> Data {
        let file = PresetFile(version: Self.fileFormatVersion, presets: presets)
        do {
            return try Self.makeEncoder().encode(file)
        } catch {
            throw EffectPresetStoreError.ioFailure(error.localizedDescription)
        }
    }

    /// 从 JSON 数据导入，整体覆盖现有集合。
    func importAll(_ data: Data) throws {
        let imported: PresetFile
        do {
            imported = try Self.makeDecoder().decode(PresetFile.self, from: data)
        } catch {
            throw EffectPresetStoreError.corruptedFile
        }
        try Self.validate(imported.presets)
        let next = Self.sorted(imported.presets)
        try persist(next)
        presets = next
    }

    // MARK: - 持久化

    /// 先落盘再更新内存：写失败时内存状态保持原样，不会出现"界面已改但磁盘未存"的偏差。
    private func persist(_ collection: [EffectPreset]) throws {
        try Self.ensureDirectory(directory)
        let file = PresetFile(version: Self.fileFormatVersion, presets: collection)
        let data: Data
        do {
            data = try Self.makeEncoder().encode(file)
        } catch {
            throw EffectPresetStoreError.ioFailure(error.localizedDescription)
        }
        do {
            try data.write(to: Self.fileURL(in: directory), options: .atomic)
        } catch {
            throw EffectPresetStoreError.ioFailure(error.localizedDescription)
        }
    }

    // MARK: - 内部工具

    private static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("MacKTV", isDirectory: true)
            .appendingPathComponent("Presets", isDirectory: true)
    }

    private static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent(fileName, isDirectory: false)
    }

    private static func ensureDirectory(_ directory: URL) throws {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw EffectPresetStoreError.ioFailure(error.localizedDescription)
        }
    }

    /// 文件不存在属于首次运行的正常情况，直接当作空集合。
    private static func readPresets(at url: URL) throws -> [EffectPreset] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return []
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw EffectPresetStoreError.ioFailure(error.localizedDescription)
        }
        let file: PresetFile
        do {
            file = try makeDecoder().decode(PresetFile.self, from: data)
        } catch {
            throw EffectPresetStoreError.corruptedFile
        }
        return Self.sorted(file.presets)
    }

    /// 导入前先查重，避免同 id 或同名预设混进来后无法再单独操作。
    private static func validate(_ collection: [EffectPreset]) throws {
        var identifiers = Set<UUID>()
        var names = Set<String>()
        for preset in collection {
            guard identifiers.insert(preset.id).inserted else {
                throw EffectPresetStoreError.duplicateIdentifier
            }
            let name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else {
                throw EffectPresetStoreError.emptyName
            }
            guard names.insert(name).inserted else {
                throw EffectPresetStoreError.duplicateName(name)
            }
        }
    }

    /// 创建时间相同时按原有先后顺序排，保证顺序稳定可重现。
    private static func sorted(_ collection: [EffectPreset]) -> [EffectPreset] {
        collection.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.createdAt != rhs.element.createdAt {
                    return lhs.element.createdAt < rhs.element.createdAt
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
