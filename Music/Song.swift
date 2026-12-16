import Foundation

struct Song: Identifiable, Equatable {
    let id: UUID
    let url: URL
    let displayName: String
    let duration: TimeInterval

    init(id: UUID = UUID(), url: URL, duration: TimeInterval) {
        self.id = id
        self.url = url
        self.displayName = url.lastPathComponent
        self.duration = duration
    }
}
