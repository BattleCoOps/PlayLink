import SwiftUI

/// First-launch walkthrough: welcome, console setup, PSN sign-in and pairing.
struct OnboardingView: View {
    @ObservedObject private var store = Store.shared
    @State private var page = 0
    @State private var showSignIn = false
    @State private var showPair = false

    var body: some View {
        ZStack {
            AppBackground()
            VStack(spacing: 0) {
                TabView(selection: $page) {
                    welcome.tag(0)
                    consoleSetup.tag(1)
                    account.tag(2)
                }
                .tabViewStyle(.page(indexDisplayMode: .always))

                VStack(spacing: 12) {
                    primaryButton
                    Button("Skip for now") { store.onboardingDone = true }
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
            }
        }
        .foregroundStyle(.white)
        .sheet(isPresented: $showSignIn) { PSNSocialSignInView() }
        .sheet(isPresented: $showPair) { PairView() }
    }

    @ViewBuilder
    private var primaryButton: some View {
        switch page {
        case 0:
            Button("Get started") { withAnimation { page = 1 } }.buttonStyle(PrimaryButtonStyle())
        case 1:
            Button("My console is ready") { withAnimation { page = 2 } }.buttonStyle(PrimaryButtonStyle())
        default:
            if store.accountID == nil {
                Button("Sign in to PSN") { showSignIn = true }.buttonStyle(PrimaryButtonStyle())
            } else {
                Button("Pair my console") { showPair = true }.buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "play.fill")
                .font(.system(size: 56, weight: .black))
                .foregroundStyle(Theme.navy)
                .frame(width: 120, height: 120)
                .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                .shadow(color: Theme.accent.opacity(0.5), radius: 30)
            Text("Welcome to PlayLink")
                .font(.system(size: 30, weight: .bold, design: .rounded))
            Text("Play your PS5 and PS4 on your iPhone, at up to 120 fps with on-device frame generation and upscaling.")
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 30)
            VStack(alignment: .leading, spacing: 14) {
                feature("film.stack", "Frame generation", "Smooth 120 fps on ProMotion")
                feature("gamecontroller.fill", "Full DualSense support", "Adaptive triggers, vibration, light bar, touchpad")
                feature("hand.tap.fill", "On-screen controller", "Play without a controller")
                feature("globe", "Play away from home", "Through your own VPN or port forwarding")
            }
            .padding(.top, 10)
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private var consoleSetup: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Text("Get your console ready")
                .font(.system(size: 28, weight: .bold, design: .rounded))
            step(1, "Turn on Remote Play", "PS5: Settings → System → Remote Play → Enable Remote Play.")
            step(2, "Allow waking from rest mode", "PS5: Settings → System → Power Saving → Features Available in Rest Mode → turn on Stay Connected to the Internet and Enable Turning On PS5 from Network.")
            step(3, "Same Wi-Fi for pairing", "Pairing happens once on your home network. Your iPhone will ask for Local Network access. Tap Allow.")
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private var account: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: store.accountID == nil ? "person.crop.circle.badge.plus" : "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(store.accountID == nil ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.ready))
            Text(store.accountID == nil ? "Sign in to PSN" : "Signed in")
                .font(.system(size: 28, weight: .bold, design: .rounded))
            Text(store.accountID == nil
                 ? "Your console only pairs with your PSN account ID. PlayLink signs in once with Sony's own page to look it up. It keeps only the ID, never your password."
                 : "Next, pair your console with the 8-digit PIN from Settings → System → Remote Play → Pair Device.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 20)
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private func feature(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            IconBadge(systemName: icon, color: Theme.violet)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(.headline)
                .foregroundStyle(Theme.navy)
                .frame(width: 30, height: 30)
                .background(Theme.accentGradient, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
        }
        .card(padding: 14)
    }
}
