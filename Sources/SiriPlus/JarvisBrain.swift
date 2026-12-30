import Foundation
import SiriPlusC

struct JarvisMemoryFact: Codable {
    let id: String
    let fact: String
    let createdAt: String
}

struct JarvisBrainItem: Codable {
    let id: String
    let title: String
    let kind: String // "image" or "file"
    let summary: String
    let extractedContent: String
    let storedFilename: String?
    let createdAt: String
}

struct JarvisHistoryTurn: Codable {
    let role: String // "user" or "assistant"
    let text: String
    let timestamp: String
}

final class JarvisBrain {
    static let shared = JarvisBrain()

    private let fm = FileManager.default
    private let lock = NSLock()
    private let baseDir: URL
    private let vaultDir: URL
    private let memoriesFile: URL
    private let knowledgeFile: URL
    private let historyFile: URL

    private(set) var memories: [JarvisMemoryFact] = []
    private(set) var items: [JarvisBrainItem] = []
    private(set) var history: [JarvisHistoryTurn] = []

    var memoriesSnapshot: [JarvisMemoryFact] {
        lock.lock()
        defer { lock.unlock() }
        return memories
    }

    var itemsSnapshot: [JarvisBrainItem] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }

    var historySnapshot: [JarvisHistoryTurn] {
        lock.lock()
        defer { lock.unlock() }
        return history
    }

    private init() {
        let rootPath = ObjCBridge.getRootPath("/var/mobile/Library/Preferences/SiriPlusBrain")
        self.baseDir = URL(fileURLWithPath: rootPath, isDirectory: true)
        self.vaultDir = baseDir.appendingPathComponent("vault", isDirectory: true)
        self.memoriesFile = baseDir.appendingPathComponent("memories.json")
        self.knowledgeFile = baseDir.appendingPathComponent("knowledge.json")
        self.historyFile = baseDir.appendingPathComponent("history.json")
        ensureDirectories()
        loadAll()
    }

    private func ensureDirectories() {
        try? fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: vaultDir, withIntermediateDirectories: true)
    }

    func reload() {
        lock.lock()
        defer { lock.unlock() }
        loadAll()
    }

    private func loadAll() {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: memoriesFile),
           let decoded = try? decoder.decode([JarvisMemoryFact].self, from: data) {
            self.memories = decoded
        }
        if let data = try? Data(contentsOf: knowledgeFile),
           let decoded = try? decoder.decode([JarvisBrainItem].self, from: data) {
            self.items = decoded
        }
        if let data = try? Data(contentsOf: historyFile),
           let decoded = try? decoder.decode([JarvisHistoryTurn].self, from: data) {
            self.history = decoded
        }
    }

    private func saveJSON<T: Encodable>(_ value: T, to url: URL) {
        ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func nowString() -> String {
        let f = DateFormatter()
        f.dateFormat = "dd/MM/yyyy HH:mm"
        return f.string(from: Date())
    }

    // MARK: - Long-Term User Memory Facts

    @discardableResult
    func addFact(_ rawFact: String) -> String {
        let trimmed = rawFact.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Nội dung ghi nhớ đang trống." }

        lock.lock()
        defer { lock.unlock() }

        let normNew = SiriPlusFunctions.normalizeSearchText(trimmed)
        if memories.contains(where: { SiriPlusFunctions.normalizeSearchText($0.fact) == normNew }) {
            return "Thông tin này đã có sẵn trong trí nhớ của Jarvis."
        }

        let item = JarvisMemoryFact(id: UUID().uuidString, fact: trimmed, createdAt: Self.nowString())
        memories.append(item)
        if memories.count > 60 {
            memories.removeFirst(memories.count - 60)
        }
        saveJSON(memories, to: memoriesFile)
        return "Đã lưu vào trí nhớ dài hạn: \(trimmed)"
    }

    @discardableResult
    func forgetFact(matching keyword: String) -> String {
        let normKey = SiriPlusFunctions.normalizeSearchText(keyword)
        guard !normKey.isEmpty else { return "Chưa có từ khóa cần xóa." }

        lock.lock()
        defer { lock.unlock() }

        let before = memories.count
        memories.removeAll { SiriPlusFunctions.normalizeSearchText($0.fact).contains(normKey) }
        let removed = before - memories.count
        if removed > 0 {
            saveJSON(memories, to: memoriesFile)
            return "Đã xóa \(removed) ghi nhớ liên quan tới '\(keyword)'."
        }
        return "Không tìm thấy ghi nhớ nào khớp với '\(keyword)'."
    }

    func removeFact(id: String) {
        lock.lock()
        defer { lock.unlock() }
        memories.removeAll { $0.id == id }
        saveJSON(memories, to: memoriesFile)
    }

    // MARK: - Persistent Knowledge Vault (Images like Timetables + PDF/TXT Files)

    @discardableResult
    func saveKnowledgeItem(
        title: String,
        kind: String,
        summary: String,
        extractedContent: String,
        rawImageData: Data? = nil
    ) -> JarvisBrainItem {
        lock.lock()
        defer { lock.unlock() }

        let id = UUID().uuidString
        var storedFilename: String? = nil
        if let imageData = rawImageData {
            let fname = "\(id).jpg"
            let dest = vaultDir.appendingPathComponent(fname)
            try? imageData.write(to: dest, options: .atomic)
            storedFilename = fname
        }

        // Replace existing item with exact same normalized title (e.g., updating "Thời khóa biểu")
        let normTitle = SiriPlusFunctions.normalizeSearchText(title)
        items.removeAll { existing in
            if SiriPlusFunctions.normalizeSearchText(existing.title) == normTitle {
                if let oldFile = existing.storedFilename {
                    try? fm.removeItem(at: vaultDir.appendingPathComponent(oldFile))
                }
                return true
            }
            return false
        }

        let trimmedContent = extractedContent.count > 18000
            ? String(extractedContent.prefix(18000)) + "\n...[Đã rút gọn]..."
            : extractedContent

        let item = JarvisBrainItem(
            id: id,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kind,
            summary: summary.trimmingCharacters(in: .whitespacesAndNewlines),
            extractedContent: trimmedContent,
            storedFilename: storedFilename,
            createdAt: Self.nowString()
        )
        items.insert(item, at: 0)
        if items.count > 40 {
            let dropped = items.removeLast()
            if let oldFile = dropped.storedFilename {
                try? fm.removeItem(at: vaultDir.appendingPathComponent(oldFile))
            }
        }
        saveJSON(items, to: knowledgeFile)
        return item
    }

    func removeKnowledgeItem(id: String) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = items.firstIndex(where: { $0.id == id }) {
            if let fname = items[idx].storedFilename {
                try? fm.removeItem(at: vaultDir.appendingPathComponent(fname))
            }
            items.remove(at: idx)
            saveJSON(items, to: knowledgeFile)
        }
    }

    func listItemsSummary() -> String {
        lock.lock()
        let snapshot = items
        lock.unlock()

        if snapshot.isEmpty {
            return "Trí não Jarvis hiện chưa lưu ảnh hay tệp tài liệu nào."
        }
        return snapshot.map { item in
            let typeLabel = (item.kind == "image") ? "Ảnh" : "Tệp"
            return "- [\(typeLabel)] \(item.title) (lưu lúc \(item.createdAt)): \(item.summary)"
        }.joined(separator: "\n")
    }

    func findItem(matching query: String) -> JarvisBrainItem? {
        lock.lock()
        let snapshot = items
        lock.unlock()

        guard !snapshot.isEmpty else { return nil }
        let normQuery = SiriPlusFunctions.normalizeSearchText(query)
        guard !normQuery.isEmpty else { return snapshot.first }

        var best: JarvisBrainItem?
        var bestScore: Double = 0.0

        for item in snapshot {
            let normTitle = SiriPlusFunctions.normalizeSearchText(item.title)
            let normSummary = SiriPlusFunctions.normalizeSearchText(item.summary)
            let normContent = SiriPlusFunctions.normalizeSearchText(String(item.extractedContent.prefix(1500)))

            if normTitle == normQuery {
                return item
            }
            var score = SiriPlusFunctions.jaroWinkler(normQuery, normTitle)
            if normTitle.contains(normQuery) || normQuery.contains(normTitle) && normTitle.count >= 2 {
                score = max(score, 0.94)
            } else if normSummary.contains(normQuery) {
                score = max(score, 0.86)
            } else if normContent.contains(normQuery) {
                score = max(score, 0.80)
            } else {
                // Token overlap matching (e.g. "thoi khoa bieu ngay mai" -> "Thoi khoa bieu")
                let queryWords = Set(normQuery.split(separator: " ").map(String.init).filter { $0.count >= 2 })
                let titleWords = Set(normTitle.split(separator: " ").map(String.init).filter { $0.count >= 2 })
                if !titleWords.isEmpty {
                    let overlap = Double(queryWords.intersection(titleWords).count) / Double(titleWords.count)
                    if overlap >= 0.5 {
                        score = max(score, 0.78 + overlap * 0.15)
                    }
                }
            }

            if score > bestScore {
                bestScore = score
                best = item
            }
        }
        return bestScore >= 0.65 ? best : nil
    }

    func imageData(for item: JarvisBrainItem) -> Data? {
        guard let fname = item.storedFilename else { return nil }
        return try? Data(contentsOf: vaultDir.appendingPathComponent(fname))
    }

    // MARK: - Persistent Conversation History

    func appendHistory(role: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        lock.lock()
        defer { lock.unlock() }

        history.append(JarvisHistoryTurn(role: role, text: trimmed, timestamp: Self.nowString()))
        if history.count > 40 {
            history.removeFirst(history.count - 40)
        }
        saveJSON(history, to: historyFile)
    }

    func clearHistory() {
        lock.lock()
        defer { lock.unlock() }
        history.removeAll()
        saveJSON(history, to: historyFile)
    }

    func clearAllBrain() {
        lock.lock()
        defer { lock.unlock() }
        memories.removeAll()
        items.removeAll()
        history.removeAll()
        saveJSON(memories, to: memoriesFile)
        saveJSON(items, to: knowledgeFile)
        saveJSON(history, to: historyFile)
        if let files = try? fm.contentsOfDirectory(at: vaultDir, includingPropertiesForKeys: nil) {
            for f in files { try? fm.removeItem(at: f) }
        }
    }

    // MARK: - System Prompt Injection (Memory + Brain Index + Recent Cross-Reboot Context)

    func buildPromptContext() -> String {
        lock.lock()
        let memSnapshot = memories
        let itemSnapshot = items
        let histSnapshot = history.suffix(8)
        lock.unlock()

        var sections: [String] = []

        if !memSnapshot.isEmpty {
            let memLines = memSnapshot.map { "- \($0.fact)" }.joined(separator: "\n")
            sections.append("[TRÍ NHỚ DÀI HẠN VỀ NGƯỜI DÙNG]:\n\(memLines)")
        }

        if !itemSnapshot.isEmpty {
            var itemLines: [String] = []
            for item in itemSnapshot.prefix(12) {
                let kindLabel = (item.kind == "image") ? "Ảnh" : "Tệp"
                // Embed compact items (like timetables <= 1200 chars) inline so Jarvis answers instantly!
                if item.extractedContent.count <= 1200 {
                    itemLines.append("- [\(kindLabel)] \(item.title): \(item.extractedContent)")
                } else {
                    itemLines.append("- [\(kindLabel)] \(item.title) (tóm tắt: \(item.summary) — dùng công cụ read_brain_item để đọc toàn bộ)")
                }
            }
            sections.append("[DỮ LIỆU TRÍ NÃO JARVIS ĐÃ LƯU (Ảnh/Thời khóa biểu/PDF/Tệp)]:\n" + itemLines.joined(separator: "\n"))
        }

        if !histSnapshot.isEmpty {
            let recent = histSnapshot.map { turn in
                let who = (turn.role == "user") ? "Ngài" : "Jarvis"
                let shortText = turn.text.count > 220 ? String(turn.text.prefix(220)) + "..." : turn.text
                return "\(who) (\(turn.timestamp)): \(shortText)"
            }.joined(separator: "\n")
            sections.append("[HỘI THOẠI GẦN ĐÂY ĐÃ LƯU]:\n\(recent)")
        }

        return sections.joined(separator: "\n\n")
    }
}
