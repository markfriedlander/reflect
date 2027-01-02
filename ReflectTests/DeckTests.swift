// ========== BLOCK 1: DeckTests - START ==========
//
//  DeckTests.swift
//  ReflectTests
//
//  The deck and the mix, on the real library. Needs no screen, so
//  Tools/deck_check.sh also runs these on the Mac in a few seconds.
//

import Foundation
import Testing
#if canImport(Reflect)
@testable import Reflect
#endif

struct DeckTests {
    private let library = curatedPrompts
    private var all: Int { library.count }

    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let name = "DeckTests.\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        try body(d)
    }

    /// Deals `n` cards, opening the saved deck afresh every `relaunch` cards.
    private func deal(_ n: Int, from cards: [PromptCard], in d: UserDefaults, relaunch: Int = .max) -> [PromptCard] {
        var deck = Deck(library: cards, defaults: d)
        var out: [PromptCard] = []
        for i in 0..<n {
            if i > 0, i % relaunch == 0 { deck = Deck(library: cards, defaults: d) }
            out.append(deck.deal(avoiding: out.last?.primaryMove))
        }
        return out
    }

    @Test func everyCardOnceBeforeAnyRepeat() throws {
        #expect(Set(library.map(\.text)).count == library.count)
        try withDefaults { d in
            #expect(Set(deal(all, from: library, in: d)) == Set(library))
        }
    }

    @Test func keepsItsPlaceAcrossLaunches() throws {
        try withDefaults { d in
            #expect(Set(deal(all, from: library, in: d, relaunch: 7)) == Set(library))
        }
    }

    @Test func reshuffleRestsTheLastThirty() throws {
        for _ in 0..<20 {
            try withDefaults { d in
                let texts = deal(2 * all, from: library, in: d, relaunch: 50).map(\.text)
                #expect(Set(texts[all...]).count == all)
                #expect(Array(texts[..<all]) != Array(texts[all...]))
                for i in 1..<texts.count {
                    #expect(!texts[max(0, i - 30)..<i].contains(texts[i]))
                }
            }
        }
    }

    @Test func rarelyTheSameMoveTwice() throws {
        try withDefaults { d in
            let moves = deal(10 * all, from: library, in: d).map(\.primaryMove)
            let same = zip(moves, moves.dropFirst()).filter { $0 == $1 }.count
            #expect(same <= 30) // only when a deck's last few cards leave no choice
        }
    }
}
// ========== BLOCK 1: DeckTests - END ==========

// ========== BLOCK 2: changed libraries and the mix - START ==========
extension DeckTests {
    @Test func copesWithAChangedLibrary() throws {
        try withDefaults { d in
            let old = Array(library.prefix(200))
            let first = deal(120, from: old, in: d)
            let new = Array(library.dropFirst(20)) // 20 gone, the rest added
            let rest = deal(new.count - first.filter(new.contains).count, from: new, in: d)
            #expect(Set(rest).isDisjoint(with: first))
            #expect(Set(rest).union(first.filter(new.contains)) == Set(new))
        }
    }

    @Test func unreadableDataMeansAFreshShuffle() throws {
        for junk in [Data("not a deck".utf8), Data(), Data(#"{"undealt":[1]}"#.utf8)] {
            try withDefaults { d in
                d.set(junk, forKey: Deck.storageKey)
                #expect(Set(deal(all, from: library, in: d)) == Set(library))
            }
        }
    }

    @Test func twoToFiveDeckCardsBetweenGeneratedOnes() throws {
        try withDefaults { d in
            var dealer = Dealer(deck: Deck(library: library, defaults: d))
            let line = (0..<500).map { i in dealer.next { PromptCard("made \(i)", .time) }.isGenerated }
            #expect(line.first == false)
            let gaps = line.split(separator: true, omittingEmptySubsequences: false).dropFirst().dropLast().map(\.count)
            #expect(Set(gaps) == [2, 3, 4, 5])
            #expect((85...140).contains(line.filter { $0 }.count)) // about two in nine
        }
    }

    @Test func neverWaitsForAGeneratedCard() throws {
        try withDefaults { d in
            var dealer = Dealer(deck: Deck(library: library, defaults: d))
            let none = (0..<all).map { _ in dealer.next { nil } }
            #expect(none.allSatisfy { !$0.isGenerated })
            #expect(Set(none.map(\.card)) == Set(library))
            #expect(dealer.next { PromptCard("made", .time) }.isGenerated) // as soon as one is ready
        }
    }
}
// ========== BLOCK 2: changed libraries and the mix - END ==========
