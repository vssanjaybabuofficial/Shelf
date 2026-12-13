import SwiftUI

/// Settings → MCP Servers: add, edit, test and enable the servers the companion and voice features can use.
struct MCPSettingsView: View {
    @State private var manager = MCPServerManager.shared
    @State private var selection: UUID?
    @State private var editing: EditorRequest?
    @State private var showsImport = false
    @State private var confirmsRemoval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if manager.servers.isEmpty {
                    emptyState
                } else {
                    serverList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background)
            .clipShape(.rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))

            toolbar
            footer
        }
        .padding(20)
        .frame(width: 640, height: 460)
        .sheet(item: $editing) { request in
            MCPServerEditor(server: request.server, isNew: request.isNew) { saved in
                if request.isNew { manager.add(saved) } else { manager.update(saved) }
                selection = saved.id
            }
        }
        .sheet(isPresented: $showsImport) {
            MCPImportSheet { servers in
                servers.forEach(manager.add)
                selection = servers.first?.id
            }
        }
        .confirmationDialog(
            "Remove “\(selectedServer?.name ?? "")”?",
            isPresented: $confirmsRemoval
        ) {
            Button("Remove", role: .destructive) {
                if let id = selection { manager.remove(id) }
                selection = nil
            }
        } message: {
            Text("Its settings and saved secrets are deleted. Voice tools that use it stop working.")
        }
    }

    private var selectedServer: MCPServerConfig? { selection.flatMap(manager.server) }

    private var serverList: some View {
        List(selection: $selection) {
            ForEach(manager.servers) { server in
                MCPServerRow(server: server, status: manager.status(of: server.id), manager: manager)
                    .tag(server.id)
                    .contextMenu {
                        Button("Edit…") { editing = EditorRequest(server: server, isNew: false) }
                        if case .connected = manager.status(of: server.id) {
                            Button("Disconnect") { manager.disconnect(server.id) }
                        } else {
                            Button("Connect") { Task { try? await manager.connect(server.id) } }
                                .disabled(!server.isEnabled)
                        }
                        Divider()
                        Button("Remove…", role: .destructive) {
                            selection = server.id
                            confirmsRemoval = true
                        }
                    }
            }
        }
        .listStyle(.inset)
        .contextMenu(forSelectionType: UUID.self) { _ in } primaryAction: { ids in
            if let id = ids.first, let server = manager.server(id) {
                editing = EditorRequest(server: server, isNew: false)
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No MCP Servers", systemImage: "server.rack")
        } description: {
            Text("Add a local command or a remote URL. The Reading Companion can then use the server's tools, and voice tools can read answers aloud or take dictation.")
        } actions: {
            addMenu.fixedSize()
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            addMenu.fixedSize()
            Button {
                confirmsRemoval = true
            } label: {
                Image(systemName: "minus")
            }
            .help("Remove the selected server")
            .disabled(selection == nil)
            Button("Edit…") {
                if let server = selectedServer { editing = EditorRequest(server: server, isNew: false) }
            }
            .disabled(selection == nil)
            Spacer()
            if let error = manager.saveError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
                    .lineLimit(2)
            }
        }
    }

    private var addMenu: some View {
        Menu {
            Button("Add Local Server…") { editing = EditorRequest(server: MCPServerConfig(name: "", kind: .local), isNew: true) }
            Button("Add Remote Server…") { editing = EditorRequest(server: MCPServerConfig(name: "", kind: .remote), isNew: true) }
            Divider()
            Button("Paste JSON Config…") { showsImport = true }
        } label: {
            Label("Add Server", systemImage: "plus")
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if manager.connectedCompanionToolCount > MCPServerManager.companionToolLimit {
                Label(
                    "\(manager.connectedCompanionToolCount) tools are marked for the companion. Only the first \(MCPServerManager.companionToolLimit) are offered, because the on-device model has a small context. Turn off “Use with Companion” on servers you don't need in chat.",
                    systemImage: "exclamationmark.triangle"
                )
                .foregroundStyle(.orange)
            }
            Text("Local servers run on your Mac. Remote servers receive whatever you send them, which can include passages from your book. Secrets are kept in your Keychain.")
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct EditorRequest: Identifiable {
    var server: MCPServerConfig
    var isNew: Bool
    var id: UUID { server.id }
}

struct MCPStatusDot: View {
    var status: MCPServerStatus
    var isEnabled = true

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .help(help)
    }

    private var color: Color {
        guard isEnabled else { return .secondary.opacity(0.4) }
        switch status {
        case .off: return .secondary.opacity(0.6)
        case .connecting: return .yellow
        case .connected: return .green
        case .failed: return .red
        }
    }

    private var help: String {
        guard isEnabled else { return "Disabled" }
        switch status {
        case .off: return "Not connected"
        case .connecting: return "Connecting…"
        case .connected(let tools): return "Connected, \(tools.count) tools"
        case .failed(let message, _): return message
        }
    }
}

private struct MCPServerRow: View {
    var server: MCPServerConfig
    var status: MCPServerStatus
    var manager: MCPServerManager

    var body: some View {
        HStack(spacing: 10) {
            MCPStatusDot(status: status, isEnabled: server.isEnabled)
            Image(systemName: server.isRemote ? "globe" : "terminal")
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name).fontWeight(.medium)
                Text(server.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            statusText
            Toggle("Enabled", isOn: Binding(
                get: { server.isEnabled },
                set: { manager.setEnabled(server.id, $0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder private var statusText: some View {
        switch status {
        case .off:
            if server.isEnabled {
                Button("Connect") { Task { try? await manager.connect(server.id) } }
                    .buttonStyle(.link)
                    .font(.caption)
            }
        case .connecting:
            ProgressView().controlSize(.small)
        case .connected(let tools):
            Text(tools.count == 1 ? "1 tool" : "\(tools.count) tools")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .failed(let message, _):
            Button("Retry") { Task { try? await manager.connect(server.id) } }
                .buttonStyle(.link)
                .font(.caption)
                .help(message)
        }
    }
}

// MARK: - Editor

struct MCPServerEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var server: MCPServerConfig
    @State private var argumentsText: String
    @State private var test: TestState = .idle
    let isNew: Bool
    let onSave: (MCPServerConfig) -> Void

    private enum TestState {
        case idle, running
        case succeeded([MCPToolInfo])
        case failed(String, log: String)
    }

    init(server: MCPServerConfig, isNew: Bool, onSave: @escaping (MCPServerConfig) -> Void) {
        _server = State(initialValue: server)
        _argumentsText = State(initialValue: ShellWords.join(server.arguments))
        self.isNew = isNew
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $server.name, prompt: Text("ElevenLabs"))
                    Picker("Type", selection: $server.kind) {
                        Text("Local command").tag(MCPServerConfig.Kind.local)
                        Text("Remote URL").tag(MCPServerConfig.Kind.remote)
                    }
                    .pickerStyle(.segmented)
                }

                if server.kind == .local {
                    Section {
                        TextField("Command", text: $server.command, prompt: Text("npx"))
                            .font(.body.monospaced())
                        TextField("Arguments", text: $argumentsText, prompt: Text("-y @scope/some-mcp-server"))
                            .font(.body.monospaced())
                    } footer: {
                        Text("Runs through your login shell, so commands like npx and uvx are found. Quote arguments that contain spaces.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Section("Environment Variables") {
                        KeyValueEditor(pairs: $server.environment, keyPrompt: "API_KEY")
                    }
                } else {
                    Section {
                        TextField("URL", text: $server.url, prompt: Text("https://example.com/mcp"))
                            .font(.body.monospaced())
                        Label("Text you send to this server, including passages from your book, leaves your Mac.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.callout)
                    } footer: {
                        Text("Streamable HTTP servers are supported. For sign-in, add a token header; OAuth isn't supported.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Section("Headers") {
                        KeyValueEditor(pairs: $server.headers, keyPrompt: "Authorization")
                    }
                }

                Section {
                    Toggle("Use with Companion", isOn: $server.useWithCompanion)
                    Toggle("Ask before each tool call", isOn: $server.confirmToolCalls)
                        .disabled(!server.useWithCompanion)
                } footer: {
                    Text("The companion can use tools on macOS 26 or later with Apple Intelligence on. Voice tools work regardless.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    testResult
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Button("Test Connection", action: runTest)
                    .disabled(!isValid || isTesting)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") {
                    onSave(prepared)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
            .padding(16)
        }
        .frame(width: 560, height: 620)
    }

    private var isTesting: Bool {
        if case .running = test { return true }
        return false
    }

    private var prepared: MCPServerConfig {
        var copy = server
        copy.name = server.name.trimmingCharacters(in: .whitespaces)
        copy.command = server.command.trimmingCharacters(in: .whitespaces)
        copy.url = server.url.trimmingCharacters(in: .whitespaces)
        copy.arguments = ShellWords.split(argumentsText)
        copy.environment = server.environment.filter { !$0.key.trimmingCharacters(in: .whitespaces).isEmpty }
        copy.headers = server.headers.filter { !$0.key.trimmingCharacters(in: .whitespaces).isEmpty }
        return copy
    }

    private var isValid: Bool {
        let config = prepared
        guard !config.name.isEmpty else { return false }
        switch config.kind {
        case .local: return !config.command.isEmpty
        case .remote:
            guard let url = URL(string: config.url), let scheme = url.scheme?.lowercased() else { return false }
            return (scheme == "https" || scheme == "http") && url.host() != nil
        }
    }

    @ViewBuilder private var testResult: some View {
        switch test {
        case .idle:
            Text("Test the connection to see the server's tools.")
                .foregroundStyle(.secondary)
        case .running:
            HStack {
                ProgressView().controlSize(.small)
                Text("Connecting… The first launch of an npx or uvx server can take a while.")
                    .foregroundStyle(.secondary)
            }
        case .succeeded(let tools):
            VStack(alignment: .leading, spacing: 6) {
                Label(tools.count == 1 ? "Connected: 1 tool" : "Connected: \(tools.count) tools", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                ForEach(tools) { tool in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tool.displayName).font(.callout.monospaced())
                        if !tool.description.isEmpty {
                            Text(tool.description)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
            }
        case .failed(let message, let log):
            VStack(alignment: .leading, spacing: 6) {
                Label(message, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                if !log.isEmpty {
                    ScrollView {
                        Text(log)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 120)
                }
            }
        }
    }

    private func runTest() {
        test = .running
        let config = prepared
        Task {
            switch await MCPServerManager.shared.test(config) {
            case .success(let tools): test = .succeeded(tools)
            case .failure(let failure): test = .failed(failure.localizedDescription, log: failure.log)
            }
        }
    }
}

/// Rows of key/value pairs. Secret values are masked and stored in the Keychain.
private struct KeyValueEditor: View {
    @Binding var pairs: [MCPKeyValue]
    var keyPrompt: String

    var body: some View {
        ForEach($pairs) { $pair in
            HStack(spacing: 6) {
                TextField("Name", text: $pair.key, prompt: Text(keyPrompt))
                    .font(.body.monospaced())
                    .frame(maxWidth: 170)
                    .labelsHidden()
                Group {
                    if pair.isSecret {
                        SecureField("Value", text: $pair.value)
                    } else {
                        TextField("Value", text: $pair.value)
                    }
                }
                .font(.body.monospaced())
                .labelsHidden()
                Button {
                    pair.isSecret.toggle()
                } label: {
                    Image(systemName: pair.isSecret ? "lock.fill" : "lock.open")
                }
                .buttonStyle(.borderless)
                .help(pair.isSecret ? "Secret: stored in the Keychain" : "Not secret: stored in the config file")
                Button {
                    pairs.removeAll { $0.id == pair.id }
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("Remove")
            }
        }
        Button {
            pairs.append(MCPKeyValue(key: "", value: "", isSecret: false))
        } label: {
            Label("Add", systemImage: "plus")
        }
        .buttonStyle(.borderless)
    }
}

// MARK: - Import

private struct MCPImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var error: String?
    let onImport: ([MCPServerConfig]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Paste JSON Config").font(.headline)
            Text("Paste the configuration block from a server's README, the kind that starts with \"mcpServers\". Placeholder keys can be filled in afterwards with Edit.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text)
                .font(.body.monospaced())
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(.background)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Import") {
                    do {
                        onImport(try MCPConfigImporter.parse(text))
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520, height: 400)
    }
}
