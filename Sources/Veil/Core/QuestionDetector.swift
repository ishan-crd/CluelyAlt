import Foundation

/// Instant, local question detection on finished utterances (no LLM round-trip).
/// Apple's recognizer punctuates, so "?" is a strong signal; interrogative openers and
/// request phrases ("walk me through…", "can you explain…") catch the rest.
enum QuestionDetector {
    private static let openers: Set<String> = [
        "what", "what's", "whats", "where", "where's", "why", "how", "how's", "when", "who", "who's", "which",
        "can", "could", "would", "will", "is", "are", "was", "were", "do", "does", "did", "should", "have", "has",
        "shall", "may", "isn't", "aren't", "don't", "doesn't", "didn't", "won't", "wouldn't", "couldn't",
    ]
    private static let requests = [
        "tell me", "walk me through", "talk me through", "take me through", "explain", "show me", "give me",
        "any idea", "i'm curious", "i am curious", "i was wondering", "remind me", "help me understand",
        "what about", "how about", "thoughts on", "can you", "could you",
    ]

    /// Returns the question (with a little preceding context if it's short), or nil.
    static func extract(from text: String) -> String? {
        let sentences = split(text)
        guard !sentences.isEmpty else { return nil }
        // Prefer the last sentence that is clearly a question.
        for (i, sentence) in sentences.enumerated().reversed() {
            guard isQuestion(sentence) else { continue }
            // Only accept a question near the end of what they said (not something answered already).
            guard i >= sentences.count - 2 else { break }
            if sentence.split(separator: " ").count < 6, i > 0 {
                return sentences[i - 1] + " " + sentence
            }
            return sentence
        }
        return nil
    }

    static func isQuestion(_ sentence: String) -> Bool {
        let words = sentence.lowercased().split { !$0.isLetter && $0 != "'" }.map(String.init)
        guard words.count >= 3 else { return false }
        if sentence.hasSuffix("?") { return true }
        if let first = words.first, openers.contains(first), words.count >= 4 { return true }
        let lower = sentence.lowercased()
        return requests.contains { lower.contains($0) }
    }

    static func mentionsScreen(_ q: String) -> Bool {
        q.range(of: #"\b(screen|on here|this page|you see|shown|showing|this error|this code)\b"#,
                options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func same(_ a: String, _ b: String) -> Bool {
        let wa = Set(a.lowercased().split { !$0.isLetter }), wb = Set(b.lowercased().split { !$0.isLetter })
        guard !wa.isEmpty, !wb.isEmpty else { return false }
        return Double(wa.intersection(wb).count) / Double(min(wa.count, wb.count)) > 0.8
    }

    private static func split(_ text: String) -> [String] {
        var out: [String] = [], current = ""
        for ch in text {
            current.append(ch)
            if ".?!".contains(ch) {
                let t = current.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { out.append(t) }
                current = ""
            }
        }
        let t = current.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { out.append(t) }
        return out
    }
}
