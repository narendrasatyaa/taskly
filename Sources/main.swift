import AppKit
import SwiftUI
import Combine
import Foundation
import CSQLite

enum TaskPriority: String, CaseIterable, Identifiable {
    case low
    case medium
    case high

    var id: String { rawValue }

    var title: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }

    var color: Color {
        switch self {
        case .low: return .green
        case .medium: return .orange
        case .high: return .red
        }
    }
}

struct TaskItem: Identifiable {
    let id: Int64
    var title: String
    var isDone: Bool
    var priority: TaskPriority
    var dueDate: Date?
}

@MainActor
final class TaskStore: ObservableObject {
    @Published private(set) var tasks: [TaskItem] = []

    private var database: OpaquePointer?

    init() {
        openDatabase()
        createTable()
        migrateDatabase()
        loadTasks()
    }

    private func openDatabase() {
        do {
            let folder = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            ).appendingPathComponent("Taskly", isDirectory: true)

            try FileManager.default.createDirectory(
                at: folder,
                withIntermediateDirectories: true
            )

            let url = folder.appendingPathComponent("taskly.sqlite")

            if sqlite3_open(url.path, &database) != SQLITE_OK {
                print("Database gagal dibuka")
            }
        } catch {
            print("Database error: \(error)")
        }
    }

    private func execute(_ sql: String) {
        sqlite3_exec(database, sql, nil, nil, nil)
    }

    private func createTable() {
        execute("""
        CREATE TABLE IF NOT EXISTS tasks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            is_done INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL
        );
        """)
    }

    private func hasColumn(_ name: String) -> Bool {
        var statement: OpaquePointer?

        guard sqlite3_prepare_v2(
            database,
            "PRAGMA table_info(tasks);",
            -1,
            &statement,
            nil
        ) == SQLITE_OK else {
            return false
        }

        defer { sqlite3_finalize(statement) }

        while sqlite3_step(statement) == SQLITE_ROW {
            if let pointer = sqlite3_column_text(statement, 1) {
                if String(cString: pointer) == name {
                    return true
                }
            }
        }

        return false
    }

    private func migrateDatabase() {
        if !hasColumn("priority") {
            execute("""
            ALTER TABLE tasks
            ADD COLUMN priority TEXT NOT NULL DEFAULT 'medium';
            """)
        }

        if !hasColumn("due_date") {
            execute("""
            ALTER TABLE tasks
            ADD COLUMN due_date REAL;
            """)
        }
    }

    func loadTasks() {
        var statement: OpaquePointer?

        let sql = """
        SELECT id, title, is_done, priority, due_date
        FROM tasks
        ORDER BY is_done ASC, created_at DESC;
        """

        guard sqlite3_prepare_v2(
            database,
            sql,
            -1,
            &statement,
            nil
        ) == SQLITE_OK else {
            return
        }

        defer { sqlite3_finalize(statement) }

        var loaded: [TaskItem] = []

        while sqlite3_step(statement) == SQLITE_ROW {
            let id = sqlite3_column_int64(statement, 0)

            let title = String(
                cString: sqlite3_column_text(statement, 1)
            )

            let isDone = sqlite3_column_int(statement, 2) == 1

            let priorityText = String(
                cString: sqlite3_column_text(statement, 3)
            )

            let priority = TaskPriority(rawValue: priorityText) ?? .medium

            let dueDate: Date? =
                sqlite3_column_type(statement, 4) == SQLITE_NULL
                ? nil
                : Date(timeIntervalSince1970:
                    sqlite3_column_double(statement, 4)
                )

            loaded.append(
                TaskItem(
                    id: id,
                    title: title,
                    isDone: isDone,
                    priority: priority,
                    dueDate: dueDate
                )
            )
        }

        tasks = loaded
    }

    func addTask(
        _ title: String,
        priority: TaskPriority,
        dueDate: Date?
    ) {
        let escapedTitle = title.replacingOccurrences(
            of: "'",
            with: "''"
        )

        let deadline = dueDate.map {
            String($0.timeIntervalSince1970)
        } ?? "NULL"

        execute("""
        INSERT INTO tasks (
            title,
            is_done,
            created_at,
            priority,
            due_date
        )
        VALUES (
            '\(escapedTitle)',
            0,
            \(Date().timeIntervalSince1970),
            '\(priority.rawValue)',
            \(deadline)
        );
        """)

        loadTasks()
    }

    func toggleTask(_ task: TaskItem) {
        let value = task.isDone ? 0 : 1

        execute("""
        UPDATE tasks
        SET is_done = \(value)
        WHERE id = \(task.id);
        """)

        loadTasks()
    }

    func deleteTask(_ task: TaskItem) {
        execute("""
        DELETE FROM tasks
        WHERE id = \(task.id);
        """)

        loadTasks()
    }
}

