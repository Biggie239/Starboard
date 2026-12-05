/// Prepares a license file for reading on a screen. License files are hard-wrapped for a
/// terminal; on a narrow screen those breaks leave ragged half lines. The paragraphs keep every
/// word and character in order; only line breaks and the indent at the start of a line become
/// a single space or disappear.
public enum LicenseText {
    /// The paragraphs of `text`: blocks between blank lines, each flowed into one line.
    public static func paragraphs(of text: String) -> [String] {
        var paragraphs: [String] = []
        var current: [Substring] = []

        func finish() {
            if current.isEmpty == false {
                paragraphs.append(current.joined(separator: " "))
                current.removeAll()
            }
        }

        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let trimmed = line.trimmingWhitespace()
            if trimmed.isEmpty {
                finish()
            } else {
                current.append(trimmed)
            }
        }
        finish()
        return paragraphs
    }
}

private extension Substring {
    func trimmingWhitespace() -> Substring {
        guard let start = firstIndex(where: { $0.isWhitespace == false }),
              let end = lastIndex(where: { $0.isWhitespace == false })
        else { return self[endIndex...] }
        return self[start...end]
    }
}
