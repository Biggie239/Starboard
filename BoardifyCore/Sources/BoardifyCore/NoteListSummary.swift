import Foundation

/// When a note was last changed, as its list row names it.
public enum NoteListDate: Equatable, Sendable {
    /// Within the last hour; 0 means just now.
    case minutesAgo(Int)
    /// Earlier today, with the time.
    case today(Date)
    case yesterday
    /// An earlier day; `showsYear` when it falls in another year than today.
    case day(Date, showsYear: Bool)

    public init(modifiedAt: Date, now: Date, calendar: Calendar) {
        let minutes = Int(now.timeIntervalSince(modifiedAt) / 60)
        // A change dated in the future, after a clock was set back, reads as just now.
        guard minutes > 0 else {
            self = .minutesAgo(0)
            return
        }
        switch calendar.wholeDays(from: modifiedAt, to: now) {
        case ...0:
            self = minutes < 60 ? .minutesAgo(minutes) : .today(modifiedAt)
        case 1:
            self = minutes < 60 ? .minutesAgo(minutes) : .yesterday
        default:
            self = .day(modifiedAt, showsYear: calendar.isDate(modifiedAt, differentYearFrom: now))
        }
    }
}

public struct NoteChecklistProgress: Equatable, Sendable {
    public let done: Int
    public let total: Int

    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }
}

/// What a note's list row shows besides title and date: the first lines as the reader shows
/// them, without markdown signs, and either the state of its checklist or its number of words.
public struct NoteListSummary: Equatable, Sendable {
    /// Up to two lines of text; empty for a note without text.
    public let excerptLines: [String]
    /// The task list items of the note, if it has any.
    public let checklist: NoteChecklistProgress?
    public let wordCount: Int

    private static let excerptLineLimit = 2
    private static let excerptLineLength = 160

    public init(markdown: String, title: String) {
        var excerpt: [String] = []
        var words = 0
        var done = 0
        var total = 0
        var isFirstTextLine = true

        for line in NoteLine.lines(of: markdown) {
            if let isChecked = line.isChecked {
                total += 1
                if isChecked { done += 1 }
            }
            let lineWords = line.wordCount
            words += lineWords
            // Only the lines that may show are read in full; the rest of a long note costs
            // one pass for its words and checklist.
            guard excerpt.count < Self.excerptLineLimit || isFirstTextLine else { continue }
            let text = line.text(limit: Self.excerptLineLength)
            guard text.isEmpty == false else { continue }
            // A first heading that only repeats the title adds nothing to the row.
            let repeatsTitle = isFirstTextLine && line.isHeading
                && text.compare(title.trimmingCharacters(in: .whitespaces), options: .caseInsensitive) == .orderedSame
            isFirstTextLine = false
            if repeatsTitle == false, excerpt.count < Self.excerptLineLimit {
                excerpt.append(text)
            }
        }

        excerptLines = excerpt
        checklist = total > 0 ? NoteChecklistProgress(done: done, total: total) : nil
        wordCount = words
    }
}

/// A line of a note as the reader shows it: its content after the block signs, whether it is a
/// heading, and for a task list item whether it is checked. Lines inside a fenced code block
/// are code: they keep every character and are never headings or list items.
private struct NoteLine {
    /// The line without quote, heading, list and checkbox signs; inline signs are still in it.
    let content: Substring
    var isCode = false
    var isHeading = false
    var isChecked: Bool?

    static func lines(of markdown: String) -> [NoteLine] {
        var lines: [NoteLine] = []
        var openFence: String?
        for rawLine in markdown.split(whereSeparator: \.isNewline) {
            let line = rawLine.drop(while: { $0 == " " || $0 == "\t" })
            if let fence = openFence {
                if line.hasPrefix(fence) {
                    openFence = nil
                } else {
                    lines.append(NoteLine(content: line, isCode: true))
                }
            } else if let fence = ["```", "~~~"].first(where: line.hasPrefix) {
                openFence = fence
            } else {
                lines.append(NoteLine(block: line))
            }
        }
        return lines
    }

    private init(content: Substring, isCode: Bool) {
        self.content = content
        self.isCode = isCode
    }

    /// Reads the block signs at the start of a line: quote, heading, list and checkbox.
    private init(block line: Substring) {
        var rest = line
        while rest.first == ">" {
            rest = rest.dropFirst().drop(while: { $0 == " " })
        }
        let hashes = rest.prefix(while: { $0 == "#" })
        if (1...6).contains(hashes.count), rest.dropFirst(hashes.count).first == " " {
            rest = rest.dropFirst(hashes.count).drop(while: { $0 == " " })
            isHeading = true
        } else if let marker = rest.first, "-*+".contains(marker), rest.dropFirst().first == " " {
            rest = rest.dropFirst(2).drop(while: { $0 == " " })
            if rest.hasPrefix("[ ]") {
                isChecked = false
                rest = rest.dropFirst(3)
            } else if rest.hasPrefix("[x]") || rest.hasPrefix("[X]") {
                isChecked = true
                rest = rest.dropFirst(3)
            }
        } else {
            let digits = rest.prefix(while: \.isNumber)
            let afterDigits = rest.dropFirst(digits.count)
            if digits.isEmpty == false, afterDigits.first == ".", afterDigits.dropFirst().first == " " {
                rest = afterDigits.dropFirst(2)
            }
        }
        content = rest
    }

