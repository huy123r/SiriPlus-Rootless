import Foundation
import SiriPlusC

struct PersonalNoteItem: Codable {
    let id: String
    let note: String
    let createdAt: String
}

struct SavedDocumentItem: Codable {
    let id: String
    let title: String
    let kind: String // "image" or "file"
    let summary: String
    let extractedContent: String
    let storedFilename: String?
    let createdAt: String
}

struct ConversationTurn: Codable {
    let role: String // "user" or "assistant"
    let text: String
    let timestamp: String
}

final class PersonalDataStore {
    static let shared = PersonalDataStore()

    private let fm = FileManager.default
    private let lock = NSLock()
    private let baseDir: URL
    private let vaultDir: URL
    private let notesFile: URL
    private let documentsFile: URL
    private let historyFile: URL

    private var _notes: [PersonalNoteItem] = []
    private var _documents: [SavedDocumentItem] = []
    private var _history: [ConversationTurn] = []

    var notesSnapshot: [PersonalNoteItem] {
        lock.lock()
        defer { lock.unlock() }
        return _notes
    }

    var documentsSnapshot: [SavedDocumentItem] {
        lock.lock()
        defer { lock.unlock() }
        return _documents
    }

    var historySnapshot: [ConversationTurn] {
        lock.lock()
        defer { lock.unlock() }
        return _history
    }

    private init() {
        let rootPath = ObjCBridge.getRootPath("/var/mobile/Library/Preferences/SiriPlusData")
        self.baseDir = URL(fileURLWithPath: rootPath, isDirectory: true)
        self.vaultDir = baseDir.appendingPathComponent("files", isDirectory: true)
        self.notesFile = baseDir.appendingPathComponent("notes.json")
        self.documentsFile = baseDir.appendingPathComponent("documents.json")
        self.historyFile = baseDir.appendingPathComponent("history.json")
        ensureDirectories()
        migrateLegacyStoreIfNeeded()
        loadAll()
    }

