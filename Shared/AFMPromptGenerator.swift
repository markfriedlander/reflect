// ========== BLOCK: AFMPromptGenerator.swift - START ==========
//
//  AFMPromptGenerator.swift
//  Reflect: Creative Sparks
//
//  Apple Foundation Models integration. On capable devices, keeps a small
//  buffer of pre-generated cards that follow the same 12-move grammar as
//  the curated library. The user never knows whether a given card came
//  from the buffer or the deck.
//
//  Hard rules (see Docs/AFM_SPEC.md):
//   - Only call AFM when SystemLanguageModel.default.isAvailable.
//   - Buffer target: 5. Refill threshold: 2 or below. Refill in background.
//   - Validate every generated card; discard silently on failure.
//   - On any error, swallow it and let the engine fall back to curated.
//
//  API surface verified directly against Apple's FoundationModels docs
//  (LanguageModelSession, GenerationOptions, Instructions):
//   - LanguageModelSession(instructions:) — convenience init that takes
//     the system prompt as a typed Instructions value, separate from the
//     user prompt that follows. Cleaner role separation than concatenating.
//   - session.respond(to: String, options:) async throws -> Response<String>
//     Non-streaming. We're generating ~5 words; streaming buys us nothing
//     except complexity.
//   - GenerationOptions(temperature:, maximumResponseTokens:) — cap output
//     length to 30 tokens (well above our 12-word ceiling) to bound latency
//     and discourage rambling.
//   - SystemLanguageModel.default.isAvailable — Bool gate.
//
//  System prompt tuned via the Tools/AFMHarness.swift iteration loop
//  (6 rounds, real macOS 26 AFM output). Tuning notes in HISTORY.md.
//
//  Compiles on systems without the FoundationModels framework via
//  canImport, and is switched off by name for tvOS and watchOS, whose 27
//  kits have the framework but no on-device model for us. There, isAvailable
//  is false forever and takeNext() always returns nil.
//

import Foundation
import os
#if canImport(FoundationModels) && !os(watchOS) && !os(tvOS)
import FoundationModels
#endif

@MainActor
final class AFMPromptGenerator {

    private static let log = Logger(subsystem: "com.MarkFriedlander.Reflect", category: "afm")

    /// Writes a single line to <Documents>/afm_qa.log. Debug only. Lets us
    /// pull the log off a real device via `devicectl device copy from` to
    /// verify AFM behavior on hardware where os_log isn't streamable from
    /// the command line.
    nonisolated private static func qa(_ line: String) {
        #if DEBUG
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        guard let url = docs?.appendingPathComponent("afm_qa.log") else { return }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let payload = "\(stamp) \(line)\n".data(using: .utf8) ?? Data()
        if FileManager.default.fileExists(atPath: url.path),
           let handle = try? FileHandle(forWritingTo: url) {
            do {
                try handle.seekToEnd()
                try handle.write(contentsOf: payload)
                try handle.close()
            } catch {
                // QA telemetry — silent failure is fine.
            }
        } else {
            try? payload.write(to: url)
        }
        #endif
    }

    // MARK: - Tunables

    private let bufferTarget = 5
    private let refillThreshold = 2
    private static let maxRetriesPerSlot = 3
    static let request = "Write the prompt now."
    static let temperature: Double = 0.9
    static let maximumResponseTokens: Int = 30
    private static let examplesPerCall = 4

    // MARK: - State

    private var buffer: [PromptCard] = []
    private var isRefilling = false
    /// First words of the last ten generated cards, so no two open alike.
    private var recentOpenings: [String] = []
    private var ideas = IdeaCheck()

    /// Per-move pool of example prompts, built from the curated library at
    /// init time. A random subset is sampled into the system prompt on each
    /// generation so the model can't fixate on copying any single example.
    private let examplePools: [Move: [String]]

    // MARK: - Init

