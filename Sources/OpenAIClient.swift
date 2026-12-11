import Foundation
import UIKit

enum OpenAIClientError: LocalizedError {
    case invalidURL
    case missingAPIKey
    case missingModel
    case httpError(Int, String)
    case emptyImageResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "云端 API 地址格式无效，请检查 Base URL"
        case .missingAPIKey: return "请先在「设置」中填写云端 API Key"
        case .missingModel: return "请先在「设置」中填写云端模型名称"
        case .httpError(let code, let body):
            let clipped = String(body.prefix(240))
            return "API 错误 (HTTP \(code)): \(clipped)"
        case .emptyImageResponse: return "生图接口未返回有效图片数据"
        }
    }
}

struct CloudChatMessage: Sendable {
    let role: String
    let text: String
    let imageBase64JPEG: String?
}

struct RemoteVoiceOption: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let detail: String

    init(id: String, label: String? = nil, detail: String = "") {
        self.id = id
        self.label = (label?.isEmpty == false) ? label! : id
        self.detail = detail
    }
}

struct OpenAIClient: Sendable {
    static func endpointURL(baseURL: String, path: String) throws -> URL {
        var cleaned = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix("/") { cleaned.removeLast() }
        if cleaned.isEmpty { throw OpenAIClientError.invalidURL }
        if !cleaned.hasPrefix("http://") && !cleaned.hasPrefix("https://") {
            cleaned = "https://" + cleaned
        }
        let suffix = path.hasPrefix("/") ? path : "/" + path
        // If user entered https://api.openai.com without /v1, append /v1 automatically unless path already matches
        let full: String
        if cleaned.hasSuffix("/v1") || cleaned.contains("/v1/") || cleaned.hasSuffix("/openai") {
            full = cleaned + suffix
        } else {
            full = cleaned + "/v1" + suffix
        }
        guard let url = URL(string: full) else { throw OpenAIClientError.invalidURL }
        return url
    }

    private static func isFishAudioHost(_ baseURL: String) -> Bool {
        baseURL.lowercased().contains("fish.audio")
    }

    private static func fishAudioOrigin(baseURL: String) -> String {
        var cleaned = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix("/") { cleaned.removeLast() }
        if !cleaned.hasPrefix("http://") && !cleaned.hasPrefix("https://") {
            cleaned = "https://" + cleaned
        }
        if let url = URL(string: cleaned), let scheme = url.scheme, let host = url.host {
            if let port = url.port {
                return "\(scheme)://\(host):\(port)"
            }
            return "\(scheme)://\(host)"
        }
        return "https://api.fish.audio"
    }

    private static func isGeminiNativeHost(_ baseURL: String) -> Bool {
        let lower = baseURL.lowercased()
        return lower.contains("generativelanguage.googleapis.com") && !lower.contains("/openai")
    }

    private static func geminiRootURL(baseURL: String) -> String {
        var cleaned = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix("/") { cleaned.removeLast() }
        if !cleaned.hasPrefix("http://") && !cleaned.hasPrefix("https://") {
            cleaned = "https://" + cleaned
        }
        if let range = cleaned.range(of: "/v1beta", options: .caseInsensitive) {
            return String(cleaned[..<range.upperBound])
        }
        if let range = cleaned.range(of: "/v1", options: .caseInsensitive) {
            return String(cleaned[..<range.lowerBound]) + "/v1beta"
        }
        return cleaned + "/v1beta"
    }

    static func fetchModels(baseURL: String, apiKey: String) async throws -> [String] {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw OpenAIClientError.missingAPIKey }

