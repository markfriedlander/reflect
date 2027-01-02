//
//  ContentView.swift
//  Reflect: Creative Sparks
//
//  Interactive mode is the default — tap to advance, like pulling the next
//  card from a deck. A long press toggles ambient mode, which advances on a
//  30-second cadence until tapped or toggled off.
//
//  Turning ambient mode on asks whether to keep the screen awake. Ambient
//  mode runs either way; the answer lasts until it is turned off.
//
//  The prompt sits at the exact center of the whole screen on every device.
//  On an iPhone Duo that is on the fold, by Mark's choice (2026-12-29).
//
//  No launch title on hand-held devices — splash screens age poorly and
//  the prompt is the entire product. Open straight to the first card.
//
//  Accessibility:
//   - The card is one focusable element with the prompt as its label.
//   - Tap = next card (default VoiceOver action).
//   - A named action turns ambient mode on and off, in place of the long
//     press, for VoiceOver, Voice Control and Switch Control.
//   - A card that changes by itself is announced once, and so is the mode.
//   - Fade animations are suppressed when Reduce Motion is on.
//   - Text follows Dynamic Type, and the column widens with it. Both also
//     grow with the window: see CardSize.
//

import Accessibility
import StoreKit
import SwiftUI
import os

private let viewLog = Logger(subsystem: "com.MarkFriedlander.Reflect", category: "view-ios")

// ========== BLOCK 1: ContentView - state and body - START ==========
struct ContentView: View {

    @Environment(PromptEngine.self) private var engine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("isAutoModeEnabled") private var isAmbientOn = false
    @AppStorage("keepScreenOn") private var keepScreenOn = false

    @State private var currentText: String = ""
    @State private var isAskingAboutScreen = false
    @State private var ambientTask: Task<Void, Never>? = nil
    @State private var quietTask: Task<Void, Never>? = nil
    @State private var toastMessage: String = ""
    @State private var showToast = false

    /// 640 points at the usual text size, wider as the person's text grows.
    @ScaledMetric(relativeTo: .title2) private var columnWidth: CGFloat = 640

    private let rating = RatingAsk()
    private let fadeDuration: Double = 0.6
    private let ambientIntervalSeconds: Double = 30

    var body: some View {
        GeometryReader { proxy in
            screen(clearing: proxy.safeAreaInsets, card: cardSize(in: proxy))
                .ignoresSafeArea()
        }
        .background(Color.black.ignoresSafeArea())
        .alert("Keep the screen on?", isPresented: $isAskingAboutScreen) {
            Button("Keep Screen On") { startAmbient(keepingScreenOn: true) }
            Button("Not Now", role: .cancel) { startAmbient(keepingScreenOn: false) }
        } message: {
            Text("Ambient mode shows a new card every 30 seconds. Keeping the screen on uses more battery, so plug in if you can.")
        }
        .onAppear {
            advance()
            if isAmbientOn { startAmbientLoop() }
            updateScreenLock()
        }
        .onDisappear {
            stopAmbientLoop()
            quietTask?.cancel()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { quietTask?.cancel() }
        }
    }
}
// ========== BLOCK 1: ContentView - state and body - END ==========

// ========== BLOCK 2: ContentView - the card - START ==========
extension ContentView {

    /// The whole screen, edge to edge. The margins are the same on opposite
    /// sides, so the prompt keeps the true center and still clears a camera
    /// that sits on only one side.
    private func screen(clearing insets: EdgeInsets, card: CardSize) -> some View {
        let side = max(typeSize.isAccessibilitySize ? 20 : 36, max(insets.leading, insets.trailing) + 12)
        let end = max(48, max(insets.top, insets.bottom) + 12)

        return ZStack {
            Color.black

            Text(currentText)
                .font(card.font)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.5) // only if the largest text can't fit
                .frame(maxWidth: columnWidth * card.growth)
                .padding(.horizontal, side)
                .padding(.vertical, end)
                .id(currentText)
                .transition(.opacity)

            VStack {
                Spacer()
                Text(toastMessage)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.bottom, insets.bottom + 24)
                    .opacity(showToast ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.6),
                               value: showToast)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { handleTap() }
        .onLongPressGesture(minimumDuration: 0.6) { toggleAmbient() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(currentText.isEmpty ? "Reflect" : currentText)
        .accessibilityValue(isAmbientOn ? "Ambient mode on" : "")
        .accessibilityHint(isAmbientOn
                           ? "Double-tap for the next card and to turn ambient mode off."
                           : "Double-tap for the next card.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { handleTap() }
        .accessibilityAction(named: isAmbientOn ? "Turn ambient mode off"
                                                : "Turn ambient mode on") {
            toggleAmbient()
        }
    }
}
// ========== BLOCK 2: ContentView - the card - END ==========

// ========== BLOCK 3: ContentView - cards and ambient mode - START ==========
extension ContentView {