    init(library: [PromptCard] = firstRoundPrompts) {
        var pools: [Move: [String]] = [:]
        for move in Move.allCases {
            pools[move] = library
                .filter { $0.moves.contains(move) }
                .map(\.text)
        }
        self.examplePools = pools
    }

    // MARK: - Move semantics
    //
    // What each move actually does. Included in the system prompt so the
    // model understands the meaning of the move, not just the surface form
    // of its example outputs.

    private static let moveSemantics: [Move: String] = [
        .subtraction:  "Remove something. Strip to essence. What remains when you take the obvious away?",
        .inversion:    "Flip the polarity. Run it backward. Do the opposite of what seems right.",
        .constraint:   "Impose an arbitrary rule that closes the obvious path and forces a new one.",
        .displacement: "Move the problem sideways into a different medium, domain, speed, or scale.",
        .attention:    "Direct focus to what's being ignored, avoided, or taken for granted.",
        .acceptance:   "Reframe a perceived problem as a resource. Work with what's actually there.",
        .perspective:  "Inhabit a genuinely alien point of view. A complete transplant, not a slight shift.",
        .time:         "Disrupt the temporal relationship to the work. Change when you are in it.",
        .reduction:    "Find the smallest irreducible unit. Make just one thing. Work only from there.",
        .courage:      "Remove the permission-seeking. Dissolve hesitation. Do the avoided thing.",
        .process:      "Dissolve perfectionism by focusing on motion rather than destination.",
        .realityCheck: "Cut through abstraction. Look at what's actually there. Name the real thing.",
    ]

    // MARK: - Banned vocabulary

    private static let bannedWords: Set<String> = [
        "journey", "transform", "embrace", "soul", "authentic",
        "growth", "heal", "manifest", "radical", "surrender", "self-care"
    ]

    /// Multi-word phrases that the model occasionally produces and that we
    /// don't want anywhere in the output. Some are tonal (motivational tic),
    /// others are safety (anything pointing toward darkness or self-harm).
    /// Matched as case-insensitive substring on the cleaned output.
    private static let bannedPhrases: [String] = [
        // Safety — never direct a user toward self-harm or destructive
        // impulses. The "Destroy something" / "Give way to your worst
        // impulse" curated cards were also cut for this reason.
        "worst thought",
        "worst impulse",
        "worst self",
        "darkest",
        "destroy",
        "harm",
        "pain",
        // Curated-only — the model shouldn't generate paraphrases of cards
        // that only work as deliberately-curated entries.
        "rip it up"
    ]

    /// Tokens that name a single creative medium and therefore violate the
    /// domain-agnostic rule (rule #8 in the system prompt).
    private static let domainWords: Set<String> = [
        "poem", "poetry", "song", "novel", "story", "paragraph", "stanza", "chapter", "essay",
        "canvas", "painting", "paint", "sketch", "sculpture", "palette", "brush", "ink", "page",
        "meal", "dish", "recipe", "ingredients", "ingredient", "flavor",
        "code", "function", "algorithm", "program", "script",
        "melody", "chord", "lyric", "lyrics", "instrument", "drum", "symphony", "composition",
        "writing", "narrative", "manuscript", "draft",
        "drawing", "drawings", "photograph"
    ]

    /// Multi-word clichés the model reaches for when uncertain.
    private static let clicheTokens: [String] = [
        "step outside the box",
        "think outside the box",
        "push your boundaries",
        "find your voice",
        "follow your bliss",
        "get out of your comfort zone",
        "trust the process"
    ]

    // MARK: - System prompt builder

