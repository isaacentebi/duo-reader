#if DEBUG
import SwiftUI

/// `-marks 1` marks real passages in the seeded books and writes threads between them, for working on the design.
/// `-marks 500` goes on marking sentences until there are that many, to see how it moves.
enum CommonplaceSample {
    private struct Pick { let id, book, words: String, days: Double; var thought: String?, asked: String? }

    private static let picks: [Pick] = [
        Pick(id: "bg-untruth", book: "Beyond Good", words: "Granted that we want the truth: why not rather untruth? And uncertainty? Even ignorance?", days: 0.1, thought: "He never says untruth is better. He says nobody checked."),
        Pick(id: "me-convince", book: "Meditations", words: "If any man is able to convince me and show me that I do not think or act right, I will gladly change; for I seek the truth by which no man was ever injured.", days: 0.9),
        Pick(id: "md-map", book: "Moby", words: "It is not down in any map; true places never are.", days: 1.2, thought: "Queequeg’s home. Nobody can look it up."),
        Pick(id: "bk-lie", book: "The Brothers", words: "Above all, don’t lie to yourself. The man who lies to himself and listens to his own lie comes to such a pass that he cannot distinguish the truth within him, or around him, and so loses all respect for himself and for others.", days: 2.1),
        Pick(id: "tr-silent", book: "Tractatus", words: "Whereof one cannot speak, thereof one must be silent.", days: 3, thought: "The book ends where I wanted it to begin."),
        Pick(id: "bg-it", book: "Beyond Good", words: "a thought comes when “it” wishes, and not when “I” wish", days: 3.4, asked: "If thinking just happens, who is Nietzsche arguing with?"),
        Pick(id: "me-retreat", book: "Meditations", words: "Men seek retreats for themselves, houses in the country, seashores, and mountains; and thou too art wont to desire such things very much. But this is altogether a mark of the most common sort of men, for it is in thy power whenever thou shalt choose to retire into thyself. For nowhere either with more quiet or more freedom from trouble does a man retire than into his own soul", days: 4),
        Pick(id: "pl-unexamined", book: "Dialogues", words: "the unexamined life is not worth living", days: 5.2),
        Pick(id: "md-who", book: "Moby", words: "Is Ahab, Ahab? Is it I, God, or who, that lifts this arm?", days: 6, thought: "Nietzsche’s “it”, with a harpoon in its hand."),
        Pick(id: "bg-abyss", book: "Beyond Good", words: "He who fights with monsters should be careful lest he thereby become a monster. And if thou gaze long into an abyss, the abyss will also gaze into thee.", days: 7),
        Pick(id: "bk-love", book: "The Brothers", words: "love in action is a harsh and dreadful thing compared with love in dreams", days: 8.3, thought: "Read this again when I’m tired of someone."),
        Pick(id: "tr-death", book: "Tractatus", words: "Death is not an event of life. Death is not lived through. If by eternity is understood not endless temporal duration but timelessness, then he lives eternally who lives in the present.", days: 9),
        Pick(id: "me-dyed", book: "Meditations", words: "the soul is dyed by the thoughts", days: 10),
        Pick(id: "pl-shadows", book: "Dialogues", words: "they see only their own shadows, or the shadows of one another, which the fire throws on the opposite wall of the cave", days: 11),
        Pick(id: "md-mask", book: "Moby", words: "All visible objects, man, are but as pasteboard masks. But in each event—in the living act, the undoubted deed—there, some unknown but still reasoning thing puts forth the mouldings of its features from behind the unreasoning mask. If man will strike, strike through the mask! How can the prisoner reach outside except by thrusting through the wall? To me, the white whale is that wall, shoved near to me.", days: 12),
        Pick(id: "bg-memory", book: "Beyond Good", words: "“I did that,” says my memory. “I could not have done that,” says my pride, and remains inexorable. Eventually—the memory yields.", days: 13),
        Pick(id: "tr-limits", book: "Tractatus", words: "The limits of my language mean the limits of my world.", days: 15),
        Pick(id: "bk-hell", book: "The Brothers", words: "“What is hell?” I maintain that it is the suffering of being unable to love.", days: 16),
        Pick(id: "bg-falseness", book: "Beyond Good", words: "The falseness of an opinion is not for us any objection to it: it is here, perhaps, that our new language sounds most strangely. The question is, how far an opinion is life-furthering, life-preserving, species-preserving, perhaps species-rearing", days: 18),
        Pick(id: "md-woe", book: "Moby", words: "There is a wisdom that is woe; but there is a woe that is madness.", days: 19, thought: "He has just nearly capsized the ship by staring."),
        Pick(id: "pl-wonder", book: "Dialogues", words: "wonder is the feeling of a philosopher, and philosophy begins in wonder", days: 21),
        Pick(id: "me-present", book: "Meditations", words: "the present is the only thing of which a man can be deprived, if it is true that this is the only thing which he has, and that a man cannot lose a thing if he has it not", days: 23),
        Pick(id: "tr-problems", book: "Tractatus", words: "We feel that even if all possible scientific questions be answered, the problems of life have still not been touched at all.", days: 25),
        Pick(id: "bg-confession", book: "Beyond Good", words: "what every great philosophy up till now has consisted of—namely, the confession of its originator, and a species of involuntary and unconscious autobiography", days: 27),
        Pick(id: "pl-departure", book: "Dialogues", words: "The hour of departure has arrived, and we go our ways—I to die, and you to live. Which is better God only knows.", days: 29),
        Pick(id: "md-draught", book: "Moby", words: "God keep me from ever completing anything. This whole book is but a draught—nay, but the draught of a draught.", days: 32),
        Pick(id: "bk-beauty", book: "The Brothers", words: "Beauty is a terrible and awful thing! It is terrible because it has not been fathomed and never can be fathomed, for God sets us nothing but riddles.", days: 34),
        Pick(id: "bg-salt", book: "Beyond Good", words: "It is terrible to die of thirst at sea. Is it necessary that you should so salt your truth that it will no longer—quench thirst?", days: 36),
    ]