    /// Words are the parts between blanks that hold a letter or digit; inline signs do not
    /// change their number, so this needs no inline reading.
    var wordCount: Int {
        content.split(whereSeparator: \.isWhitespace).count { $0.contains { $0.isLetter || $0.isNumber } }
    }

    /// The shown text, at most `limit` characters. Only a bounded start of the line is read, so
    /// a very long line costs no more than a short one.
    func text(limit: Int) -> String {
        let start = Array(content.prefix(limit * 3))
        let shown = isCode ? String(start) : NoteInlineText.plain(start)
        return String(shown.trimmingCharacters(in: .whitespaces).prefix(limit))
    }
}

/// Inline markdown as plain text, read once from left to right. Code spans keep their
/// contents, escaped signs stay, a link keeps its text, and `*` and `_` disappear only as a
/// matching pair around text; a sign without a partner stays as written.
private enum NoteInlineText {
    private enum Piece {
        case text(String)
        case emphasis(sign: Character, count: Int, canOpen: Bool, canClose: Bool)
    }

    static func plain(_ characters: [Character]) -> String {
        let pieces = pieces(of: characters)
        // Pair each closing run with the nearest open run of the same sign and length.
        var isPaired = [Bool](repeating: false, count: pieces.count)
        var open: [Int] = []
        for (position, piece) in pieces.enumerated() {
            guard case let .emphasis(sign, count, canOpen, canClose) = piece else { continue }
            if canClose, let match = open.lastIndex(where: {
                if case let .emphasis(openSign, openCount, _, _) = pieces[$0] { openSign == sign && openCount == count } else { false }
            }) {
                isPaired[open[match]] = true
                isPaired[position] = true
                open.removeSubrange(match...)
            } else if canOpen {
                open.append(position)
            }
        }
        var result = ""
        for (position, piece) in pieces.enumerated() {
            switch piece {
            case .text(let text):
                result += text
            case let .emphasis(sign, count, _, _):
                if isPaired[position] == false {
                    result += String(repeating: sign, count: count)
                }
            }
        }
        return result
    }

    private static func pieces(of characters: [Character]) -> [Piece] {
        var pieces: [Piece] = []
        var text = ""
        // Where the nearest "]" at or after each index is, found in one pass from the end, so
        // an open bracket never searches the rest of the line again.
        var nextClose = [Int?](repeating: nil, count: characters.count + 1)
        for index in characters.indices.reversed() {
            nextClose[index] = characters[index] == "]" ? index : nextClose[index + 1]
        }
        func flush() {
            if text.isEmpty == false {
                pieces.append(.text(text))
                text = ""
            }
        }

        var index = 0
        while index < characters.count {
            let character = characters[index]
            switch character {
            case "\\" where index + 1 < characters.count
                && (characters[index + 1].isPunctuation || characters[index + 1].isSymbol):
                text.append(characters[index + 1])
                index += 2
            case "`":
                let ticks = run(of: "`", in: characters, from: index)
                if let close = closingRun(of: ticks, in: characters, from: index + ticks) {
                    text += String(characters[(index + ticks)..<close]).trimmingCharacters(in: .whitespaces)
                    index = close + ticks
                } else {
                    text += String(repeating: "`", count: ticks)
                    index += ticks
                }
            case "[":
                // [text](target) keeps its text; without a complete target the bracket stays.
                if let closeText = nextClose[index], closeText + 1 < characters.count, characters[closeText + 1] == "(",
                   let closeTarget = closingParenthesis(in: characters, from: closeText + 2) {
                    text += plain(Array(characters[(index + 1)..<closeText]))
                    index = closeTarget + 1
                } else {
                    text.append(character)
                    index += 1
                }
            case "*", "_":
                let count = run(of: character, in: characters, from: index)
                let before = index > 0 ? characters[index - 1] : " "
                let after = index + count < characters.count ? characters[index + count] : " "
                let insideWord = character == "_" && (before.isLetter || before.isNumber) && (after.isLetter || after.isNumber)
                flush()
                pieces.append(.emphasis(
                    sign: character,
                    count: count,
                    canOpen: after.isWhitespace == false && insideWord == false,
                    canClose: before.isWhitespace == false && insideWord == false
                ))
                index += count
            default:
                text.append(character)
                index += 1
            }
        }
        flush()
        return pieces
    }

    private static func run(of character: Character, in characters: [Character], from start: Int) -> Int {
        characters[start...].prefix(while: { $0 == character }).count
    }

    /// The start of the next run of exactly `length` backticks, which closes a code span.
    private static func closingRun(of length: Int, in characters: [Character], from start: Int) -> Int? {
        var index = start
        while index < characters.count {
            if characters[index] == "`" {
                let found = run(of: "`", in: characters, from: index)
                if found == length { return index }
                index += found
            } else {
                index += 1
            }
        }
        return nil
    }

    /// The ")" that ends a link target starting at `start`; brackets inside it may be balanced
    /// or escaped.
    private static func closingParenthesis(in characters: [Character], from start: Int) -> Int? {
        var depth = 0
        var index = start
        while index < characters.count {
            switch characters[index] {
            case "\\":
                index += 1
            case "(":
                depth += 1
            case ")":
                if depth == 0 { return index }
                depth -= 1
            default:
                break
            }
            index += 1
        }
        return nil
    }
}
