import SwiftUI

/// Lightweight block markdown renderer tuned for streaming answers: headings, bullets, numbered lists,
/// code fences and inline markdown. `path/file.ext:123` references become clickable and open in the editor.
struct MarkdownView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    enum Block {
        case heading(String, Int)
        case paragraph(String)
        case bullet(String, Int)
        case numbered(String, String)
        case code(String, String)
        case rule
    }

    @ViewBuilder private func view(for block: Block) -> some View {
        switch block {
        case .heading(let t, let level):
            Text(Self.inline(t))
                .font(Theme.font(level <= 2 ? 16 : 15, .semibold))
                .foregroundStyle(Theme.primary)
                .padding(.top, 2)
        case .paragraph(let t):
            Text(Self.inline(t))
                .font(Theme.font(15))
                .foregroundStyle(Theme.primary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        case .bullet(let t, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(Theme.secondary).frame(width: 4.5, height: 4.5).offset(y: -3)
                Text(Self.inline(t)).font(Theme.font(15)).foregroundStyle(Theme.primary).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 16 + 2)
        case .numbered(let n, let t):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(n).font(Theme.font(14, .semibold).monospacedDigit()).foregroundStyle(Theme.secondary)
                Text(Self.inline(t)).font(Theme.font(15)).foregroundStyle(Theme.primary).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .code(let code, let lang):
            VStack(alignment: .leading, spacing: 4) {
                if !lang.isEmpty {
                    Text(lang).font(.system(size: 10.5, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.tertiary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(code).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(Theme.primary.opacity(0.92))
                        .fixedSize()
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.32)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline))
        case .rule:
            Rectangle().fill(Theme.hairline).frame(height: 1)
        }
    }

    static func blocks(_ text: String) -> [Block] {
        var out: [Block] = []
        var paragraph: [String] = []
        var inCode = false, codeLang = "", code: [String] = []

        func flush() {
            if !paragraph.isEmpty { out.append(.paragraph(paragraph.joined(separator: " "))); paragraph = [] }
        }

        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if inCode {
                    out.append(.code(code.joined(separator: "\n"), codeLang)); code = []; inCode = false
                } else {
                    flush(); inCode = true; codeLang = String(line.dropFirst(3))
                }
                continue
            }
            if inCode { code.append(raw); continue }
            if line.isEmpty { flush(); continue }
            if line == "---" || line == "***" { flush(); out.append(.rule); continue }
            if line.hasPrefix("#") {
                flush()
                let level = line.prefix(while: { $0 == "#" }).count
                out.append(.heading(String(line.dropFirst(level)).trimmingCharacters(in: .whitespaces), level))
                continue
            }
            let indent = (raw.prefix(while: { $0 == " " }).count) / 2
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                flush(); out.append(.bullet(String(line.dropFirst(2)), min(indent, 3))); continue
            }
            if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty,
               line[line.index(after: dot)...].hasPrefix(" ") {
                flush(); out.append(.numbered(String(line[...dot]), String(line[line.index(dot, offsetBy: 2)...]))); continue
            }
            paragraph.append(line)
        }
        if inCode { out.append(.code(code.joined(separator: "\n"), codeLang)) }
        flush()
        return out
    }

    static func inline(_ s: String) -> AttributedString {
        var attr = (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
        // Style inline code and turn file references into links.
        for run in attr.runs {
            guard let intent = run.inlinePresentationIntent, intent.contains(.code) else { continue }
            let range = run.range
            let raw = String(attr[range].characters)
            attr[range].font = .system(size: 13.5, design: .monospaced)
            attr[range].foregroundColor = Color(red: 0.78, green: 0.86, blue: 1.0)
            attr[range].backgroundColor = Color.white.opacity(0.08)
            if raw.range(of: #"^[\w./\-]+\.\w+(:\d+)?(-\d+)?$"#, options: .regularExpression) != nil,
               let url = URL(string: "veil-open://" + (raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw)) {
                attr[range].link = url
            }
        }
        return attr
    }
}
