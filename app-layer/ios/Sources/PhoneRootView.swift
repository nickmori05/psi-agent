import Combine
import Foundation
import SwiftUI
import PsiCore

struct PhoneRootView: View {
    @ObservedObject var store: PhoneStore
    @State private var showSettings = false

    var body: some View {
        ZStack {
            PhoneBackground()
            VStack(spacing: 0) {
                header
                if !store.hasConfig { connectBanner }
                chat
                composer
            }
        }
        .preferredColorScheme(.dark)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: store.messages.count)
        .sensoryFeedback(.success, trigger: !store.typing && !store.isWorking && !store.messages.isEmpty)
        .sheet(isPresented: $showSettings, onDismiss: { store.reloadFromSettings() }) {
            PhoneSettingsView(store: store)
        }
        .onAppear {
            store.reloadFromSettings()
            if !store.hasConfig {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showSettings = true }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            PulseOrb(size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(store.bot.name)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Text("personal operator")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.48))
            }
            Spacer()
            if let primary = store.balance?.primary {
                Button { showSettings = true } label: {
                    HStack(spacing: 4) {
                        Text(symbol(for: primary.currency))
                        Text(primary.totalBalance)
                            .contentTransition(.numericText())
                    }
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Button { showSettings = true } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.07), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private var connectBanner: some View {
        Button { showSettings = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "bolt.horizontal.circle")
                Text("Connect Psi Cloud to start")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                LinearGradient(colors: [Color(red: 0.11, green: 0.55, blue: 0.95).opacity(0.85), Color(red: 0.48, green: 0.27, blue: 0.95).opacity(0.8)], startPoint: .leading, endPoint: .trailing),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .padding(.horizontal, 18)
            .padding(.bottom, 8)
        }
        .buttonStyle(.plain)
    }

    private var chat: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    if store.messages.isEmpty && !store.typing {
                        emptyState
                    }
                    ForEach(store.messages) { message in
                        MessageBubble(message: message)
                            .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                    }
                    if store.typing {
                        TypingBubble()
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: store.messages.count) { _, _ in scroll(proxy) }
            .onChange(of: store.typing) { _, _ in scroll(proxy) }
            .animation(.spring(response: 0.34, dampingFraction: 0.82), value: store.messages.count)
            .animation(.easeInOut(duration: 0.2), value: store.typing)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            PulseOrb(size: 78)
                .padding(.top, 52)
            VStack(spacing: 6) {
                Text("What are we doing?")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("I can run the browser, your inbox, files, and the whole desktop.")
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.5))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
            VStack(spacing: 9) {
                suggestion("Check my inbox", icon: "envelope")
                suggestion("Plan my day", icon: "sun.max")
                suggestion("Research something", icon: "sparkle.magnifyingglass")
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .transition(.opacity.combined(with: .scale(scale: 0.98)))
    }

    private func suggestion(_ text: String, icon: String) -> some View {
        Button { store.send(text) } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                Text(text)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.white.opacity(0.07), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.09), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Message \(store.bot.name)", text: $store.draft, axis: .vertical)
                    .lineLimit(1...5)
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
                    .tint(.white)
                    .padding(.vertical, 11)
                    .submitLabel(.send)
                    .onSubmit { store.send() }
                Button { store.send() } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(
                            LinearGradient(colors: store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [.white.opacity(0.16), .white.opacity(0.12)] : [Color(red: 0.13, green: 0.63, blue: 0.99), Color(red: 0.45, green: 0.32, blue: 0.98)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: Circle()
                        )
                        .animation(.easeInOut(duration: 0.18), value: store.draft.isEmpty)
                }
                .disabled(store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.typing)
            }
            .padding(.leading, 15)
            .padding(.trailing, 7)
            .padding(.vertical, 5)
            .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.white.opacity(0.09), lineWidth: 1))
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    private func symbol(for currency: String) -> String {
        switch currency.uppercased() {
        case "USD": "$"
        case "CNY": "¥"
        case "EUR": "€"
        case "GBP": "£"
        default: "\(currency.uppercased()) "
        }
    }
}

struct PhoneBackground: View {
    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.035, blue: 0.045).ignoresSafeArea()
            GeometryReader { geo in
                RadialGradient(
                    colors: [Color(red: 0.08, green: 0.30, blue: 0.65).opacity(0.20), .clear],
                    center: .topTrailing,
                    startRadius: 0,
                    endRadius: geo.size.width * 1.1
                )
                RadialGradient(
                    colors: [Color(red: 0.36, green: 0.17, blue: 0.70).opacity(0.12), .clear],
                    center: .bottomLeading,
                    startRadius: 0,
                    endRadius: geo.size.width * 1.0
                )
            }
            .ignoresSafeArea()
        }
    }
}

struct MessageBubble: View {
    let message: ChatMessage
    private var isUser: Bool { message.role == .user }
    private var blue: Color { Color(red: 0.114, green: 0.608, blue: 0.941) }

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            if isUser { Spacer(minLength: 42) }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
                Text(message.content)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        isUser ? blue : Color(white: 0.155),
                        in: RoundedRectangle(cornerRadius: 21, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 21, style: .continuous)
                            .stroke(.white.opacity(isUser ? 0.0 : 0.045), lineWidth: 1)
                    )
                if let reaction = message.reaction, !reaction.isEmpty {
                    Text(reaction)
                        .font(.system(size: 13))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color(white: 0.21), in: Circle())
                        .overlay(Circle().stroke(.white.opacity(0.1), lineWidth: 1))
                        .offset(y: -4)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            if !isUser { Spacer(minLength: 42) }
        }
        .frame(maxWidth: .infinity)
    }
}

struct TypingBubble: View {
    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            PsiOrb(size: 20)
            TypingDotsView()
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .background(Color(white: 0.155), in: RoundedRectangle(cornerRadius: 21, style: .continuous))
            Spacer(minLength: 42)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TypingDotsView: View {
    @State private var phase = 0
    private let timer = Timer.publish(every: 0.28, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(.white.opacity(phase == index ? 1.0 : 0.32))
                    .frame(width: 7, height: 7)
                    .scaleEffect(phase == index ? 1.25 : 1)
            }
        }
        .onReceive(timer) { _ in
            withAnimation(.easeInOut(duration: 0.22)) {
                phase = (phase + 1) % 3
            }
        }
    }
}

struct PsiOrb: View {
    let size: CGFloat
    var body: some View {
        ZStack {
            Circle()
                .fill(.black)
            Circle()
                .stroke(.white.opacity(0.18), lineWidth: max(1, size * 0.025))
            Image("PlaneMark")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: size * 0.46, height: size * 0.46)
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

struct PulseOrb: View {
    let size: CGFloat
    @State private var pulse = false

    var body: some View {
        PsiOrb(size: size)
            .shadow(color: .white.opacity(pulse ? 0.16 : 0.05), radius: pulse ? 14 : 6)
            .scaleEffect(pulse ? 1.05 : 1.0)
            .onAppear {
                withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
    }
}
