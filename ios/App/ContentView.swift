import SwiftUI
import UIKit
import MagpieMobile

private struct ModelRow: Decodable, Identifiable {
    let id: String
    let name: String
    let images: Bool
    let context: Int
    let output: Int
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        images = try c.decodeIfPresent(Bool.self, forKey: .images) ?? false
        context = try c.decodeIfPresent(Int.self, forKey: .context) ?? 0
        output = try c.decodeIfPresent(Int.self, forKey: .output) ?? 0
    }
    enum CodingKeys: String, CodingKey { case id, name, images, context, output }
}

private struct ProviderRow: Decodable, Identifiable {
    let id: String
    let name: String
    let baseURL: String
    let apiProtocol: String
    let models: [ModelRow]
    let fallback: [String]
    let routing: String
    let affinity: String
    let off: Bool
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        apiProtocol = try c.decodeIfPresent(String.self, forKey: .apiProtocol) ?? "chat"
        models = try c.decodeIfPresent([ModelRow].self, forKey: .models) ?? []
        fallback = try c.decodeIfPresent([String].self, forKey: .fallback) ?? []
        routing = try c.decodeIfPresent(String.self, forKey: .routing) ?? "smart"
        affinity = try c.decodeIfPresent(String.self, forKey: .affinity) ?? ""
        off = try c.decodeIfPresent(Bool.self, forKey: .off) ?? false
    }
    enum CodingKeys: String, CodingKey { case id, name, baseURL, apiProtocol = "protocol", models, fallback, routing, affinity, off }
}

private struct GroupRow: Decodable, Identifiable {
    let id: String
    let name: String
    let members: [String]
    let routing: String
    let auto: Bool
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        members = try c.decodeIfPresent([String].self, forKey: .members) ?? []
        routing = try c.decodeIfPresent(String.self, forKey: .routing) ?? "smart"
        auto = try c.decodeIfPresent(Bool.self, forKey: .auto) ?? false
    }
    enum CodingKeys: String, CodingKey { case id, name, members, routing, auto }
}

private struct ProfileRow: Decodable, Identifiable { let name: String; var id: String { name } }
private struct AgentRow: Decodable, Identifiable {
    let id: String; let name: String; let wired: Bool
    var identity: String { id }
    enum CodingKeys: String, CodingKey { case id, name, wired }
    var rowID: String { identity }
}
private struct SettingsRow: Codable {
    var redact = false
    var redactModel = false
    var lan = false
    var localKey = false
    var mcpTelemetry = false
    var agentTelemetryOff = false
}
private struct RecentRow: Decodable, Identifiable {
    let id: UInt64?
    let time: Date?
    let agent: String
    let model: String
    let provider: String
    let status: Int
    let ms: Int64
    let error: String?
    let fallback: String?
    enum CodingKeys: String, CodingKey { case id, time, agent, model, provider, status, ms, error, fallback }
}

struct ContentView: View {
    @State private var tab = 0
    @State private var status = "stopped"
    @State private var gatewayURL = "http://127.0.0.1:3425"
    @State private var providers: [ProviderRow] = []
    @State private var allModels: [ModelRow] = []
    @State private var groups: [GroupRow] = []
    @State private var profiles: [ProfileRow] = []
    @State private var agents: [AgentRow] = []
    @State private var settings = SettingsRow()
    @State private var recent: [RecentRow] = []
    @State private var busy = false
    @State private var message = ""
    @State private var showingAddProvider = false
    @State private var showingRouteEditor: ProviderRow?
    @State private var showingGroupEditor = false
    @State private var model = ""
    @State private var prompt = ""
    @State private var reply = ""
    @State private var newProfileName = ""