    private static let threads: [Commonplace.Thread] = [
        .init(id: "truth", title: "Truth as something we need, not something we find", note: """
        Marcus Aurelius and Socrates both take it as given that the truth is good for you. “I seek the truth by which no man was ever injured,” says the one. “The unexamined life is not worth living,” says the other. Neither stops to ask why anyone should want it. It would be like asking why anyone should want to be well.

        Nietzsche stops. “Granted that we want the truth: why not rather untruth?” A few sections on he says what he would ask instead: not whether an opinion is false, but how far it is “life-furthering, life-preserving.” Truth becomes something we keep because we can’t live without it, which is a stranger reason than Marcus would have accepted.

        Dostoevsky’s elder is the one who makes Nietzsche pay for this. The man who “listens to his own lie” gets no livelier life out of it. He loses the power to tell, then his respect for himself, then everyone. You wrote beside Nietzsche that nobody had checked. Zossima believes he has, and what stays open is whether he found a law or only a warning.
        """, passages: ["me-convince", "pl-unexamined", "bg-untruth", "bg-falseness", "bk-lie", "bg-salt"], updated: .now.addingTimeInterval(-7200)),
        .init(id: "self", title: "The one who says I may not be the one who acts", note: """
        Nietzsche takes the smallest word in philosophy away from it: “a thought comes when ‘it’ wishes, and not when ‘I’ wish.” Ahab got there first, and in agony. “Is it I, God, or who, that lifts this arm?” What is a point of grammar for one is the whole of a life for the other.

        Two more passages say what the I does with its time, if it isn’t in charge. It takes the credit and it covers up. Memory reports, pride objects, and “eventually—the memory yields.” A philosopher does the same at length, and calls the result a system, when it is “a species of involuntary and unconscious autobiography.”

        You asked who Nietzsche can be arguing with if thinking just happens. It is the right question, and Ahab is a better answer to it than anything in Nietzsche. He knows all this, and goes on saying I.
        """, passages: ["bg-it", "md-who", "bg-memory", "bg-confession"], updated: .now.addingTimeInterval(-86400 * 3), seen: true),
        .init(id: "gaze", title: "You become what you keep looking at", note: """
        Marcus Aurelius writes that “the soul is dyed by the thoughts,” and he means it as good news. Choose what you think about and the colour takes.

        Nietzsche has the same dye and a darker vat: “if thou gaze long into an abyss, the abyss will also gaze into thee.” Ishmael learns it at the helm, staring into the fire until he has turned the ship around without knowing it. “There is a wisdom that is woe,” he decides, “but there is a woe that is madness.”

        None of them says to look away for good. What they leave you with is how long, and who is steering meanwhile.
        """, passages: ["me-dyed", "bg-abyss", "md-woe"], updated: .now.addingTimeInterval(-86400 * 6), seen: true),
        .init(id: "silence", title: "The best map leaves out the true places", note: """
        Wittgenstein draws the line twice. First around the reader: “The limits of my language mean the limits of my world.” Then across the page, where the book stops: “Whereof one cannot speak, thereof one must be silent.” It reads like a door closing.

        Melville is standing on the other side of it. Queequeg’s island “is not down in any map; true places never are.” The map isn’t wrong. It is complete, and the one thing you care about is missing, which is just what Wittgenstein admits when he says that with every scientific question answered “the problems of life have still not been touched at all.”

        Socrates would call this the place to begin and not the place to end, since “philosophy begins in wonder.” Whether wonder ever crosses the line, or only shows you where it runs, none of them says.
        """, passages: ["tr-limits", "tr-silent", "md-map", "tr-problems", "pl-wonder"], updated: .now.addingTimeInterval(-86400 * 9), seen: true),
        .init(id: "present", title: "Death takes nothing but the present", note: """
        Marcus Aurelius does it as arithmetic. “The present is the only thing of which a man can be deprived,” so the longest life and the shortest lose the same. Wittgenstein does it as grammar. “Death is not an event of life,” and so “he lives eternally who lives in the present.” Seventeen centuries apart, they arrive at the same afternoon.

        Socrates has just been condemned, and makes neither argument. “I to die, and you to live. Which is better God only knows.” He is the only one of the three with an appointment, and the only one who leaves the question standing.
        """, passages: ["me-present", "tr-death", "pl-departure"], updated: .now.addingTimeInterval(-86400 * 15), seen: true),
    ]

