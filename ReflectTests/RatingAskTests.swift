//
//  RatingAskTests.swift
//  ReflectTests
//
//  The rating rule, tested with pretend dates and its own storage.
//

import Foundation
import Testing
@testable import Reflect

// ========== BLOCK 1: RatingAskTests - START ==========
struct RatingAskTests {
    private static let day: TimeInterval = 86_400
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    /// A fresh rule that has seen `cards` cards on each of the given days.
    private func rule(version: String = "2.5", cards: Int, onDays days: [Double],
                      in defaults: UserDefaults) -> RatingAsk {
        let rule = RatingAsk(defaults: defaults, version: version)
        for day in days {
            for _ in 0..<cards { rule.cardDrawn(at: start + day * Self.day) }
        }
        return rule
    }

    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let suite = "rating-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults)
    }

    @Test func neverOnAFirstVisit() throws {
        try withDefaults { d in
            #expect(!RatingAsk(defaults: d, version: "2.5").isDue(at: start))
            #expect(!rule(cards: 100, onDays: [0], in: d).isDue(at: start + 30 * Self.day))
        }
    }

    @Test func needsTwentyCards() throws {
        try withDefaults { d in
            let r = rule(cards: 6, onDays: [0, 4, 8], in: d) // 18
            #expect(!r.isDue(at: start + 8 * Self.day))
            r.cardDrawn(at: start + 8 * Self.day)
            r.cardDrawn(at: start + 8 * Self.day)
            #expect(r.isDue(at: start + 8 * Self.day))
        }
    }

    @Test func needsAWeek() throws {
        try withDefaults { d in
            let r = rule(cards: 10, onDays: [0, 1, 2], in: d)
            #expect(!r.isDue(at: start + 6.9 * Self.day))
            #expect(r.isDue(at: start + 7 * Self.day))
        }
    }

    @Test func oncePerVersion() throws {
        try withDefaults { d in
            let r = rule(cards: 10, onDays: [0, 4, 8], in: d)
            let later = start + 9 * Self.day
            r.markAsked()
            #expect(!r.isDue(at: later))
            #expect(RatingAsk(defaults: d, version: "2.6").isDue(at: later))
        }
    }
}
// ========== BLOCK 1: RatingAskTests - END ==========
