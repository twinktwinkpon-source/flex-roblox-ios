import Combine
import SwiftUI
import UIKit

// MARK: - Store

/// Owns the balance the mirror hands to the Roblox UI. Reads are cheap and can be
/// refreshed with a pull; the write is the one POST the app makes outside of equipping.
@MainActor
final class WalletStore: ObservableObject {
    @Published private(set) var robux: Int?
    @Published private(set) var busy = false
    @Published private(set) var failed = false
    @Published private(set) var toast: String?

    private let client: RobloxClient
    private var toastTask: Task<Void, Never>?
    private var loadedOnce = false

    nonisolated init(base: URL) {
        client = RobloxClient(base: base)
    }

    func load() async {
        do {
            let value = try await client.balance()
            robux = Int(value)
            failed = false
            loadedOnce = true
        } catch {
            if !loadedOnce { failed = true }
        }
    }

    @discardableResult
    func apply(_ value: Int) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }

        do {
            let stored = try await client.setBalance(value)
            robux = Int(stored)
            failed = false
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            say("Баланс обновлён")
            // The site header on the web tabs prints this number; tell them it moved.
            NotificationCenter.default.post(name: .flexBalanceChanged, object: nil)
            return true
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            say("Зеркало не приняло значение")
            return false
        }
    }

    private func say(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }
}

// MARK: - Screen

struct WalletView: View {
    let base: URL

    @StateObject private var store: WalletStore
    @State private var text = ""
    @FocusState private var focused: Bool

    private let bg = Color(red: 0.106, green: 0.114, blue: 0.125)
    private let card = Color(red: 0.141, green: 0.149, blue: 0.161)
    private let accent = Color(red: 0.0, green: 0.64, blue: 1.0)
    private let green = Color(red: 0.0, green: 0.69, blue: 0.44)

    private let presets: [(title: String, value: Int)] = [
        ("1K", 1_000),
        ("10K", 10_000),
        ("100K", 100_000),
        ("1M", 1_000_000),
        ("500M", 500_000_000)
    ]

    init(base: URL) {
        self.base = base
        _store = StateObject(wrappedValue: WalletStore(base: base))
    }

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    balanceCard
                    presetsRow
                    amountField
                    applyButton
                    footnote
                    Color.clear.frame(height: 8)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
            }
            .refreshable { await store.load() }
            .scrollDismissesKeyboard(.interactively)

            if let toast = store.toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color(white: 0.2))
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                        .padding(.bottom, 14)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .task { await store.load() }
        // The web tabs hand the Robux tap over to this screen; the balance shown here must be
        // the one the mirror holds, not whatever was on screen when the tab was last used.
        .onReceive(NotificationCenter.default.publisher(for: .flexOpenRobux)) { _ in
            Task { await store.load() }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Robux")
                .font(.system(size: 30, weight: .heavy, design: .rounded))
                .foregroundColor(.white)

            Spacer()

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                Task { await store.load() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white.opacity(0.85))
                    .padding(9)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 4)
    }

    // MARK: Balance

    private var balanceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "dollarsign.circle.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(green)
                Text("Баланс в приложении")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.6))
                Spacer()
                if store.failed {
                    Text("нет связи")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Color(red: 1.0, green: 0.42, blue: 0.42))
                }
            }

            Text(store.robux.map { Fmt.robux($0) } ?? "—")
                .font(.system(size: 38, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            HStack(spacing: 8) {
                if let robux = store.robux {
                    Text(Fmt.compact(robux))
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(green.opacity(0.18))
                        .foregroundColor(green)
                        .clipShape(Capsule())
                }
                Text("Robux на аккаунте зеркала")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.4))
                Spacer(minLength: 0)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [Color(red: 0.16, green: 0.17, blue: 0.19), card],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        )
    }

    // MARK: Presets

    private var presetsRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Быстрый выбор")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundColor(.white.opacity(0.9))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(0..<presets.count, id: \.self) { index in
                        let preset = presets[index]
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            text = String(preset.value)
                            focused = false
                        } label: {
                            Text(preset.title)
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .background(card)
                                .foregroundColor(.white.opacity(0.8))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    // MARK: Amount

    private var amountField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Своя сумма")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundColor(.white.opacity(0.9))

            HStack(spacing: 8) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white.opacity(0.35))

                TextField("Например 500000000", text: $text)
                    .keyboardType(.numberPad)
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                    .focused($focused)

                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundColor(.white.opacity(0.35))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 13)
            .background(card)
            .clipShape(RoundedRectangle(cornerRadius: 11))

            if let value = enteredValue {
                Text("Станет \(Fmt.robux(value))")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.45))
            }
        }
    }

    private var enteredValue: Int? {
        let digits = text.filter { $0.isNumber }
        guard !digits.isEmpty else { return nil }
        return Int(digits)
    }

    // MARK: Apply

    private var applyButton: some View {
        Button {
            focused = false
            guard let value = enteredValue else { return }
            Task {
                let ok = await store.apply(value)
                if ok { text = "" }
            }
        } label: {
            HStack(spacing: 8) {
                if store.busy {
                    ProgressView().tint(.white).scaleEffect(0.8)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .bold))
                }
                Text(store.busy ? "Применяю…" : "Применить")
                    .font(.system(size: 16, weight: .bold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(enteredValue == nil ? accent.opacity(0.35) : accent)
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(enteredValue == nil || store.busy)
    }

    private var footnote: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "info.circle")
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.3))
            Text("Это не покупка настоящих Robux: значение меняет только баланс, который показывает зеркало Roblox на этом аккаунте.")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.38))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
    }
}