    private static let links: [Commonplace.Link] = [
        .init(a: "me-convince", b: "bg-untruth", why: "Marcus says the truth never injured anyone. Nietzsche asks who told him."),
        .init(a: "me-convince", b: "pl-unexamined", why: "Both would sooner be corrected than comfortable. Socrates says what the comfort costs."),
        .init(a: "pl-unexamined", b: "bg-untruth", why: "Socrates would not live without asking. Nietzsche turns the question on the asking."),
        .init(a: "bg-untruth", b: "bg-falseness", why: "The second passage is Nietzsche’s own answer to the first: some untruths keep us alive."),
        .init(a: "bg-falseness", b: "bk-lie", why: "Nietzsche asks how far a false opinion can keep you alive. Zossima describes the life it keeps."),
        .init(a: "bg-memory", b: "bk-lie", why: "Pride edits memory once in Nietzsche. In Zossima the edit is repeated until nothing true is left to edit."),
        .init(a: "bg-it", b: "md-who", why: "Nietzsche doubts there is an I behind the thought. Ahab doubts there is one behind the arm."),
        .init(a: "md-who", b: "bg-memory", why: "Ahab can’t say who acts. Nietzsche says who takes the credit."),
        .init(a: "bg-abyss", b: "me-dyed", why: "One law from two sides: whatever you attend to gets into you."),
        .init(a: "bg-abyss", b: "md-woe", why: "Nietzsche warns against staring. Ishmael has just done it, with the ship in his hands."),
        .init(a: "tr-silent", b: "md-map", why: "Each points at something true that our best instrument leaves out."),
        .init(a: "tr-limits", b: "tr-silent", why: "The limit is drawn first around the speaker, then around what is said."),
        .init(a: "tr-problems", b: "pl-wonder", why: "Wonder is what is left over when Wittgenstein’s questions have all been answered."),
        .init(a: "me-present", b: "tr-death", why: "Marcus counts what death can take and Wittgenstein says where it isn’t. Both leave you with today."),
        .init(a: "tr-death", b: "pl-departure", why: "Wittgenstein closes the question by its grammar. Socrates, who has to go, leaves it open."),
        .init(a: "pl-shadows", b: "md-mask", why: "Ahab sees what Plato’s prisoners see, a wall with something behind it. Plato would have him turn around. He means to break through."),
        .init(a: "bk-love", b: "bk-hell", why: "Hell, for Zossima, is love in dreams once it is too late to act on it."),
    ]

