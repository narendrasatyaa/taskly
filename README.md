# <p align="center">Taskly</p>

<p align="center">
  <img src="img/logo.png" alt="Taskly Dashboard" width="350">
</p>

### Your workspace. Make room for what matters.
----

Taskly is a lightweight, native macOS task manager designed to help you organize everyday tasks, track progress, and stay focused.

Built with SwiftUI, AppKit, and SQLite, Taskly brings a simple productivity experience directly to your macOS menu bar.

## Features

- **Task Management** - Create, view, update, and delete tasks.
- **Priority Levels** - Organize tasks by Low, Medium, and High priority.
- **Due Dates** - Set deadlines to keep track of upcoming tasks.
- **Progress Tracking** - Monitor task progress from 0% to 100%.
- **Subtasks** - Break larger tasks into smaller, manageable steps.
- **Task Filters** - Filter tasks by All, Today, Upcoming, and Done.
- **Search** - Quickly find tasks by title.
- **Local Storage** - Store tasks locally using SQLite.
- **Menu Bar Integration** - Access Taskly directly from the macOS menu bar.

## Tech Stack

| Technology | Purpose |
|---|---|
| Swift | Core programming language |
| SwiftUI | User interface |
| AppKit | Native macOS integration |
| SQLite | Local database |
| Swift Package Manager | Dependency and build management |

## Requirements

- macOS 14.0 or later
- Swift 6.1 or later

## Getting Started

### 1. Clone the repository

```bash
git clone https://github.com/narendrasatyaa/taskly.git
cd taskly
```

### 2. Build the project

```bash
swift build
```

### 3. Run Taskly

```bash
swift run
```

## Data Storage

Taskly uses SQLite to store task information locally.

The database is located at:

```text
~/Library/Application Support/Taskly/taskly.sqlite
```

Your task data is stored locally on your Mac.

## Project Structure

```text
Taskly/
├── Sources/
│   └── Taskly/
│       └── main.swift
├── Package.swift
├── .gitignore
└── README.md
```

## Project Status

Taskly is currently under development. New features, improvements, and refinements may be introduced over time.

## Author

Developed by **narenlabs**.

---

<p align="center">
  Made with Swift on macOS.
</p>
