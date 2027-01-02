// ========== BLOCK: WatchContentView.swift - START ==========
//
//  WatchContentView.swift
//  Reflect: Creative Sparks — Watch companion
//
//  Tap to advance, with a tactile click haptic. The Watch is the deck you
//  always have with you: one prompt, no chrome, no auto mode. A small
//  scale-bounce on tap confirms the gesture was received.
//
//  Uses the shared PromptEngine — same cluster avoidance and history as
//  every other surface. AFM is not available on watchOS; the engine
//  handles that silently.
//
//  Accessibility:
//   - One focusable element labeled with the current prompt.
//   - Default action = advance to next card.
//   - A card too long for the screen shrinks a little, then scrolls.
//   - Scale-bounce and fade suppressed under Reduce Motion.
//

#if os(watchOS)
import SwiftUI
import WatchKit
import os

private let watchLog = Logger(subsystem: "com.MarkFriedlander.Reflect", category: "watch")

struct WatchContentView: View {

    @Environment(PromptEngine.self) private var engine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var currentText: String = ""
    @State private var scale: CGFloat = 1.0

    private let fadeDuration: Double = 0.4

    var body: some View {
        // The first of these that fits is shown: the usual text, a slightly
        // smaller one, then the usual text in a scrolling view.
        ViewThatFits(in: .vertical) {
            card(.headline)
            card(.subheadline.weight(.semibold))
            ScrollView { card(.headline) }
        }
        .scaleEffect(scale)
        .id(currentText)
        .transition(.opacity)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .contentShape(Rectangle())
        .onTapGesture { handleTap() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(currentText.isEmpty ? "Reflect" : currentText)
        .accessibilityHint("Double-tap for the next card.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { handleTap() }
        .onAppear { advance() }
    }

    private func card(_ font: Font) -> some View {
        Text(currentText)
            .font(font)
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding()
    }

    private func handleTap() {
        WKInterfaceDevice.current().play(.click)
        watchLog.info("haptic .click fired")
        if !reduceMotion {
            withAnimation(.easeInOut(duration: 0.15)) { scale = 1.08 }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                withAnimation(.easeInOut(duration: 0.15)) { scale = 1.0 }
            }
        }
        advance()
    }

    private func advance() {
        let next = engine.next()
        if reduceMotion {
            currentText = next
        } else {
            withAnimation(.easeInOut(duration: fadeDuration)) {
                currentText = next
            }
        }
    }
}
#endif
// ========== BLOCK: WatchContentView.swift - END ==========
