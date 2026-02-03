import SwiftUI
import AppKit
import Carbon

final class HotKeyManager {
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyCallbacks: [UInt32: () -> Void] = [:]

    func registerHotKey(id: UInt32, modifiers: UInt32, keyCode: UInt32, callback: @escaping () -> Void) {
        hotKeyCallbacks[id] = callback

        if eventHandlerRef == nil {
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                          eventKind: UInt32(kEventHotKeyPressed))

            let handler: EventHandlerUPP = { (_, eventRef, userData) -> OSStatus in
                guard let eventRef else { return noErr }
                var hkID = EventHotKeyID()
                let status = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard status == noErr else { return noErr }

                if let userData {
                    let mgr = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                    if let callback = mgr.hotKeyCallbacks[hkID.id] {
                        callback()
                    }
                }
                return noErr
            }

            let userData = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
            InstallEventHandler(GetApplicationEventTarget(), handler, 1, &eventType, userData, &eventHandlerRef)
        }

        let hotKeyID = EventHotKeyID(signature: OSType(UInt32(truncatingIfNeeded: 0x43545854)), id: id)
        var hotKeyRef: EventHotKeyRef?
        RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)

        if let hotKeyRef {
            hotKeyRefs.append(hotKeyRef)
        }
    }

    deinit {
        for hotKeyRef in hotKeyRefs {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }
}

@MainActor
final class PanelController: NSObject {
    private var panel: NSPanel?
    private var currentContent: ContentView?
    weak var notesViewerController: NotesViewerController?

    func showPanel() {
        print("DEBUG: showPanel called")
        if panel == nil {
            print("DEBUG: Creating new panel")
            let content = ContentView(
                onSubmit: { [weak self] snapshot in
                    self?.handleSubmit(snapshot: snapshot)
                },
                onCancel: { [weak self] in
                    self?.hidePanel()
                }
            )

            currentContent = content

            let hosting = NSHostingView(rootView: content)
            hosting.translatesAutoresizingMaskIntoConstraints = false

            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )

            p.title = "ret vec"
            p.isFloatingPanel = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            p.contentView = NSView()
            p.contentView?.addSubview(hosting)

            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: p.contentView!.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: p.contentView!.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: p.contentView!.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: p.contentView!.bottomAnchor),
            ])

            panel = p
        }

        guard let panel else { return }

        let screen = NSApp.keyWindow?.screen
            ?? NSApp.mainWindow?.screen
            ?? NSScreen.main
            ?? NSScreen.screens.first

        if let screen {
            let frame = screen.visibleFrame
            let size = panel.frame.size
            let x = frame.origin.x + (frame.size.width - size.width) / 2
            let y = frame.origin.y + (frame.size.height - size.height) / 2
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hidePanel() {
        panel?.orderOut(nil)
    }

    @MainActor
    private func handleSubmit(snapshot: SnapshotInput) {
        print("DEBUG: handleSubmit called")
        do {
            let text = SnapshotFormatter.format(snapshot)
            print("DEBUG: Formatted text: \(text.prefix(100))...")

            let url = try SnapshotStorage.save(text: text, suggestedProject: snapshot.project)
            print("DEBUG: Saved to: \(url.path)")

            Clipboard.copy(text: text)
            print("DEBUG: Copied to clipboard")

            hidePanel()

            print("DEBUG: Showing notes viewer")
            notesViewerController?.showNotesViewer()
        } catch {
            print("DEBUG: Save failed with error: \(error)")
            panel?.title = "Save failed: \(error.localizedDescription)"
        }
    }
}

@MainActor
final class NotesViewerController: NSObject {
    private var notesWindow: NSPanel?
    private let notesViewModel = NotesViewModel()

