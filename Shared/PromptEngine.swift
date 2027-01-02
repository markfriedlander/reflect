// ========== BLOCK 4: PromptEngine.swift - START ==========
//
//  PromptEngine.swift
//  Reflect: Creative Sparks
//
//  The single source of truth for "what prompt do I show next?"
//
//  Selection rules (Deck.swift):
//   1. The library is a shuffled deck: every card once before any repeats,
//      remembered between launches.
//   2. After each generated card come two to five from the deck, then the next
//      generated one if it is waiting. Silent: the user never knows which.
//   3. Deck cards avoid the same primaryMove as the prompt just shown, where
//      the remaining cards allow it.
//
//  Views call `next()` and receive a String. They do not know about
//  AFM, the deck, moves, or any of the machinery. The prompt is the product.
//

import Foundation
import Observation
import os

@MainActor
@Observable
final class PromptEngine {

    private static let log = Logger(subsystem: "com.MarkFriedlander.Reflect", category: "engine")

    private let curatedTexts: Set<String>
    private let afm: AFMPromptGenerator
    private var dealer: Dealer
    private var recentMoves: [Move] = []
    private var shownCount = 0

    init() {
        curatedTexts = Set(curatedPrompts.map(\.text))
        afm = AFMPromptGenerator()
        dealer = Dealer(deck: Deck(library: curatedPrompts))
    }

    /// Returns the next prompt's text and triggers AFM buffer refill in the
    /// background. Safe to call from any view event.
    func next() -> String {
        let (prompt, isGenerated) = dealer.next(generated: afm.takeNext)
        shownCount += 1
        recentMoves = Array((recentMoves + prompt.moves.prefix(1)).suffix(3))
        Self.log.info("card #\(self.shownCount) [\(isGenerated ? "afm" : "curated", privacy: .public)] [\(prompt.primaryMove?.rawValue ?? "?", privacy: .public)] \(prompt.text, privacy: .public) (deck \(self.dealer.deck.undealtCount) left)")
        afm.refillIfNeeded(avoidingMoves: recentMoves, avoidingTexts: curatedTexts)
        return prompt.text
    }
}
// ========== BLOCK 4: PromptEngine.swift - END ==========