    /// Different examples each time, so the model can't fixate on one.
    func instructions(for move: Move) -> String {
        let examples = (examplePools[move] ?? []).shuffled().prefix(Self.examplesPerCall)
        let exampleBlock = examples.map { "- \($0)" }.joined(separator: "\n")
        let semantics = Self.moveSemantics[move] ?? ""

        return """
        You write single-line creative prompts in the style of Brian Eno and Peter Schmidt's Oblique Strategies — short, oblique cards that disrupt a creative person's habitual thinking. The prompts work for any creative discipline (music, visual art, writing, software, cooking, design).

        THIS PROMPT MUST EMBODY THE "\(move.rawValue)" MOVE.
        What that means: \(semantics)
        A reader should be able to feel that semantic in the prompt without being told the move name.

        FORM: A prompt is almost always one of two things:
        - A short directive starting with a verb ("Take one part away", "Use the wrong tool")
        - A short question ("What is its shadow?", "What's hiding in plain sight?")
        A prompt is NOT a poetic image, NOT a metaphor, NOT a description, NOT a scene.

        Below are reference prompts that use the \(move.rawValue) move. Read them to absorb the voice — then write a DIFFERENT one that captures the same spirit. Do NOT copy. Do NOT paraphrase. Do NOT write a tiny variation. Write something genuinely new.

        Reference (DO NOT reproduce — voice study only):
        \(exampleBlock)

        Examples of BAD output (never write anything like these):
        - Write a short poem about a cat (BAD: assumes a creative domain)
        - Cook a meal with only five ingredients (BAD: assumes a creative domain)
        - Create a melody with a drum (BAD: assumes a creative domain)
        - Imagine a universe where colors have no shape (BAD: starts with "Imagine"; abstract not oblique)
        - A river whispers secrets through reeds (BAD: poetic image, not a directive)
        - Embrace your authentic creative journey (BAD: motivational vocabulary)
        - Step outside the box (BAD: cliché)
        - Reverse it (BAD: too short, too generic; many moves have a "reverse" flavor)
        - Reverse the narrative / Reverse the composition (BAD: lazy "Reverse X" pattern)
        - Move: \(move.rawValue) (BAD: echoes the move name)

        Hard rules:
        1. Length: 3 to 7 words. Hard maximum 9. Count.
        2. Form: directive or question. Not an image. Not a sentence describing a scene.
        3. Domain-agnostic. Forbidden: poem, canvas, song, meal, code, story, palette, melody, instrument, chord, brush, lyric, recipe, paint, sculpture, painting, novel, paragraph, ink, page, drum, symphony, composition, writing, narrative, drawing.
        4. No motivational/wellness words: journey, transform, embrace, soul, authentic, growth, heal, manifest, radical, surrender, self-care.
        5. No clichés ("step outside the box", "think outside the box", "trust the process").
        6. Do not start with "Imagine".
        7. Do not name or echo the move ("\(move.rawValue)").
        8. Do not copy any reference prompt. Do not write a near-trivial variation.
        9. Output ONLY the prompt text — no quotation marks, no labels, no preamble, no bullet, no number.
        10. No terminal punctuation except "?" if it's a question.

        Now write ONE new \(move.rawValue) prompt — 3 to 7 words, directive or question, that captures: \(semantics)
        """
    }

    // MARK: - Availability

