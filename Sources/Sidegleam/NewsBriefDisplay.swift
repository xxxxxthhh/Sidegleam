import Foundation

/// Render only after resolving the provider's offsets against the original response.
enum NewsBriefDisplay {
    static func formatted(_ source: AttributedString, chinese: Bool) -> AttributedString {
        guard chinese else { return source }
        let chars = source.characters
        var lines = chars.split(whereSeparator: \.isNewline).compactMap { line -> AttributedSubstring? in
            guard let first = line.firstIndex(where: { !$0.isWhitespace }),
                  let last = line.lastIndex(where: { !$0.isWhitespace }) else { return nil }
            return source[first...last]
        }
        guard !lines.isEmpty else { return source }
        let fence = String(repeating: "`", count: 3)
        if lines.count > 2, [fence, fence + "text", fence + "markdown", fence + "md"].contains(String(lines[0].characters).lowercased()),
           String(lines[lines.count - 1].characters) == fence {
            lines.removeLast()
            lines.removeFirst()
        }
        var output = AttributedString()
        for line in lines {
            if !output.characters.isEmpty { output += AttributedString("\n") }
            let text = String(line.characters)
            guard text.range(of: #"[\p{Han}]"#, options: .regularExpression) != nil,
                  !text.lowercased().contains("://") else {
                output += AttributedString(line)
                continue
            }
            for run in line.runs {
                let fragment = line[run.range]
                if run.link != nil {
                    output += AttributedString(fragment)
                    continue
                }
                var value = String(fragment.characters)
                if run.range.lowerBound == line.startIndex {
                    value = value.replacingOccurrences(of: #"^[-•*]\h+"#, with: "- ", options: .regularExpression)
                }
                value = value.replacingOccurrences(of: #"(?<![0-9]),|,(?![0-9])"#, with: "，", options: .regularExpression)
                    .replacingOccurrences(of: #"(?<![0-9A-Za-z]):|:(?![0-9A-Za-z])"#, with: "：", options: .regularExpression)
                    .replacingOccurrences(of: ";", with: "；")
                    .replacingOccurrences(of: #"([，：；])\h+"#, with: "$1", options: .regularExpression)
                output += AttributedString(value)
            }
        }
        return output
    }
}
