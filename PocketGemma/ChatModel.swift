import Foundation
import SwiftUI

struct Msg: Identifiable, Codable {
    enum Role: String, Codable { case user, assistant, tool }
    var id = UUID()
    var role: Role
    var text: String
}

@MainActor
final class ChatModel: ObservableObject {
    @Published var messages: [Msg] = []
    @Published var status = "Starting…"
    @Published var busy = false
    @Published var ready = false
    @Published var toolsOn = true

    private var engine: LlamaEngine?
    private let queue = DispatchQueue(label: "llama", qos: .userInitiated)
    private static let maxToolRounds = 4

    static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    private static var historyURL: URL { docs.appendingPathComponent("chat.json") }

    init() {
        messages = (try? JSONDecoder().decode([Msg].self, from: Data(contentsOf: Self.historyURL))) ?? []
        toolsOn = UserDefaults.standard.object(forKey: "toolsOn") as? Bool ?? true
    }

    func load() {
        guard engine == nil else { return }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: Self.docs.path)) ?? []
        guard let name = files.filter({ $0.hasSuffix(".gguf") }).sorted().first else {
            status = "No model yet. Put a .gguf file in Files › On My iPhone › Pocket Gemma."
            return
        }
        status = "Loading \(name)…"
        let path = Self.docs.appendingPathComponent(name).path
        queue.async {
            do {
                let e = try LlamaEngine(path: path)
                Task { @MainActor in self.engine = e; self.ready = true; self.status = "Ready · on-device · no internet" }
            } catch {
                Task { @MainActor in self.status = error.localizedDescription }
            }
        }
    }

    func setTools(_ on: Bool) { toolsOn = on; UserDefaults.standard.set(on, forKey: "toolsOn") }

    func newChat() {
        guard !busy else { return }
        messages = []; save()
        queue.async { [engine] in engine?.reset() }
    }

    func stop() { engine?.stopFlag = true }

    func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, ready, !busy else { return }
        messages.append(Msg(role: .user, text: t))
        busy = true
        Task { await runTurn(); busy = false; save() }
    }

    private func runTurn() async {
        for _ in 0...Self.maxToolRounds {
            let prompt = Self.format(messages, tools: toolsOn)
            messages.append(Msg(role: .assistant, text: ""))
            let idx = messages.count - 1
            let reply: String
            do {
                reply = try await generate(prompt) { [weak self] partial in
                    Task { @MainActor in
                        guard let self, idx < self.messages.count else { return }
                        self.messages[idx].text = Self.visible(partial)
                    }
                }
            } catch {
                messages[idx].text = "⚠️ \(error.localizedDescription)"
                return
            }
            messages[idx].text = reply
            guard toolsOn, let call = Self.parseCall(reply) else { return }
            let argsJSON = (try? JSONSerialization.data(withJSONObject: call.args)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            messages[idx].text = "<tool>{\"name\": \"\(call.name)\", \"args\": \(argsJSON)}</tool>"
            let result = await Tools.run(name: call.name, args: call.args)
            messages.append(Msg(role: .tool, text: "\(call.name): \(result)"))
        }
    }

    private func generate(_ prompt: String, onText: @escaping (String) -> Void) async throws -> String {
        guard let engine else { return "" }
        return try await withCheckedThrowingContinuation { cont in
            queue.async {
                do { cont.resume(returning: try engine.generate(prompt: prompt, stops: ["</tool>", "<tool_call|>", "<end_of_turn>", "<turn|>"], onText: onText)) }
                catch { cont.resume(throwing: error) }
            }
        }
    }

    private func save() { try? JSONEncoder().encode(messages).write(to: Self.historyURL) }

    // MARK: prompt format (Gemma chat template)

    static func today() -> String {
        let f = DateFormatter(); f.dateFormat = "EEEE yyyy-MM-dd"; return f.string(from: Date())
    }

    static func systemText(tools: Bool) -> String {
        var s = """
        You are Pocket Gemma, a private assistant running entirely on the user's iPhone. \
        You have no internet. Be direct and brief; the user reads on a small screen.
        Today is \(today()).
        """
        if tools {
            s += """


            You can use tools. To use one, reply with ONLY this and nothing else:
            <tool>{"name": "TOOL_NAME", "args": {...}}</tool>
            You will then get the result and can answer. Use one tool at a time. Do not use a tool when you can just answer.
            RULE: for ANY arithmetic (percent, tips, totals, splitting, anything with numbers bigger than 10) you MUST call calculate first. Never do math in your head.
            Dates for tools are always YYYY-MM-DD HH:MM (24-hour); work them out from today's date.
            Tools:
            \(Tools.descriptions)
            """
        }
        return s
    }

    /// Gemma 4 template: <bos><|turn>system\n…<turn|>\n<|turn>user\n…<turn|>\n<|turn>model\n
    static func format(_ msgs: [Msg], tools: Bool) -> String {
        var turns: [(String, String)] = []   // tool results go back as user turns
        for m in msgs where !(m.role == .assistant && m.text.isEmpty) {
            switch m.role {
            case .user: turns.append(("user", m.text))
            case .assistant: turns.append(("model", m.text))
            case .tool: turns.append(("user", "[tool result] \(m.text)"))
            }
        }
        // keep the prompt short enough for the 4K context: drop oldest turns
        var budgetChars = 9000
        var kept: [(String, String)] = []
        for t in turns.reversed() { budgetChars -= t.1.count; if budgetChars < 0 && !kept.isEmpty { break }; kept.insert(t, at: 0) }
        while let f = kept.first, f.0 != "user" { kept.removeFirst() }
        var out = "<bos><|turn>system\n\(systemText(tools: tools))<turn|>\n"
        for t in kept { out += "<|turn>\(t.0)\n\(t.1)<turn|>\n" }
        return out + "<|turn>model\n"
    }

    static func parseCall(_ reply: String) -> (name: String, args: [String: Any])? {
        // Our format: <tool>{"name": "...", "args": {...}}
        if let r = reply.range(of: "<tool>") {
            var json = String(reply[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            json = json.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
            if let obj = jsonObject(json), let name = obj["name"] as? String {
                var args = obj["args"] as? [String: Any] ?? obj["arguments"] as? [String: Any] ?? obj["parameters"] as? [String: Any]
                if args == nil { var top = obj; top.removeValue(forKey: "name"); args = top }   // {"name":"x","expression":"..."}
                return (name, args ?? [:])
            }
        }
        // Gemma 4 native: <|tool_call>call:NAME{key:<|"|>val<|"|>,...}
        if let r = reply.range(of: "<|tool_call>call:") {
            let rest = String(reply[r.upperBound...])
            guard let brace = rest.firstIndex(of: "{") else { return nil }
            let name = String(rest[..<brace]).trimmingCharacters(in: .whitespaces)
            var body = String(rest[brace...]).replacingOccurrences(of: "<|\"|>", with: "\"")
            if let end = body.lastIndex(of: "}") { body = String(body[...end]) }
            if jsonObject(body) == nil {   // quote bare keys:  {minutes:10} -> {"minutes":10}
                body = body.replacingOccurrences(of: #"([{,]\s*)([A-Za-z_][A-Za-z0-9_]*)\s*:"#, with: "$1\"$2\":", options: .regularExpression)
            }
            var args = jsonObject(body) ?? [:]
            if let inner = args["args"] as? [String: Any] ?? args["arguments"] as? [String: Any] { args = inner }
            return (name, args)
        }
        return nil
    }

    static func jsonObject(_ s: String) -> [String: Any]? {
        guard let d = s.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }

    /// While streaming, hide the raw tool markup.
    static func visible(_ s: String) -> String {
        for tag in ["<tool>", "<|tool_call>"] {
            if let r = s.range(of: tag) { return String(s[..<r.lowerBound]) + "🔧 using a tool…" }
        }
        return s
    }
}
