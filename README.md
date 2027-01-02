# Reflect: Creative Sparks

A minimal creative prompt app for iPhone, iPad, Mac, Apple Watch, and Apple TV — in the spirit of Brian Eno and Peter Schmidt's *Oblique Strategies*. Free, open source (MIT), zero network, zero accounts, zero analytics. **The prompt is the product.**

The app is live on the App Store as a single Universal Purchase listing: [Reflect: Creative Sparks](https://apps.apple.com/us/app/reflect-creative-sparks/id6745411935).

This README is for developers reading the source. If you're here to use the app, the App Store link is what you want.

---

## What it does

Reflect displays one creative prompt at a time, centered on a black screen. Tap (or wait, on TV) for the next one. That's the whole UI. The prompts are short, oblique, and lateral — not directive, not self-helpy. Each one is tagged with one of twelve **structural moves** (Subtraction, Inversion, Constraint, Displacement, Attention, Acceptance, Perspective, Time, Reduction, Courage, Process, Reality Check), and the engine avoids serving the same move back-to-back so the obliqueness keeps surprising you.

On capable devices (iOS 26 or later, with Apple Intelligence turned on), a small buffer of **Apple Foundation Models**–generated prompts is mixed in transparently. The user never knows which source a given card came from. On every other device, the curated library is the complete experience.

---

## Architecture

```
Reflect/
├── Shared/                       # platform-independent core
│   ├── Move.swift                # the 12-move enum — single source of truth
│   ├── PromptCard.swift          # struct: text + moves
│   ├── Prompts.swift             # the curated cards, tagged by move
│   ├── PromptsSecondRound.swift  # more of them, added in 2.5
│   ├── Deck.swift                # the shuffled deck, and the mix with generated cards
│   ├── PromptEngine.swift        # what the views ask for the next card
│   ├── AFMPromptGenerator.swift  # Apple Foundation Models integration
│   ├── IdeaCheck.swift           # keeps generated cards from repeating an idea
│   └── SafetyWords.swift         # words a generated card may not use
├── iOS/                          # iPhone / iPad / Mac (Designed-for-iPad)
├── tvOS/                         # ambient slow-TV display
├── Watch/                        # tap-to-advance watch app
├── Widget/                       # iOS Home Screen / Lock Screen widget
└── WatchWidget/                  # watchOS complication
```

**One codebase, five platforms, two extensions.** The Shared layer is pure Swift — no UIKit, no SwiftUI, no platform imports. Every view in iOS/tvOS/Watch/Widget/WatchWidget is a thin shell over `PromptEngine.next()`.

### The engine

`PromptEngine` is `@MainActor`, `@Observable`. How it picks a card ([Shared/Deck.swift](Shared/Deck.swift)):

1. **A real deck.** The library cards are shuffled and dealt; each comes up once before any repeats. The deck's place is kept on the device when the app closes.
2. **Reshuffle at the end.** The last 30 cards rest before they can come back.
3. **The mix.** After each AFM-generated card come two to five from the deck, then the next generated one if it is waiting. It never waits for one. Silent — no UI indication. The first card after opening is from the deck.
4. **Not the same `primaryMove` twice in a row**, where the remaining cards allow it.
5. **A new version with a changed library** keeps the deck: new cards join the undealt ones, missing ones are dropped.

The widgets run in their own process and pick for themselves. `ReflectTests/DeckTests.swift` tests all this.

After serving a card, the engine triggers AFM buffer refill in the background. Views call `next()`, get a `String`, never see the machinery.

### AFM integration

`AFMPromptGenerator` is gated on `SystemLanguageModel.default.isAvailable` and wrapped in `#if canImport(FoundationModels)` — so it compiles cleanly on every platform, but only ever produces output on capable iOS hardware.

The pipeline:

1. Maintain a buffer (target 5, refill threshold 2).
2. Pass ~10–15 curated examples, from `Prompts.swift` only, to the model as `Instructions` (typed, separate from the user prompt).
3. Ask for one short prompt in the same grammar, biased toward an unused move.
4. **Two-layer safety validation**: a keyword filter (banned words, `SafetyWords.swift` included, and no medical/legal/financial directives) followed by a second-pass classifier prompt that the same model rejects on. Fail-safe to curated.
5. **Variety**: reject a card that opens with the same word as a recent generated one, or repeats a recent one's idea.
6. Discard silently on any failure. The engine doesn't even know it happened.

The system prompt was tuned over several rounds against real on-device output.

### Per-platform behavior

| Platform | Default mode | Auto/Ambient | Interaction |
|----------|--------------|--------------|-------------|
| iPhone / iPad | Interactive (tap) | Long-press for ambient mode (30s cycle); it asks whether to keep the screen on | Tap, long press |
| Mac | Same as iOS (runs as Designed-for-iPad on Mac, no Catalyst) | Ambient mode, by long press | Click |
| Apple TV | Ambient (always cycling) | Variable dwell 60–540s, median ~3 min, fade-to-black between cards | Remote click advances early |
| Apple Watch | Interactive (tap) | None | Tap + haptic + scale-bounce |
| Widget (iOS) | Curated only, refresh 40–70 min variable, App Intent tap-to-refresh | — | Tap to refresh |
| Complication (watchOS) | Curated only, refresh 40–70 min variable | — | Tap opens Watch app |

### Variable dwell on TV

Constant 3-minute cycles become wallpaper. The TV view rolls a 24-sided die:

- 19/24: 2–5 min (base rhythm)
- 3/24: 6–9 min (long hold — let it sit)
- 2/24: 60–90 sec (quick flip — keeps you on your toes)

Median lands near 3 minutes but the rhythm is shaped, so the eye keeps noticing.

### Privacy

- **No network calls.** Anywhere. AFM runs on-device. The curated library ships in the binary.
- **No accounts, no analytics, no telemetry, no tracking.** The App Store privacy nutrition label is literally "Data Not Collected."
- **No HealthKit, no sensors, no notifications.**
- What is kept, on the device only: the deck's place, whether ambient mode is on and may keep the screen awake, and the counts that decide when to ask for an App Store rating.

---

## Targets and bundle structure

- **Reflect** (`com.MarkFriedlander.Reflect`) — primary target. iPhone, iPad, Mac, Apple Watch. Runs on Mac via "iPhone & iPad Apps on Mac" — no Catalyst, no separate Mac target.
- **Reflect TV** (`com.MarkFriedlander.Reflect`) — tvOS target sharing the same bundle ID for Universal Purchase. Same App Store listing.
- **Reflect Widget** (`com.MarkFriedlander.Reflect.widget`) — WidgetKit extension. Small/medium/large families.
- **Reflect Watch Complication** (`com.MarkFriedlander.Reflect.watchkitapp.widget`) — watchOS complication. accessoryRectangular/Inline/Circular families.

OS floor: iOS 18 / iPadOS 18 / tvOS 18 / watchOS 11. AFM additionally requires iOS 26 and a device with Apple Intelligence turned on.

---

## Building it

Open `Reflect.xcodeproj` in Xcode 16 or later and pick the scheme:

- **Reflect** — iPhone, iPad, Mac
- **Reflect TV** — Apple TV
- **Reflect Watch Watch App** — Apple Watch

Three schemes, one project. The widget and complication targets build automatically as embedded extensions.

The project uses Xcode 16 synchronized folder groups (`PBXFileSystemSynchronizedRootGroup`) so files added to disk show up in the project without manual wiring.

---

## What's worth copying

If you're forking for your own project, the parts most likely to be useful in isolation:

- **`Shared/Deck.swift`** — a shuffled deck that keeps its place between launches and survives a changed library; easy to swap in your own corpus.
- **`Shared/AFMPromptGenerator.swift`** — a working, defensively-coded reference for shipping Apple Foundation Models in production: availability gating, `Instructions`/`respond(to:)` usage, two-layer safety validation, buffer-with-refill pattern, silent fallback.
- **The accessibility wiring** in `iOS/ContentView.swift` — single focusable element with the content as label, custom VoiceOver action for mode toggle, Reduce Motion respected. About 30 lines of useful patterns.

---

## Support

[markfriedlander.github.io/reflect/support](https://markfriedlander.github.io/reflect/support.html)
[appsbymarkf@gmail.com](mailto:appsbymarkf@gmail.com)

---

## License

MIT. See [LICENSE](LICENSE). Use whatever helps you ship something quiet.

---

## Credits

Reflect is by Mark Friedlander, with collaboration between Strategic Claude (design partner) and Claude Code (builder). Inspired by Brian Eno and Peter Schmidt's *Oblique Strategies* (1975), without which none of this exists.
