import Foundation
import FreefallCore

/// Direct diagnostics and smart region/model auto-detection for Settings > Models.
/// Tests that the saved API key + model + base URL work, and when a valid key
/// fails due to a regional endpoint mismatch (China vs Singapore/US vs Coding Plan)
/// or an unactivated default model, automatically finds a working endpoint/model.
enum ProviderDiagnostics {
    struct TestResult: Equatable {
        let ok: Bool
        let message: String
        let detail: String?
        let fixedModel: String?
        let fixedBaseURL: String?
        let fetchedModels: [String]

        init(
            ok: Bool,
            message: String,
            detail: String? = nil,
            fixedModel: String? = nil,
            fixedBaseURL: String? = nil,
            fetchedModels: [String] = []
        ) {
            self.ok = ok
            self.message = message
            self.detail = detail
            self.fixedModel = fixedModel
            self.fixedBaseURL = fixedBaseURL
            self.fetchedModels = fetchedModels
        }
    }

    struct FetchResult {
        let models: [String]
        let workingBaseURL: String?
    }

    static func testConnection(
        providerName: String,
        model rawModel: String,
        baseURL rawBaseURL: String,
        apiKey: String?
    ) async -> TestResult {
        let p = BrainLaunch.provider(named: providerName)
        if p.scripted {
            return TestResult(ok: true, message: L("Demo mode is ready (no API key needed)."))
        }
        let model = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveModel = model.isEmpty ? p.defaultModel : model
        let base = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let effectiveBase = base.isEmpty ? p.defaultBaseURL : base
        guard let parsedBase = URL(string: effectiveBase), effectiveBase.hasPrefix("http") else {
            return TestResult(ok: false, message: L("Invalid API base URL."), detail: effectiveBase)
        }
        let localNoKey = p.vendor == "ollama" || p.vendor == "openai-compatible"
        if !localNoKey && (apiKey ?? "").isEmpty {
            return TestResult(ok: false, message: L("\(p.name) needs a key. Paste it in Settings > Models."))
        }

        // 1. Try the exact currently configured (endpoint, model) first.
        let t0 = Date()
        var firstStatus = 0
        var firstRaw = ""
        do {
            let (status, body) = try await sendProbe(vendor: p.vendor, model: effectiveModel, baseURL: effectiveBase, apiKey: apiKey, timeout: 12)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            if (200..<300).contains(status) {
                return TestResult(ok: true, message: L("Connected · \(effectiveModel) is ready (\(ms) ms)"))
            }
            firstStatus = status
            firstRaw = extractErrorMessage(from: body)
        } catch {
            firstRaw = error.localizedDescription
        }

        // 2. Smart auto-fix: probe alternative models on this endpoint AND official
        //    regional/plan endpoints (e.g. China vs International Singapore/US vs Coding Plan)
        //    so a valid key works out of the box without manual trial-and-error.
        if let auto = await autoDetectWorkingConfig(
            provider: p,
            initialModel: effectiveModel,
            initialBaseURL: effectiveBase,
            initialStatus: firstStatus,
            apiKey: apiKey
        ) {
            return auto
        }

        let host = parsedBase.host ?? effectiveBase
        let detailLine = firstStatus > 0 ? "HTTP \(firstStatus) (\(host)): \(firstRaw)" : "\(host): \(firstRaw)"
        if firstStatus > 0 {
            let friendly = friendlyError(status: firstStatus, raw: firstRaw, providerName: p.name, vendor: p.vendor, model: effectiveModel)
            return TestResult(ok: false, message: friendly, detail: detailLine)
        }
        return TestResult(
            ok: false,
            message: L("Could not reach \(effectiveBase): \(firstRaw)"),
            detail: detailLine
        )
    }

