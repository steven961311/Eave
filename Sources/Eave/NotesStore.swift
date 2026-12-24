import AppKit
import Foundation

struct NoteFolderInfo: Identifiable, Equatable {
    let id: String
    let name: String
}

struct NoteInfo: Identifiable, Equatable {
    let id: String
    var title: String
}

private struct ScriptFailure: Error {
    let message: String
    var denied: Bool { message.contains("-1743") }
}

private let scriptQueue = DispatchQueue(label: "eave.notes.osascript")

/// 在背景執行一段 AppleScript（透過 osascript），回傳它的輸出。
private func runScript(_ source: String, _ args: [String] = []) async -> Result<String, ScriptFailure> {
    await withCheckedContinuation { continuation in
        scriptQueue.async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", source] + args
            let out = Pipe()
            let err = Pipe()
            process.standardOutput = out
            process.standardError = err
            do {
                try process.run()
            } catch {
                continuation.resume(returning: .failure(ScriptFailure(message: error.localizedDescription)))
                return
            }
            let outData = out.fileHandleForReading.readDataToEndOfFile()
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                var text = String(data: outData, encoding: .utf8) ?? ""
                if text.hasSuffix("\n") { text.removeLast() }
                continuation.resume(returning: .success(text))
            } else {
                let message = String(data: errData, encoding: .utf8) ?? "unknown error"
                continuation.resume(returning: .failure(ScriptFailure(message: message)))
            }
        }
    }
}

private enum Scripts {
    static let listFolders = """
    on run argv
        set RS to character id 30
        set US to character id 31
        set out to {}
        tell application "Notes"
            repeat with f in folders
                set end of out to (id of f as text) & US & (name of f as text)
            end repeat
        end tell
        set AppleScript's text item delimiters to RS
        return out as text
    end run
    """

    static let listNotes = """
    on run argv
        set RS to character id 30
        set GS to character id 29
        tell application "Notes"
            set f to folder id (item 1 of argv)
            set theIDs to id of notes of f
            set theNames to name of notes of f
        end tell
        set AppleScript's text item delimiters to RS
        return (theIDs as text) & GS & (theNames as text)
    end run
    """

    static let readNote = """
    on run argv
        set GS to character id 29
        tell application "Notes"
            set n to note id (item 1 of argv)
            set m to (modification date of n) as text
            set p to plaintext of n
            set b to body of n
        end tell
        return m & GS & p & GS & b
    end run
    """

    static let modified = """
    on run argv
        tell application "Notes"
            return (modification date of note id (item 1 of argv)) as text
        end tell
    end run
    """

    static let writeNote = """
    on run argv
        tell application "Notes"
            set n to note id (item 1 of argv)
            set body of n to (item 2 of argv)
            return (modification date of n) as text
        end tell
    end run
    """

    static let createNote = """
    on run argv
        tell application "Notes"
            set n to make new note at folder id (item 1 of argv) with properties {body:(item 2 of argv)}
            return id of n as text
        end tell
    end run
    """

    static let deleteNote = """
    on run argv
        tell application "Notes"
            delete note id (item 1 of argv)
        end tell
    end run
    """

    static let showNote = """
    on run argv
        tell application "Notes"
            show note id (item 1 of argv)
            activate
        end tell
    end run
    """
}

/// 透過 AppleScript 與「備忘錄」同步單一個資料夾。
/// 筆記在 Eave 裡是純文字（Markdown）；有格式、表格、圖片或 checklist 的筆記只讀不寫，避免弄壞格式。
@MainActor
final class NotesStore: ObservableObject {
    enum Access { case unknown, granted, denied }

    @Published private(set) var access: Access = .unknown
    @Published private(set) var folders: [NoteFolderInfo] = []
    @Published private(set) var selectedFolderID: String?
    @Published private(set) var notes: [NoteInfo] = []
    @Published private(set) var selectedNoteID: String?
    @Published private(set) var text: String = ""
    @Published private(set) var isRich = false
    @Published private(set) var isLoadingNote = false
    @Published private(set) var loadedOnce = false

    private let folderKey = "selectedNotesFolderID"
    private var dirty = false
    private var knownModified: String?
    private var saveTask: Task<Void, Never>?
    private var pollTimer: Timer?
    private var active = false
    private var polling = false

