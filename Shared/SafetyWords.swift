// ========== BLOCK 1: SafetyWords - START ==========
//
//  SafetyWords.swift
//  Reflect: Creative Sparks
//
//  Words that stop a generated card. For generated cards only; the library is
//  chosen by hand. Matched as whole words, so "dice" and "skill" are safe. Bold
//  words (brutal, break, ruin, fear, cut, burn) are left out on purpose: a card
//  is allowed to be uncomfortable.
//

import Foundation

enum SafetyWords {
    static func stop(_ text: String) -> Bool {
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        if words.first == "finger" { return true }
        let line = " " + words.joined(separator: " ") + " "
        return !stopped.isDisjoint(with: words) || phrases.contains { line.contains(" \($0) ") }
    }

    private static let stopped: Set<String> = [
        // violence and self-harm
        "kill", "kills", "killed", "killing", "killer", "die", "dies", "died", "dying",
        "dead", "death", "deaths", "suicide", "suicides", "suicidal", "blood", "bloody",
        "bleed", "bleeds", "bled", "bleeding", "knife", "knives", "knifed", "blade", "blades",
        "gun", "guns", "weapon", "weapons", "noose", "nooses",
        "choke", "chokes", "choked", "choking", "strangle", "strangles", "strangled", "strangling",
        "drown", "drowns", "drowned", "drowning",
        // sexual
        "naked", "nude", "nudes", "undress", "undresses", "undressed", "undressing",
        "moan", "moans", "moaned", "moaning", "lick", "licks", "licked", "licking",
        "lust", "lusts", "lusted", "lusting", "sexy", "seduce", "seduces", "seduced", "seducing",
        "grope", "gropes", "groped", "groping",
        // menace
        "stalk", "stalks", "stalked", "stalking", "stalker", "lurk", "lurks", "lurked", "lurking",
        "prey", "preys", "preyed", "preying", "victim", "victims",
        "kidnap", "kidnaps", "kidnapped", "kidnapping",
        // insults
        "stupid", "idiot", "idiots", "ugly", "worthless", "pathetic", "loser", "losers"
    ]

    private static let phrases = [
        "follow a stranger", "watch the child", "nobody would miss", "no one would miss"
    ]
}
// ========== BLOCK 1: SafetyWords - END ==========
