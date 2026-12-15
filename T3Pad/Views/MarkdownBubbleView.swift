import SwiftUI
import UIKit

struct MarkdownBubbleView: View {
    let text: String

    @State private var copiedBlockIndex: Int?

    private enum Block: Identifiable {
        case text(id: Int, content: String)
        case code(id: Int, language: String, code: String)

        var id: Int {
            switch self {
            case .text(let id, _), .code(let id, _, _):
                return id
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(parsedBlocks) { block in
                switch block {
                case .code(let id, let language, let code):
                    codeBlockCard(id: id, language: language, code: code)
                case .text(_, let content):
                    richTextSection(content)
                }
            }
        }
    }

    @ViewBuilder
    private func codeBlockCard(id: Int, language: String, code: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(.caption2, design: .monospaced).bold())
                    .foregroundStyle(T3Theme.textSecondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    copiedBlockIndex = id
                    Task {
                        try? await Task.sleep(for: .seconds(1.8))
                        if copiedBlockIndex == id {
                            copiedBlockIndex = nil
                        }
                    }
                } label: {
                    Label(copiedBlockIndex == id ? "Skopiowano" : "Kopiuj", systemImage: copiedBlockIndex == id ? "checkmark" : "doc.on.doc")
                        .font(.caption2.bold())
                        .foregroundStyle(copiedBlockIndex == id ? T3Theme.accentTeal : T3Theme.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(T3Theme.subtleSurface)

            Divider().background(T3Theme.border)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(T3Theme.textPrimary)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(T3Theme.background)
        }
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(T3Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func richTextSection(_ raw: String) -> some View {
        let lines = raw.components(separatedBy: .newlines)
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    Spacer().frame(height: 2)
                } else if trimmed.hasPrefix("### ") {
                    inlineMarkdownText(String(trimmed.dropFirst(4)), baseFont: .subheadline.bold())
                        .padding(.top, 2)
                } else if trimmed.hasPrefix("## ") {
                    inlineMarkdownText(String(trimmed.dropFirst(3)), baseFont: .headline.bold())
                        .padding(.top, 3)
                } else if trimmed.hasPrefix("# ") {
                    inlineMarkdownText(String(trimmed.dropFirst(2)), baseFont: .title3.bold())
                        .padding(.top, 4)
                } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                    HStack(alignment: .top, spacing: 6) {
                        Text("•")
                            .foregroundStyle(T3Theme.accentPurple)
                            .font(.callout.bold())
                        inlineMarkdownText(String(trimmed.dropFirst(2)), baseFont: .callout)
                    }
                } else {
                    inlineMarkdownText(line, baseFont: .callout)
                }
            }
        }
    }

    private func inlineMarkdownText(_ source: String, baseFont: Font) -> some View {
        Text(styledAttributedString(from: source))
            .font(baseFont)
            .foregroundStyle(T3Theme.textPrimary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func styledAttributedString(from source: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var attr = try? AttributedString(markdown: source, options: options) else {
            return AttributedString(source)
        }

        let codeForeground = Color(red: 0.56, green: 0.89, blue: 0.83)
        let codeBackground = Color(red: 0.17, green: 0.15, blue: 0.25)

        for run in attr.runs {
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                attr[run.range].swiftUI.font = .system(.callout, design: .monospaced)
                attr[run.range].swiftUI.foregroundColor = codeForeground
                attr[run.range].swiftUI.backgroundColor = codeBackground
            }
        }
        return attr
    }

    private var parsedBlocks: [Block] {
        var result: [Block] = []
        let lines = text.components(separatedBy: .newlines)
        var textBuffer: [String] = []
        var codeBuffer: [String] = []
        var inCode = false
        var codeLang = ""
        var nextID = 0

        func flushText() {
            let joined = textBuffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                result.append(.text(id: nextID, content: joined))
                nextID += 1
            }
            textBuffer.removeAll()
        }

        func flushCode() {
            let joined = codeBuffer.joined(separator: "\n")
            result.append(.code(id: nextID, language: codeLang, code: joined))
            nextID += 1
            codeBuffer.removeAll()
            codeLang = ""
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCode {
                    flushCode()
                    inCode = false
                } else {
                    flushText()
                    inCode = true
                    codeLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                }
            } else if inCode {
                codeBuffer.append(line)
            } else {
                textBuffer.append(line)
            }
        }
        if inCode {
            flushCode()
        } else {
            flushText()
        }
        return result.isEmpty ? [.text(id: 0, content: text)] : result
    }
}
