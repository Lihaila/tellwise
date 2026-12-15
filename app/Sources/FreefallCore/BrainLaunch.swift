import Foundation

/// Pure logic for starting the local brain from the app: which provider spec,
/// which keys, which command, and what to tell the user when it fails.
/// The process itself lives in FreefallClient/BrainProcess.swift.
public enum BrainLaunch {
    /// An official regional or plan endpoint preset for a provider.
    public struct EndpointPreset: Equatable, Sendable {
        public let label: String
        public let url: String
        public init(label: String, url: String) {
            self.label = label
            self.url = url
        }
    }

    /// A provider the app offers, with the brain's vendor prefix and key name.
    public struct Provider: Equatable, Sendable {
        public let name: String  // shown in the UI and stored in UserDefaults
        public let vendor: String  // brain spec prefix
        public let keyAccount: String?  // Keychain account = env var name
        public let defaultModel: String
        public let defaultBaseURL: String
        public let endpointPresets: [EndpointPreset]
        public let suggestedModels: [String]
        public let keyHint: String  // where to get a key, plain words
        /// Replays a fixed script without looking at the screen: dry run only.
        public var scripted: Bool { vendor == "fake" }
        /// Environment variable the Python brain reads for a custom base URL.
        public var baseURLEnv: String {
            "FREEFALL_\(vendor.uppercased().replacingOccurrences(of: "-", with: "_"))_BASE_URL"
        }
    }

    /// The mode a session really gets. The Demo model is always a dry run (its
    /// script would click and type blindly), and Drive needs consent.
    public static func effectiveMode(requested: InputMode, provider name: String, driveConsent: Bool) -> InputMode {
        if provider(named: name).scripted { return .dryRun }
        if requested == .drive && !driveConsent { return .background }
        return requested
    }