    static func fetchModels(
        providerName: String,
        baseURL rawBaseURL: String,
        apiKey: String?
    ) async -> Result<FetchResult, NSError> {
        let p = BrainLaunch.provider(named: providerName)
        if p.scripted { return .success(FetchResult(models: ["demo"], workingBaseURL: nil)) }
        let base = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let effectiveBase = base.isEmpty ? p.defaultBaseURL : base
        guard effectiveBase.hasPrefix("http"), URL(string: effectiveBase) != nil else {
            return .failure(NSError(domain: "Tellwise", code: -1, userInfo: [NSLocalizedDescriptionKey: L("Invalid API base URL.")]))
        }

        let candidates = candidateEndpoints(provider: p, initialBaseURL: effectiveBase, apiKey: apiKey)
        var firstError: NSError?
        for endpoint in candidates {
            let res = await fetchModelsFromEndpoint(provider: p, baseURL: endpoint, apiKey: apiKey)
            switch res {
            case .success(let ids) where !ids.isEmpty:
                let changed = endpoint != effectiveBase ? endpoint : nil
                return .success(FetchResult(models: prioritizeVisionModels(ids), workingBaseURL: changed))
            case .success:
                if firstError == nil {
                    firstError = NSError(domain: "Tellwise", code: 0, userInfo: [NSLocalizedDescriptionKey: L("No models returned by this endpoint.")])
                }
            case .failure(let err):
                if firstError == nil { firstError = err }
            }
        }
        return .failure(firstError ?? NSError(domain: "Tellwise", code: 0, userInfo: [NSLocalizedDescriptionKey: L("No models returned by this endpoint.")]))
    }

    static func friendlyError(status: Int, raw: String, providerName: String, vendor: String, model: String) -> String {
        let lower = raw.lowercased()
        if status == 404 || lower.contains("does not exist") || lower.contains("do not have access") || lower.contains("model_not_found") {
            if vendor == "doubao" {
                return L("Your Ark key works, but model \"\(model)\" is not enabled on this account. Activate it in Volcengine Ark Console, or paste an activated model ID / Endpoint ID (ep-...) above.")
            }
            return L("Model \"\(model)\" was not found or is not enabled for this \(providerName) key. Pick another model or click Fetch Models.")
        }
        if status == 401 || lower.contains("invalid api key") || lower.contains("incorrect api key") || lower.contains("unauthorized") || lower.contains("invalidapikey") {
            return L("Invalid API key for \(providerName) (HTTP 401). Check your key or switch region/endpoint above.")
        }
        if status == 402 || lower.contains("insufficient") || lower.contains("arrearage") || lower.contains("quota") || lower.contains("billing") {
            return L("Account balance or quota exhausted on \(providerName). Check billing in the provider console.")
        }
        if status == 403 || lower.contains("forbidden") || lower.contains("permission") {
            return L("Access denied for \(providerName) (HTTP 403): \(raw)")
        }
        if status == 400 && (lower.contains("image") || lower.contains("vision") || lower.contains("multimodal")) {
            return L("Model \"\(model)\" does not support image input. Choose a vision model (such as VL, Seed, Gemini, Claude, or GPT-4o/6).")
        }
        return "HTTP \(status): \(raw.prefix(180))"
    }

    // MARK: - Smart auto-detection

    private static func candidateEndpoints(provider: BrainLaunch.Provider, initialBaseURL: String, apiKey: String?) -> [String] {
        var urls: [String] = [initialBaseURL]
        let key = apiKey ?? ""
        // Alibaba Cloud Coding Plan keys start with "sk-sp-": prioritize Coding endpoints!
        if provider.vendor == "qwen" && key.hasPrefix("sk-sp-") {
            let coding = provider.endpointPresets.map(\.url).filter { $0.contains("coding") }
            for u in coding where !urls.contains(u) { urls.append(u) }
        }
        for preset in provider.endpointPresets where !urls.contains(preset.url) {
            urls.append(preset.url)
        }
        return urls
    }

