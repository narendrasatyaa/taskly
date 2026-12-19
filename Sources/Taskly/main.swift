
import AppKit
import SwiftUI
import Combine
import Foundation
import CSQLite

// MARK: - Models

enum TaskPriority: String, CaseIterable, Identifiable {
    case low
    case medium
    case high

    var id: String { rawValue }

    var title: String {
        rawValue.capitalized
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
    var createdAt: Date
    var description: String
    var progress: Int

    var status: String {
        if isDone || progress >= 100 {
            return "Done"
        }
        return progress > 0 ? "In Progress" : "To Do"
    }
}

struct SubtaskItem: Identifiable {
    let id: Int64
    let taskId: Int64
    var title: String
    var isDone: Bool
}

// MARK: - Database Store

@MainActor
final class TaskStore: ObservableObject {
    @Published private(set) var tasks: [TaskItem] = []

    private var database: OpaquePointer?

    init() {
        openDatabase()
        createTables()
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
            } else {
                print("Database: \(url.path)")
            }
        } catch {
            print("Database error: \(error)")
        }
    }

    private func execute(_ sql: String) {
        guard let database else { return }

        var errorMessage: UnsafeMutablePointer<CChar>?

        let result = sqlite3_exec(
            database,
            sql,
            nil,
            nil,
            &errorMessage
        )

        if result != SQLITE_OK {
            if let errorMessage {
                print("SQLite error: \(String(cString: errorMessage))")
                sqlite3_free(errorMessage)
            }
        }
    }

    private func escaped(_ value: String) -> String {
        value.replacingOccurrences(of: "'", with: "''")
    }

    private func createTables() {
        execute("""
        CREATE TABLE IF NOT EXISTS tasks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            is_done INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL
        );
        """)

        execute("""
        CREATE TABLE IF NOT EXISTS subtasks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            task_id INTEGER NOT NULL,
            title TEXT NOT NULL,
            is_done INTEGER NOT NULL DEFAULT 0,
            FOREIGN KEY(task_id) REFERENCES tasks(id)
            ON DELETE CASCADE
        );
        """)
    }

    private func hasColumn(_ name: String) -> Bool {
        guard let database else { return false }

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
        let migrations: [(String, String)] = [
            (
                "priority",
                "ALTER TABLE tasks ADD COLUMN priority TEXT NOT NULL DEFAULT 'medium';"
            ),
            (
                "due_date",
                "ALTER TABLE tasks ADD COLUMN due_date REAL;"
            ),
            (
                "description",
                "ALTER TABLE tasks ADD COLUMN description TEXT NOT NULL DEFAULT '';"
            ),
            (
                "progress",
                "ALTER TABLE tasks ADD COLUMN progress INTEGER NOT NULL DEFAULT 0;"
            )
        ]

        for (column, sql) in migrations {
            if !hasColumn(column) {
                execute(sql)
            }
        }
    }

    func loadTasks() {
        guard let database else { return }

        var statement: OpaquePointer?

        let sql = """
        SELECT id, title, is_done, priority, due_date,
               created_at, description, progress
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
            print("Gagal membaca tasks")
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
                : Date(
                    timeIntervalSince1970:
                        sqlite3_column_double(statement, 4)
                )

            let createdAt = Date(
                timeIntervalSince1970:
                    sqlite3_column_double(statement, 5)
            )

            let description = String(
                cString: sqlite3_column_text(statement, 6)
            )

            let progress = Int(
                sqlite3_column_int(statement, 7)
            )

            loaded.append(
                TaskItem(
                    id: id,
                    title: title,
                    isDone: isDone,
                    priority: priority,
                    dueDate: dueDate,
                    createdAt: createdAt,
                    description: description,
                    progress: progress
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
        let safeTitle = escaped(title)

        let deadline = dueDate.map {
            String($0.timeIntervalSince1970)
        } ?? "NULL"

        execute("""
        INSERT INTO tasks (
            title,
            is_done,
            created_at,
            priority,
            due_date,
            description,
            progress
        )
        VALUES (
            '\(safeTitle)',
            0,
            \(Date().timeIntervalSince1970),
            '\(priority.rawValue)',
            \(deadline),
            '',
            0
        );
        """)

        loadTasks()
    }

    func updateDetails(
        _ task: TaskItem,
        description: String,
        priority: TaskPriority,
        progress: Int,
        dueDate: Date?
    ) {
        let safeDescription = escaped(description)

        let deadline = dueDate.map {
            String($0.timeIntervalSince1970)
        } ?? "NULL"

        let finalProgress = min(max(progress, 0), 100)
        let done = finalProgress >= 100 ? 1 : 0

        execute("""
        UPDATE tasks
        SET description = '\(safeDescription)',
            priority = '\(priority.rawValue)',
            progress = \(finalProgress),
            is_done = \(done),
            due_date = \(deadline)
        WHERE id = \(task.id);
        """)

        loadTasks()
    }

    func toggleTask(_ task: TaskItem) {
        let newDone = task.isDone ? 0 : 1
        let newProgress = newDone == 1 ? 100 : 0

        execute("""
        UPDATE tasks
        SET is_done = \(newDone),
            progress = \(newProgress)
        WHERE id = \(task.id);
        """)

        loadTasks()
    }

    func deleteTask(_ task: TaskItem) {
        execute("""
        DELETE FROM subtasks
        WHERE task_id = \(task.id);
        """)

        execute("""
        DELETE FROM tasks
        WHERE id = \(task.id);
        """)

        loadTasks()
    }

    // MARK: Subtasks

    func loadSubtasks(for taskId: Int64) -> [SubtaskItem] {
        guard let database else { return [] }

        var statement: OpaquePointer?

        let sql = """
        SELECT id, task_id, title, is_done
        FROM subtasks
        WHERE task_id = \(taskId)
        ORDER BY id ASC;
        """

        guard sqlite3_prepare_v2(
            database,
            sql,
            -1,
            &statement,
            nil
        ) == SQLITE_OK else {
            return []
        }

        defer { sqlite3_finalize(statement) }

        var result: [SubtaskItem] = []

        while sqlite3_step(statement) == SQLITE_ROW {
            result.append(
                SubtaskItem(
                    id: sqlite3_column_int64(statement, 0),
                    taskId: sqlite3_column_int64(statement, 1),
                    title: String(
                        cString: sqlite3_column_text(statement, 2)
                    ),
                    isDone: sqlite3_column_int(statement, 3) == 1
                )
            )
        }

        return result
    }

    func addSubtask(taskId: Int64, title: String) {
        let safeTitle = escaped(title)

        execute("""
        INSERT INTO subtasks (task_id, title, is_done)
        VALUES (\(taskId), '\(safeTitle)', 0);
        """)
    }

    func toggleSubtask(_ subtask: SubtaskItem) {
        let value = subtask.isDone ? 0 : 1

        execute("""
        UPDATE subtasks
        SET is_done = \(value)
        WHERE id = \(subtask.id);
        """)
    }

    func deleteSubtask(_ subtask: SubtaskItem) {
        execute("""
        DELETE FROM subtasks
        WHERE id = \(subtask.id);
        """)
    }
}

// MARK: - Main Content

 // MARK: - Main Content

private enum TaskFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case today = "Today"
    case upcoming = "Upcoming"
    case completed = "Done"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .today: return "sun.max"
        case .upcoming: return "calendar"
        case .completed: return "checkmark.circle"
        }
    }
}

@MainActor
struct ContentView: View {
    @ObservedObject var store: TaskStore

    @State private var selectedTaskID: Int64?
    @State private var selectedFilter: TaskFilter = .all

    @State private var newTask = ""
    @State private var selectedPriority: TaskPriority = .medium
    @State private var hasDeadline = false
    @State private var selectedDate = Date()

    @State private var searchText = ""

    private let accent = Color(red: 0.96, green: 0.57, blue: 0.32)

    private var completedCount: Int {
        store.tasks.filter { $0.isDone }.count
    }

    private var pendingCount: Int {
        store.tasks.filter { !$0.isDone }.count
    }

    private var completionRate: Int {
        guard !store.tasks.isEmpty else { return 0 }
        return Int(Double(completedCount) / Double(store.tasks.count) * 100)
    }

    private var selectedTask: TaskItem? {
        store.tasks.first { $0.id == selectedTaskID }
    }

    private var filteredTasks: [TaskItem] {
        let calendar = Calendar.current

        return store.tasks.filter { task in
            let matchesSearch = searchText.isEmpty ||
                task.title.localizedCaseInsensitiveContains(searchText)

            let matchesFilter: Bool

            switch selectedFilter {
            case .all:
                matchesFilter = true

            case .today:
                matchesFilter = !task.isDone &&
                    task.dueDate.map {
                        calendar.isDateInToday($0)
                    } == true

            case .upcoming:
                matchesFilter = !task.isDone &&
                    task.dueDate.map {
                        $0 > calendar.date(
                            byAdding: .day,
                            value: 1,
                            to: calendar.startOfDay(for: Date())
                        )!
                    } == true

            case .completed:
                matchesFilter = task.isDone
            }

            return matchesSearch && matchesFilter
        }
    }

    var body: some View {
        Group {
            if let task = selectedTask {
                TaskDetailView(
                    task: task,
                    store: store,
                    onBack: {
                        selectedTaskID = nil
                    }
                )
            } else {
                dashboard
            }
        }
        .frame(width: 420, height: 620)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var dashboard: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    overviewSection

                    quickAddSection

                    taskSection
                }
                .padding(.horizontal, 22)
                .padding(.top, 20)
                .padding(.bottom, 18)
            }
            .scrollIndicators(.hidden)

            footer
        }
    }

    // MARK: Header

    
private var header: some View {
    VStack(alignment: .leading, spacing: 15) {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Image(systemName: "checklist")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(accent)

                    Text("Taskly")
                        .font(.system(size: 13, weight: .bold))
                        .tracking(1.2)
                }

                Text("Your workspace.")
                    .font(.system(size: 25, weight: .bold))
                    .tracking(-0.8)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                Text(Date.now.formatted(.dateTime.weekday(.wide)))
                    .font(.system(size: 12, weight: .semibold))

                Text(Date.now.formatted(.dateTime.month(.abbreviated).day().year()))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }

        Text("Make room for what matters.")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
    }
    .padding(.horizontal, 22)
    .padding(.top, 22)
    .padding(.bottom, 18)
    .background(Color.primary.opacity(0.025))
}


    // MARK: Overview

    private var overviewSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("OVERVIEW")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.5)
                    .foregroundStyle(.secondary)

                Spacer()

                Text("\(completionRate)% completed")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(accent)
            }

            HStack(spacing: 0) {
                overviewItem(
                    title: "Total tasks",
                    value: store.tasks.count,
                    icon: "tray.full",
                    color: .primary
                )

                Spacer()

                Rectangle()
                    .fill(Color.primary.opacity(0.1))
                    .frame(width: 1, height: 35)

                Spacer()

                overviewItem(
                    title: "In progress",
                    value: pendingCount,
                    icon: "circle.dashed",
                    color: accent
                )

                Spacer()

                Rectangle()
                    .fill(Color.primary.opacity(0.1))
                    .frame(width: 1, height: 35)

                Spacer()

                overviewItem(
                    title: "Completed",
                    value: completedCount,
                    icon: "checkmark.circle",
                    color: .green
                )
            }
            .padding(15)
            .background(Color.primary.opacity(0.045))
            .clipShape(RoundedRectangle(cornerRadius: 13))

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))

                    Capsule()
                        .fill(accent)
                        .frame(
                            width: geometry.size.width *
                                CGFloat(completionRate) / 100
                        )
                }
            }
            .frame(height: 4)
        }
    }

    private func overviewItem(
        title: String,
        value: Int,
        icon: String,
        color: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(color)

            Text("\(value)")
                .font(.system(size: 21, weight: .bold))
                .monospacedDigit()

            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Quick Add

    private var quickAddSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("QUICK ADD")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.5)
                    .foregroundStyle(.secondary)

                Spacer()

                Text("Create a new task")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 10) {
                Image(systemName: "plus.circle")
                    .font(.system(size: 17))
                    .foregroundStyle(accent)

                TextField("What needs to be done?", text: $newTask)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .onSubmit(addTask)

                Button(action: addTask) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 29, height: 29)
                        .background(accent)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(
                    newTask.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    ).isEmpty
                )
                .opacity(
                    newTask.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    ).isEmpty ? 0.4 : 1
                )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.primary.opacity(0.055))
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            }

            HStack(spacing: 9) {
                Menu {
                    ForEach(TaskPriority.allCases) { priority in
                        Button {
                            selectedPriority = priority
                        } label: {
                            if selectedPriority == priority {
                                Label(priority.title, systemImage: "checkmark")
                            } else {
                                Text(priority.title)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(selectedPriority.color)
                            .frame(width: 6, height: 6)

                        Text(selectedPriority.title)
                            .font(.system(size: 10, weight: .medium))

                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(Capsule())
                }
                .menuStyle(.borderlessButton)

                Button {
                    hasDeadline.toggle()
                } label: {
                    Label(
                        hasDeadline ? "Deadline on" : "Add deadline",
                        systemImage: "calendar"
                    )
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(hasDeadline ? accent : .secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                if hasDeadline {
                    DatePicker(
                        "",
                        selection: $selectedDate,
                        displayedComponents: .date
                    )
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .controlSize(.small)
                }

                Spacer()
            }
        }
    }

    // MARK: Tasks

    private var taskSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("YOUR TASKS")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.5)
                    .foregroundStyle(.secondary)

                Spacer()

                Text("\(filteredTasks.count) items")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 5) {
                ForEach(TaskFilter.allCases) { filter in
                    Button {
                        selectedFilter = filter
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: filter.icon)
                                .font(.system(size: 9))

                            Text(filter.rawValue)
                                .font(.system(size: 10, weight: .medium))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .foregroundStyle(
                            selectedFilter == filter
                            ? Color.white
                            : Color.secondary
                        )
                        .background {
                            if selectedFilter == filter {
                                Capsule().fill(accent)
                            } else {
                                Capsule().fill(Color.primary.opacity(0.045))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.tertiary)
                    .font(.system(size: 11))

                TextField("Search tasks...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(Color.primary.opacity(0.045))
            .clipShape(RoundedRectangle(cornerRadius: 9))

            if filteredTasks.isEmpty {
                emptyState
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(filteredTasks) { task in
                        taskRow(task)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 9) {
            Image(systemName: "tray")
                .font(.system(size: 25, weight: .light))
                .foregroundStyle(.tertiary)

            Text(searchText.isEmpty ? "Nothing here yet" : "No matching tasks")
                .font(.system(size: 13, weight: .semibold))

            Text(
                searchText.isEmpty
                ? "Enjoy the extra breathing room."
                : "Try another search or filter."
            )
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }

    private func taskRow(_ task: TaskItem) -> some View {
        HStack(spacing: 11) {
            Button {
                store.toggleTask(task)
            } label: {
                Image(
                    systemName: task.isDone
                    ? "checkmark.circle.fill"
                    : "circle"
                )
                .font(.system(size: 19))
                .foregroundStyle(
                    task.isDone ? Color.green : Color.secondary.opacity(0.65)
                )
            }
            .buttonStyle(.plain)

            Button {
                selectedTaskID = task.id
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    Text(task.title)
                        .font(.system(size: 12, weight: .semibold))
                        .strikethrough(task.isDone)
                        .foregroundStyle(
                            task.isDone ? Color.secondary : Color.primary
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 7) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(task.priority.color)
                                .frame(width: 5, height: 5)

                            Text(task.priority.title)
                                .font(.system(size: 9, weight: .medium))
                        }
                        .foregroundStyle(task.priority.color)

                        Text("·")
                            .foregroundStyle(.tertiary)

                        Text(task.status)
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)

                        if let dueDate = task.dueDate {
                            Text("·")
                                .foregroundStyle(.tertiary)

                            Text(
                                dueDate.formatted(
                                    date: .abbreviated,
                                    time: .omitted
                                )
                            )
                            .font(.system(size: 9))
                            .foregroundStyle(
                                !task.isDone && dueDate < Calendar.current.startOfDay(for: Date())
                                ? Color.red
                                : Color.secondary
                            )
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Button {
                selectedTaskID = task.id
            } label: {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .frame(width: 25, height: 25)
                    .background(Color.primary.opacity(0.045))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11)
                .stroke(Color.primary.opacity(0.045), lineWidth: 1)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 6, height: 6)

                Text("All changes saved")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("Taskly  •  1.0")
                .font(.system(size: 9, weight: .semibold))
                .tracking(1)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 13)
        .background(Color.primary.opacity(0.025))
        .overlay(alignment: .top) {
            Divider().opacity(0.5)
        }
    }

    // MARK: Actions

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
        selectedFilter = .all
        searchText = ""
    }
}


private struct TaskDescriptionEditor: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.font = .systemFont(ofSize: 13)
        textView.textColor = .labelColor
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.string = text

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else {
            return
        }

        if textView.string != text {
            textView.string = text
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding var text: String

        init(text: Binding<String>) {
            _text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else {
                return
            }

            text = textView.string
        }
    }
}

// MARK: - Task Detail

@MainActor
struct TaskDetailView: View {
    let task: TaskItem
    @ObservedObject var store: TaskStore
    let onBack: () -> Void

    @State private var descriptionText: String
    @State private var selectedPriority: TaskPriority
    @State private var progress: Double
    @State private var hasDeadline: Bool
    @State private var dueDate: Date

    @State private var subtasks: [SubtaskItem] = []
    @State private var newSubtask = ""

    @State private var showDeleteConfirmation = false

    init(
        task: TaskItem,
        store: TaskStore,
        onBack: @escaping () -> Void
    ) {
        self.task = task
        self.store = store
        self.onBack = onBack

        _descriptionText = State(initialValue: task.description)
        _selectedPriority = State(initialValue: task.priority)
        _progress = State(initialValue: Double(task.progress))
        _hasDeadline = State(initialValue: task.dueDate != nil)
        _dueDate = State(initialValue: task.dueDate ?? Date())
    }

    private var completedSubtasks: Int {
        subtasks.filter { $0.isDone }.count
    }

    private var status: String {
        if progress >= 100 {
            return "Done"
        }

        return progress > 0 ? "In Progress" : "To Do"
    }

    var body: some View {
        VStack(spacing: 0) {
            navigationHeader

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    titleSection

                    Divider()

                    metadataSection

                    progressSection

                    descriptionSection

                    subtasksSection

                    saveButton
                }
                .padding(20)
            }
            .scrollIndicators(.visible)
        }
        .onAppear {
            subtasks = store.loadSubtasks(for: task.id)
        }
        .alert(
            "Delete Task?",
            isPresented: $showDeleteConfirmation
        ) {
            Button("Cancel", role: .cancel) {}

            Button("Delete", role: .destructive) {
                store.deleteTask(task)
                onBack()
            }
        } message: {
            Text("This task and its subtasks will be permanently deleted.")
        }
    }

private var navigationHeader: some View {
    VStack(spacing: 0) {
        HStack {
            Button(action: onBack) {
                Label("Tasks", systemImage: "chevron.left")
            }
            .buttonStyle(.plain)

            Spacer()

            Menu {
                Button(role: .destructive) {
                    showDeleteConfirmation = true
                } label: {
                    Label("Delete Task", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.title3)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.bar)

        Divider()
    }
}

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(task.title)
                .font(.title2.bold())
                .textSelection(.enabled)

            HStack(spacing: 8) {
                priorityBadge(selectedPriority)

                Text(status)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
            }
        }
    }

    private var metadataSection: some View {
        VStack(spacing: 14) {
            HStack {
                Label("Priority", systemImage: "checkmark.seal")
                    .foregroundStyle(.secondary)

                Spacer()

                Picker("Priority", selection: $selectedPriority) {
                    ForEach(TaskPriority.allCases) { priority in
                        Text(priority.title).tag(priority)
                    }
                }
                .labelsHidden()
                .frame(width: 115)
            }

            HStack {
                Label("Status", systemImage: "circle.dashed")
                    .foregroundStyle(.secondary)

                Spacer()

                Text(status)
                    .font(.subheadline.weight(.medium))
            }

            HStack {
                Label("Created date", systemImage: "calendar")
                    .foregroundStyle(.secondary)

                Spacer()

                Text(
                    task.createdAt.formatted(
                        date: .abbreviated,
                        time: .shortened
                    )
                )
                .font(.subheadline)
            }

            HStack {
                Label("Due date", systemImage: "calendar.badge.clock")
                    .foregroundStyle(.secondary)

                Spacer()

                Toggle("Set", isOn: $hasDeadline)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            if hasDeadline {
                DatePicker(
                    "Due date",
                    selection: $dueDate,
                    displayedComponents: .date
                )
                .datePickerStyle(.compact)
            }
        }
        .font(.subheadline)
    }

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Progress", systemImage: "chart.donut")
                    .foregroundStyle(.secondary)

                Spacer()

                Text("\(Int(progress))%")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }

            Slider(
                value: $progress,
                in: 0...100,
                step: 5
            )

            HStack {
                Text("0%")
                Spacer()
                Text("100%")
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
    }

 
private var descriptionSection: some View {
    VStack(alignment: .leading, spacing: 10) {
        Text("Description")
            .font(.headline)

        TaskDescriptionEditor(text: $descriptionText)
            .frame(height: 95)
            .background(Color.primary.opacity(0.045))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}


    private var subtasksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Subtasks")
                    .font(.headline)

                Text("\(completedSubtasks)/\(subtasks.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())

                Spacer()
            }

            if !subtasks.isEmpty {
                ProgressView(
                    value: Double(completedSubtasks),
                    total: Double(max(subtasks.count, 1))
                )
                .tint(.blue)
            }

            ForEach(subtasks) { subtask in
                HStack(spacing: 9) {
                    Button {
                        store.toggleSubtask(subtask)
                        subtasks = store.loadSubtasks(for: task.id)
                    } label: {
                        Image(
                            systemName: subtask.isDone
                            ? "checkmark.square.fill"
                            : "square"
                        )
                        .font(.title3)
                        .foregroundStyle(
                            subtask.isDone ? .blue : .secondary
                        )
                    }
                    .buttonStyle(.plain)

                    Text(subtask.title)
                        .font(.subheadline)
                        .strikethrough(subtask.isDone)
                        .foregroundStyle(
                            subtask.isDone ? .secondary : .primary
                        )

                    Spacer()

                    Button {
                        store.deleteSubtask(subtask)
                        subtasks = store.loadSubtasks(for: task.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 5)
            }

            HStack(spacing: 8) {
                TextField(
                    "Add a subtask...",
                    text: $newSubtask
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit(addSubtask)

                Button(action: addSubtask) {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    newSubtask.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    ).isEmpty
                )
            }
        }
    }

    private var saveButton: some View {
        Button {
            store.updateDetails(
                task,
                description: descriptionText,
                priority: selectedPriority,
                progress: Int(progress),
                dueDate: hasDeadline ? dueDate : nil
            )

            onBack()
        } label: {
            Label("Save Changes", systemImage: "checkmark")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }

    private func priorityBadge(
        _ priority: TaskPriority
    ) -> some View {
        Text(priority.title.uppercased())
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(priority.color)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(priority.color.opacity(0.12))
            .clipShape(Capsule())
    }

    private func addSubtask() {
        let title = newSubtask.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard !title.isEmpty else { return }

        store.addSubtask(
            taskId: task.id,
            title: title
        )

        subtasks = store.loadSubtasks(for: task.id)
        newSubtask = ""
    }
}

// MARK: - Menu Bar App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let store: TaskStore

    init(store: TaskStore) {
        self.store = store
        super.init()
    }

    func applicationDidFinishLaunching(
        _ notification: Notification
    ) {
        print("Taskly: App launched")

        statusItem = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.variableLength
        )

        if let button = statusItem.button {
            button.image = NSImage(
                systemSymbolName: "checklist",
                accessibilityDescription: "Taskly"
            )

            button.image?.isTemplate = true
            button.title = " Taskly"
            button.action = #selector(togglePopover(_:))
            button.target = self

            print("Taskly: Menu bar button configured")
        }

        popover.contentSize = NSSize(
            width: 400,
            height: 580
        )

        popover.behavior = .transient

        popover.contentViewController = NSHostingController(
            rootView: ContentView(store: store)
        )
    }

    @objc private func togglePopover(_ sender: Any?) {
    if popover.isShown {
        popover.performClose(sender)
    } else if let button = statusItem.button {
        NSApp.activate(ignoringOtherApps: true)

        popover.show(
            relativeTo: button.bounds,
            of: button,
            preferredEdge: .minY
        )

        popover.contentViewController?.view.window?.makeKey()
    }
}
}

// MARK: - App Entry Point

@MainActor
func main() {
    print("Taskly: Starting")

    let store = TaskStore()
    let app = NSApplication.shared
    let delegate = AppDelegate(store: store)

    app.delegate = delegate
    app.setActivationPolicy(.accessory)

    print("Taskly: Starting event loop")
    app.run()

    print("Taskly: Event loop stopped")
}

main()