    func showNotesViewer() {
        if notesWindow == nil {
            let content = NotesListView(
                viewModel: notesViewModel,
                onSelectNote: { [weak self] noteURL in
                    self?.openNote(at: noteURL)
                },
                onClose: { [weak self] in
                    self?.hideNotesViewer()
                }
            )

            let hosting = NSHostingView(rootView: content)
            hosting.translatesAutoresizingMaskIntoConstraints = false

            let window = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )

            window.title = "Previous Notes"
            window.isFloatingPanel = true
            window.level = .floating
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.minSize = NSSize(width: 600, height: 400)

            window.contentView = NSView()
            window.contentView?.addSubview(hosting)

            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: window.contentView!.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor),
            ])

            notesWindow = window
        }

        guard let window = notesWindow else { return }

        notesViewModel.loadNotes()

        let screen = NSApp.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
        if let screen {
            let frame = screen.visibleFrame
            let size = window.frame.size
            let x = frame.origin.x + (frame.size.width - size.width) / 2
            let y = frame.origin.y + (frame.size.height - size.height) / 2
            window.setFrameOrigin(NSPoint(x: x, y: y))
        }

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func hideNotesViewer() {
        notesWindow?.orderOut(nil)
    }

    private func openNote(at url: URL) {
        NSWorkspace.shared.open(url)
    }
}

struct SnapshotInput {
    var project: String
    var goal: String
    var stage: String
    var blocker: String
    var nextAction: String
    var doNotRethink: String
}

enum SnapshotFormatter {
    static func format(_ s: SnapshotInput) -> String {
        let now = Date()
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        df.locale = Locale(identifier: "en_US_POSIX")

        let header = """
        === ret vec ===
        Time: \(df.string(from: now))
        Project: \(s.project.isEmpty ? "(unspecified)" : s.project)

        """

        func block(_ title: String, _ body: String) -> String {
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(title):\n\(trimmed.isEmpty ? "(empty)" : trimmed)\n\n"
        }

        let body =
            block("Goal", s.goal) +
            block("Stage", s.stage) +
            block("Blocker", s.blocker) +
            block("Next action", s.nextAction) +
            block("Do not rethink", s.doNotRethink)

        return header + body + "========================\n"
    }
}

enum SnapshotStorage {
    private static var notesDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("retvec_notes", isDirectory: true)
    }

    static func ensureNotesDirectoryExists() {
        let fm = FileManager.default
        let dir = notesDirectory
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    static func save(text: String, suggestedProject: String) throws -> URL {
        let fm = FileManager.default
        let dir = notesDirectory
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let ts = timestamp()
        let proj = sanitizeFilename(suggestedProject.isEmpty ? "snapshot" : suggestedProject)
        let filename = "\(ts)_\(proj).txt"
        let url = dir.appendingPathComponent(filename)

        guard let data = text.data(using: .utf8) else {
            throw NSError(domain: "SnapshotStorage", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to convert text to data"])
        }

        try data.write(to: url, options: [.atomic])
        return url
    }

    static func loadNotes() -> [NoteFile] {
        let fm = FileManager.default
        let dir = notesDirectory

        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            return []
        }

        return files
            .filter { $0.pathExtension == "txt" }
            .compactMap { url in
                guard let attributes = try? fm.attributesOfItem(atPath: url.path),
                      let modDate = attributes[.modificationDate] as? Date else {
                    return nil
                }

                let filename = url.deletingPathExtension().lastPathComponent
                let components = filename.split(separator: "_", maxSplits: 2)
                let projectName = components.count > 2 ? String(components[2]) : "snapshot"

                let preview = getPreview(from: url)

                return NoteFile(
                    url: url,
                    filename: filename,
                    projectName: projectName,
                    modificationDate: modDate,
                    preview: preview
                )
            }
            .sorted { $0.modificationDate > $1.modificationDate }
    }

    private static func getPreview(from url: URL) -> String {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            return ""
        }

        let lines = content.components(separatedBy: .newlines)
        for (index, line) in lines.enumerated() {
            if line.starts(with: "Goal:") && index + 1 < lines.count {
                let goalContent = lines[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
                return String(goalContent.prefix(100))
            }
        }
        return ""
    }

    private static func timestamp() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HHmm"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df.string(from: Date())
    }

    private static func sanitizeFilename(_ s: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let cleaned = s.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let result = String(cleaned)
        return result.prefix(48).trimmingCharacters(in: CharacterSet(charactersIn: "_")).isEmpty ? "snapshot" : result
    }
}

struct NoteFile: Identifiable {
    var id: URL { url }
    let url: URL
    let filename: String
    let projectName: String
    let modificationDate: Date
    let preview: String
}

