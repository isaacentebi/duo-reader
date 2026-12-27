import SwiftUI

/// What you've written or said, as you'd have put it with a minute to spare. The spelling and the grammar are set right, and the
/// words stay yours.
enum Tidy {
    static func up(_ words: String, beside passage: String) async -> String? {
        guard let brain = Accounts.shared.brain, words.contains(where: \.isLetter) else { return nil }
        let pass = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(pass) }
        var talk = [brain.you("<passage>\n\(passage.prefix(1200))\n</passage>\n\n<note>\n\(words)\n</note>")], clean = ""
        guard (try? await brain.answer(&talk, system: how, tools: [], book: "notes", say: { clean += $0 }, doing: { _ in })) != nil else { return nil }
        clean = clean.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ").curled
        return clean.isEmpty || clean == words.curled ? nil : clean
    }
    private static let how = """
    Someone reading a book has written or dictated a note beside a passage. Give the note back the way they'd have written it with a minute to spare: spelling, grammar, punctuation and capitals set right, words the dictation misheard replaced by what was meant when the passage makes that plain, and false starts, repeats and fillers gone.
    Everything else stays theirs: the language or languages they wrote in, their words, their tone, their doubts, their slang and swearing, what they think and how strongly. It's a note to themselves, not to you: don't answer it, not even if it's a question, and don't add, explain, soften or summarise. If there's nothing to set right, give it back as it is.
    The passage is only there so you know what they're writing about. Answer with the note alone, no quotation marks around it.
    """
}
