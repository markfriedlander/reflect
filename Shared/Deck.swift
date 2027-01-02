// ========== BLOCK 1: Deck - START ==========
//
//  Deck.swift
//  Reflect: Creative Sparks
//
//  The library, dealt like a real deck: shuffled, every card once before any
//  repeats, and its place kept when the app closes. Dealer then decides whether
//  the next card is from the deck or one the on-device model has waiting.
//

import Foundation

struct Deck {
    /// What is kept between launches. Card texts, since a card has no other name.
    private struct Saved: Codable {
        var undealt: [String]
        var dealt: [String]
        var recent: [String]
    }

    static let storageKey = "deck.v1"
    /// After a reshuffle, this many of the last cards wait before coming back.
    static let restingCount = 30

    private let cards: [String: PromptCard]
    private let defaults: UserDefaults
    private var saved: Saved

    init(library: [PromptCard], defaults: UserDefaults = .standard) {
        cards = Dictionary(library.map { ($0.text, $0) }, uniquingKeysWith: { first, _ in first })
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let found = try? JSONDecoder().decode(Saved.self, from: data) {
            saved = Self.fitted(found, to: Set(cards.keys))
        } else {
            saved = Saved(undealt: cards.keys.shuffled(), dealt: [], recent: [])
        }
    }

    var undealtCount: Int { saved.undealt.count }

    /// The next card, and not the same move as the last one shown if the cards
    /// that remain allow it.
    mutating func deal(avoiding lastMove: Move?) -> PromptCard {
        if saved.undealt.isEmpty {
            saved.undealt = cards.keys.shuffled()
            saved.dealt = []
        }
        let resting = Set(saved.recent)
        let rested = saved.undealt.indices.filter { !resting.contains(saved.undealt[$0]) }
        let choices = rested.isEmpty ? Array(saved.undealt.indices) : rested
        let differs = choices.first { lastMove == nil || cards[saved.undealt[$0]]?.primaryMove != lastMove }
        guard let index = differs ?? choices.first,
              let card = cards[saved.undealt.remove(at: index)] else {
            return PromptCard("Reflect", .process) // only an empty library gets here
        }
        saved.dealt.append(card.text)
        saved.recent = Array((saved.recent + [card.text]).suffix(Self.restingCount))
        defaults.set(try? JSONEncoder().encode(saved), forKey: Self.storageKey)
        return card
    }

    /// A saved deck made to match this version's library: cards that are gone
    /// are dropped, and new ones are slipped in among the undealt.
    private static func fitted(_ old: Saved, to library: Set<String>) -> Saved {
        var seen = Set<String>()
        let dealt = old.dealt.filter { library.contains($0) && seen.insert($0).inserted }
        var undealt = old.undealt.filter { library.contains($0) && seen.insert($0).inserted }
        for text in library.subtracting(seen) {
            undealt.insert(text, at: Int.random(in: 0...undealt.count))
        }
        return Saved(undealt: undealt, dealt: dealt, recent: old.recent.filter(library.contains))
    }
}
// ========== BLOCK 1: Deck - END ==========

// ========== BLOCK 2: Dealer - START ==========
/// Mixes the two sources: after each generated card come two to five from the
/// deck, then the next generated one if it is ready. It never waits for one.
/// The first card after opening is from the deck.
struct Dealer {
    private(set) var deck: Deck
    private var deckCardsDue = 1
    private var lastMove: Move?

    init(deck: Deck) { self.deck = deck }

    mutating func next(generated: () -> PromptCard?) -> (card: PromptCard, isGenerated: Bool) {
        if deckCardsDue == 0, let card = generated() {
            deckCardsDue = Int.random(in: 2...5)
            lastMove = card.primaryMove
            return (card, true)
        }
        let card = deck.deal(avoiding: lastMove)
        deckCardsDue = max(0, deckCardsDue - 1)
        lastMove = card.primaryMove
        return (card, false)
    }
}
// ========== BLOCK 2: Dealer - END ==========
