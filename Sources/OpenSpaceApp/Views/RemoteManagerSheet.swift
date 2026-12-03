import AppKit
import OpenSpaceCore
import SwiftUI

/// Remote connection manager for SFTP, SMB, and WebDAV servers with Keychain credential storage.
struct RemoteManagerSheet: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @LocalState private var selectedProfileID: UUID?
    @LocalState private var name: String = ""
    @LocalState private var protocolType: RemoteProtocol = .sftp
    @LocalState private var host: String = ""
    @LocalState private var port: Int = 22
    @LocalState private var username: String = ""
    @LocalState private var remotePath: String = "/"
    @LocalState private var useTLS: Bool = true
    @LocalState private var authMethod: RemoteAuthMethod = .sshKey
    @LocalState private var sshKeyPath: String = "~/.ssh/id_ed25519"
    @LocalState private var password: String = ""

    @LocalState private var isTesting = false
    @LocalState private var testStatusMessage: String?
    @LocalState private var testSucceeded = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("远程连接管理 (SFTP / SMB / WebDAV)")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("新建连接") {
                    resetForm()
                }
            }
            .padding()

            Divider()

            HSplitView {
                // Left profile list
                List(selection: $selectedProfileID) {
                    ForEach(store.remoteProfiles) { profile in
                        HStack(spacing: 8) {
                            Image(systemName: profile.protocolType.symbolName)
                                .foregroundStyle(.teal)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name)
                                    .font(.subheadline.weight(.medium))
                                Text("\(profile.protocolType.rawValue.uppercased()) · \(profile.host)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tag(profile.id)
                        .contextMenu {
                            Button("连接") {
                                store.connectRemoteProfile(profile)
                                dismiss()
                            }
                            Button("删除", role: .destructive) {
                                store.deleteRemoteProfile(profile.id)
                                if selectedProfileID == profile.id {
                                    resetForm()
                                }
                            }
                        }
                    }
                }
                .frame(minWidth: 210, idealWidth: 230)
                .onChange(of: selectedProfileID) { _, newID in
                    if let newID, let found = store.remoteProfiles.first(where: { $0.id == newID }) {
                        loadForm(from: found)
                    }
                }

                // Right form editor
                Form {
                    TextField("名称", text: $name, prompt: Text("例如：公司 NAS / 生产服务器"))

                    Picker("协议", selection: $protocolType) {
                        ForEach(RemoteProtocol.allCases, id: \.self) { proto in
                            Text(proto.displayName).tag(proto)
                        }
                    }
                    .onChange(of: protocolType) { _, newProto in
                        if selectedProfileID == nil {
                            port = newProto.defaultPort
                            authMethod = newProto == .sftp ? .sshKey : .password
                        }
                    }

                    HStack {
                        TextField("主机地址", text: $host, prompt: Text("example.com 或 192.168.1.10"))
                        TextField("端口", value: $port, format: .number)
                            .frame(width: 80)
                    }

                    TextField("远程路径 / SMB 共享名", text: $remotePath, prompt: Text("/home/user 或 /Shared"))

                    if protocolType == .webdav {
                        Toggle("使用 HTTPS (TLS)", isOn: $useTLS)
                    }

                    Picker("认证方式", selection: $authMethod) {
                        ForEach(RemoteAuthMethod.allCases, id: \.self) { method in
                            Text(method.displayName).tag(method)
                        }
                    }

                    if authMethod != .anonymous {
                        TextField("用户名", text: $username)
                    }

                    if authMethod == .password {
                        SecureField("密码（将保存至 macOS 钥匙串）", text: $password)
                    } else if authMethod == .sshKey {
                        HStack {
                            TextField("私钥路径", text: $sshKeyPath)
                            Button("浏览...") {
                                let panel = NSOpenPanel()
                                panel.canChooseFiles = true
                                panel.canChooseDirectories = false
                                panel.showsHiddenFiles = true
                                panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
                                if panel.runModal() == .OK, let url = panel.url {
                                    sshKeyPath = url.path
                                }
                            }
                        }
                    }

                    if let msg = testStatusMessage {
                        Label(msg, systemImage: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(testSucceeded ? .green : .red)
                    }
                }
                .formStyle(.grouped)
                .frame(minWidth: 420)
            }
            .frame(minHeight: 360)

            Divider()

            HStack {
                if let id = selectedProfileID {
                    Button("删除此配置", role: .destructive) {
                        store.deleteRemoteProfile(id)
                        resetForm()
                    }
                }

                Button(isTesting ? "测试中..." : "测试连接") {
                    testConnection()
                }
                .disabled(host.isEmpty || isTesting)

                Spacer()

                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Button("保存") {
                    let saved = saveCurrentProfile()
                    selectedProfileID = saved.id
                    store.showToast("已保存连接“\(saved.name)”")
                }
                .disabled(host.isEmpty)

                Button("保存并连接") {
                    let saved = saveCurrentProfile()
                    store.connectRemoteProfile(saved)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(host.isEmpty)
            }
            .padding()
        }
        .frame(width: 740, height: 500)
        .onAppear {
            if let first = store.remoteProfiles.first {
                selectedProfileID = first.id
                loadForm(from: first)
            }
        }
    }

    private func buildProfile() -> RemoteConnectionProfile {
        let effectiveName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? host : name
        return RemoteConnectionProfile(
            id: selectedProfileID ?? UUID(),
            name: effectiveName,
            protocolType: protocolType,
            host: host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: port,
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            remotePath: remotePath.isEmpty ? "/" : remotePath,
            useTLS: useTLS,
            authMethod: authMethod,
            sshKeyPath: authMethod == .sshKey ? sshKeyPath : nil
        )
    }

    @discardableResult
    private func saveCurrentProfile() -> RemoteConnectionProfile {
        let profile = buildProfile()
        store.saveRemoteProfile(profile, password: password.isEmpty ? nil : password)
        return profile
    }

    private func resetForm() {
        selectedProfileID = nil
        name = ""
        protocolType = .sftp
        host = ""
        port = 22
        username = ""
        remotePath = "/"
        useTLS = true
        authMethod = .sshKey
        sshKeyPath = "~/.ssh/id_ed25519"
        password = ""
        testStatusMessage = nil
    }

    private func loadForm(from profile: RemoteConnectionProfile) {
        name = profile.name
        protocolType = profile.protocolType
        host = profile.host
        port = profile.port
        username = profile.username
        remotePath = profile.remotePath
        useTLS = profile.useTLS
        authMethod = profile.authMethod
        sshKeyPath = profile.sshKeyPath ?? "~/.ssh/id_ed25519"
        password = KeychainHelper.loadPassword(for: profile.id.uuidString) ?? ""
        testStatusMessage = nil
    }

    private func testConnection() {
        isTesting = true
        testStatusMessage = nil
        let profile = buildProfile()
        let pass = password.isEmpty ? KeychainHelper.loadPassword(for: profile.id.uuidString) : password
        Task {
            do {
                let message = try await store.remoteService.testConnection(profile: profile, password: pass)
                testSucceeded = true
                testStatusMessage = message
                isTesting = false
            } catch {
                testSucceeded = false
                testStatusMessage = error.localizedDescription
                isTesting = false
            }
        }
    }
}