enum Clipboard {
    static func copy(text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

struct ContentView: View {
    let onSubmit: (SnapshotInput) -> Void
    let onCancel: () -> Void

    @State private var project: String = ""
    @State private var goal: String = ""
    @State private var stage: String = ""
    @State private var blocker: String = ""
    @State private var nextAction: String = ""
    @State private var doNotRethink: String = ""

    @FocusState private var focus: Field?

    enum Field: Hashable {
        case project, goal, stage, blocker, nextAction, doNotRethink
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Brain State Management for idiots")
                .font(.headline)

            Group {
                labeledField("Project (optional)", text: $project)
                    .focused($focus, equals: .project)

                labeledField("What am I trying to make true?", text: $goal)
                    .focused($focus, equals: .goal)

                labeledField("Where am I in the pipeline?", text: $stage)
                    .focused($focus, equals: .stage)

                labeledEditor("What is broken or unknown?", text: $blocker)
                    .focused($focus, equals: .blocker)

                labeledField("Next irreversible action (<10 min):", text: $nextAction)
                    .focused($focus, equals: .nextAction)

                labeledEditor("Do not re-think:", text: $doNotRethink)
                    .focused($focus, equals: .doNotRethink)
            }

            HStack(spacing: 12) {
                Button("Save") { submit() }
                    .keyboardShortcut(.return, modifiers: [.command])
                    .buttonStyle(.borderedProminent)
                Button("Close") { onCancel() }
                    .keyboardShortcut(.escape, modifiers: [])
                Spacer()
                Text("⌘↩ to save • Esc to close")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(minWidth: 720, minHeight: 520)
        .onAppear {
            DispatchQueue.main.async { focus = .goal }
        }
        .onExitCommand {
            onCancel()
        }
    }

    private func submit() {
        print("DEBUG: Submit button pressed")
        let s = SnapshotInput(
            project: project,
            goal: goal,
            stage: stage,
            blocker: blocker,
            nextAction: nextAction,
            doNotRethink: doNotRethink
        )
        print("DEBUG: Created snapshot with goal: \(goal.prefix(50))...")
        onSubmit(s)
    }

    @ViewBuilder
    private func labeledField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            TextField("", text: text)
                .textFieldStyle(.roundedBorder)
        }
    }
@MainActor
    @ViewBuilder
    private func labeledEditor(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            TextEditor(text: text)
                .font(.system(.body, design: .monospaced))
                .frame(height: 78)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.gray.opacity(0.25))
                )
        }
    }
}

@MainActor
class NotesViewModel: ObservableObject {
    @Published var notes: [NoteFile] = []
    @Published var selectedNote: NoteFile?
    @Published var searchText: String = ""
    @Published var noteContent: String = ""
    @Published var showingContent: Bool = false

    func loadNotes() {
        notes = SnapshotStorage.loadNotes()
        if let firstNote = notes.first {
            selectedNote = firstNote
            loadNoteContent(firstNote)
        }
    }

    func loadNoteContent(_ note: NoteFile) {
        if let content = try? String(contentsOf: note.url, encoding: .utf8) {
            noteContent = content
            showingContent = true
        } else {
            noteContent = "Failed to load note content"
            showingContent = true
        }
    }
}

struct NotesListView: View {
    @ObservedObject var viewModel: NotesViewModel
    let onSelectNote: (URL) -> Void
    let onClose: () -> Void

    var filteredNotes: [NoteFile] {
        if viewModel.searchText.isEmpty {
            return viewModel.notes
        }
        return viewModel.notes.filter { note in
            note.projectName.localizedCaseInsensitiveContains(viewModel.searchText) ||
            note.preview.localizedCaseInsensitiveContains(viewModel.searchText) ||
            note.filename.localizedCaseInsensitiveContains(viewModel.searchText)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                HStack {
                    Text("Previous Notes")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Spacer()
                    Button("Close") {
                        onClose()
                    }
                    .keyboardShortcut(.escape, modifiers: [])
                }

                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search notes...", text: $viewModel.searchText)
                        .textFieldStyle(.plain)
                }
                .padding(8)
                .background(Color.gray.opacity(0.1))
                .cornerRadius(8)
            }
            .padding()

            Divider()

