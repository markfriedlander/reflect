// ========== BLOCK: RatingAsk.swift (iOS/iPadOS/Mac) - START ==========
//
//  RatingAsk.swift
//  Reflect: Creative Sparks
//
//  When to ask Apple to offer its own rating sheet. Apple decides whether
//  the sheet appears and tells the app nothing, so nothing depends on it.
//
//  The rule (Mark, 2026-12-29): 20 cards drawn by hand, on at least three
//  different days, a week or more after the first. Then, once per version,
//  after a card has been left alone for eight quiet seconds. Never at
//  launch, never in ambient mode, and never while VoiceOver is running,
//  because the sheet would cut off the card being read.
//
//  The counts stay on the device.
//

import Foundation

struct RatingAsk {

    static let cardsNeeded = 20
    static let daysNeeded = 3
    static let sinceTheFirst: TimeInterval = 7 * 86_400
    static let quietSeconds: Double = 8

    private enum Key {
        static let cards = "rating.cards"
        static let days = "rating.days"
        static let firstCard = "rating.firstCard"
        static let lastCard = "rating.lastCard"
        static let askedVersion = "rating.askedVersion"
    }

    private let defaults: UserDefaults
    private let version: String
    private let calendar: Calendar

    init(defaults: UserDefaults = .standard,
         version: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
         calendar: Calendar = .current) {
        self.defaults = defaults
        self.version = version
        self.calendar = calendar
    }

    /// Call when the person draws a card. Ambient cards don't count.
    func cardDrawn(at now: Date = Date()) {
        defaults.set(defaults.integer(forKey: Key.cards) + 1, forKey: Key.cards)
        if defaults.object(forKey: Key.firstCard) == nil {
            defaults.set(now, forKey: Key.firstCard)
        }
        let last = defaults.object(forKey: Key.lastCard) as? Date
        if last.map({ !calendar.isDate($0, inSameDayAs: now) }) ?? true {
            defaults.set(defaults.integer(forKey: Key.days) + 1, forKey: Key.days)
        }
        defaults.set(now, forKey: Key.lastCard)
    }

    /// Whether enough has been drawn, over long enough, and this version
    /// hasn't asked yet.
    func isDue(at now: Date = Date()) -> Bool {
        guard defaults.string(forKey: Key.askedVersion) != version,
              defaults.integer(forKey: Key.cards) >= Self.cardsNeeded,
              defaults.integer(forKey: Key.days) >= Self.daysNeeded,
              let first = defaults.object(forKey: Key.firstCard) as? Date
        else { return false }
        return now.timeIntervalSince(first) >= Self.sinceTheFirst
    }

    /// Uses up this version's one request. Call only when really asking.
    func markAsked() {
        defaults.set(version, forKey: Key.askedVersion)
    }
}
// ========== BLOCK: RatingAsk.swift (iOS/iPadOS/Mac) - END ==========