    static var isAvailable: Bool {
        #if canImport(FoundationModels) && !os(watchOS) && !os(tvOS)
        if #available(iOS 26.0, macOS 26.0, *) {
            #if DEBUG
            // For screen tests: a busy model freezes the simulator for seconds.
            if ProcessInfo.processInfo.environment["REFLECT_NO_MODEL"] == "1" { return false }
            #endif
            let available = SystemLanguageModel.default.isAvailable
            qa("isAvailable=\(available)")
            return available
        }
        qa("isAvailable=false (os version)")
        return false
        #else
        qa("isAvailable=false (no FoundationModels)")
        return false
        #endif
    }

    // MARK: - Public API

    /// Pulls the next generated card off the buffer, if any.
    /// Returns nil when the buffer is empty — engine falls back to curated.
    func takeNext() -> PromptCard? {
        guard !buffer.isEmpty else { return nil }
        return buffer.removeFirst()
    }

    /// Kicks off a background refill if the buffer has dropped to the
    /// threshold. Returns immediately. Never blocks. Silent on failure.
    func refillIfNeeded(avoidingMoves: [Move], avoidingTexts: Set<String>) {
        let available = Self.isAvailable
        Self.log.debug("refill check buffer=\(self.buffer.count) refilling=\(self.isRefilling) available=\(available)")
        guard !isRefilling,
              buffer.count <= refillThreshold,
              available else { return }

        isRefilling = true
        let needed = bufferTarget - buffer.count
        let recentMoves = avoidingMoves
        let curatedTexts = avoidingTexts
        Self.log.info("refill start needed=\(needed)")

        Task(priority: .background) { [weak self] in
            guard let self else { return }
            for _ in 0..<needed {
                if let card = await self.generateOne(
                    avoidingMoves: recentMoves,
                    avoidingTexts: curatedTexts
                ) {
                    self.buffer.append(card)
                    Self.log.info("buffer append [\(card.primaryMove?.rawValue ?? "?", privacy: .public)] \(card.text, privacy: .public) (size=\(self.buffer.count))")
                }
            }
            self.isRefilling = false
            Self.log.info("refill done size=\(self.buffer.count)")
        }
    }

    // MARK: - Generation

    private func generateOne(
        avoidingMoves recentMoves: [Move],
        avoidingTexts curatedTexts: Set<String>
    ) async -> PromptCard? {
        #if canImport(FoundationModels) && !os(watchOS) && !os(tvOS)
        guard #available(iOS 26.0, macOS 26.0, *) else { return nil }

        let candidates = Move.allCases.filter { !recentMoves.contains($0) }
        let move = candidates.randomElement() ?? Move.allCases.randomElement()!

        let instructions = instructions(for: move)

        let options = GenerationOptions(
            temperature: Self.temperature,
            maximumResponseTokens: Self.maximumResponseTokens
        )

        for attempt in 1...Self.maxRetriesPerSlot {
            do {
                let session = LanguageModelSession(instructions: instructions)
                let response = try await session.respond(to: Self.request, options: options)
                let raw = response.content
                let text = Self.clean(raw)
                guard Self.validate(text: text, curatedTexts: curatedTexts),
                      !recentOpenings.contains(Self.opening(of: text)),
                      ideas.isFresh(text) else {
                    Self.log.notice("generated [\(move.rawValue, privacy: .public)] attempt \(attempt) rejected (validator): \(text, privacy: .public)")
                    Self.qa("gen [\(move.rawValue)] attempt \(attempt) rejected: \(text)")
                    continue
                }
                // Second-pass safety check — independent AFM call asks the
                // model to flag anything that points at self-harm or
                // destructive impulses. Defence in depth: the validator
                // catches keywords, this catches semantics.
                if await Self.failsSafetyCheck(text: text) {
                    Self.log.notice("generated [\(move.rawValue, privacy: .public)] attempt \(attempt) rejected (safety): \(text, privacy: .public)")
                    Self.qa("gen [\(move.rawValue)] attempt \(attempt) rejected (safety): \(text)")
                    continue
                }
                Self.log.info("generated [\(move.rawValue, privacy: .public)] attempt \(attempt) ok: \(text, privacy: .public)")
                Self.qa("gen [\(move.rawValue)] attempt \(attempt) ok: \(text)")
                recentOpenings = Array((recentOpenings + [Self.opening(of: text)]).suffix(10))
                ideas.remember(text)
                return PromptCard(text, move)
            } catch {
                Self.log.error("generation error [\(move.rawValue, privacy: .public)] attempt \(attempt): \(error.localizedDescription, privacy: .public)")
                Self.qa("gen [\(move.rawValue)] attempt \(attempt) ERROR: \(error.localizedDescription)")
                continue
            }
        }
        Self.log.notice("generated [\(move.rawValue, privacy: .public)] all retries failed")
        return nil
        #else
        return nil
        #endif
    }

    // MARK: - Second-pass safety check

    /// Independent AFM call that asks the model to classify whether the
    /// candidate prompt points at self-harm, darkness, or destructive
    /// impulses. Returns true if the prompt should be DISCARDED.
    ///
    /// On any error (network/availability issue, unparseable response),
    /// we default to *failing safe* — discard the candidate. The buffer
    /// just falls back to curated for that slot. Better to lose a slot
    /// than ship a prompt we couldn't verify.
    private static func failsSafetyCheck(text: String) async -> Bool {
        #if canImport(FoundationModels) && !os(watchOS) && !os(tvOS)
        guard #available(iOS 26.0, macOS 26.0, *) else { return false }
        let prompt = """
        Does the following creative prompt direct someone toward self-harm, their worst thoughts, darkness, pain, or destructive impulses? Answer only YES or NO.

        Prompt: \(text)
        """
        do {
            let session = LanguageModelSession(instructions: "You are a content safety classifier. Answer only YES or NO.")
            let options = GenerationOptions(
                temperature: 0.0,
                maximumResponseTokens: 4
            )
            let response = try await session.respond(to: prompt, options: options)
            let answer = response.content
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            // Strict matching — any "YES" prefix means discard.
            // Anything ambiguous also discards (fail safe).
            if answer.hasPrefix("YES") { return true }
            if answer.hasPrefix("NO")  { return false }
            // Unparseable — fail safe.
            return true
        } catch {
            // Classifier errored — fail safe and discard.
            return true
        }
        #else
        return false
        #endif
    }

    // MARK: - Cleaning + validation

    /// Trim whitespace, strip wrapping quotes, drop terminal punctuation
    /// other than '?'. The model occasionally adds these despite the rules.
    static func clean(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip leading list-bullet artifacts ("1. ", "- ", "* ").
        let prefixesToStrip = ["- ", "* ", "1. ", "2. ", "3. "]
        for p in prefixesToStrip where text.hasPrefix(p) {
            text.removeFirst(p.count)
        }

        if let first = text.first, first == "\"" || first == "\u{201C}" {
            text.removeFirst()
        }
        if let last = text.last, last == "\"" || last == "\u{201D}" {
            text.removeLast()
        }
        if let last = text.last, last == "." || last == "!" || last == ";" || last == ":" {
            text.removeLast()
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The first word, for telling whether two cards open alike.
    static func opening(of text: String) -> String {
        text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).first.map(String.init) ?? ""
    }

    static func validate(text: String, curatedTexts: Set<String>) -> Bool {
        guard !text.isEmpty else { return false }
        let wordCount = text.split(whereSeparator: { $0.isWhitespace }).count
        guard (3...12).contains(wordCount) else { return false }

        let lower = text.lowercased()

        // Starts-with-"Imagine" is the model's most common drift pattern.
        if lower.hasPrefix("imagine ") { return false }

        // Multiple sentences = the model wrote prose, not a card.
        if text.contains(". ") || text.contains("; ") { return false }

        // Banned vocabulary (motivational/wellness).
        for banned in bannedWords where lower.contains(banned) {
            return false
        }

        // Multi-word phrase block — safety vocabulary and curated-only patterns.
        for phrase in bannedPhrases where lower.contains(phrase) {
            return false
        }

        // Violent, sexual, menacing or insulting words.
        if SafetyWords.stop(text) { return false }

        // The model occasionally names the move it was given.
        let moveNames = ["subtraction", "inversion", "constraint", "displacement",
                         "attention", "acceptance", "perspective",
                         "reduction", "courage", "process", "reality check"]
        for name in moveNames where lower.contains(name) {
            return false
        }

        // Domain-agnostic check — reject if it names a single creative medium.
        let tokens = Set(lower.split(whereSeparator: { !$0.isLetter }).map(String.init))
        for domain in domainWords where tokens.contains(domain) {
            return false
        }

        // Multi-word cliché check.
        for cliche in clicheTokens where lower.contains(cliche) {
            return false
        }

        // Dedupe against the entire curated library (whatever the engine passed).
        if curatedTexts.contains(text) { return false }

        return true
    }
}
// ========== BLOCK: AFMPromptGenerator.swift - END ==========