    var body: some View {
        NavigationView {
            TabView(selection: $tab) {
                dashboard.tabItem { Label("概览", systemImage: "rectangle.grid.2x2") }.tag(0)
                providerPage.tabItem { Label("供应商", systemImage: "server.rack") }.tag(1)
                routingPage.tabItem { Label("路由", systemImage: "arrow.triangle.branch") }.tag(2)
                profilesPage.tabItem { Label("Agent", systemImage: "person.3") }.tag(3)
                privacyPage.tabItem { Label("设置", systemImage: "gearshape") }.tag(4)
            }
            .navigationTitle(title)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("刷新") { refresh() } } }
            .sheet(isPresented: $showingAddProvider) {
                AddProviderView { name, baseURL, key, api in addProvider(name: name, baseURL: baseURL, apiKey: key, api: api) }
            }
            .sheet(item: $showingRouteEditor) { provider in
                RouteEditorView(provider: provider) { fallback, routing, affinity in
                    setProviderRoute(provider.id, fallback: fallback, routing: routing, affinity: affinity)
                }
            }
            .sheet(isPresented: $showingGroupEditor) {
                GroupEditorView(providerIDs: providers.map { $0.id }) { name, members, routing in
                    saveGroup(name: name, members: members, routing: routing)
                }
            }
            .onAppear { refresh() }
        }
    }

    private var title: String { ["Magpie", "供应商", "路由与故障切换", "配置档案与 Agent", "隐私与网络"][min(tab, 4)] }
    private var statusText: String {
        switch status { case "running": return "运行中"; case "starting": return "启动中"; case "stopping": return "停止中"; default: return "已停止" }
    }

    @ViewBuilder private var dashboard: some View {
        Form {
            gatewaySection
            chatSection
            recentSection
            if !message.isEmpty { Section(header: Text("状态")) { Text(message).font(.footnote) } }
        }
    }

    private var gatewaySection: some View {
        Section(header: Text("本机网关")) {
            HStack {
                Circle().fill(status == "running" ? .green : .secondary).frame(width: 9, height: 9)
                Text(statusText)
                Spacer()
                if busy { ProgressView() }
            }
            HStack {
                Text(gatewayURL).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                Spacer()
                Button("复制") { UIPasteboard.general.string = gatewayURL }
            }
            HStack {
                Button("启动") { perform("start") }.disabled(busy || status == "running")
                Spacer()
                Button("停止", role: .destructive) { perform("stop") }.disabled(busy || status != "running")
            }
            Text("iOS 只能保证 Magpie 在前台工作。若要给 Minis 长期使用，建议把 Magpie 放到电脑或 NAS。").font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var chatSection: some View {
        Section(header: Text("本机对话"), footer: Text("模型可使用 provider/model，也可使用 routing group 的 group/id。")) {
            if !allModels.isEmpty {
                Menu {
                    ForEach(Array(allModels.prefix(80))) { item in modelChoice(item) }
                } label: {
                    Label("选择已发现的模型（\(allModels.count)）", systemImage: "list.bullet.rectangle")
                }
            }
            TextField("模型，例如 relay/deepseek-chat", text: $model)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            TextEditor(text: $prompt).frame(minHeight: 90)
            Button("发送") { sendChat() }
                .disabled(busy || status != "running" || model.isEmpty || prompt.isEmpty)
            if !reply.isEmpty {
                Text(reply).textSelection(.enabled).font(.system(.body, design: .rounded))
            }
        }
    }

    private func modelChoice(_ item: ModelRow) -> some View {
        Button(item.name.isEmpty ? item.id : "\(item.name) · \(item.id)") { model = item.id }
    }

    private var recentSection: some View {
        Section(header: Text("最近请求")) {
            if recent.isEmpty { Text("尚无请求记录").foregroundStyle(.secondary) }
            ForEach(Array(recent.prefix(8))) { row in recentRow(row) }
        }
    }

    private func recentRow(_ row: RecentRow) -> some View {
        let suffix = row.fallback.map { " · fallback: \($0)" } ?? ""
        return VStack(alignment: .leading, spacing: 3) {
            Text(row.model)
            Text("\(row.provider) · HTTP \(row.status) · \(row.ms) ms\(suffix)")
                .font(.caption).foregroundStyle(row.status < 400 ? Color.secondary : Color.red)
        }
    }

    @ViewBuilder private var providerPage: some View {
        Form {
            Section { Button("添加 API 供应商") { showingAddProvider = true }; Button("自动刷新全部模型") { refreshAllModels() }.disabled(busy) } header: { Text("供应商管理") } footer: { Text("每个中转站独立保存。模型获取后可直接点选写入对话框。") }
            if providers.isEmpty { Section { Text("尚未添加供应商").foregroundStyle(.secondary) } }
            ForEach(providers) { p in
                Section {
                    HStack { VStack(alignment: .leading) { Text(p.name); Text("\(p.id) · \(p.apiProtocol)").font(.caption).foregroundStyle(.secondary) }; Spacer(); if p.off { Text("已停用").foregroundStyle(.red) } }
                    Text(p.baseURL).font(.caption).textSelection(.enabled)
                    Button("获取模型（当前 \(p.models.count) 个）") { fetchModels(p.id) }.disabled(busy)
                    if !p.models.isEmpty { ForEach(Array(p.models.prefix(12))) { m in Button { model = "\(p.id)/\(m.id)" } label: { HStack { Text(m.name.isEmpty ? m.id : m.name); Spacer(); Text("使用").foregroundStyle(.blue) } } } }
                    Button("路由与备用模型") { showingRouteEditor = p }
                }
            }
        }
    }

    @ViewBuilder private var routingPage: some View {
        Form {
            Section { Button("新建路由组") { showingGroupEditor = true } } header: { Text("路由组") } footer: { Text("把多个供应商/模型放入同一组，可按 smart、order、rotate 等策略尝试备用模型。") }
            ForEach(groups) { g in
                Section {
                    HStack { VStack(alignment: .leading) { Text(g.name); Text("group/\(g.id) · \(g.routing)").font(.caption).foregroundStyle(.secondary) }; Spacer(); if g.auto { Text("自动").font(.caption).foregroundStyle(.secondary) } }
                    ForEach(g.members, id: \.self) { Text($0).font(.footnote).textSelection(.enabled) }
                    if !g.auto { Button("删除路由组", role: .destructive) { deleteGroup(g.id) } }
                }
            }
            Section(header: Text("供应商快捷路由")) {
                ForEach(providers) { p in VStack(alignment: .leading) { Text(p.name); Text("策略：\(p.routing.isEmpty ? "smart" : p.routing) · 备用：\(p.fallback.joined(separator: ", ") == "" ? "无" : p.fallback.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary) } }
            }
        }
    }

    @ViewBuilder private var profilesPage: some View {
        Form {
            Section(header: Text("配置档案")) {
                HStack { TextField("例如：预算 / 主力 / 备用", text: $newProfileName); Button("保存当前") { saveProfile() }.disabled(newProfileName.trimmingCharacters(in: .whitespaces).isEmpty) }
                if profiles.isEmpty { Text("暂无配置档案").foregroundStyle(.secondary) }
                ForEach(profiles) { p in HStack { Text(p.name); Spacer(); Button("使用") { useProfile(p.name) }; Button(role: .destructive) { deleteProfile(p.name) } label: { Image(systemName: "trash") } } }
            }
            Section(header: Text("本机 Agent")) {
                if agents.isEmpty { Text("未检测到桌面 Agent；这是 iOS 精简版的预期行为").foregroundStyle(.secondary) }
                ForEach(agents, id: \.id) { a in HStack { VStack(alignment: .leading) { Text(a.name); Text(a.id).font(.caption).foregroundStyle(.secondary) }; Spacer(); Text(a.wired ? "已连接" : "未连接").font(.caption).foregroundStyle(a.wired ? .green : .secondary) } }
            }
            Section { Text("桌面版的 Agent 配置改写、MCP/Library、插件市场和订阅账号发现依赖桌面文件与子进程，当前 IPA 不会伪装提供这些能力。可继续把不依赖子进程的只读设置接入原生页面。") .font(.footnote).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private var privacyPage: some View {
        Form {
            Section(header: Text("隐私脱敏")) {
                Toggle("请求脱敏", isOn: Binding(get: { settings.redact }, set: { settings.redact = $0; saveSettings() }))
                Toggle("使用本地隐私模型", isOn: Binding(get: { settings.redactModel }, set: { settings.redactModel = $0; saveSettings() }))
                Text("API Key 仍只写入本机沙盒配置；脱敏功能是否可用取决于 Magpie 当前 iOS 构建中包含的模块。").font(.footnote).foregroundStyle(.secondary)
            }
            Section(header: Text("本地网络")) {
                Toggle("允许局域网访问", isOn: Binding(get: { settings.lan }, set: { settings.lan = $0; saveSettings() }))
                Toggle("要求本机访问密钥", isOn: Binding(get: { settings.localKey }, set: { settings.localKey = $0; saveSettings() }))
                Text("iOS 后台限制不会因打开局域网开关而消失；请勿把 3425 端口暴露到公网。").font(.footnote).foregroundStyle(.secondary)
            }
            Section(header: Text("统计与 MCP")) {
                Toggle("允许 MCP telemetry", isOn: Binding(get: { settings.mcpTelemetry }, set: { settings.mcpTelemetry = $0; saveSettings() }))
                Toggle("关闭 Agent telemetry", isOn: Binding(get: { settings.agentTelemetryOff }, set: { settings.agentTelemetryOff = $0; saveSettings() }))
            }
        }
    }

    private func bridgeCall(_ operation: String, _ payload: String = "") throws -> String {
        var bridgeError: NSError?
        let value = BridgeCall(operation, payload, &bridgeError)
        if let bridgeError { throw bridgeError }
        return value
    }

    private func perform(_ operation: String) {
        busy = true; message = ""
        DispatchQueue.global(qos: .userInitiated).async {
            do { _ = try bridgeCall(operation); DispatchQueue.main.async { busy = false; refresh() } }
            catch { DispatchQueue.main.async { busy = false; message = error.localizedDescription; refresh() } }
        }
    }

    private func refresh() {
        DispatchQueue.global(qos: .utility).async {
            let current = (try? bridgeCall("status")) ?? "stopped"
            let url = (try? bridgeCall("url")) ?? "http://127.0.0.1:3425"
            let providerRaw = (try? bridgeCall("providers")) ?? "[]"
            let modelRaw = (try? bridgeCall("models")) ?? "[]"
            let groupRaw = (try? bridgeCall("groups")) ?? "[]"
            let profileRaw = (try? bridgeCall("profiles")) ?? "[]"
            let agentRaw = (try? bridgeCall("agents")) ?? "[]"
            let settingsRaw = (try? bridgeCall("settings")) ?? "{}"
            let recentRaw = (try? bridgeCall("recent")) ?? "[]"
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            let ps = (try? decoder.decode([ProviderRow].self, from: Data(providerRaw.utf8))) ?? []
            let ms = (try? decoder.decode([ModelRow].self, from: Data(modelRaw.utf8))) ?? []
            let gs = (try? decoder.decode([GroupRow].self, from: Data(groupRaw.utf8))) ?? []
            let pfs = (try? decoder.decode([ProfileRow].self, from: Data(profileRaw.utf8))) ?? []
            let agentRows = (try? decoder.decode([AgentRow].self, from: Data(agentRaw.utf8))) ?? []
            let ss = (try? decoder.decode(SettingsRow.self, from: Data(settingsRaw.utf8))) ?? SettingsRow()
            let rs = (try? decoder.decode([RecentRow].self, from: Data(recentRaw.utf8))) ?? []
            DispatchQueue.main.async { status = current; gatewayURL = url; providers = ps; allModels = ms; groups = gs; profiles = pfs; agents = agentRows; settings = ss; recent = rs }
        }
    }

    private func sendChat() {
        guard let url = URL(string: gatewayURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/v1/chat/completions") else { message = "本机网关地址无效"; return }
        var request = URLRequest(url: url); request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer magpie", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = ["model": model.trimmingCharacters(in: .whitespacesAndNewlines), "stream": false, "messages": [["role": "user", "content": prompt]]]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        request.httpBody = data; busy = true; message = ""; reply = ""
        URLSession.shared.dataTask(with: request) { data, response, error in
            var result = ""; var failed = false
            if let error { failed = true; result = "网络错误：\(error.localizedDescription)" }
            else if let http = response as? HTTPURLResponse, let data {
                if (200..<300).contains(http.statusCode), let object = try? JSONSerialization.jsonObject(with: data), let root = object as? [String: Any], let choices = root["choices"] as? [[String: Any]], let choice = choices.first, let msg = choice["message"] as? [String: Any], let content = msg["content"] {
                    if let text = content as? String { result = text }
                    else if let parts = content as? [[String: Any]] { result = parts.compactMap { $0["text"] as? String }.joined() }
                    else { result = String(describing: content) }
                } else { failed = true; result = "HTTP \(http.statusCode): \((String(data: data, encoding: .utf8) ?? "请求失败").prefix(700))" }
            } else { failed = true; result = "没有收到网关响应" }
            DispatchQueue.main.async { busy = false; if failed { message = result } else { reply = result }; refresh() }
        }.resume()
    }

    private func addProvider(name: String, baseURL: String, apiKey: String, api: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: ["name": name, "baseURL": baseURL, "apiKey": apiKey, "protocol": api]), let payload = String(data: data, encoding: .utf8) else { return }
        busy = true; message = ""
        DispatchQueue.global(qos: .userInitiated).async {
            do { _ = try bridgeCall("addProvider", payload); DispatchQueue.main.async { busy = false; message = "供应商已保存，正在获取模型…"; refresh(); fetchModelsFromLatest(name: name) } }
            catch { DispatchQueue.main.async { busy = false; message = error.localizedDescription; refresh() } }
        }
    }

    private func fetchModelsFromLatest(name: String) {
        guard let p = providers.first(where: { $0.name == name || $0.id == name }) else { return }
        fetchModels(p.id)
    }

    private func fetchModels(_ id: String) {
        busy = true; message = "正在从供应商获取模型列表…"
        let payload = "{\"id\":\"\(id.replacingOccurrences(of: "\\\"", with: ""))\"}"
        DispatchQueue.global(qos: .userInitiated).async {
            do { let raw = try bridgeCall("fetchModels", payload); DispatchQueue.main.async { busy = false; message = "模型列表已更新：\(raw.count) 字节"; refresh() } }
            catch { DispatchQueue.main.async { busy = false; message = "模型获取失败：\(error.localizedDescription)"; refresh() } }
        }
    }

    private func refreshAllModels() {
        busy = true; message = "正在刷新全部供应商模型…"
        DispatchQueue.global(qos: .userInitiated).async {
            do { _ = try bridgeCall("refreshAllModels"); DispatchQueue.main.async { busy = false; message = "全部模型刷新完成"; refresh() } }
            catch { DispatchQueue.main.async { busy = false; message = error.localizedDescription; refresh() } }
        }
    }

    private func setProviderRoute(_ id: String, fallback: [String], routing: String, affinity: String) {
        let body: [String: Any] = ["id": id, "fallback": fallback, "routing": routing, "affinity": affinity]
        guard let data = try? JSONSerialization.data(withJSONObject: body), let payload = String(data: data, encoding: .utf8) else { return }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async { do { _ = try bridgeCall("setProviderRoute", payload); DispatchQueue.main.async { busy = false; message = "供应商路由已保存"; refresh() } } catch { DispatchQueue.main.async { busy = false; message = error.localizedDescription } } }
    }

    private func saveGroup(name: String, members: [String], routing: String) {
        let body: [String: Any] = ["name": name, "members": members, "routing": routing]
        guard let data = try? JSONSerialization.data(withJSONObject: body), let payload = String(data: data, encoding: .utf8) else { return }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async { do { _ = try bridgeCall("saveGroup", payload); DispatchQueue.main.async { busy = false; message = "路由组已保存"; refresh() } } catch { DispatchQueue.main.async { busy = false; message = error.localizedDescription } } }
    }

    private func deleteGroup(_ id: String) {
        let payload = "{\"id\":\"\(id)\"}"
        DispatchQueue.global(qos: .userInitiated).async { do { _ = try bridgeCall("deleteGroup", payload); DispatchQueue.main.async { message = "路由组已删除"; refresh() } } catch { DispatchQueue.main.async { message = error.localizedDescription } } }
    }

    private func saveProfile() {
        let name = newProfileName.trimmingCharacters(in: .whitespacesAndNewlines); guard !name.isEmpty else { return }
        profileAction("save", name: name); newProfileName = ""
    }
    private func useProfile(_ name: String) { profileAction("use", name: name) }
    private func deleteProfile(_ name: String) { profileAction("delete", name: name) }
    private func profileAction(_ action: String, name: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: ["action": action, "name": name]), let payload = String(data: data, encoding: .utf8) else { return }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async { do { _ = try bridgeCall("profileAction", payload); DispatchQueue.main.async { busy = false; message = "配置档案操作完成"; refresh() } } catch { DispatchQueue.main.async { busy = false; message = error.localizedDescription } } }
    }

    private func saveSettings() {
        guard let data = try? JSONEncoder().encode(settings), let payload = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.global(qos: .utility).async { do { _ = try bridgeCall("setSettings", payload) } catch { DispatchQueue.main.async { message = error.localizedDescription } } }
    }
}

private struct AddProviderView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var baseURL = "https://api.openai.com/v1"
    @State private var apiKey = ""
    @State private var api = "chat"
    let onSave: (String, String, String, String) -> Void
    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("接口")) {
                    Picker("协议", selection: $api) { Text("OpenAI 兼容").tag("chat"); Text("Anthropic Messages").tag("anthropic") }
                    TextField("供应商名称", text: $name).textInputAutocapitalization(.words)
                    TextField("Base URL", text: $baseURL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("API Key", text: $apiKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section { Text("保存后会立即尝试自动获取模型列表。密钥只写入本机 Magpie 配置文件。").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("添加供应商")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { onSave(name, baseURL, apiKey, api); dismiss() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || baseURL.trimmingCharacters(in: .whitespaces).isEmpty || apiKey.isEmpty) }
            }
        }
    }
}

private struct RouteEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let provider: ProviderRow
    let onSave: ([String], String, String) -> Void
    @State private var fallbackText: String
    @State private var routing: String
    @State private var affinity: String
    init(provider: ProviderRow, onSave: @escaping ([String], String, String) -> Void) {
        self.provider = provider; self.onSave = onSave
        _fallbackText = State(initialValue: provider.fallback.joined(separator: "\n"))
        _routing = State(initialValue: provider.routing.isEmpty ? "smart" : provider.routing)
        _affinity = State(initialValue: provider.affinity)
    }
    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("当前供应商")) { Text(provider.name); Text(provider.id).font(.caption).foregroundStyle(.secondary) }
                Section(header: Text("路由策略")) {
                    Picker("策略", selection: $routing) { Text("smart").tag("smart"); Text("order").tag("order"); Text("rotate").tag("rotate"); Text("least-used").tag("least-used"); Text("pace").tag("pace"); Text("drain").tag("drain") }
                    TextField("Affinity（可选）", text: $affinity).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section(header: Text("备用模型")) {
                    TextEditor(text: $fallbackText).frame(minHeight: 130)
                    Text("每行一个 provider/model 或 group/id；请求失败时按顺序尝试。先添加供应商并获取模型，再填写这里。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("路由设置")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("保存") { onSave(fallbackText.components(separatedBy: CharacterSet(charactersIn: "\n,")).map { String($0) }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }, routing, affinity); dismiss() } } }
        }
    }
}

private struct GroupEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let providerIDs: [String]
    let onSave: (String, [String], String) -> Void
    @State private var name = ""
    @State private var selected: Set<String> = []
    @State private var routing = "smart"
    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("路由组")) { TextField("组名称，例如：主力模型池", text: $name); Picker("策略", selection: $routing) { Text("smart").tag("smart"); Text("order").tag("order"); Text("rotate").tag("rotate"); Text("least-used").tag("least-used"); Text("drain").tag("drain") } }
                Section(header: Text("供应商成员")) { ForEach(providerIDs, id: \.self) { id in Toggle(id, isOn: Binding(get: { selected.contains(id) }, set: { if $0 { selected.insert(id) } else { selected.remove(id) } })) } }
                Section { Text("保存后每个已获取的模型会以 provider/model 形式加入组。可继续在桌面版细化到单个模型。").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("新建路由组")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("保存") { onSave(name, Array(selected).map { "\($0)/*" }, routing); dismiss() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || selected.isEmpty) } }
        }
    }
}
