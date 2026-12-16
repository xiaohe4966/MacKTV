import SwiftUI

/// LRC 歌词显示：当前行高亮，前后行作为上下文。
struct LyricsView: View {
    @EnvironmentObject private var model: AppModel

    @State private var currentIndex: Int?
    private let ticker = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()

    var body: some View {
        SectionCard(title: "歌词", systemImage: "text.bubble") {
            VStack(alignment: .leading, spacing: 6) {
                if let timeline = model.lyrics, !timeline.lines.isEmpty {
                    ForEach(contextIndexes(timeline), id: \.offset) { entry in
                        Text(entry.line.text.isEmpty ? "♪" : entry.line.text)
                            .font(entry.offset == currentIndex ? .headline : .callout)
                            .foregroundStyle(entry.offset == currentIndex ? Color.accentColor : Color.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Text("当前歌曲没有配套的 .lrc 歌词文件（与音频同名同目录）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 90, alignment: .top)
        }
        .onReceive(ticker) { _ in
            guard let timeline = model.lyrics else { return }
            currentIndex = timeline.index(at: model.player.position)
        }
    }

    /// 取当前行的前后各两行作为上下文。
    private func contextIndexes(_ timeline: LyricsTimeline) -> [(offset: Int, line: LyricLine)] {
        guard let current = currentIndex else {
            return timeline.lines.prefix(3).enumerated().map { ($0.offset, $0.element) }
        }
        let lower = max(0, current - 2)
        let upper = min(timeline.lines.count - 1, current + 2)
        guard lower <= upper else { return [] }
        return (lower...upper).map { ($0, timeline.lines[$0]) }
    }
}