    public static let providers: [Provider] = [
        Provider(name: "OpenRouter", vendor: "openrouter", keyAccount: "OPENROUTER_API_KEY",
                 defaultModel: "google/gemini-3.1-flash-lite",
                 defaultBaseURL: "https://openrouter.ai/api/v1",
                 endpointPresets: [],
                 suggestedModels: ["google/gemini-3.1-flash-lite", "anthropic/claude-sonnet-5-5", "qwen/qwen3-vl-plus", "openai/gpt-6-luna"],
                 keyHint: "One key for many models: openrouter.ai/keys"),
        Provider(name: "OpenAI", vendor: "openai", keyAccount: "OPENAI_API_KEY",
                 defaultModel: "gpt-6-luna",
                 defaultBaseURL: "https://api.openai.com/v1",
                 endpointPresets: [],
                 suggestedModels: ["gpt-6-luna", "gpt-6.1-terra", "gpt-6.2-sol", "gpt-4o"],
                 keyHint: "platform.openai.com/api-keys"),
        Provider(name: "Anthropic", vendor: "anthropic", keyAccount: "ANTHROPIC_API_KEY",
                 defaultModel: "claude-haiku-5-5",
                 defaultBaseURL: "https://api.anthropic.com/v1",
                 endpointPresets: [],
                 suggestedModels: ["claude-haiku-5-5", "claude-sonnet-5-5", "claude-opus-5-5"],
                 keyHint: "console.anthropic.com/settings/keys"),
        Provider(name: "Gemini", vendor: "gemini", keyAccount: "GEMINI_API_KEY",
                 defaultModel: "gemini-3.1-flash-lite",
                 defaultBaseURL: "https://generativelanguage.googleapis.com/v1beta",
                 endpointPresets: [],
                 suggestedModels: ["gemini-3.1-flash-lite", "gemini-4-hydrogen", "gemini-2.5-flash"],
                 keyHint: "aistudio.google.com/apikey"),
        // Chinese vision models (with both mainland China and international endpoints).
        Provider(name: "Qwen", vendor: "qwen", keyAccount: "DASHSCOPE_API_KEY",
                 defaultModel: "qwen-vl-max",
                 defaultBaseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
                 endpointPresets: [
                    EndpointPreset(label: "China (Beijing)", url: "https://dashscope.aliyuncs.com/compatible-mode/v1"),
                    EndpointPreset(label: "International (Singapore)", url: "https://dashscope-intl.aliyuncs.com/compatible-mode/v1"),
                    EndpointPreset(label: "International (US)", url: "https://dashscope-us.aliyuncs.com/compatible-mode/v1"),
                    EndpointPreset(label: "Coding Plan (China)", url: "https://coding.dashscope.aliyuncs.com/v1"),
                    EndpointPreset(label: "Coding Plan (Intl)", url: "https://coding-intl.dashscope.aliyuncs.com/v1"),
                 ],
                 suggestedModels: ["qwen-vl-max", "qwen3-vl-plus", "qwen3.5-plus", "qwen-vl-plus", "qwen2.5-vl-72b-instruct", "qwen3-vl-flash"],
                 keyHint: "Alibaba Cloud Model Studio (阿里云百炼): bailian.console.aliyun.com"),
        Provider(name: "Kimi", vendor: "kimi", keyAccount: "MOONSHOT_API_KEY",
                 defaultModel: "kimi-k2.6",
                 defaultBaseURL: "https://api.moonshot.cn/v1",
                 endpointPresets: [
                    EndpointPreset(label: "China (moonshot.cn)", url: "https://api.moonshot.cn/v1"),
                    EndpointPreset(label: "International (moonshot.ai)", url: "https://api.moonshot.ai/v1"),
                 ],
                 suggestedModels: ["kimi-k2.6", "kimi-k2.5", "moonshot-v1-8k-vision-preview"],
                 keyHint: "Moonshot AI (月之暗面): platform.moonshot.cn"),
        Provider(name: "GLM", vendor: "glm", keyAccount: "ZHIPUAI_API_KEY",
                 defaultModel: "glm-4.6v",
                 defaultBaseURL: "https://open.bigmodel.cn/api/paas/v4",
                 endpointPresets: [
                    EndpointPreset(label: "China (bigmodel.cn)", url: "https://open.bigmodel.cn/api/paas/v4"),
                    EndpointPreset(label: "International (z.ai)", url: "https://api.z.ai/api/paas/v4"),
                    EndpointPreset(label: "Coding Plan (China)", url: "https://open.bigmodel.cn/api/coding/paas/v4"),
                    EndpointPreset(label: "Coding Plan (Intl)", url: "https://api.z.ai/api/coding/paas/v4"),
                 ],
                 suggestedModels: ["glm-4.6v", "glm-4.5v", "glm-4v-plus", "glm-4.6v-flash"],
                 keyHint: "Zhipu AI (智谱): open.bigmodel.cn"),
        Provider(name: "Doubao", vendor: "doubao", keyAccount: "ARK_API_KEY",
                 defaultModel: "doubao-seed-2-0-lite-260215",
                 defaultBaseURL: "https://ark.cn-beijing.volces.com/api/v3",
                 endpointPresets: [
                    EndpointPreset(label: "China (Beijing)", url: "https://ark.cn-beijing.volces.com/api/v3"),
                    EndpointPreset(label: "BytePlus (Singapore)", url: "https://ark.ap-southeast.bytepluses.com/api/v3"),
                    EndpointPreset(label: "Coding Plan (China)", url: "https://ark.cn-beijing.volces.com/api/coding/v3"),
                 ],
                 suggestedModels: ["doubao-seed-2-0-lite-260215", "doubao-seed-2-0-pro-260215", "doubao-seed-1-6-vision-250815", "doubao-seed-1-6-250615", "doubao-1-5-vision-pro-32k-250115"],
                 keyHint: "Volcengine Ark (火山方舟): console.volcengine.com/ark — activate the model or paste your Endpoint ID (ep-...)"),
        Provider(name: "DeepSeek", vendor: "deepseek", keyAccount: "DEEPSEEK_API_KEY",
                 defaultModel: "deepseek-flash",
                 defaultBaseURL: "https://api.deepseek.com/v1",
                 endpointPresets: [],
                 suggestedModels: ["deepseek-flash"],
                 keyHint: "DeepSeek (深度求索): platform.deepseek.com. Use a model that accepts images"),
        Provider(name: "Custom", vendor: "openai-compatible", keyAccount: "OPENAI_COMPATIBLE_API_KEY",
                 defaultModel: "gpt-4o",
                 defaultBaseURL: "http://localhost:8000/v1",
                 endpointPresets: [],
                 suggestedModels: [],
                 keyHint: "Any OpenAI-compatible vision API (relay, SiliconFlow, OneAPI, LM Studio, vLLM)"),
        Provider(name: "Local", vendor: "ollama", keyAccount: nil,
                 defaultModel: "qwen2.5vl:7b",
                 defaultBaseURL: "http://localhost:11434/v1",
                 endpointPresets: [],
                 suggestedModels: ["qwen2.5vl:7b", "qwen3-vl:8b", "llama3.2-vision"],
                 keyHint: "Runs on this Mac with Ollama, no key needed"),
        Provider(name: "Demo", vendor: "fake", keyAccount: nil,
                 defaultModel: "demo",
                 defaultBaseURL: "",
                 endpointPresets: [],
                 suggestedModels: ["demo"],
                 keyHint: "A scripted model for a first look: no key, no network"),
    ]

