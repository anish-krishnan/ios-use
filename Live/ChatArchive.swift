import Foundation

struct ChatTurn: Identifiable, Codable, Sendable {
    let id: UUID
    let question: String
    let calls: [String]
    let answer: String
    let details: [String]
    let fares: [FareRow]
    let sources: [WebHit]
    let mapResults: [String]
    let date: Date
    var timer: TimerReceipt? = nil
    var phoneResult: PhoneResult? = nil
}

extension ChatTurn {
    // Conversation context can resolve references, never supply a new grant.
    // There are no raw tool calls, live target IDs or complete chat records here.
    struct Context: Encodable, Sendable {
        let question: String
        let answer: String
        let recordedAt: Date
        let historical = true

        fileprivate init(_ turn: ChatTurn) {
            question = String(turn.question.prefix(320))
            answer = String(turn.answer.prefix(480))
            recordedAt = turn.date
        }
    }

    static func recentContext(_ turns: [ChatTurn]) -> [Context] {
        turns.suffix(2).map(Context.init)
    }
}

struct Conversation: Identifiable, Codable, Sendable {
    let id: UUID
    let turns: [ChatTurn]
    let context: ChatContext

    var summary: ChatSummary {
        ChatSummary(id:id, title:String((turns.first?.question ?? "").prefix(100)),
                    updated:turns.last?.date ?? .distantPast)
    }
}

struct ChatSummary: Identifiable, Sendable, Equatable {
    let id: UUID
    let title: String
    let updated: Date
}

// Each conversation is independent. An unreadable file cannot overwrite
// another chat. No model, automation session, images or live targets are saved.
struct ChatArchive: Sendable {
    let directory: URL
    static let local = ChatArchive(directory:URL.applicationSupportDirectory
        .appending(path:"ChatHistory/v1", directoryHint:.isDirectory))

    private func file(_ id:UUID) -> URL {
        directory.appending(path:id.uuidString + ".json")
    }

    func save(_ chat:Conversation) throws {
        guard !chat.turns.isEmpty else { return }
        var folder = directory
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        let data = try JSONEncoder().encode(chat)
        #if os(iOS)
        try data.write(to:file(chat.id),options:[.atomic,.completeFileProtection])
        #else
        try data.write(to:file(chat.id),options:.atomic)
        #endif
    }

    func read(_ id:UUID) throws -> Conversation {
        let chat = try JSONDecoder().decode(Conversation.self,from:Data(contentsOf:file(id)))
        guard chat.id == id, !chat.turns.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return chat
    }

    func history() throws -> (items:[ChatSummary], unreadable:Int) {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return ([],0)
        }
        var items = [ChatSummary]()
        var unreadable = 0
        for url in files where url.pathExtension == "json" {
            guard let id = UUID(uuidString:url.deletingPathExtension().lastPathComponent) else { continue }
            if let chat = try? read(id) { items.append(chat.summary) }
            else { unreadable += 1 }
        }
        return (items.sorted { $0.updated > $1.updated },unreadable)
    }

    func delete(_ id:UUID) throws {
        try FileManager.default.removeItem(at:file(id))
    }
}