        // Fish Audio uses engine names in `model` header (s3-pro-free / s3-pro / s2-pro ...) and `/model` for voices.
        // Validate the API key against GET /model?page_size=1 and return supported engine models.
        if isFishAudioHost(baseURL) {
            let origin = fishAudioOrigin(baseURL: baseURL)
            guard let url = URL(string: "\(origin)/model?page_size=1") else {
                throw OpenAIClientError.invalidURL
            }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = 15
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw OpenAIClientError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
            }
            return ["s3-pro-free", "s3-pro", "s2-pro", "s2.1-pro", "drama-3", "s1"]
        }

        if isGeminiNativeHost(baseURL) {
            let root = geminiRootURL(baseURL: baseURL)
            guard let url = URL(string: "\(root)/models?pageSize=200") else {
                throw OpenAIClientError.invalidURL
            }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = 20
            req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw OpenAIClientError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
            }
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let models = obj["models"] as? [[String: Any]] else {
                return []
            }
            return models.compactMap { item -> String? in
                guard let raw = item["name"] as? String else { return nil }
                return raw.hasPrefix("models/") ? String(raw.dropFirst(7)) : raw
            }.sorted()
        }

        let url = try endpointURL(baseURL: baseURL, path: "/models")
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 20
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw OpenAIClientError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["data"] as? [[String: Any]] else {
            return []
        }
        return list.compactMap { $0["id"] as? String }.sorted()
    }

    /// Dynamically fetches available voices from the provider endpoint.
    /// Supports Google Gemini (`/v1beta/voices`), SiliconFlow / ElevenLabs / OpenAI-compat proxies (`/audio/voices`, `/voices`, `/audio/voice/list`),
    /// and Xiaomi MiMo platform voice roster when the server has no `/voices` endpoint.
    static func fetchVoices(
        baseURL: String,
        apiKey: String,
        model: String
    ) async throws -> (voices: [RemoteVoiceOption], note: String) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw OpenAIClientError.missingAPIKey }

        let lowerURL = baseURL.lowercased()
        let lowerModel = model.lowercased()

        // 0. Fish Audio: GET /model (both user's own voices + popular Chinese voices)
        if isFishAudioHost(baseURL) {
            let origin = fishAudioOrigin(baseURL: baseURL)
            var collected: [RemoteVoiceOption] = []
            var seen = Set<String>()

            // Fetch user's own cloned/created voices first
            if let selfURL = URL(string: "\(origin)/model?self=true&page_size=50") {
                var req = URLRequest(url: selfURL)
                req.httpMethod = "GET"
                req.timeoutInterval = 15
                req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                if let (data, response) = try? await URLSession.shared.data(for: req),
                   let http = response as? HTTPURLResponse,
                   (200...299).contains(http.statusCode) {
                    for v in parseFishAudioVoicesJSON(data, prefixTag: "我的音色") where seen.insert(v.id).inserted {
                        collected.append(v)
                    }
                }
            }

            // Fetch popular public Chinese voices
            if let pubURL = URL(string: "\(origin)/model?language=zh&page_size=50&sort_by=task_count") {
                var req = URLRequest(url: pubURL)
                req.httpMethod = "GET"
                req.timeoutInterval = 18
                req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                let (data, response) = try await URLSession.shared.data(for: req)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    if collected.isEmpty {
                        throw OpenAIClientError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
                    }
                } else {
                    for v in parseFishAudioVoicesJSON(data, prefixTag: nil) where seen.insert(v.id).inserted {
                        collected.append(v)
                    }
                }
            }

            if !collected.isEmpty {
                return (collected, "已从 Fish Audio 读取 \(collected.count) 个音色（点选自动填入 reference_id）")
            }
            return ([], "未读取到 Fish Audio 音色，请手动填入 32 位 reference_id（或留空使用默认音色）")
        }

        // 1. Google Gemini Voices API: GET /v1beta/voices
        if lowerURL.contains("generativelanguage.googleapis.com") || lowerModel.contains("gemini") {
            let root = geminiRootURL(baseURL: baseURL.contains("googleapis") ? baseURL : "https://generativelanguage.googleapis.com")
            if let url = URL(string: "\(root)/voices?page_size=200") {
                var req = URLRequest(url: url)
                req.httpMethod = "GET"
                req.timeoutInterval = 20
                req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
                if let (data, response) = try? await URLSession.shared.data(for: req),
                   let http = response as? HTTPURLResponse,
                   (200...299).contains(http.statusCode) {
                    let parsed = parseVoicesJSON(data)
                    if !parsed.isEmpty {
                        return (parsed, "已从 Google Gemini /v1beta/voices 读取 \(parsed.count) 个音色")
                    }
                }
            }
            // Prebuilt Gemini voice fallback if endpoint quota/version restricts listing
            let prebuilt: [RemoteVoiceOption] = [
                RemoteVoiceOption(id: "Kore", label: "Kore", detail: "Firm · 清晰自然"),
                RemoteVoiceOption(id: "Puck", label: "Puck", detail: "Upbeat · 轻快活泼"),
                RemoteVoiceOption(id: "Zephyr", label: "Zephyr", detail: "Bright · 明亮清脆"),
                RemoteVoiceOption(id: "Aoede", label: "Aoede", detail: "Breezy · 舒缓柔和"),
                RemoteVoiceOption(id: "Leda", label: "Leda", detail: "Youthful · 年轻女声"),
                RemoteVoiceOption(id: "Charon", label: "Charon", detail: "Informative · 沉稳男声"),
                RemoteVoiceOption(id: "Fenrir", label: "Fenrir", detail: "Excitable · 充满活力"),
                RemoteVoiceOption(id: "Orus", label: "Orus", detail: "Firm · 稳重男声"),
            ]
            return (prebuilt, "已载入 Gemini 常用预置音色（也可手动输入自定义 voice_ ID）")
        }

        // 2. Probe common voice list endpoints on OpenAI-compatible servers
        let candidatePaths = ["/audio/voices", "/voices", "/audio/voice/list"]
        for path in candidatePaths {
            guard let url = try? endpointURL(baseURL: baseURL, path: path) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = 12
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            if let (data, response) = try? await URLSession.shared.data(for: req),
               let http = response as? HTTPURLResponse,
               (200...299).contains(http.statusCode) {
                let parsed = parseVoicesJSON(data)
                if !parsed.isEmpty {
                    return (parsed, "已从 \(path) 读取 \(parsed.count) 个音色")
                }
            }
        }

        // 3. Xiaomi MiMo does not expose /voices REST endpoint; provide official documented voices
        if lowerURL.contains("xiaomimimo") || lowerModel.contains("mimo") {
            let mimoVoices: [RemoteVoiceOption] = [
                RemoteVoiceOption(id: "mimo_default", label: "mimo_default", detail: "小米默认音色"),
                RemoteVoiceOption(id: "茉莉", label: "茉莉", detail: "温柔知性女声"),
                RemoteVoiceOption(id: "冰糖", label: "冰糖", detail: "清澈甜美年轻女声"),
                RemoteVoiceOption(id: "苏打", label: "苏打", detail: "阳光活力年轻男声"),
                RemoteVoiceOption(id: "白桦", label: "白桦", detail: "沉稳磁性成熟男声"),
                RemoteVoiceOption(id: "Mia", label: "Mia", detail: "Bright English Female"),
                RemoteVoiceOption(id: "Chloe", label: "Chloe", detail: "Warm English Female"),
                RemoteVoiceOption(id: "Milo", label: "Milo", detail: "Friendly English Male"),
                RemoteVoiceOption(id: "Dean", label: "Dean", detail: "Deep English Male"),
            ]
            if lowerModel.contains("voicedesign") {
                return (mimoVoices, "提示：voicedesign 模型可留空音色，直接在「语气风格指令」描述声音特征")
            }
            return (mimoVoices, "小米接口未暴露 /voices 端点，已自动载入 MiMo 平台官方音色")
        }

        return ([], "该服务端未提供标准音色列表接口，请直接手动输入音色名（输入后会自动记住）")
    }

    private static func parseFishAudioVoicesJSON(_ data: Data, prefixTag: String?) -> [RemoteVoiceOption] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else {
            return []
        }
        var out: [RemoteVoiceOption] = []
        for item in items {
            let id = (item["_id"] as? String) ?? (item["id"] as? String) ?? ""
            guard !id.isEmpty else { continue }
            let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? id
            let author = (item["author"] as? [String: Any])?["nickname"] as? String ?? ""
            let langs = (item["languages"] as? [String])?.joined(separator: "/") ?? ""
            var metaParts: [String] = []
            if let prefixTag { metaParts.append(prefixTag) }
            if !author.isEmpty { metaParts.append(author) }
            if !langs.isEmpty { metaParts.append(langs) }
            out.append(RemoteVoiceOption(id: id, label: title, detail: metaParts.joined(separator: " · ")))
        }
        return out
    }

    private static func parseVoicesJSON(_ data: Data) -> [RemoteVoiceOption] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let items: [Any]
        if let arr = root as? [Any] {
            items = arr
        } else if let dict = root as? [String: Any] {
            if let v = dict["voices"] as? [Any] {
                items = v
            } else if let v = dict["data"] as? [Any] {
                items = v
            } else if let v = dict["result"] as? [Any] {
                items = v
            } else if let v = dict["results"] as? [Any] {
                items = v
            } else {
                return []
            }
        } else {
            return []
        }

        var seen = Set<String>()
        var out: [RemoteVoiceOption] = []
        for item in items {
            if let str = item as? String, !str.isEmpty, seen.insert(str).inserted {
                out.append(RemoteVoiceOption(id: str))
            } else if let obj = item as? [String: Any] {
                let id = (obj["id"] as? String)
                    ?? (obj["voice_id"] as? String)
                    ?? (obj["uri"] as? String)
                    ?? (obj["voice"] as? String)
                    ?? (obj["name"] as? String)
                    ?? ""
                guard !id.isEmpty, seen.insert(id).inserted else { continue }
                let display = (obj["display_name"] as? String)
                    ?? (obj["customName"] as? String)
                    ?? (obj["name"] as? String)
                    ?? id
                let lang = (obj["language_code"] as? String)
                    ?? (obj["language"] as? String)
                    ?? ""
                let desc = (obj["description"] as? String) ?? lang
                out.append(RemoteVoiceOption(id: id, label: display, detail: desc))
            }
        }
        return out
    }

    static func streamChat(
        baseURL: String,
        apiKey: String,
        model: String,
        messages: [CloudChatMessage],
        temperature: Double,
        topP: Double,
        maxTokens: Int,
        onDelta: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelName = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw OpenAIClientError.missingAPIKey }
        guard !modelName.isEmpty else { throw OpenAIClientError.missingModel }

        let url = try endpointURL(baseURL: baseURL, path: "/chat/completions")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let encodedMessages: [[String: Any]] = messages.map { msg in
            if let b64 = msg.imageBase64JPEG, !b64.isEmpty {
                var parts: [[String: Any]] = []
                if !msg.text.isEmpty {
                    parts.append(["type": "text", "text": msg.text])
                }
                parts.append([
                    "type": "image_url",
                    "image_url": ["url": "data:image/jpeg;base64,\(b64)"],
                ])
                return ["role": msg.role, "content": parts]
            } else {
                return ["role": msg.role, "content": msg.text]
            }
        }

        let payload: [String: Any] = [
            "model": modelName,
            "messages": encodedMessages,
            "stream": true,
            "temperature": temperature,
            "top_p": topP,
            "max_tokens": maxTokens,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            var errData = Data()
            for try await b in bytes {
                errData.append(b)
                if errData.count > 4096 { break }
            }
            throw OpenAIClientError.httpError(http.statusCode, String(data: errData, encoding: .utf8) ?? "")
        }

        var fullText = ""
        var inReasoning = false

        for try await line in bytes.lines {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("data:") else { continue }
            let jsonPart = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if jsonPart == "[DONE]" { break }
            guard let data = jsonPart.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = obj["choices"] as? [[String: Any]],
                  let delta = choices.first?["delta"] as? [String: Any] else {
                continue
            }

            if let reasoning = delta["reasoning_content"] as? String, !reasoning.isEmpty {
                var chunk = ""
                if !inReasoning {
                    inReasoning = true
                    chunk.append("<think>")
                }
                chunk.append(reasoning)
                fullText.append(chunk)
                onDelta(chunk)
            }

            if let content = delta["content"] as? String, !content.isEmpty {
                var chunk = ""
                if inReasoning {
                    inReasoning = false
                    chunk.append("</think>\n")
                }
                chunk.append(content)
                fullText.append(chunk)
                onDelta(chunk)
            }
        }

        if inReasoning {
            fullText.append("</think>")
            onDelta("</think>")
        }

        return fullText
    }

    static func generateImage(
        baseURL: String,
        apiKey: String,
        model: String,
        prompt: String,
        size: String
    ) async throws -> (imageData: Data, revisedPrompt: String?) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelName = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw OpenAIClientError.missingAPIKey }
        guard !modelName.isEmpty else { throw OpenAIClientError.missingModel }

        let url = try endpointURL(baseURL: baseURL, path: "/images/generations")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: Any] = [
            "model": modelName,
            "prompt": prompt,
            "n": 1,
            "size": size,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw OpenAIClientError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }

        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = obj["data"] as? [[String: Any]],
              let first = items.first else {
            throw OpenAIClientError.emptyImageResponse
        }

        let revised = first["revised_prompt"] as? String

        if let b64 = first["b64_json"] as? String, let decoded = Data(base64Encoded: b64) {
            return (decoded, revised)
        }
        if let urlStr = first["url"] as? String, let imgURL = URL(string: urlStr) {
            let (imgData, _) = try await URLSession.shared.data(from: imgURL)
            if !imgData.isEmpty {
                return (imgData, revised)
            }
        }
        throw OpenAIClientError.emptyImageResponse
    }

    static func synthesizeSpeech(
        baseURL: String,
        apiKey: String,
        model: String,
        voice: String,
        input: String,
        speed: Double,
        protocolMode: OnlineTTSProtocol = .auto,
        styleInstruction: String = ""
    ) async throws -> Data {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw OpenAIClientError.missingAPIKey }

        let lowerURL = baseURL.lowercased()
        let lowerModel = model.lowercased()

        let resolvedProtocol: OnlineTTSProtocol
        switch protocolMode {
        case .fishAudio:
            resolvedProtocol = .fishAudio
        case .geminiTTS:
            resolvedProtocol = .geminiTTS
        case .chatAudio:
            resolvedProtocol = .chatAudio
        case .standardSpeech:
            resolvedProtocol = .standardSpeech
        case .auto:
            if isFishAudioHost(baseURL) || lowerModel.hasPrefix("s3-pro") || lowerModel.hasPrefix("s2-pro") || lowerModel == "drama-3" {
                resolvedProtocol = .fishAudio
            } else if lowerURL.contains("generativelanguage.googleapis.com") || lowerModel.contains("gemini") {
                resolvedProtocol = .geminiTTS
            } else if lowerURL.contains("xiaomimimo")
                        || lowerModel.contains("mimo")
                        || lowerModel.contains("audio-preview") {
                resolvedProtocol = .chatAudio
            } else {
                resolvedProtocol = .standardSpeech
            }
        }

        switch resolvedProtocol {
        case .fishAudio:
            return try await synthesizeViaFishAudio(
                baseURL: baseURL,
                apiKey: key,
                model: model,
                voice: voice,
                input: input,
                speed: speed
            )
        case .geminiTTS:
            return try await synthesizeViaGeminiTTS(
                baseURL: baseURL,
                apiKey: key,
                model: model,
                voice: voice,
                input: input,
                styleInstruction: styleInstruction
            )
        case .chatAudio:
            return try await synthesizeViaChatAudio(
                baseURL: baseURL,
                apiKey: key,
                model: model,
                voice: voice,
                input: input,
                styleInstruction: styleInstruction
            )
        case .standardSpeech, .auto:
            do {
                return try await synthesizeViaAudioSpeech(
                    baseURL: baseURL,
                    apiKey: key,
                    model: model,
                    voice: voice,
                    input: input,
                    speed: speed
                )
            } catch OpenAIClientError.httpError(404, _) where protocolMode == .auto {
                return try await synthesizeViaChatAudio(
                    baseURL: baseURL,
                    apiKey: key,
                    model: model,
                    voice: voice,
                    input: input,
                    styleInstruction: styleInstruction
                )
            }
        }
    }

    private static func synthesizeViaAudioSpeech(
        baseURL: String,
        apiKey: String,
        model: String,
        voice: String,
        input: String,
        speed: Double
    ) async throws -> Data {
        let url = try endpointURL(baseURL: baseURL, path: "/audio/speech")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 25
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: Any] = [
            "model": model.isEmpty ? "gpt-4o-mini-tts" : model,
            "voice": voice.isEmpty ? "nova" : voice,
            "input": input,
            "response_format": "mp3",
            "speed": min(max(speed, 0.5), 2.0),
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw OpenAIClientError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        guard !data.isEmpty else {
            throw OpenAIClientError.httpError(500, "TTS returned empty audio")
        }
        return data
    }

    /// Xiaomi MiMo TTS & OpenAI Chat-Audio protocol: POST /v1/chat/completions with `audio: { voice, format }`.
    private static func synthesizeViaChatAudio(
        baseURL: String,
        apiKey: String,
        model: String,
        voice: String,
        input: String,
        styleInstruction: String
    ) async throws -> Data {
        let url = try endpointURL(baseURL: baseURL, path: "/chat/completions")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 35
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var messages: [[String: Any]] = []
        let style = styleInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !style.isEmpty {
            messages.append(["role": "user", "content": style])
        }
        messages.append(["role": "assistant", "content": input])

        let trimmedVoice = voice.trimmingCharacters(in: .whitespacesAndNewlines)
        let isVoiceDesign = model.lowercased().contains("voicedesign")
        var audioConfig: [String: Any] = ["format": "wav"]
        if !trimmedVoice.isEmpty {
            audioConfig["voice"] = trimmedVoice
        } else if !isVoiceDesign {
            audioConfig["voice"] = "mimo_default"
        }

        let payload: [String: Any] = [
            "model": model.isEmpty ? "mimo-v2.5-tts" : model,
            "messages": messages,
            "audio": audioConfig,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw OpenAIClientError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }

        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let audio = message["audio"] as? [String: Any],
              let b64 = audio["data"] as? String,
              let decoded = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
              !decoded.isEmpty else {
            let preview = String(data: data.prefix(220), encoding: .utf8) ?? "non-UTF8"
            throw OpenAIClientError.httpError(500, "未在响应中找到 audio.data Base64 音频: \(preview)")
        }
        return decoded
    }

    /// Google Gemini TTS via Interactions REST API: POST /v1beta/interactions
    private static func synthesizeViaGeminiTTS(
        baseURL: String,
        apiKey: String,
        model: String,
        voice: String,
        input: String,
        styleInstruction: String
    ) async throws -> Data {
        let root = geminiRootURL(baseURL: baseURL.contains("googleapis") ? baseURL : "https://generativelanguage.googleapis.com")
        guard let url = URL(string: "\(root)/interactions") else {
            throw OpenAIClientError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 40
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var textBlock: [String: Any] = [
            "type": "text",
            "text": input,
        ]
        let style = styleInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !style.isEmpty {
            textBlock["annotations"] = [[
                "type": "speech_metadata",
                "style": style,
            ]]
        }

        let effectiveVoice = voice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Kore" : voice.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveModel = model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "gemini-3.8-flash-tts" : model.trimmingCharacters(in: .whitespacesAndNewlines)

        let payload: [String: Any] = [
            "model": effectiveModel,
            "input": [[
                "type": "user_input",
                "content": [textBlock],
            ]],
            "response_format": ["type": "audio"],
            "generation_config": [
                "speech_config": [
                    ["voice": effectiveVoice],
                ],
            ],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw OpenAIClientError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }

        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OpenAIClientError.httpError(500, "Gemini TTS 响应不是有效 JSON")
        }

        // Extract base64 audio from steps[].content[].data or outputs[].data
        var base64Audio: String?
        if let steps = obj["steps"] as? [[String: Any]] {
            for step in steps.reversed() {
                if let contents = step["content"] as? [[String: Any]] {
                    for part in contents.reversed() {
                        if (part["type"] as? String) == "audio", let b64 = part["data"] as? String, !b64.isEmpty {
                            base64Audio = b64
                            break
                        }
                    }
                }
                if base64Audio != nil { break }
            }
        }
        if base64Audio == nil, let outputs = obj["outputs"] as? [[String: Any]] {
            for part in outputs.reversed() {
                if (part["type"] as? String) == "audio", let b64 = part["data"] as? String, !b64.isEmpty {
                    base64Audio = b64
                    break
                }
            }
        }

        guard let b64 = base64Audio,
              let decoded = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
              !decoded.isEmpty else {
            let preview = String(data: data.prefix(240), encoding: .utf8) ?? "non-UTF8"
            throw OpenAIClientError.httpError(500, "Gemini 响应未包含音频数据: \(preview)")
        }

        // Unary Interactions returns a full RIFF WAV, but wrap raw 24kHz PCM16 if needed
        if decoded.count >= 4, decoded.prefix(4) == Data("RIFF".utf8) {
            return decoded
        }
        return wrapPCM16AsWAV(pcmData: decoded, sampleRate: 24000, channels: 1)
    }

    /// Fish Audio REST TTS: POST https://api.fish.audio/v1/tts with `model` header and JSON body.
    private static func synthesizeViaFishAudio(
        baseURL: String,
        apiKey: String,
        model: String,
        voice: String,
        input: String,
        speed: Double
    ) async throws -> Data {
        let origin = fishAudioOrigin(baseURL: baseURL)
        guard let url = URL(string: "\(origin)/v1/tts") else {
            throw OpenAIClientError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 35
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let engineModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        req.setValue(engineModel.isEmpty ? "s3-pro-free" : engineModel, forHTTPHeaderField: "model")

        var payload: [String: Any] = [
            "text": input,
            "format": "mp3",
            "mp3_bitrate": 128,
            "normalize": true,
            "prosody": [
                "speed": min(max(speed, 0.5), 2.0),
            ],
        ]
        let refID = voice.trimmingCharacters(in: .whitespacesAndNewlines)
        if !refID.isEmpty {
            payload["reference_id"] = refID
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw OpenAIClientError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        guard !data.isEmpty else {
            throw OpenAIClientError.httpError(500, "Fish Audio 返回空音频")
        }
        return data
    }

    private static func wrapPCM16AsWAV(pcmData: Data, sampleRate: UInt32, channels: UInt16) -> Data {
        let bitsPerSample: UInt16 = 16
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(pcmData.count)
        let chunkSize = 36 + dataSize

        var wav = Data(capacity: 44 + pcmData.count)
        wav.append(contentsOf: "RIFF".utf8)
        var cs = chunkSize.littleEndian
        wav.append(Data(bytes: &cs, count: 4))
        wav.append(contentsOf: "WAVEfmt ".utf8)
        var fmtSize = UInt32(16).littleEndian
        wav.append(Data(bytes: &fmtSize, count: 4))
        var audioFormat = UInt16(1).littleEndian
        wav.append(Data(bytes: &audioFormat, count: 2))
        var ch = channels.littleEndian
        wav.append(Data(bytes: &ch, count: 2))
        var sr = sampleRate.littleEndian
        wav.append(Data(bytes: &sr, count: 4))
        var br = byteRate.littleEndian
        wav.append(Data(bytes: &br, count: 4))
        var ba = blockAlign.littleEndian
        wav.append(Data(bytes: &ba, count: 2))
        var bps = bitsPerSample.littleEndian
        wav.append(Data(bytes: &bps, count: 2))
        wav.append(contentsOf: "data".utf8)
        var ds = dataSize.littleEndian
        wav.append(Data(bytes: &ds, count: 4))
        wav.append(pcmData)
        return wav
    }
}
