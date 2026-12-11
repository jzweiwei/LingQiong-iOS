import SwiftUI
import UIKit

enum AppAppearanceMode: String, CaseIterable, Identifiable {
    case system = "system"
    case dark = "dark"
    case light = "light"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .dark: return "夜间极光"
        case .light: return "白天晴空"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

enum AetherTheme {
    private static func dynamic(dark: UIColor, light: UIColor) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    static let bg = dynamic(
        dark: UIColor(red: 0.035, green: 0.030, blue: 0.060, alpha: 1),
        light: UIColor(red: 0.965, green: 0.957, blue: 0.992, alpha: 1)
    )

    static let surface = dynamic(
        dark: UIColor(red: 0.088, green: 0.078, blue: 0.140, alpha: 1),
        light: UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.96)
    )

    static let surfaceRaised = dynamic(
        dark: UIColor(red: 0.130, green: 0.115, blue: 0.205, alpha: 1),
        light: UIColor(red: 0.935, green: 0.918, blue: 0.985, alpha: 1)
    )

    static let barBg = dynamic(
        dark: UIColor(red: 0.025, green: 0.022, blue: 0.045, alpha: 0.85),
        light: UIColor(red: 0.985, green: 0.980, blue: 1.0, alpha: 0.92)
    )

    static let border = dynamic(
        dark: UIColor(red: 0.26, green: 0.20, blue: 0.42, alpha: 0.65),
        light: UIColor(red: 0.78, green: 0.72, blue: 0.92, alpha: 0.65)
    )

    static let textPrimary = dynamic(
        dark: UIColor(white: 1.0, alpha: 0.96),
        light: UIColor(red: 0.10, green: 0.08, blue: 0.18, alpha: 1)
    )

    static let textSoft = dynamic(
        dark: UIColor(white: 1.0, alpha: 0.88),
        light: UIColor(red: 0.16, green: 0.13, blue: 0.25, alpha: 1)
    )

    static let textMuted = dynamic(
        dark: UIColor(white: 1.0, alpha: 0.54),
        light: UIColor(red: 0.42, green: 0.38, blue: 0.54, alpha: 1)
    )

    static let lavender = dynamic(
        dark: UIColor(red: 0.74, green: 0.64, blue: 0.99, alpha: 1),
        light: UIColor(red: 0.46, green: 0.28, blue: 0.85, alpha: 1)
    )

    static let codeBg = dynamic(
        dark: UIColor(red: 0.05, green: 0.045, blue: 0.09, alpha: 1),
        light: UIColor(red: 0.94, green: 0.93, blue: 0.98, alpha: 1)
    )

    static let codeText = dynamic(
        dark: UIColor(red: 0.88, green: 0.92, blue: 1.0, alpha: 1),
        light: UIColor(red: 0.15, green: 0.12, blue: 0.28, alpha: 1)
    )

    static let thinkBg = dynamic(
        dark: UIColor(white: 0.0, alpha: 0.28),
        light: UIColor(red: 0.94, green: 0.92, blue: 0.99, alpha: 0.85)
    )

    static let dialogueTint = dynamic(
        dark: UIColor(red: 1.0, green: 0.86, blue: 0.94, alpha: 1),
        light: UIColor(red: 0.68, green: 0.14, blue: 0.48, alpha: 1)
    )

    static let narrationTint = dynamic(
        dark: UIColor(red: 0.76, green: 0.73, blue: 0.88, alpha: 0.86),
        light: UIColor(red: 0.42, green: 0.36, blue: 0.56, alpha: 0.92)
    )

    static let hotPink = Color(red: 0.93, green: 0.24, blue: 0.67)
    static let electricViolet = Color(red: 0.56, green: 0.30, blue: 0.98)
    static let cyanGlow = Color(red: 0.14, green: 0.76, blue: 0.95)

