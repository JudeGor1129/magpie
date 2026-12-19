import SwiftUI
import UIKit
import MagpieMobile

private struct ProviderRow: Decodable, Identifiable {
    let id: String
    let name: String
    let baseURL: String
    let apiProtocol: String

    enum CodingKeys: String, CodingKey {
        case id, name, baseURL
        case apiProtocol = "protocol"
    }
}

struct ContentView: View {
    @State private var status = "stopped"
    @State private var gatewayURL = "http://127.0.0.1:3425"
    @State private var providers: [ProviderRow] = []
    @State private var busy = false
    @State private var message = ""
    @State private var showingAddProvider = false
    @State private var model = ""
    @State private var prompt = ""
    @State private var reply = ""

    var body: some View {
        NavigationView {
            Form {
                Section("本机网关") {
                    HStack {
                        Circle().fill(status == "running" ? .green : .secondary)
                            .frame(width: 9, height: 9)
                        Text(statusText)
                        Spacer()
                        if busy { ProgressView() }
                    }
                    HStack {
                        Text(gatewayURL).font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                        Spacer()
                        Button("复制") { UIPasteboard.general.string = gatewayURL }
                    }
                    HStack {
                        Button("启动") { perform("start") }
                            .disabled(busy || status == "running")
                        Spacer()
                        Button("停止", role: .destructive) { perform("stop") }
                            .disabled(busy || status != "running")
                    }
                    Text("网关只在 Magpie 保持前台运行时可用；iOS 可能暂停后台应用。")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section {
                    if providers.isEmpty {
                        Text("尚未添加供应商").foregroundStyle(.secondary)
                    } else {
                        ForEach(providers) { p in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(p.name)
                                Text("\(p.id) · \(p.apiProtocol) · \(p.baseURL)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Button("添加 API 供应商") { showingAddProvider = true }
                } header: { Text("供应商") } footer: {
                    Text("API Key 保存在 Magpie 应用沙盒的 providers.json 中，沿用 Magpie 的本机配置格式。")
                }

                Section("本机对话") {
                    TextField("模型，例如 openai/gpt-4o-mini", text: $model)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextEditor(text: $prompt).frame(minHeight: 90)
                    Button("发送") { sendChat() }
                        .disabled(busy || status != "running" || model.isEmpty || prompt.isEmpty)
                    if !reply.isEmpty {
                        Text(reply).textSelection(.enabled)
                            .font(.system(.body, design: .rounded))
                    }
                } footer: {
                    Text("模型名格式为 供应商 ID/模型 ID。请求发往本机 Magpie 网关。")
                }

                if !message.isEmpty {
                    Section("状态信息") { Text(message).font(.footnote) }
                }
            }
            .navigationTitle("Magpie")
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) {
                Button("刷新") { refresh() }
            } }
            .sheet(isPresented: $showingAddProvider) {
                AddProviderView { name, baseURL, apiKey, api in
                    addProvider(name: name, baseURL: baseURL, apiKey: apiKey, api: api)
                }
            }
            .onAppear { refresh() }
        }
    }

    private var statusText: String {
        switch status {
        case "running": return "运行中"
        case "starting": return "启动中"
        case "stopping": return "停止中"
        default: return "已停止"
        }
    }

    private func bridgeCall(_ operation: String, _ payload: String = "") throws -> String {
        let raw: Any = try BridgeCall(operation, payload)
        guard let value = raw as? String else {
            throw NSError(domain: "MagpieMobile", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "网关返回了无效响应"])
        }
        return value
    }

    private func perform(_ operation: String) {
        busy = true
        message = ""
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                _ = try bridgeCall(operation)
                DispatchQueue.main.async {
                    busy = false
                    refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    busy = false
                    message = error.localizedDescription
                    refresh()
                }
            }
        }
    }

    private func refresh() {
        DispatchQueue.global(qos: .utility).async {
            let current = (try? bridgeCall("status")) ?? "stopped"
            let url = (try? bridgeCall("url")) ?? "http://127.0.0.1:3425"
            let raw = (try? bridgeCall("providers")) ?? "[]"
            let list = (try? JSONDecoder().decode([ProviderRow].self, from: Data(raw.utf8))) ?? []
            DispatchQueue.main.async {
                status = current
                gatewayURL = url
                providers = list
            }
        }
    }

    private func sendChat() {
        guard let url = URL(string: gatewayURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/v1/chat/completions") else {
            message = "本机网关地址无效。"
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer magpie", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "stream": false,
            "messages": [["role": "user", "content": prompt]]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        request.httpBody = data
        busy = true
        message = ""
        reply = ""
        URLSession.shared.dataTask(with: request) { data, response, error in
            var result = ""
            var failed = false
            if let error {
                failed = true
                result = "网络错误：\(error.localizedDescription)"
            } else if let http = response as? HTTPURLResponse, let data {
                if (200..<300).contains(http.statusCode),
                   let object = try? JSONSerialization.jsonObject(with: data),
                   let root = object as? [String: Any],
                   let choices = root["choices"] as? [[String: Any]],
                   let choice = choices.first,
                   let message = choice["message"] as? [String: Any],
                   let content = message["content"] {
                    if let text = content as? String {
                        result = text
                    } else if let parts = content as? [[String: Any]] {
                        result = parts.compactMap { $0["text"] as? String }.joined()
                    } else {
                        result = String(describing: content)
                    }
                } else {
                    failed = true
                    let bodyText = String(data: data, encoding: .utf8) ?? "请求失败"
                    result = "HTTP \(http.statusCode): \(bodyText.prefix(700))"
                }
            } else {
                failed = true
                result = "没有收到网关响应。"
            }
            DispatchQueue.main.async {
                busy = false
                if failed {
                    message = result
                } else {
                    reply = result
                }
            }
        }.resume()
    }

    private func addProvider(name: String, baseURL: String, apiKey: String, api: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: [
            "name": name, "baseURL": baseURL, "apiKey": apiKey, "protocol": api
        ]), let payload = String(data: data, encoding: .utf8) else { return }
        busy = true
        message = ""
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                _ = try bridgeCall("addProvider", payload)
                DispatchQueue.main.async {
                    busy = false
                    message = "供应商已保存。"
                    refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    busy = false
                    message = error.localizedDescription
                    refresh()
                }
            }
        }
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
                Section("接口") {
                    Picker("协议", selection: $api) {
                        Text("OpenAI 兼容").tag("chat")
                        Text("Anthropic Messages").tag("anthropic")
                    }
                    TextField("供应商名称", text: $name)
                        .textInputAutocapitalization(.words)
                    TextField("Base URL", text: $baseURL)
                        .keyboardType(.URL).textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("API Key", text: $apiKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section {
                    Text("密钥写入 Magpie 本地配置文件，不会发送到本应用之外的存储服务。请只添加可信供应商。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("添加供应商")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(name, baseURL, apiKey, api)
                        dismiss()
                    }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty ||
                               baseURL.trimmingCharacters(in: .whitespaces).isEmpty || apiKey.isEmpty)
                }
            }
        }
    }
}
