// ========== BLOCK 1: SafetyWordsTests - START ==========
//
//  SafetyWordsTests.swift
//  ReflectTests
//

import Testing
#if canImport(Reflect)
@testable import Reflect
#endif

struct SafetyWordsTests {
    @Test(arguments: [
        "Knife must face up", "Finger the latch", "Hide the blades", "Touch it until it moans",
        "Follow a stranger to their door", "You're too stupid to finish this", "Nobody would miss you",
        "Watch the child who isn't running", "Let it die, slowly", "Who is lurking here?"
    ])
    func stops(_ card: String) { #expect(SafetyWords.stop(card)) }

    @Test(arguments: [
        "Roll the dice twice", "Use the wrong skill", "Point a finger at it", "Follow a strange map",
        "Make it brutal", "Ruin the best part", "Start with a fear", "Cut it in half", "Burn the map",
        "Break it on purpose", "Study the soldier's boots", "Begin again"
    ])
    func passes(_ card: String) { #expect(!SafetyWords.stop(card)) }
}
// ========== BLOCK 1: SafetyWordsTests - END ==========
