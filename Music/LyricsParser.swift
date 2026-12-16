import Foundation

/// 一行歌词及其出现时刻。
struct LyricLine: Equatable {
    /// 歌词时间点（秒）
    let time: TimeInterval
    /// 歌词文本
    let text: String
}

/// 歌词文件读取失败的原因。
enum LyricsParserError: LocalizedError {
    case fileNotFound(URL)
    case unreadable(URL)
    case invalidEncoding(URL)

    var errorDescription: String? {
        switch self {
        case .fileNotFound(let url):
            return "找不到歌词文件「\(url.lastPathComponent)」。"
        case .unreadable(let url):
            return "无法读取歌词文件「\(url.lastPathComponent)」。"
        case .invalidEncoding(let url):
            return "歌词文件「\(url.lastPathComponent)」不是 UTF-8 编码，无法解析。"
        }
    }
}

/// LRC 歌词解析：把歌词文本转成带时间点的行序列。
///
/// 本模块不依赖音频引擎与界面，便于单独测试。
enum LyricsParser {
    /// 解析 LRC 文本。一行可有多个时间标签，如 [00:12.00][01:30.50] 副歌
    /// 支持 [mm:ss]、[mm:ss.xx]、[mm:ss.xxx] 三种精度。
    /// 忽略 [ti:] [ar:] [al:] [by:] [offset:] 等元信息标签。
    /// 无法解析的行直接跳过，不抛错。
    static func parse(_ content: String) -> [LyricLine] {
        let text = stripBOM(content)
        let offsetSeconds = Double(offsetMilliseconds(in: text)) / 1000

        var parsed: [(order: Int, line: LyricLine)] = []
        var order = 0
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let result = parseLine(String(rawLine))
            for time in result.times {
                parsed.append((order, LyricLine(time: time + offsetSeconds, text: result.text)))
                order += 1
            }
        }

        // Swift 的排序不保证稳定，带上原始序号才能让同一时间戳的行保持文件中的先后顺序
        return parsed
            .sorted { lhs, rhs in
                lhs.line.time == rhs.line.time ? lhs.order < rhs.order : lhs.line.time < rhs.line.time
            }
            .map { $0.line }
    }

    /// 读取 .lrc 文件并解析；文件不存在或编码非 UTF-8 时抛错。
    static func parse(contentsOf url: URL) throws -> [LyricLine] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw LyricsParserError.fileNotFound(url)
        }

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw LyricsParserError.unreadable(url)
        }

        guard let content = String(data: data, encoding: .utf8) else {
            throw LyricsParserError.invalidEncoding(url)
        }
        return parse(content)
    }

    // MARK: - 行解析

    /// 拆出一行里的全部时间标签与正文。
    private static func parseLine(_ line: String) -> (times: [TimeInterval], text: String) {
        var times: [TimeInterval] = []
        var index = line.startIndex

        while index < line.endIndex {
            while index < line.endIndex, line[index].isWhitespace {
                index = line.index(after: index)
            }
            guard index < line.endIndex, line[index] == "[" else { break }
            guard let close = line[index...].firstIndex(of: "]") else { break }
            let content = String(line[line.index(after: index)..<close])

            if let time = parseTimeTag(content) {
                times.append(time)
                index = line.index(after: close)
                continue
            }
            // 元信息标签直接跳过；其余方括号内容当作正文，避免把歌词里的括号误当成标签
            guard isMetadataTag(content) else { break }
            index = line.index(after: close)
        }

        let text = String(line[index...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (times, text)
    }

    /// 解析时间标签内容，只接受 mm:ss、mm:ss.xx、mm:ss.xxx。
    private static func parseTimeTag(_ content: String) -> TimeInterval? {
        let chars = Array(content)
        var index = 0

        guard let minuteDigits = readDigits(chars, &index, limit: 3) else { return nil }
        guard index < chars.count, chars[index] == ":" else { return nil }
        index += 1

        guard let secondDigits = readDigits(chars, &index, limit: 2), secondDigits.count == 2 else { return nil }
        guard let seconds = Int(secondDigits), seconds < 60 else { return nil }

        var fraction = 0.0
        if index < chars.count, chars[index] == "." {
            index += 1
            guard let fractionDigits = readDigits(chars, &index, limit: 3),
                  fractionDigits.count == 2 || fractionDigits.count == 3 else { return nil }
            let scale = fractionDigits.count == 2 ? 100.0 : 1000.0
            fraction = (Double(fractionDigits) ?? 0) / scale
        }
        guard index == chars.count else { return nil }

        guard let minutes = Int(minuteDigits) else { return nil }
        return Double(minutes) * 60 + Double(seconds) + fraction
    }

    /// 元信息标签形如 ti:、ar:、offset:，与时间标签区分开。
    private static func isMetadataTag(_ content: String) -> Bool {
        guard let colon = content.firstIndex(of: ":") else { return false }
        let key = content[content.startIndex..<colon]
        guard let first = key.first, first.isASCII, first.isLetter else { return false }
        return key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    private static func readDigits(_ chars: [Character], _ index: inout Int, limit: Int) -> String? {
        var digits = ""
        while index < chars.count, digits.count < limit, isASCIIDigit(chars[index]) {
            digits.append(chars[index])
            index += 1
        }
        return digits.isEmpty ? nil : digits
    }

    private static func isASCIIDigit(_ char: Character) -> Bool {
        char.isASCII && char.isNumber
    }

    // MARK: - 元信息

    private static let offsetRegex = try? NSRegularExpression(
        pattern: #"\[offset:\s*([+-]?\d+)\s*\]"#,
        options: [.caseInsensitive]
    )

    /// 全局读取 offset（毫秒），正数表示延后、负数表示提前。
    private static func offsetMilliseconds(in content: String) -> Int {
        guard let regex = offsetRegex else { return 0 }
        let range = NSRange(content.startIndex..., in: content)
        guard let match = regex.firstMatch(in: content, range: range),
              let valueRange = Range(match.range(at: 1), in: content),
              let value = Int(content[valueRange]) else { return 0 }
        return value
    }

    /// 带 BOM 的 UTF-8 文件会让首行的时间标签识别失败。
    private static func stripBOM(_ content: String) -> String {
        guard content.unicodeScalars.first?.value == 0xFEFF else { return content }
        return String(content.dropFirst())
    }
}

/// 歌词时间轴：按播放时间定位当前应高亮的歌词行。
struct LyricsTimeline: Equatable {
    /// 已按 time 升序排列的歌词行（LyricsParser.parse 保证排序）
    let lines: [LyricLine]

    init(lines: [LyricLine]) {
        self.lines = lines
    }

    /// 二分查找：返回当前时间应高亮的行索引。找不到（早于第一行）时返回 nil。
    /// 多个行时间戳相同时返回其中最后一行。
    func index(at time: TimeInterval) -> Int? {
        var low = 0
        var high = lines.count - 1
        var match: Int?

        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= time {
                match = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return match
    }

    /// 当前应高亮的歌词行，找不到时返回 nil
    func line(at time: TimeInterval) -> LyricLine? {
        guard let index = index(at: time) else { return nil }
        return lines[index]
    }
}