    private static func autoDetectWorkingConfig(
        provider: BrainLaunch.Provider,
        initialModel: String,
        initialBaseURL: String,
        initialStatus: Int,
        apiKey: String?
    ) async -> TestResult? {
        let endpoints = candidateEndpoints(provider: provider, initialBaseURL: initialBaseURL, apiKey: apiKey)

        for endpoint in endpoints {
            let isInitialEndpoint = (endpoint == initialBaseURL)

            // Skip re-probing alternate endpoints if this isn't a known preset provider
            // and we already tried the initial endpoint.
            if !isInitialEndpoint && provider.endpointPresets.isEmpty { continue }

            // Fetch accessible models on this endpoint when possible.
            var fetched: [String] = []
            if case .success(let ids) = await fetchModelsFromEndpoint(provider: provider, baseURL: endpoint, apiKey: apiKey, timeout: 7) {
                fetched = prioritizeVisionModels(ids)
            }

            // Build candidate models for this endpoint (avoid re-testing the failed pair).
            var modelsToTry: [String] = []
            if !isInitialEndpoint {
                modelsToTry.append(initialModel)
            }
            for m in fetched.prefix(4) where !modelsToTry.contains(m) {
                modelsToTry.append(m)
            }
            for m in provider.suggestedModels where !modelsToTry.contains(m) {
                modelsToTry.append(m)
            }
            if isInitialEndpoint {
                modelsToTry.removeAll { $0 == initialModel }
            }

            // On the initial endpoint, if auth itself failed (401) and /models also returned empty,
            // move immediately to alternate regional endpoints instead of retrying models here.
            if isInitialEndpoint && initialStatus == 401 && fetched.isEmpty {
                continue
            }

            for candidate in modelsToTry.prefix(5) {
                let start = Date()
                guard let (status, _) = try? await sendProbe(
                    vendor: provider.vendor,
                    model: candidate,
                    baseURL: endpoint,
                    apiKey: apiKey,
                    timeout: 8
                ) else {
                    break  // endpoint unreachable
                }
                if (200..<300).contains(status) {
                    let ms = Int(Date().timeIntervalSince(start) * 1000)
                    let host = URL(string: endpoint)?.host ?? endpoint
                    let changedURL = endpoint != initialBaseURL ? endpoint : nil
                    let changedModel = candidate != initialModel ? candidate : nil
                    let msg: String
                    if changedURL != nil {
                        msg = L("Auto-fixed · Connected to \(candidate) on \(host) (\(ms) ms)")
                    } else {
                        msg = L("Auto-fixed · Switched model to \(candidate) (\(ms) ms)")
                    }
                    return TestResult(
                        ok: true,
                        message: msg,
                        fixedModel: changedModel,
                        fixedBaseURL: changedURL,
                        fetchedModels: fetched
                    )
                }
                if status == 401 || status == 402 {
                    break  // key is unauthorized or out of quota on this endpoint; try next endpoint
                }
            }
        }
        return nil
    }

    // MARK: - HTTP helpers