            if filteredNotes.isEmpty {
                Spacer()
                Text(viewModel.notes.isEmpty ? "No notes found" : "No matching notes")
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                HSplitView {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(filteredNotes) { note in
                                NoteRow(
                                    note: note,
                                    isSelected: viewModel.selectedNote?.id == note.id,
                                    onSelect: {
                                        viewModel.selectedNote = note
                                        viewModel.loadNoteContent(note)
                                    }
                                )
                            }
                        }
                    }
                    .frame(minWidth: 250, idealWidth: 300)

                    if viewModel.showingContent {
                        ScrollView {
                            Text(viewModel.noteContent)
                                .font(.system(.body, design: .monospaced))
                                .padding()
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .textSelection(.enabled)
                        }
                        .frame(minWidth: 400)
                    } else {
                        VStack {
                            Spacer()
                            Text("Select a note to view")
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .frame(minWidth: 400)
                    }
                }
            }

            Divider()
            HStack {
                Text("\(viewModel.notes.count) note\(viewModel.notes.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if viewModel.selectedNote != nil {
                    Button("Open in Finder") {
                        if let note = viewModel.selectedNote {
                            NSWorkspace.shared.selectFile(note.url.path, inFileViewerRootedAtPath: "")
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .frame(minWidth: 800, minHeight: 600)
        .onAppear {
            viewModel.loadNotes()
        }
    }
}

struct NoteRow: View {
    let note: NoteFile
    let isSelected: Bool
    let onSelect: () -> Void

    private var dateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(note.projectName)
                        .font(.system(.body, design: .default))
                        .fontWeight(isSelected ? .semibold : .regular)
                        .lineLimit(1)
                    Spacer()
                }

                if !note.preview.isEmpty {
                    Text(note.preview)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Text(dateFormatter.string(from: note.modificationDate))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.accentColor.opacity(0.15) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let panelController = PanelController()
    private let notesViewerController = NotesViewerController()
    private var hotKeyManager: HotKeyManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let debugLog = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("retvec_debug.log")
        let timestamp = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .medium)
        var log = "\n\n=== RetVec Started at \(timestamp) ===\n"

        func debug(_ message: String) {
            print(message)
            log += message + "\n"
            try? log.write(to: debugLog, atomically: true, encoding: .utf8)
        }

        debug("DEBUG: App launched successfully")

        SnapshotStorage.ensureNotesDirectoryExists()

        NSApp.setActivationPolicy(.regular)
        debug("DEBUG: Set activation policy to regular")

        panelController.notesViewerController = notesViewerController

        hotKeyManager = HotKeyManager()
        debug("DEBUG: Created HotKeyManager")

        debug("DEBUG: Registering CTRL+SPACE hotkey")
        hotKeyManager?.registerHotKey(
            id: 1,
            modifiers: UInt32(controlKey),
            keyCode: UInt32(kVK_Space)
        ) { [weak self] in
            let msg = "DEBUG: CTRL+SPACE pressed at \(Date())"
            print(msg)
            try? (msg + "\n").write(to: debugLog, atomically: true, encoding: .utf8)
            self?.panelController.showPanel()
        }

        debug("DEBUG: Registering CTRL+SHIFT+SPACE hotkey")
        hotKeyManager?.registerHotKey(
            id: 2,
            modifiers: UInt32(controlKey | shiftKey),
            keyCode: UInt32(kVK_Space)
        ) { [weak self] in
            let msg = "DEBUG: CTRL+SHIFT+SPACE pressed at \(Date())"
            print(msg)
            try? (msg + "\n").write(to: debugLog, atomically: true, encoding: .utf8)
            self?.notesViewerController.showNotesViewer()
        }

        debug("DEBUG: App ready (hotkeys disabled for testing)")

        setupMenu()
    }

    func setupMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "About RetVec", action: nil, keyEquivalent: ""))
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let windowMenuItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Show Main Panel", action: #selector(showMainPanel), keyEquivalent: "1"))
        windowMenu.addItem(NSMenuItem(title: "Show Notes Viewer", action: #selector(showNotesViewer), keyEquivalent: "2"))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    @objc func showMainPanel() {
        panelController.showPanel()
    }

    @objc func showNotesViewer() {
        notesViewerController.showNotesViewer()
    }
}

@main
struct ContextSnapApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        print("DEBUG: ContextSnapApp init called")
    }

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