    static let accentGradient = LinearGradient(
        colors: [hotPink, electricViolet],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let cloudGradient = LinearGradient(
        colors: [Color(red: 0.10, green: 0.68, blue: 0.95), Color(red: 0.36, green: 0.38, blue: 0.96)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let userBubbleGradient = LinearGradient(
        colors: [Color(red: 0.86, green: 0.22, blue: 0.65), Color(red: 0.52, green: 0.25, blue: 0.92)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let topAurora = RadialGradient(
        colors: [
            electricViolet.opacity(0.24),
            hotPink.opacity(0.11),
            Color.clear,
        ],
        center: .top,
        startRadius: 10,
        endRadius: 340
    )
}

// MARK: - Rich Markdown + Collapsible <think> Message Renderer

struct RichMessageContent: View {
    let rawText: String
    let isUser: Bool
    var roleplayTypography: Bool = false

    var body: some View {
        let parsed = Self.parseThinkAndBody(rawText)
        let statusResult = isUser
            ? (cleanText: parsed.body, items: [StatusFieldItem](), isIncomplete: false)
            : TavernStatusParser.parse(from: parsed.body)

        VStack(alignment: .leading, spacing: 8) {
            if let think = parsed.think, !think.isEmpty {
                ThinkDisclosureView(
                    thinkText: think,
                    isFinished: parsed.thinkClosed,
                    roleplayStyle: roleplayTypography
                )
            }

            if !statusResult.cleanText.isEmpty {
                if isUser {
                    Text(statusResult.cleanText)
                        .font(.body)
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                } else {
                    MarkdownBlocksView(
                        text: statusResult.cleanText,
                        roleplayTypography: roleplayTypography
                    )
                }
            }

            if !statusResult.items.isEmpty {
                StatusHUDCard(items: statusResult.items, isStreaming: statusResult.isIncomplete)
            }
        }
    }

    private struct ParsedReply {
        let think: String?
        let thinkClosed: Bool
        let body: String
    }

    private static func parseThinkAndBody(_ input: String) -> ParsedReply {
        guard let start = input.range(of: "<think>") else {
            return ParsedReply(think: nil, thinkClosed: true, body: input)
        }
        let prefix = String(input[..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let afterStart = input[start.upperBound...]
        if let end = afterStart.range(of: "</think>") {
            let think = String(afterStart[..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = String(afterStart[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            let combined = [prefix, suffix].filter { !$0.isEmpty }.joined(separator: "\n\n")
            return ParsedReply(think: think, thinkClosed: true, body: combined)
        } else {
            let think = String(afterStart).trimmingCharacters(in: .whitespacesAndNewlines)
            return ParsedReply(think: think, thinkClosed: false, body: prefix)
        }
    }
}

private struct ThinkDisclosureView: View {
    let thinkText: String
    let isFinished: Bool
    var roleplayStyle: Bool = false
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: roleplayStyle ? "thought.bubble" : (isFinished ? "brain.head.profile" : "sparkles"))
                        .font(.caption)
                        .foregroundStyle(AetherTheme.lavender)
                    Text(
                        isFinished
                            ? (roleplayStyle ? "内心独白 (\(thinkText.count) 字)" : "思考过程 (\(thinkText.count) 字)")
                            : (roleplayStyle ? "正在思索..." : "正在深度思考...")
                    )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AetherTheme.lavender)
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(AetherTheme.textMuted)
                }
            }
            .buttonStyle(.plain)

            if expanded {
                Text(thinkText)
                    .font(.caption)
                    .foregroundStyle(AetherTheme.textMuted)
                    .textSelection(.enabled)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(AetherTheme.thinkBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(AetherTheme.border.opacity(0.6), lineWidth: 0.8)
        )
    }
}

private struct StatusHUDCard: View {
    let items: [StatusFieldItem]
    let isStreaming: Bool

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.caption2)
                    .foregroundStyle(AetherTheme.hotPink)
                Text(isStreaming ? "更新状态..." : "当前状态")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(AetherTheme.lavender)
                Spacer()
            }

            LazyVGrid(columns: columns, alignment: .leading, spacing: 7) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.key)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AetherTheme.textMuted)
                            .lineLimit(1)
                        Text(item.value)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AetherTheme.textPrimary)
                            .lineLimit(2)

                        if let progress = item.progress {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(AetherTheme.border.opacity(0.4))
                                    Capsule()
                                        .fill(AetherTheme.accentGradient)
                                        .frame(width: max(4, geo.size.width * progress))
                                }
                            }
                            .frame(height: 4)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AetherTheme.surfaceRaised.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
        .padding(10)
        .background(AetherTheme.thinkBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(AetherTheme.hotPink.opacity(0.32), lineWidth: 0.9)
        )
    }
}

private struct MarkdownBlocksView: View {
    let text: String
    var roleplayTypography: Bool = false

    private enum Block: Identifiable {
        case text(id: Int, content: String)
        case code(id: Int, language: String, code: String)

        var id: Int {
            switch self {
            case .text(let id, _): return id
            case .code(let id, _, _): return id
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Self.splitBlocks(text)) { block in
                switch block {
                case .text(_, let content):
                    inlineMarkdownText(content)
                case .code(_, let language, let code):
                    CodeBlockCard(language: language, code: code)
                }
            }
        }
    }