    private func ensureDirectories() {
        try? fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: vaultDir, withIntermediateDirectories: true)
    }

    /// Seamlessly migrates previously saved timetables/files/notes from older versions so user data is never lost
    private func migrateLegacyStoreIfNeeded() {
        let legacyRoot = ObjCBridge.getRootPath("/var/mobile/Library/Preferences/SiriPlusBrain")
        let legacyDir = URL(fileURLWithPath: legacyRoot, isDirectory: true)
        guard fm.fileExists(atPath: legacyDir.path) else { return }

        if !fm.fileExists(atPath: documentsFile.path) {
            let oldDocs = legacyDir.appendingPathComponent("knowledge.json")
            if fm.fileExists(atPath: oldDocs.path) {
                try? fm.copyItem(at: oldDocs, to: documentsFile)
            }
        }
        if !fm.fileExists(atPath: notesFile.path) {
            let oldMem = legacyDir.appendingPathComponent("memories.json")
            if let data = try? Data(contentsOf: oldMem),
               let arr = try? JSONSerialization.jsonObject(with: data, options: []) as? [[String: Any]] {
                let converted = arr.compactMap { d -> PersonalNoteItem? in
                    guard let id = d["id"] as? String, let fact = d["fact"] as? String else { return nil }
                    return PersonalNoteItem(id: id, note: fact, createdAt: (d["createdAt"] as? String) ?? Self.nowString())
                }
                if !converted.isEmpty {
                    saveJSON(converted, to: notesFile)
                }
            }
        }
        let oldVault = legacyDir.appendingPathComponent("vault", isDirectory: true)
        if let files = try? fm.contentsOfDirectory(at: oldVault, includingPropertiesForKeys: nil) {
            for f in files {
                let dst = vaultDir.appendingPathComponent(f.lastPathComponent)
                if !fm.fileExists(atPath: dst.path) {
                    try? fm.copyItem(at: f, to: dst)
                }
            }
        }
    }

    func reload() {
        lock.lock()
        defer { lock.unlock() }
        loadAll()
    }

    private func loadAll() {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: notesFile),
           let decoded = try? decoder.decode([PersonalNoteItem].self, from: data) {
            self._notes = decoded
        }
        if let data = try? Data(contentsOf: documentsFile),
           let decoded = try? decoder.decode([SavedDocumentItem].self, from: data) {
            self._documents = decoded
        }
        if let data = try? Data(contentsOf: historyFile),
           let decoded = try? decoder.decode([ConversationTurn].self, from: data) {
            self._history = decoded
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

    // MARK: - Personal Notes

    @discardableResult
    func addNote(_ rawNote: String) -> String {
        let trimmed = rawNote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Nội dung ghi chú đang trống." }

        lock.lock()
        defer { lock.unlock() }

        let normNew = SiriPlusFunctions.normalizeSearchText(trimmed)
        if _notes.contains(where: { SiriPlusFunctions.normalizeSearchText($0.note) == normNew }) {
            return "Thông tin này đã được lưu sẵn trong dữ liệu cá nhân."
        }

        let item = PersonalNoteItem(id: UUID().uuidString, note: trimmed, createdAt: Self.nowString())
        _notes.append(item)
        if _notes.count > 60 {
            _notes.removeFirst(_notes.count - 60)
        }
        saveJSON(_notes, to: notesFile)
        return "Đã lưu vào dữ liệu cá nhân: \(trimmed)"
    }

    @discardableResult
    func forgetNote(matching keyword: String) -> String {
        let normKey = SiriPlusFunctions.normalizeSearchText(keyword)
        guard !normKey.isEmpty else { return "Chưa có từ khóa cần xóa." }

        lock.lock()
        defer { lock.unlock() }

        let before = _notes.count
        _notes.removeAll { SiriPlusFunctions.normalizeSearchText($0.note).contains(normKey) }
        let removed = before - _notes.count
        if removed > 0 {
            saveJSON(_notes, to: notesFile)
            return "Đã xóa \(removed) ghi chú liên quan tới '\(keyword)'."
        }
        return "Không tìm thấy ghi chú nào khớp với '\(keyword)'."
    }

    func removeNote(id: String) {
        lock.lock()
        defer { lock.unlock() }
        _notes.removeAll { $0.id == id }
        saveJSON(_notes, to: notesFile)
    }

    // MARK: - Personal Files & Images Vault (TXT, PDF, Timetables, Photos)

    @discardableResult
    func saveDocument(
        title: String,
        kind: String,
        summary: String,
        extractedContent: String,
        rawImageData: Data? = nil
    ) -> SavedDocumentItem {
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

        let normTitle = SiriPlusFunctions.normalizeSearchText(title)
        _documents.removeAll { existing in
            if SiriPlusFunctions.normalizeSearchText(existing.title) == normTitle {
                if let oldFile = existing.storedFilename {
                    try? fm.removeItem(at: vaultDir.appendingPathComponent(oldFile))
                }
                return true
            }
            return false
        }

        let trimmedContent = extractedContent.count > 24000
            ? String(extractedContent.prefix(24000)) + "\n...[Đã rút gọn bớt do tài liệu quá dài]..."
            : extractedContent

        let item = SavedDocumentItem(
            id: id,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kind,
            summary: summary.trimmingCharacters(in: .whitespacesAndNewlines),
            extractedContent: trimmedContent,
            storedFilename: storedFilename,
            createdAt: Self.nowString()
        )
        _documents.insert(item, at: 0)
        if _documents.count > 40 {
            let dropped = _documents.removeLast()
            if let oldFile = dropped.storedFilename {
                try? fm.removeItem(at: vaultDir.appendingPathComponent(oldFile))
            }
        }
        saveJSON(_documents, to: documentsFile)
        return item
    }

    func removeDocument(id: String) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = _documents.firstIndex(where: { $0.id == id }) {
            if let fname = _documents[idx].storedFilename {
                try? fm.removeItem(at: vaultDir.appendingPathComponent(fname))
            }
            _documents.remove(at: idx)
            saveJSON(_documents, to: documentsFile)
        }
    }

    func listDocumentsSummary() -> String {
        let snapshot = documentsSnapshot
        if snapshot.isEmpty {
            return "Kho Dữ Liệu Cá Nhân hiện chưa có ảnh hay tệp tài liệu nào."
        }
        return snapshot.map { item in
            let typeLabel = (item.kind == "image") ? "Ảnh" : "Tệp"
            return "- [\(typeLabel)] \(item.title) (nạp lúc \(item.createdAt)): \(item.summary)"
        }.joined(separator: "\n")
    }

    func findDocument(matching query: String) -> SavedDocumentItem? {
        reload()
        let snapshot = documentsSnapshot
        guard !snapshot.isEmpty else { return nil }
        let normQuery = SiriPlusFunctions.normalizeSearchText(query)
        guard !normQuery.isEmpty else { return snapshot.first }

        // High-priority schedule/school/personal-brain cues (covers implicit questions like "ngày mai học môn gì", "ai là giáo viên chủ nhiệm", "thứ năm có tiết gì"!)
        let timetableKeywords = [
            "thoi khoa bieu", "tkb", "lich hoc", "tiet hoc", "hoc mon", "mon gi", "mon nao",
            "tiet 1", "tiet 2", "tiet 3", "tiet 4", "tiet 5", "giao vien", "chu nhiem",
            "thu hai", "thu ba", "thu tu", "thu nam", "thu sau", "thu bay", "lop "
        ]
        if timetableKeywords.contains(where: { normQuery.contains($0) }) {
            if let tkbDoc = snapshot.first(where: { doc in
                let t = SiriPlusFunctions.normalizeSearchText(doc.title)
                let c = SiriPlusFunctions.normalizeSearchText(String(doc.extractedContent.prefix(2000)))
                return t.contains("tkb") || t.contains("thoi khoa bieu") || t.contains("lich hoc")
                    || c.contains("thoi khoa bieu") || c.contains("tiet 1") || c.contains("giao vien chu nhiem")
            }) {
                return tkbDoc
            }
        }

        let stopWords: Set<String> = [
            "toi", "minh", "ban", "cua", "cho", "hay", "hay", "biet", "la", "gi", "nao",
            "co", "khong", "ve", "trong", "nay", "mai", "hom", "ngay", "nhung", "cac", "mot", "voi"
        ]
        let queryTokens = Set(normQuery.split(separator: " ").map(String.init).filter { $0.count >= 2 && !stopWords.contains($0) })

        var best: SavedDocumentItem?
        var bestScore: Double = 0.0

        for item in snapshot {
            let normTitle = SiriPlusFunctions.normalizeSearchText(item.title)
            let normStem = SiriPlusFunctions.normalizeSearchText((item.title as NSString).deletingPathExtension)
            let normSummary = SiriPlusFunctions.normalizeSearchText(item.summary)
            let normContent = SiriPlusFunctions.normalizeSearchText(String(item.extractedContent.prefix(4000)))

            if normTitle == normQuery || normStem == normQuery {
                return item
            }
            var score = max(SiriPlusFunctions.jaroWinkler(normQuery, normTitle), SiriPlusFunctions.jaroWinkler(normQuery, normStem))
            if normTitle.contains(normQuery) || (normQuery.contains(normStem) && normStem.count >= 2) {
                score = max(score, 0.94)
            } else if normSummary.contains(normQuery) {
                score = max(score, 0.86)
            } else if normContent.contains(normQuery) {
                score = max(score, 0.82)
            } else if !queryTokens.isEmpty {
                let titleWords = Set(normStem.split(separator: " ").map(String.init).filter { $0.count >= 2 })
                if !titleWords.isEmpty {
                    let titleOverlap = Double(queryTokens.intersection(titleWords).count) / Double(titleWords.count)
                    if titleOverlap >= 0.5 {
                        score = max(score, 0.80 + titleOverlap * 0.14)
                    }
                }
                // Content token hit: catches implicit questions referencing facts inside any saved document
                let contentHits = queryTokens.filter { normContent.contains($0) }.count
                if contentHits >= 2 && Double(contentHits) / Double(queryTokens.count) >= 0.45 {
                    score = max(score, 0.78)
                }
            }

            if score > bestScore {
                bestScore = score
                best = item
            }
        }
        return bestScore >= 0.74 ? best : nil
    }

    // MARK: - Persistent Conversation History

    func appendHistory(role: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        lock.lock()
        defer { lock.unlock() }

        _history.append(ConversationTurn(role: role, text: trimmed, timestamp: Self.nowString()))
        if _history.count > 40 {
            _history.removeFirst(_history.count - 40)
        }
        saveJSON(_history, to: historyFile)
    }

    func clearHistory() {
        lock.lock()
        defer { lock.unlock() }
        _history.removeAll()
        saveJSON(_history, to: historyFile)
    }

    // MARK: - Full Personal Brain Context Injection (Always reloads fresh data, embeds up to 16,000 chars!)

    func buildPromptContext() -> String {
        reload()
        lock.lock()
        let noteSnap = _notes
        let docSnap = _documents
        let histSnap = _history.suffix(8)
        lock.unlock()

        var sections: [String] = []

        if !noteSnap.isEmpty {
            let lines = noteSnap.map { "- \($0.note)" }.joined(separator: "\n")
            sections.append("[GHI CHÚ CÁ NHÂN CỦA NGƯỜI DÙNG]:\n\(lines)")
        }

        if !docSnap.isEmpty {
            var docLines: [String] = []
            var inlineBudget = 16000
            for item in docSnap.prefix(12) {
                let kindLabel = (item.kind == "image") ? "Ảnh" : "Tệp"
                if item.extractedContent.count <= 8000 && item.extractedContent.count <= inlineBudget {
                    docLines.append("--- [\(kindLabel)] \(item.title) (nạp lúc \(item.createdAt)) ---\n\(item.extractedContent)")
                    inlineBudget -= item.extractedContent.count
                } else {
                    docLines.append("- [\(kindLabel)] \(item.title) (tóm tắt: \(item.summary) — gọi công cụ read_personal_document để đọc toàn bộ)")
                }
            }
            sections.append("[BỘ NÃO DỮ LIỆU CÁ NHÂN — ẢNH & TỆP NGƯỜI DÙNG CUNG CẤP]:\n" + docLines.joined(separator: "\n\n"))
        }

        if !histSnap.isEmpty {
            let recent = histSnap.map { turn in
                let who = (turn.role == "user") ? "Người dùng" : "Trợ lý"
                let shortText = turn.text.count > 220 ? String(turn.text.prefix(220)) + "..." : turn.text
                return "\(who) (\(turn.timestamp)): \(shortText)"
            }.joined(separator: "\n")
            sections.append("[HỘI THOẠI GẦN ĐÂY]:\n\(recent)")
        }

        return sections.joined(separator: "\n\n")
    }
}
