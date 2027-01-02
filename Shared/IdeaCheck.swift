// ========== BLOCK 1: IdeaCheck - START ==========
//
//  IdeaCheck.swift
//  Reflect: Creative Sparks
//
//  Tells whether a generated card repeats an idea from the last few. Left
//  alone, the on-device model returns to silence, edges and weight again and
//  again. Two cards share an idea if they share a main word, or if each has a
//  word from the same family below.
//

import Foundation
import NaturalLanguage

struct IdeaCheck {
    /// How many generated cards back to look.
    static let window = 20

    private var recent: [Set<String>] = []

    func isFresh(_ text: String) -> Bool {
        let ideas = Self.ideas(in: text)
        return recent.allSatisfy { $0.isDisjoint(with: ideas) }
    }

    mutating func remember(_ text: String) {
        recent = Array((recent + [Self.ideas(in: text)]).suffix(Self.window))
    }

    /// The card's main words in their plain form ("bleeds" is "bleed"), with a
    /// word from a family replaced by that family's number.
    private static func ideas(in text: String) -> Set<String> {
        let text = text.lowercased()
        let all = text.startIndex..<text.endIndex
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = text
        tagger.setLanguage(.english, range: all)
        var found = Set<String>()
        tagger.enumerateTags(in: all, unit: .word, scheme: .lemma,
                             options: [.omitWhitespace, .omitPunctuation]) { tag, range in
            let word = String(text[range])
            let forms = [word, tag?.rawValue ?? word]
            if !smallWords.isDisjoint(with: forms) { return true }
            if let family = families.firstIndex(where: { !$0.isDisjoint(with: forms) }) {
                found.insert("family \(family)")
            } else if everydayVerbs.isDisjoint(with: forms) {
                found.insert(forms[1])
            }
            return true
        }
        return found
    }
}
// ========== BLOCK 1: IdeaCheck - END ==========

// ========== BLOCK 2: word lists - START ==========
extension IdeaCheck {
    private static let families: [Set<String>] = [
        // quiet and sound
        ["silence", "silent", "still", "stillness", "quiet", "quietly", "hum",
         "noise", "noisy", "echo", "pulse", "sound", "listen", "loud", "loudest",
         "hear", "whisper", "static", "rhythm", "beat", "heartbeat", "frequency",
         "vibration", "signal", "volume", "mute", "tone", "breath", "breathe",
         "pause"],
        // weight
        ["weight", "weightless", "heavy", "heaviness", "gravity", "glide", "float",
         "drift", "lift"],
        // edges and surfaces
        ["edge", "surface", "layer", "outline", "border", "margin", "boundary",
         "outer", "outermost", "frame", "skin", "visible"],
        // absence
        ["absence", "absent", "gap", "empty", "emptiness", "void", "missing",
         "nothing", "hollow", "space"],
        // time
        ["time", "clock", "timeline", "second", "moment", "minute", "hour",
         "yesterday", "tomorrow", "past", "future", "backward"],
        // beginnings and ends
        ["begin", "beginning", "start", "first", "opening", "end", "ending",
         "finish", "last"],
        // light and dark
        ["shadow", "light", "dark", "darkness", "night", "daylight", "sun",
         "color", "colour"]
    ]

    /// Too common in cards to count as an idea. The first-word check covers these.
    private static let everydayVerbs: Set<String> = [
        "remove", "strip", "discard", "take", "away", "eliminate", "erase",
        "extract", "subtract", "detach", "disconnect", "unplug", "cut", "drop",
        "delete", "ignore", "forget", "release", "reject", "abandon", "shift",
        "rotate", "turn", "move", "flip", "reverse", "reconfigure", "rearrange",
        "pivot"
    ]

    private static let smallWords: Set<String> = [
        "a", "an", "the", "it", "its", "to", "of", "in", "into", "on", "from",
        "for", "with", "without", "as", "at", "by", "and", "or", "but", "then",
        "than", "that", "this", "is", "are", "was", "be", "being", "been", "do",
        "does", "did", "what", "which", "who", "where", "when", "how", "why",
        "you", "your", "yours", "would", "could", "can", "not", "no", "if", "let",
        "until", "before", "after", "through", "inside", "under", "over", "out",
        "up", "down", "off", "one", "all", "own", "there", "them", "they", "have",
        "has", "had", "use", "make", "so", "just", "only", "between", "about"
    ]
}
// ========== BLOCK 2: word lists - END ==========