    /// Every Keychain account the brain may read (passed to it as env vars).
    public static var keyAccounts: [String] { providers.compactMap(\.keyAccount) }

    public static func provider(named name: String) -> Provider {
        providers.first { $0.name.lowercased() == name.lowercased() } ?? providers[0]
    }

    /// "OpenRouter" + "google/gemini-3.1-flash-lite" -> "openrouter:google/gemini-3.1-flash-lite".
    public static func spec(provider name: String, model: String) -> String {
        let p = provider(named: name)
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(p.vendor):\(m.isEmpty ? p.defaultModel : m)"
    }

    /// Host and port when the brain URL points at this Mac (the only case the app starts a brain).
    public static func localEndpoint(_ urlString: String) -> (host: String, port: Int)? {
        guard let u = URL(string: urlString), let host = u.host?.lowercased(),
              ["127.0.0.1", "localhost", "::1"].contains(host) else { return nil }
        return (host == "localhost" ? "127.0.0.1" : host, u.port ?? 8765)
    }

    /// Where `make app` / `scripts/install.sh` recorded the brain.
    public struct Install: Codable, Equatable, Sendable {
        public var python: String?
        public var root: String?
        public init(python: String? = nil, root: String? = nil) {
            self.python = python
            self.root = root
        }
    }

    public struct Command: Equatable, Sendable {
        public var executable: String
        public var arguments: [String]
    }

    public enum LaunchError: Error, Equatable {
        case notInstalled
    }

    /// The repo root when the app runs from `<root>/app/build/Freefall.app`.
    public static func rootNextTo(bundlePath: String) -> String {
        URL(fileURLWithPath: bundlePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().path
    }

    /// Python embedded in a standalone build (app/scripts/bundle-standalone.sh).
    public static func embeddedPython(bundlePath: String) -> String {
        bundlePath + "/Contents/Resources/brain/bin/python3"
    }

    /// Pick the command: the Python embedded in the app, then the recorded venv
    /// Python, then the venv next to the app, then `uv run` in the repo.
    /// `exists` is injected for tests.
    public static func command(install: Install?, bundlePath: String, uvCandidates: [String],
                               host: String, port: Int, providerSpec: String,
                               exists: (String) -> Bool) throws -> Command {
        let serve = ["-m", "freefall.cli", "serve", "--host", host, "--port", String(port), "--provider", providerSpec]
        let embedded = embeddedPython(bundlePath: bundlePath)
        if exists(embedded) {
            return Command(executable: embedded, arguments: ["-I"] + serve)
        }
        let nearRoot = rootNextTo(bundlePath: bundlePath)
        let roots = [install?.root, nearRoot].compactMap { $0 }.filter { exists($0 + "/pyproject.toml") }
        let pythons = [install?.python] + roots.map { $0 + "/.venv/bin/python" }
        if let py = pythons.compactMap({ $0 }).first(where: exists) {
            return Command(executable: py, arguments: serve)
        }
        if let root = roots.first, let uv = uvCandidates.first(where: exists) {
            return Command(executable: uv, arguments: ["run", "--quiet", "--project", root, "python"] + serve)
        }
        throw LaunchError.notInstalled
    }

    public static let notInstalledMessage =
        "Tellwise could not find its brain. In the Tellwise folder, run: make app"

    /// Turn the tail of the brain's log into one plain sentence.
    public static func explain(logTail: String, port: Int) -> String {
        let t = logTail
        if t.contains("No module named") || t.contains("ModuleNotFoundError") {
            return "The brain's Python setup is incomplete. In the Tellwise folder, run: make app"
        }
        if t.contains("already in use") || t.contains("Address already in use") || t.contains("Errno 48") {
            return "Port \(port) is taken by another program. Quit it, or change the brain URL in Settings."
        }
        if t.contains("must be private") {
            return "The folder ~/.freefall is shared with other users. Run: chmod 700 ~/.freefall"
        }
        if t.contains("requires a different Python") || t.contains("SyntaxError") {
            return "The brain needs Python 3.11 or newer. Run: make app"
        }
        let last = t.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty }
        if let last, !last.isEmpty {
            return "The brain stopped: \(last.prefix(160))"
        }
        return "The brain did not start. See ~/Library/Logs/Tellwise/brain.log"
    }
}