    private func handleTap() {
        if isAmbientOn { stopAmbient() }
        advance()
        rating.cardDrawn()
        askForRatingAfterQuiet()
    }

    private func toggleAmbient() {
        quietTask?.cancel()
        if isAmbientOn {
            stopAmbient()
        } else {
            isAskingAboutScreen = true // the cards wait for the answer
        }
    }

    private func startAmbient(keepingScreenOn: Bool) {
        keepScreenOn = keepingScreenOn
        isAmbientOn = true
        updateScreenLock()
        startAmbientLoop()
        flashToast("Ambient mode on")
    }

    private func stopAmbient() {
        isAmbientOn = false
        keepScreenOn = false
        updateScreenLock()
        stopAmbientLoop()
        flashToast("Ambient mode off")
    }

    /// The screen stays awake only in ambient mode, and only if the person
    /// said so.
    private func updateScreenLock() {
        UIApplication.shared.isIdleTimerDisabled = isAmbientOn && keepScreenOn
        viewLog.info("screen kept awake: \(UIApplication.shared.isIdleTimerDisabled)")
    }

    private func advance() {
        let next = engine.next()
        // Read now, not from the environment: the ambient loop outlives the
        // view value it started with.
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        viewLog.debug("advance reduceMotion=\(reduceMotion)")
        if reduceMotion {
            currentText = next
        } else {
            withAnimation(.easeInOut(duration: fadeDuration)) {
                currentText = next
            }
        }
    }

    private func startAmbientLoop() {
        ambientTask?.cancel()
        ambientTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(ambientIntervalSeconds))
                if Task.isCancelled { break }
                advance()
                announce(currentText)
            }
        }
    }

    private func stopAmbientLoop() {
        ambientTask?.cancel()
        ambientTask = nil
    }
}
// ========== BLOCK 3: ContentView - cards and ambient mode - END ==========

// ========== BLOCK 4: ContentView - messages and rating - START ==========
extension ContentView {

    private func flashToast(_ message: String) {
        toastMessage = message
        showToast = true
        announce(message)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            showToast = false
        }
    }

    /// Tells VoiceOver something changed by itself. Low priority waits its
    /// turn instead of cutting off what is being read.
    private func announce(_ words: String) {
        guard UIAccessibility.isVoiceOverRunning else { return }
        var spoken = AttributedString(words)
        spoken.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(spoken).post()
    }

    /// Wait first, check the person is still at rest, and only then use up
    /// this version's one request.
    private func askForRatingAfterQuiet() {
        quietTask?.cancel()
        guard rating.isDue() else { return }
        quietTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(RatingAsk.quietSeconds))
            guard !Task.isCancelled, scenePhase == .active, !isAmbientOn,
                  !isAskingAboutScreen,
                  !UIAccessibility.isVoiceOverRunning else { return }
            rating.markAsked()
            requestReview()
        }
    }
}
// ========== BLOCK 4: ContentView - messages and rating - END ==========

// ========== BLOCK 5: CardSize - START ==========
extension ContentView {

    /// Measured on the whole window, safe areas included, so it follows a fold
    /// and a resized iPad or Mac window.
    private func cardSize(in proxy: GeometryProxy) -> CardSize {
        let insets = proxy.safeAreaInsets
        let width = proxy.size.width + insets.leading + insets.trailing
        let height = proxy.size.height + insets.top + insets.bottom
        return CardSize(shortSide: min(width, height), typeSize: typeSize)
    }
}

/// Card text that grows with the window. At the usual text setting it is 22
/// points on every iPhone and the closed Duo, 30 on the open Duo and 38 on the
/// largest iPad, with a straight line between those. The person's own text
/// setting multiplies it.
private struct CardSize {
    /// 1 on a phone, up to 38/22 on the largest iPad.
    let growth: CGFloat
    let font: Font

    init(shortSide: CGFloat, typeSize: DynamicTypeSize) {
        let points: CGFloat = switch shortSide {
        case ..<466: 22                                      // the closed Duo's short side
        case ..<669: 22 + 8 * (shortSide - 466) / (669 - 466)
        case ..<1032: 30 + 8 * (shortSide - 669) / (1032 - 669)
        default: 38
        }
        growth = points / 22
        if growth == 1 {
            font = .system(.title2, design: .default).weight(.regular)
        } else {
            let setting = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
            let title2 = UIFont.preferredFont(forTextStyle: .title2, compatibleWith: setting).pointSize
            font = .system(size: title2 * growth, weight: .regular, design: .default)
        }
    }
}
// ========== BLOCK 5: CardSize - END ==========
