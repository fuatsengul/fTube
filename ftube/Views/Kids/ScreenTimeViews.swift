import SwiftUI

/// Always-visible countdown pill for kids profiles with a screen-time budget.
/// Counts down only while a video is playing.
struct ScreenTimePill: View {
    @EnvironmentObject private var screenTime: ScreenTime

    private var isLow: Bool { screenTime.remainingSeconds <= 300 }   // last 5 minutes

    var body: some View {
        if screenTime.isTracked {
            HStack(spacing: 10) {
                Image(systemName: screenTime.isExhausted ? "moon.zzz.fill" : "hourglass")
                    .font(.system(size: 22, weight: .semibold))
                Text(screenTime.isExhausted ? "Time's up" : screenTime.remainingText)
                    .font(.system(size: 24, weight: .bold).monospacedDigit())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(
                Capsule().fill(
                    screenTime.isExhausted ? Color.red.opacity(0.9)
                        : isLow ? Color.orange.opacity(0.9)
                        : Color.black.opacity(0.65)
                )
            )
            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
        }
    }
}

/// Shown when the daily budget runs out: a sleeping animal, picked at random.
struct SleepingAnimalView: View {
    var onClose: (() -> Void)?

    /// Cuddly SF Symbols. (SF Symbols has no squirrel or fox, so these stand in.)
    private static let animals: [(symbol: String, name: String)] = [
        ("dog.fill", "The dog"),
        ("cat.fill", "The cat"),
        ("hare.fill", "The bunny"),
        ("bird.fill", "The bird"),
        ("teddybear.fill", "Teddy"),
        ("tortoise.fill", "The tortoise"),
    ]

    @State private var animal = SleepingAnimalView.animals.randomElement()!
    @State private var breathe = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.09, green: 0.10, blue: 0.22), .black],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 34) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: animal.symbol)
                        .font(.system(size: 190))
                        .foregroundStyle(.white.opacity(0.92))
                        .scaleEffect(breathe ? 1.04 : 0.98)
                        .animation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true), value: breathe)

                    // Drifting "z"s
                    HStack(alignment: .top, spacing: 6) {
                        Text("z").font(.system(size: 34, weight: .bold))
                        Text("z").font(.system(size: 46, weight: .bold)).offset(y: -18)
                        Text("z").font(.system(size: 60, weight: .bold)).offset(y: -42)
                    }
                    .foregroundStyle(.white.opacity(0.75))
                    .offset(x: 130, y: -30)
                    .opacity(breathe ? 1 : 0.45)
                    .animation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true), value: breathe)
                }
                .padding(.bottom, 10)

                Text("Time's up for today")
                    .font(.system(size: 52, weight: .bold))

                Text("\(animal.name) has gone to sleep — and so has fTube.\nAsk a grown-up if you need more time.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 820)

                if let onClose {
                    Button("OK") { onClose() }
                        .buttonStyle(.card)
                        .padding(.top, 12)
                }
            }
        }
        .onAppear { breathe = true }
    }
}