    private static func fetchModelsFromEndpoint(
        provider p: BrainLaunch.Provider,
        baseURL effectiveBase: String,
        apiKey: String?,
        timeout: TimeInterval = 12
    ) async -> Result<[String], NSError> {
        guard let baseParsed = URL(string: effectiveBase) else {
            return .failure(NSError(domain: "Tellwise", code: -1, userInfo: [NSLocalizedDescriptionKey: L("Invalid API base URL.")]))
        }
        let urlString: String
        var headers: [String: String] = ["accept": "application/json"]
        if p.vendor == "ollama" {
            var comps = URLComponents(url: baseParsed, resolvingAgainstBaseURL: false)
            comps?.path = "/api/tags"
            urlString = comps?.string ?? "\(effectiveBase)/models"
        } else {
            urlString = "\(effectiveBase)/models"
            if let key = apiKey, !key.isEmpty {
                switch p.vendor {
                case "anthropic":
                    headers["x-api-key"] = key
                    headers["anthropic-version"] = "2023-06-01"
                case "gemini":
                    headers["x-goog-api-key"] = key
                default:
                    headers["authorization"] = "Bearer \(key)"
                }
            }
        }
        guard let url = URL(string: urlString) else {
            return .failure(NSError(domain: "Tellwise", code: -1, userInfo: [NSLocalizedDescriptionKey: L("Invalid API base URL.")]))
        }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "GET"
        headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                let raw = extractErrorMessage(from: data)
                let msg = status == 404
                    ? L("This provider does not list models via API. Type or paste your model ID directly.")
                    : friendlyError(status: status, raw: raw, providerName: p.name, vendor: p.vendor, model: "")
                return .failure(NSError(domain: "Tellwise", code: status, userInfo: [NSLocalizedDescriptionKey: msg]))
            }
            return .success(parseModelIDs(from: data, vendor: p.vendor))
        } catch {
            return .failure(error as NSError)
        }
    }

    private static func sendProbe(
        vendor: String,
        model: String,
        baseURL: String,
        apiKey: String?,
        timeout: TimeInterval
    ) async throws -> (Int, Data) {
        switch vendor {
        case "anthropic":
            let body: [String: Any] = [
                "model": model,
                "max_tokens": 8,
                "messages": [["role": "user", "content": "hi"]],
            ]
            var headers = ["content-type": "application/json", "anthropic-version": "2023-06-01"]
            if let apiKey { headers["x-api-key"] = apiKey }
            return try await post(urlString: "\(baseURL)/messages", headers: headers, body: body, timeout: timeout)

        case "gemini":
            let clean = model.hasPrefix("models/") ? String(model.dropFirst(7)) : model
            let body: [String: Any] = [
                "contents": [["role": "user", "parts": [["text": "hi"]]]],
                "generationConfig": ["maxOutputTokens": 8],
            ]
            var headers = ["content-type": "application/json"]
            if let apiKey { headers["x-goog-api-key"] = apiKey }
            return try await post(urlString: "\(baseURL)/models/\(clean):generateContent", headers: headers, body: body, timeout: timeout)

        case "openai":
            let body: [String: Any] = [
                "model": model,
                "input": [["role": "user", "content": "hi"]],
                "max_output_tokens": 16,
                "store": false,
            ]
            var headers = ["content-type": "application/json"]
            if let apiKey { headers["authorization"] = "Bearer \(apiKey)" }
            return try await post(urlString: "\(baseURL)/responses", headers: headers, body: body, timeout: timeout)

        default:
            var headers = ["content-type": "application/json"]
            if let apiKey, !apiKey.isEmpty { headers["authorization"] = "Bearer \(apiKey)" }
            var body: [String: Any] = [
                "model": model,
                "messages": [["role": "user", "content": "hi"]],
                "max_tokens": 16,
            ]
            if vendor == "doubao" || vendor == "glm" || vendor == "kimi" {
                body["thinking"] = ["type": "disabled"]
            }
            let first = try await post(urlString: "\(baseURL)/chat/completions", headers: headers, body: body, timeout: timeout)
            if first.0 == 400, body["thinking"] != nil {
                body.removeValue(forKey: "thinking")
                return try await post(urlString: "\(baseURL)/chat/completions", headers: headers, body: body, timeout: timeout)
            }
            return first
        }
    }

    private static func post(urlString: String, headers: [String: String], body: [String: Any], timeout: TimeInterval) async throws -> (Int, Data) {
        guard let url = URL(string: urlString) else {
            throw NSError(domain: "Tellwise", code: -1, userInfo: [NSLocalizedDescriptionKey: L("Invalid API base URL.")])
        }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    private static func extractErrorMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = json["error"] as? [String: Any] {
                if let msg = err["message"] as? String, !msg.isEmpty { return msg }
                if let type = err["type"] as? String, !type.isEmpty { return type }
            }
            if let msg = json["message"] as? String, !msg.isEmpty { return msg }
            if let err = json["error"] as? String, !err.isEmpty { return err }
        }
        let text = String(decoding: data.prefix(400), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "Unknown error" : text
    }

    private static func parseModelIDs(from data: Data, vendor: String) -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        if vendor == "ollama", let models = json["models"] as? [[String: Any]] {
            return models.compactMap { $0["name"] as? String }
        }
        if vendor == "gemini", let models = json["models"] as? [[String: Any]] {
            return models.compactMap { m -> String? in
                guard let name = m["name"] as? String else { return nil }
                return name.hasPrefix("models/") ? String(name.dropFirst(7)) : name
            }
        }
        if let arr = json["data"] as? [[String: Any]] {
            return arr.compactMap { $0["id"] as? String }
        }
        if let arr = json["models"] as? [[String: Any]] {
            return arr.compactMap { ($0["id"] as? String) ?? ($0["name"] as? String) }
        }
        return []
    }

    private static func prioritizeVisionModels(_ ids: [String]) -> [String] {
        let visionHints = ["vl", "vision", "seed", "qwen3.5", "qwen3.6", "qwen3.7", "qwen3.8", "gemini", "claude", "gpt-6", "gpt-5", "gpt-4o", "kimi", "glm-4.6v", "glm-4.5v", "glm-4v", "deepseek-flash", "llava", "ep-"]
        let unique = Array(NSOrderedSet(array: ids).compactMap { $0 as? String })
        let preferred = unique.filter { id in
            let l = id.lowercased()
            return visionHints.contains(where: { l.contains($0) })
        }
        let others = unique.filter { !preferred.contains($0) }
        return preferred + others
    }
}