    @ViewBuilder
    private func inlineMarkdownText(_ chunk: String) -> some View {
        let lines = chunk.components(separatedBy: "\n")
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, rawLine in
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    Spacer().frame(height: 3)
                } else if trimmed.hasPrefix("### ") {
                    Text(styledInline(String(trimmed.dropFirst(4))))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AetherTheme.textPrimary)
                } else if trimmed.hasPrefix("## ") {
                    Text(styledInline(String(trimmed.dropFirst(3))))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(AetherTheme.textPrimary)
                } else if trimmed.hasPrefix("# ") {
                    Text(styledInline(String(trimmed.dropFirst(2))))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(AetherTheme.textPrimary)
                } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                    HStack(alignment: .top, spacing: 6) {
                        Text("•")
                            .foregroundStyle(AetherTheme.hotPink)
                        Text(styledInline(String(trimmed.dropFirst(2))))
                            .font(.body)
                            .foregroundStyle(AetherTheme.textSoft)
                    }
                } else {
                    Text(styledInline(rawLine))
                        .font(.body)
                        .foregroundStyle(AetherTheme.textSoft)
                }
            }
        }
        .textSelection(.enabled)
    }

    private func styledInline(_ str: String) -> AttributedString {
        if roleplayTypography {
            return styledRoleplayLine(str)
        }
        if let attr = try? AttributedString(
            markdown: str,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return attr
        }
        return AttributedString(str)
    }

    /// Zero-token client-side roleplay styling:
    /// - `「...」`, `『...』`, `“...”` highlighted as spoken dialogue
    /// - `*...*` styled as soft italic narration/action
    private func styledRoleplayLine(_ line: String) -> AttributedString {
        var result = AttributedString()
        let pattern = #"(\*[^*\n]+\*|「[^」\n]+」|『[^』\n]+』|“[^”\n]+”)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return AttributedString(line)
        }
        let ns = line as NSString
        let matches = regex.matches(in: line, range: NSRange(location: 0, length: ns.length))
        var cursor = 0

        for match in matches {
            if match.range.location > cursor {
                let plain = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                var seg = AttributedString(plain)
                seg.foregroundColor = AetherTheme.textSoft
                result.append(seg)
            }

            let token = ns.substring(with: match.range)
            if token.hasPrefix("*") && token.hasSuffix("*") && token.count > 2 {
                let inner = String(token.dropFirst().dropLast())
                var seg = AttributedString(inner)
                seg.font = .body.italic()
                seg.foregroundColor = AetherTheme.narrationTint
                result.append(seg)
            } else {
                var seg = AttributedString(token)
                seg.font = .body.weight(.medium)
                seg.foregroundColor = AetherTheme.dialogueTint
                result.append(seg)
            }
            cursor = match.range.location + match.range.length
        }

        if cursor < ns.length {
            let tail = ns.substring(from: cursor)
            var seg = AttributedString(tail)
            seg.foregroundColor = AetherTheme.textSoft
            result.append(seg)
        }
        return result
    }

    private static func splitBlocks(_ input: String) -> [Block] {
        var result: [Block] = []
        let lines = input.components(separatedBy: "\n")
        var inCode = false
        var codeLang = ""
        var buffer: [String] = []
        var nextID = 0

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCode {
                    result.append(.code(id: nextID, language: codeLang, code: buffer.joined(separator: "\n")))
                    nextID += 1
                    buffer.removeAll()
                    codeLang = ""
                    inCode = false
                } else {
                    if !buffer.isEmpty {
                        result.append(.text(id: nextID, content: buffer.joined(separator: "\n")))
                        nextID += 1
                        buffer.removeAll()
                    }
                    codeLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    inCode = true
                }
            } else {
                buffer.append(line)
            }
        }

        if !buffer.isEmpty {
            if inCode {
                result.append(.code(id: nextID, language: codeLang, code: buffer.joined(separator: "\n")))
            } else {
                result.append(.text(id: nextID, content: buffer.joined(separator: "\n")))
            }
        }
        return result
    }
}

private struct CodeBlockCard: View {
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(AetherTheme.lavender)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.4))
                        copied = false
                    }
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption2)
                        .foregroundStyle(copied ? .green : AetherTheme.textMuted)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(AetherTheme.surfaceRaised.opacity(0.6))

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(AetherTheme.codeText)
                    .textSelection(.enabled)
                    .padding(10)
            }
        }
        .background(AetherTheme.codeBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(AetherTheme.border, lineWidth: 0.8)
        )
    }
}