    static func fill(_ library: Library, _ book: Commonplace, upTo count: Int) async {
        while library.items.isEmpty || !library.shelf.arriving.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
        for name in Set(picks.map(\.book)) {
            guard let was = library.items.first(where: { $0.title.hasPrefix(name) }) else { print("marks: no \(name)"); continue }
            let reader = Reader(was, library: library)
            await read(reader)
            var item = library.item(was.id) ?? was
            item.opened = was.opened; item.place = was.place; item.progress = was.progress
            item.marks = picks.filter { $0.book == name }.compactMap { p in
                guard let hit = reader.find(p.words).last else { print("marks: not found", p.id); return nil }
                // Search finds words. Take in the punctuation that belongs to them.
                let all = reader.text[hit.section].text as NSString
                var start = hit.start, end = hit.end
                while start > 0, "“‘".contains(all.substring(with: NSRange(location: start - 1, length: 1))), p.words.hasPrefix("“") { start -= 1 }
                while end < all.length, let c = p.words.last, !c.isLetter, all.substring(with: NSRange(location: end, length: 1)).allSatisfy({ ".,?!;:”’".contains($0) }) { end += 1 }
                return .init(id: p.id, thought: p.thought, section: hit.section, start: start, end: end, text: all.substring(with: NSRange(location: start, length: end - start)), talk: p.asked != nil, date: .now.addingTimeInterval(-86400 * p.days))
            }
            for (p, m) in picks.compactMap({ p in item.marks.first { $0.id == p.id }.map { (p, $0) } }) {
                guard let asked = p.asked else { continue }
                let turn: JSON = ["id": "sample", "you": true, "text": asked, "failed": false, "spoken": false, "passage": ["section": m.section, "start": m.start, "end": m.end, "text": m.text]]
                try? JSONSerialization.data(withJSONObject: [turn]).write(to: item.folder.appending(path: "talk.json"))
            }
            if count > picks.count {
                let more = (count - picks.count) / 6 + 1, sentences = reader.text.enumerated().flatMap { i, s in
                    s.text.matches(of: /[A-Z][^.!?\n]{30,420}[.!?]/).map { m in Item.Mark(section: i, start: s.text.utf16.distance(from: s.text.startIndex, to: m.startIndex), end: s.text.utf16.distance(from: s.text.startIndex, to: m.endIndex), text: String(m.0)) }
                }
                for (n, i) in stride(from: 0, to: sentences.count, by: max(1, sentences.count / more)).enumerated() { var m = sentences[i]; m.date = .now.addingTimeInterval(-3600 * Double(n * 9 + item.title.count)); item.marks.append(m) }
            }
            library.save(item)
        }
        let all = Set(picks.map(\.id))
        book.rewrite { $0 = .init(threads: threads, links: links, woven: all) }
    }

    /// A book has no text to search until its pages have been laid out once, so do that out of sight.
    private static func read(_ reader: Reader) async {
        await reader.loaded()
        guard reader.text.isEmpty, let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        let view = reader.pages.view
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
        window.insertSubview(view, at: 0)
        reader.pages.arrange(Look(), Sheet())
        for _ in 0..<400 where reader.text.isEmpty { try? await Task.sleep(for: .milliseconds(150)) }
        view.removeFromSuperview()
    }
}
#endif
