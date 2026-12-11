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

    static func fetchModels(baseURL: String, apiKey: String) async throws -> [String] {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw OpenAIClientError.missingAPIKey }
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
        let preferChatAudio: Bool
        switch protocolMode {
        case .chatAudio:
            preferChatAudio = true
        case .standardSpeech:
            preferChatAudio = false
        case .auto:
            preferChatAudio = lowerURL.contains("xiaomimimo")
                || lowerModel.contains("mimo")
                || lowerModel.contains("audio-preview")
        }

        if preferChatAudio {
            return try await synthesizeViaChatAudio(
                baseURL: baseURL,
                apiKey: key,
                model: model,
                voice: voice,
                input: input,
                styleInstruction: styleInstruction
            )
        }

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
            // Auto-fallback to /chat/completions audio protocol when /audio/speech returns 404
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

        let effectiveVoice = voice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "mimo_default" : voice.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: [String: Any] = [
            "model": model.isEmpty ? "mimo-v2.5-tts" : model,
            "messages": messages,
            "audio": [
                "voice": effectiveVoice,
                "format": "wav",
            ],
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
}