    private static let GS = "\u{1D}"
    private static let RS = "\u{1E}"
    private static let US = "\u{1F}"

    init() {
        selectedFolderID = UserDefaults.standard.string(forKey: folderKey)
    }

    var currentFolderName: String {
        folders.first(where: { $0.id == selectedFolderID })?.name ?? "備忘錄"
    }

    // MARK: - 生命週期（筆記分頁出現／消失）

    func activate() {
        active = true
        Task { await self.reloadAll() }
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.poll()
            }
        }
    }

    func deactivate() {
        active = false
        pollTimer?.invalidate()
        pollTimer = nil
        flush()
    }

    /// 設定視窗要列出資料夾時用：還沒讀過就讀一次。
    func ensureFolders() {
        guard folders.isEmpty else { return }
        Task { await self.reloadAll() }
    }

    /// 馬上把還沒存的修改寫回備忘錄。
    func flush() {
        saveTask?.cancel()
        saveTask = nil
        guard dirty else { return }
        Task { await self.save() }
    }

    // MARK: - 讀取

    private func handle(_ failure: ScriptFailure) {
        if failure.denied {
            access = .denied
        }
        NSLog("Eave: 備忘錄指令失敗 \(failure.message)")
    }

    private func reloadAll() async {
        switch await runScript(Scripts.listFolders) {
        case .failure(let failure):
            handle(failure)
            return
        case .success(let output):
            access = .granted
            let hidden: Set<String> = ["Recently Deleted", "最近刪除", "最近删除"]
            folders = output.components(separatedBy: Self.RS).compactMap { record in
                let parts = record.components(separatedBy: Self.US)
                guard parts.count == 2, !parts[0].isEmpty, !hidden.contains(parts[1]) else { return nil }
                return NoteFolderInfo(id: parts[0], name: parts[1])
            }
        }
        if selectedFolderID == nil || !folders.contains(where: { $0.id == selectedFolderID }) {
            let preferred = folders.first(where: { $0.name == "Notes" || $0.name == "備忘錄" }) ?? folders.first
            selectedFolderID = preferred?.id
        }
        await reloadNotes()
        loadedOnce = true
    }

    private func reloadNotes() async {
        guard let folderID = selectedFolderID else {
            notes = []
            return
        }
        switch await runScript(Scripts.listNotes, [folderID]) {
        case .failure(let failure):
            handle(failure)
            return
        case .success(let output):
            let halves = output.components(separatedBy: Self.GS)
            guard halves.count == 2 else {
                notes = []
                break
            }
            let ids = halves[0].isEmpty ? [] : halves[0].components(separatedBy: Self.RS)
            let names = halves[1].components(separatedBy: Self.RS)
            var list: [NoteInfo] = []
            for (index, id) in ids.enumerated() {
                var title = index < names.count ? names[index] : ""
                // 正在編輯、還沒存的那則，標題以本機的為準。
                if id == selectedNoteID, dirty {
                    title = Self.title(from: text)
                }
                list.append(NoteInfo(id: id, title: title))
            }
            notes = list
        }
        if let current = selectedNoteID, notes.contains(where: { $0.id == current }) {
            return
        }
        selectedNoteID = notes.first?.id
        text = ""
        isRich = false
        knownModified = nil
        dirty = false
        if selectedNoteID != nil {
            await loadSelected()
        }
    }

    private func loadSelected() async {
        guard let id = selectedNoteID else { return }
        isLoadingNote = true
        defer { isLoadingNote = false }
        switch await runScript(Scripts.readNote, [id]) {
        case .failure(let failure):
            handle(failure)
        case .success(let output):
            guard id == selectedNoteID, !dirty else { return }
            let parts = output.components(separatedBy: Self.GS)
            guard parts.count >= 3 else { return }
            knownModified = parts[0]
            var plain = parts[1].replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            while plain.hasSuffix("\n") { plain.removeLast() }
            text = plain
            isRich = Self.isRichHTML(parts[2...].joined(separator: Self.GS))
        }
    }

    private func poll() async {
        guard active, !polling else { return }
        polling = true
        defer { polling = false }
        await reloadNotes()
        guard let id = selectedNoteID, !dirty, !isLoadingNote else { return }
        if case .success(let modified) = await runScript(Scripts.modified, [id]) {
            if id == selectedNoteID, !dirty, modified != knownModified {
                await loadSelected()
            }
        }
    }

    // MARK: - 使用者操作

    func selectFolder(_ id: String) {
        guard id != selectedFolderID else { return }
        Task {
            await self.save()
            self.selectedFolderID = id
            UserDefaults.standard.set(id, forKey: self.folderKey)
            self.selectedNoteID = nil
            await self.reloadNotes()
        }
    }

    func select(_ id: String) {
        guard id != selectedNoteID else { return }
        Task {
            await self.save()
            self.selectedNoteID = id
            self.text = ""
            self.isRich = false
            self.knownModified = nil
            await self.loadSelected()
        }
    }

    /// 編輯器每次改字都會呼叫；稍等一下沒有再打字才寫回備忘錄。
    func updateText(_ newText: String) {
        guard !isRich, !isLoadingNote, selectedNoteID != nil, newText != text else { return }
        text = newText
        dirty = true
        if let id = selectedNoteID, let index = notes.firstIndex(where: { $0.id == id }) {
            notes[index].title = Self.title(from: newText)
        }
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            await self?.save()
        }
    }

    private func save() async {
        guard dirty, !isRich, let id = selectedNoteID else { return }
        dirty = false
        let html = Self.html(from: text)
        switch await runScript(Scripts.writeNote, [id, html]) {
        case .failure(let failure):
            dirty = true
            handle(failure)
        case .success(let modified):
            if id == selectedNoteID {
                knownModified = modified
            }
        }
    }

    func newNote() {
        guard let folderID = selectedFolderID else { return }
        Task {
            await self.save()
            switch await runScript(Scripts.createNote, [folderID, "<div><br></div>"]) {
            case .failure(let failure):
                self.handle(failure)
            case .success(let id):
                self.selectedNoteID = id
                self.text = ""
                self.isRich = false
                self.knownModified = nil
                self.dirty = false
                await self.reloadNotes()
                await self.loadSelected()
            }
        }
    }

    func deleteSelected() {
        guard let id = selectedNoteID else { return }
        saveTask?.cancel()
        dirty = false
        Task {
            if case .failure(let failure) = await runScript(Scripts.deleteNote, [id]) {
                self.handle(failure)
            }
            self.selectedNoteID = nil
            await self.reloadNotes()
        }
    }

    func openInNotes() {
        guard let id = selectedNoteID else { return }
        Task {
            await self.save()
            _ = await runScript(Scripts.showNote, [id])
        }
    }

    // MARK: - 文字轉換

    static func title(from text: String) -> String {
        for line in text.components(separatedBy: "\n") {
            var trimmed = line.trimmingCharacters(in: .whitespaces)
            while trimmed.hasPrefix("#") { trimmed.removeFirst() }
            trimmed = trimmed.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed }
        }
        return ""
    }

    private static func escape(_ line: String) -> String {
        line.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// 每一行變成備忘錄裡的一個段落；第一行用標題樣式。
    static func html(from text: String) -> String {
        var out = ""
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            let escaped = escape(line)
            if escaped.isEmpty {
                out += "<div><br></div>"
            } else if index == 0 {
                out += "<div><h1>\(escaped)</h1></div>"
            } else {
                out += "<div>\(escaped)</div>"
            }
        }
        return out
    }

    /// 內文只要出現純段落以外的標籤（粗體、清單、表格、圖片、連結…）就視為有格式。
    static func isRichHTML(_ html: String) -> Bool {
        let plainTags: Set<String> = ["div", "br", "h1", "h2", "h3", "p", "span", "font", "html", "head", "body", "meta"]
        guard let regex = try? NSRegularExpression(pattern: "<\\s*([a-zA-Z][a-zA-Z0-9]*)") else { return false }
        let ns = html as NSString
        let matches = regex.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length))
        for match in matches {
            let tag = ns.substring(with: match.range(at: 1)).lowercased()
            if !plainTags.contains(tag) { return true }
        }
        return false
    }
}
