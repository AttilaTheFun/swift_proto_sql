import Foundation
import SwiftUI
import TodoClient
import TodoProtocol

@MainActor final class TodoModel: ObservableObject {
  @Published var todos: [Todo_Todo] = []
  @Published var pending = 0
  @Published var status = "Ready"
  @Published var syncing = false
  @Published var host: String { didSet { UserDefaults.standard.set(host, forKey: "host") } }
  @Published var port: String { didSet { UserDefaults.standard.set(port, forKey: "port") } }
  @Published var automatic = true
  private var store: LocalStore?
  init() {
    let defaults = UserDefaults.standard
    let launchHost = ProcessInfo.processInfo.environment["TODO_HOST"]
    host = launchHost ?? defaults.string(forKey: "host") ?? "127.0.0.1"
    port = defaults.string(forKey: "port") ?? "50051"
    if let launchHost { defaults.set(launchHost, forKey: "host") }
    do {
      let directory = try FileManager.default.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
      store = try LocalStore(path: directory.appendingPathComponent("todos.sqlite").path)
    } catch { status = "Cannot open local database: \(error)" }
  }
  func refresh() async {
    guard let store else { return }
    do {
      todos = try await store.todos()
      pending = try await store.pendingCount()
    } catch { status = String(describing: error) }
  }
  func add(_ title: String) async {
    guard let store else { return }
    do {
      _ = try await store.add(title: title)
      await refresh()
      if automatic { await sync() }
    } catch { status = String(describing: error) }
  }
  func edit(_ todo: Todo_Todo, title: String? = nil, completed: Bool? = nil, deleted: Bool? = nil)
    async
  {
    guard let store else { return }
    do {
      try await store.edit(id: todo.id, title: title, completed: completed, deleted: deleted)
      await refresh()
      if automatic { await sync() }
    } catch { status = String(describing: error) }
  }
  func sync() async {
    guard !syncing, let store else { return }
    guard !host.isEmpty, let port = Int(port), (1...65535).contains(port) else {
      status = "Enter a host and valid port"
      return
    }
    syncing = true
    defer { syncing = false }
    do {
      let report = try await store.sync(with: GRPCRemote(host: host, port: port))
      status =
        report.conflicts == 0
        ? "Synced at \(Date().formatted(date: .omitted, time: .standard))"
        : "\(report.conflicts) conflict(s): server state kept"
    } catch { status = "Offline — edits saved locally. \(error)" }
    await refresh()
  }
  func run() async {
    await refresh()
    while !Task.isCancelled {
      if automatic { await sync() }
      do { try await Task.sleep(for: .seconds(4)) } catch { return }
    }
  }
}

@main struct ProtoTodosApp: App {
  @StateObject private var model = TodoModel()
  var body: some Scene { WindowGroup { TodoView(model: model) } }
}
struct TodoView: View {
  @ObservedObject var model: TodoModel
  @State private var newTitle = ""
  @State private var settings = false
  @State private var editing: Todo_Todo?
  @State private var editTitle = ""
  var body: some View {
    NavigationStack {
      List {
        Section {
          HStack {
            TextField("What needs doing?", text: $newTitle)
              .accessibilityIdentifier("newTodoTitle")
              .onSubmit { add() }
            Button(action: add) { Image(systemName: "plus.circle.fill") }
              .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
              .accessibilityLabel("Add todo")
          }
        }
        Section {
          ForEach(model.todos, id: \.id) { todo in
            HStack(spacing: 12) {
              Button {
                Task { await model.edit(todo, completed: !todo.completed) }
              } label: {
                Image(systemName: todo.completed ? "checkmark.circle.fill" : "circle")
                  .font(.title2).foregroundStyle(todo.completed ? .green : .secondary)
              }.buttonStyle(.plain).accessibilityLabel(
                todo.completed ? "Reopen \(todo.title)" : "Complete \(todo.title)")
              Text(todo.title).strikethrough(todo.completed).foregroundStyle(
                todo.completed ? .secondary : .primary)
            }
            .swipeActions {
              Button("Delete", role: .destructive) {
                Task { await model.edit(todo, deleted: true) }
              }
            }
            .swipeActions(edge: .leading) {
              Button("Edit") {
                editing = todo
                editTitle = todo.title
              }.tint(.blue)
            }
          }
          if model.todos.isEmpty {
            ContentUnavailableView(
              "All clear", systemImage: "checklist",
              description: Text("Add a todo. Your changes are saved on this phone, even offline."))
          }
        } header: {
          Text("\(model.todos.filter { !$0.completed }.count) remaining")
        }
        Section {
          Label(
            model.pending == 0
              ? "All changes uploaded" : "\(model.pending) changes waiting to sync",
            systemImage: model.pending == 0 ? "checkmark.icloud" : "icloud.and.arrow.up")
          Text(model.status).font(.caption).foregroundStyle(.secondary)
        }
      }
      .navigationTitle("Proto Todos")
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button {
            settings = true
          } label: {
            Image(systemName: "gearshape")
          }.accessibilityLabel("Server settings")
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            Task { await model.sync() }
          } label: {
            if model.syncing {
              ProgressView()
            } else {
              Image(systemName: "arrow.triangle.2.circlepath")
            }
          }.disabled(model.syncing).accessibilityLabel("Sync now")
        }
      }
      .refreshable { await model.sync() }
      .task { await model.run() }
      .sheet(isPresented: $settings) {
        NavigationStack {
          Form {
            Section("gRPC server") {
              TextField("Mac LAN address", text: $model.host).textInputAutocapitalization(.never)
                .autocorrectionDisabled()
              TextField("Port", text: $model.port).keyboardType(.numberPad)
              Toggle("Automatic sync", isOn: $model.automatic)
            }
            Section {
              Text(
                "Use your Mac’s LAN IP on a physical phone. 127.0.0.1 refers to the phone itself. This local demo uses plaintext gRPC on a trusted network."
              ).font(.footnote)
            }
          }.navigationTitle("Connection").toolbar {
            Button("Done") {
              settings = false
              Task { await model.sync() }
            }
          }
        }
      }
      .alert(
        "Edit todo",
        isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })
      ) {
        TextField("Title", text: $editTitle)
        Button("Save") {
          if let todo = editing { Task { await model.edit(todo, title: editTitle) } }
          editing = nil
        }
        Button("Cancel", role: .cancel) { editing = nil }
      }
    }
  }
  private func add() {
    let title = newTitle
    newTitle = ""
    Task { await model.add(title) }
  }
}
