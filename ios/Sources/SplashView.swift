import SwiftUI

/// Native launch hand-off. iOS draws the static launch screen (dark bed + `LaunchLogo`),
/// this overlay picks the mark up at the very same 180 pt and animates the wordmark and a
/// short progress bar in, then fades away. No storyboard, no image of a bar — everything is
/// drawn by SwiftUI so it stays sharp and matches the launch screen pixel for pixel.
struct SplashOverlay: View {
    @State private var barProgress: CGFloat = 0
    @State private var wordmarkIn = false
    @State private var fadingOut = false

    let onDone: () -> Void

    private let markSize: CGFloat = 180
    private let bed = Color(red: 0.039, green: 0.039, blue: 0.043)

    var body: some View {
        ZStack {
            bed

            // The static launch screen centres the mark, so it must not move here either:
            // the wordmark and the rule live at a fixed offset below it instead of sharing
            // a VStack, which would push the mark up by half the group's height.
            Image("LaunchLogo")
                .resizable()
                .interpolation(.high)
                .frame(width: markSize, height: markSize)
                .scaleEffect(fadingOut ? 1.06 : 1.0)
                .opacity(fadingOut ? 0 : 1)

            VStack(spacing: 18) {
                Text("Roblox")
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)

                // 140 pt rule, filled with the app accent — the same blue as the tab bar tint.
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(Color(red: 0.0, green: 0.64, blue: 1.0))
                        .frame(width: 140 * barProgress)
                }
                .frame(width: 140, height: 3)
            }
            .offset(y: markSize / 2 + 40 + (wordmarkIn ? 0 : 8))
            .opacity(wordmarkIn && !fadingOut ? 1 : 0)
        }
        // The static launch screen lays the mark out on the whole screen, not inside the safe
        // area, so this overlay must do the same or the mark jumps ~12 pt on hand-off.
        .ignoresSafeArea()
        .task {
            let reduceMotion = UIAccessibility.isReduceMotionEnabled
            await step(after: reduceMotion ? 0.05 : 0.18) {
                withAnimation(.easeOut(duration: 0.30)) { wordmarkIn = true }
            }
            await step(after: reduceMotion ? 0.15 : 0.55) {
                withAnimation(.easeInOut(duration: reduceMotion ? 0.15 : 0.40)) { barProgress = 1 }
            }
            await step(after: reduceMotion ? 0.10 : 0.22)
            withAnimation(.easeInOut(duration: 0.28)) { fadingOut = true }
            await step(after: 0.28)
            onDone()
        }
    }

    private func step(after seconds: Double, _ action: @escaping () -> Void = {}) async {
        if seconds > 0 {
            let ns = UInt64(seconds * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
        }
        action()
    }
}