@MainActor
struct ContentView: View {
    @ObservedObject var store: TaskStore

    @State private var newTask = ""
    @State private var selectedPriority: TaskPriority = .medium
    @State private var hasDeadline = false
    @State private var selectedDate = Date()

    private var completedCount: Int {
        store.tasks.filter { $0.isDone }.count
    }

    private var pendingCount: Int {
        store.tasks.filter { !$0.isDone }.count
    }

    init(store: TaskStore) {
        self.store = store
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            HStack(spacing: 10) {
                statistic(
                    title: "Total",
                    value: store.tasks.count,
                    color: .primary
                )

                statistic(
                    title: "Pending",
                    value: pendingCount,
                    color: .orange
                )

                statistic(
                    title: "Done",
                    value: completedCount,
                    color: .green
                )
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text("New Task")
                    .font(.headline)

                TextField("What needs to be done?", text: $newTask)
                    .textFieldStyle(.roundedBorder)

                Text("Priority")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Picker("Priority", selection: $selectedPriority) {
                    ForEach(TaskPriority.allCases) { priority in
                        Text(priority.title).tag(priority)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("Set deadline", isOn: $hasDeadline)

                if hasDeadline {
                    DatePicker(
                        "Due date",
                        selection: $selectedDate,
                        displayedComponents: .date
                    )
                    .datePickerStyle(.compact)
                }

                Button(action: addTask) {
                    Label("Add Task", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(newTask.trimmingCharacters(
                    in: .whitespacesAndNewlines
                ).isEmpty)
            }

            Divider()

            HStack {
                Text("My Tasks")
                    .font(.headline)

                Spacer()

                Text("\(pendingCount) remaining")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                LazyVStack(spacing: 8) {
                    if store.tasks.isEmpty {
                        ContentUnavailableView(
                            "No tasks yet",
                            systemImage: "checklist",
                            description: Text("Add your first task above.")
                        )
                        .padding(.top, 20)
                    } else {
                        ForEach(store.tasks) { task in
                            taskRow(task)
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 360, height: 540)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Taskly")
                    .font(.title2.bold())

                Text("Make today productive.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Image(systemName: "checklist")
                .font(.title2)
                .foregroundStyle(.blue)
        }
    }

    private func statistic(
        title: String,
        value: Int,
        color: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)

            Text("\(value)")
                .font(.title3.bold())
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func taskRow(_ task: TaskItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                store.toggleTask(task)
            } label: {
                Image(
                    systemName: task.isDone
                    ? "checkmark.circle.fill"
                    : "circle"
                )
                .font(.title3)
                .foregroundStyle(
                    task.isDone ? .green : .secondary
                )
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 5) {
                Text(task.title)
                    .font(.subheadline.weight(.medium))
                    .strikethrough(task.isDone)
                    .foregroundStyle(
                        task.isDone ? .secondary : .primary
                    )

                HStack(spacing: 6) {
                    Text(task.priority.title.uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(task.priority.color)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(task.priority.color.opacity(0.12))
                        .clipShape(Capsule())

                    if let dueDate = task.dueDate {
                        let overdue = dueDate < Calendar.current.startOfDay(
                            for: Date()
                        ) && !task.isDone

                        Label(
                            dueDate.formatted(
                                date: .abbreviated,
                                time: .omitted
                            ),
                            systemImage: "calendar"
                        )
                        .font(.system(size: 10))
                        .foregroundStyle(
                            overdue ? .red : .secondary
                        )

                        if overdue {
                            Text("OVERDUE")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.red)
                        }
                    }
                }
            }

            Spacer()

            Button {
                store.deleteTask(task)
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func addTask() {
        let title = newTask.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard !title.isEmpty else { return }

        store.addTask(
            title,
            priority: selectedPriority,
            dueDate: hasDeadline ? selectedDate : nil
        )

        newTask = ""
        selectedPriority = .medium
        hasDeadline = false
        selectedDate = Date()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let store: TaskStore

    init(store: TaskStore) {
        self.store = store
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.variableLength
        )

        if let button = statusItem.button {
            button.image = NSImage(
                systemSymbolName: "checklist",
                accessibilityDescription: "Taskly"
            )

            button.action = #selector(togglePopover(_:))
            button.target = self
        }

        popover.contentSize = NSSize(width: 380, height: 560)
        popover.behavior = .transient

        popover.contentViewController = NSHostingController(
            rootView: ContentView(store: store)
        )
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
        } else if let button = statusItem.button {
            popover.show(
                relativeTo: button.bounds,
                of: button,
                preferredEdge: .minY
            )
        }
    }
}

@MainActor
func main() {
    let store = TaskStore()
    let app = NSApplication.shared
    let delegate = AppDelegate(store: store)

    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}

main()
