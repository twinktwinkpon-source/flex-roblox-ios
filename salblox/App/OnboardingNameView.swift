import SwiftUI
import SalBloxKit

/// First launch: the app has no name. Ask for the Roblox nickname, write profile.json at once,
/// and only then pull the avatar in the background — a fresh install must never sit on "Player1".
struct OnboardingNameView: View {
    @EnvironmentObject var store: Store
    var done: () -> Void

    @State private var name = ""
    @State private var busy = false
    @State private var said = ""
    @FocusState private var typing: Bool

    private var clean: String {
        String(name.trimmingCharacters(in: .whitespaces).prefix(20).filter { $0.isLetter || $0.isNumber || $0 == "_" })
    }
    private var ok: Bool { clean.count >= 3 }

    var body: some View {
        ZStack {
            Color.bg.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                Text("SalBlox").font(.builder(34, .bold))
                Text("Type the Roblox name you want to play as. It is saved on this phone right away, and your avatar, worn items and Robux follow it.")
                    .font(.builder(15)).foregroundStyle(Color.faint).padding(.top, 10)

                TextField("", text: $name, prompt: Text("Roblox username").foregroundStyle(Color.faint))
                    .font(.builder(17)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.go).focused($typing)
                    .onSubmit { start() }
                    .padding(.horizontal, 14).frame(height: 50)
                    .background(Color.field, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.top, 26)
                    .accessibilityIdentifier("onboardingName")

                if !said.isEmpty {
                    Text(said).font(.builder(13)).foregroundStyle(Color.faint).padding(.top, 8)
                }

                Button(action: start) {
                    Group {
                        if busy { ProgressView().tint(.white) } else { Text("Continue").font(.builder(17, .semibold)) }
                    }
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .background(ok ? Color.bloxBlue : Color.field, in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(.white)
                }
                .disabled(!ok || busy)
                .padding(.top, 18)
                .accessibilityIdentifier("onboardingContinue")

                Button("Use Player for now") {
                    store.setName("Player")
                    done()
                }
                .font(.builder(14)).foregroundStyle(Color.faint).padding(.top, 16)
                .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if let me = store.serverName, name.isEmpty { name = me }
            typing = true
        }
    }

    private func start() {
        guard ok, !busy else { return }
        busy = true
        said = ""
        typing = false
        let picked = clean
        store.setName(picked)                   // profile.json is written here, before any network
        done()
        // The avatar follows in the background, so the tab is usable the moment the name is in.
        Task {
            if (try? await Roblox.user(picked)) == nil {
                await MainActor.run { said = "Roblox has no user called \(picked). The name is saved; you can change it in Settings." }
                return
            }
            try? await store.copyAvatar(from: picked)
        }
    }
}
