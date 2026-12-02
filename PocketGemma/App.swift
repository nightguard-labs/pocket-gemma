import SwiftUI

// MARK: theme

enum Theme {
    static let bgTop = Color(red: 0.03, green: 0.02, blue: 0.08)
    static let bgBottom = Color(red: 0.00, green: 0.05, blue: 0.10)
    static let violet = Color(red: 0.62, green: 0.30, blue: 1.00)
    static let cyan = Color(red: 0.10, green: 0.90, blue: 1.00)
    static let magenta = Color(red: 1.00, green: 0.25, blue: 0.70)
    static let neon = LinearGradient(colors: [violet, magenta], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let cool = LinearGradient(colors: [cyan, violet], startPoint: .leading, endPoint: .trailing)
}

@main
struct PocketGemmaApp: App {
    @StateObject private var chat = ChatModel()
    var body: some Scene {
        WindowGroup { ChatView().environmentObject(chat).preferredColorScheme(.dark) }
    }
}

// MARK: background

struct Backdrop: View {
    @State private var drift = false
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.bgTop, Theme.bgBottom], startPoint: .top, endPoint: .bottom)
            Circle().fill(Theme.violet.opacity(0.35)).frame(width: 380).blur(radius: 120)
                .offset(x: drift ? -120 : -40, y: drift ? -260 : -180)
            Circle().fill(Theme.cyan.opacity(0.22)).frame(width: 340).blur(radius: 120)
                .offset(x: drift ? 140 : 60, y: drift ? 320 : 240)
            // faint grid
            Canvas { ctx, size in
                var p = Path()
                stride(from: 0, through: size.width, by: 32).forEach { x in p.move(to: .init(x: x, y: 0)); p.addLine(to: .init(x: x, y: size.height)) }
                stride(from: 0, through: size.height, by: 32).forEach { y in p.move(to: .init(x: 0, y: y)); p.addLine(to: .init(x: size.width, y: y)) }
                ctx.stroke(p, with: .color(.white.opacity(0.025)), lineWidth: 0.5)
            }
        }
        .ignoresSafeArea()
        .onAppear { withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) { drift = true } }
    }
}

// MARK: orb (pulses while thinking)

struct Orb: View {
    var active: Bool
    var ready: Bool
    @State private var spin = false
    @State private var pulse = false
    var body: some View {
        ZStack {
            Circle().fill(Theme.neon).blur(radius: active ? 14 : 8).opacity(ready ? 0.9 : 0.3)
                .scaleEffect(pulse && active ? 1.25 : 1.0)
            Circle()
                .stroke(AngularGradient(colors: [Theme.cyan, Theme.violet, Theme.magenta, Theme.cyan], center: .center), lineWidth: 2.5)
                .rotationEffect(.degrees(spin ? 360 : 0))
            Circle().fill(RadialGradient(colors: [.white.opacity(0.9), Theme.violet.opacity(0.6), .clear], center: .init(x: 0.35, y: 0.3), startRadius: 1, endRadius: 18))
                .padding(5)
        }
        .frame(width: 34, height: 34)
        .onAppear {
            withAnimation(.linear(duration: 6).repeatForever(autoreverses: false)) { spin = true }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

// MARK: main screen

struct ChatView: View {
    @EnvironmentObject var chat: ChatModel
    @State private var input = ""
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            Backdrop()
            VStack(spacing: 0) {
                header
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            if chat.messages.isEmpty { EmptyState { input = $0; focused = true } }
                            ForEach(chat.messages) { m in
                                Bubble(msg: m).id(m.id)
                                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                            }
                            Color.clear.frame(height: 1).id("end")
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: chat.messages.count)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: chat.messages.last?.text) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                    .onChange(of: chat.messages.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                }
                inputBar
            }
        }
        .onAppear { chat.load() }
    }

    var header: some View {
        HStack(spacing: 12) {
            Orb(active: chat.busy, ready: chat.ready)
            VStack(alignment: .leading, spacing: 1) {
                Text("POCKET GEMMA")
                    .font(.system(size: 16, weight: .heavy, design: .rounded)).tracking(2)
                    .foregroundStyle(Theme.cool)
                HStack(spacing: 5) {
                    Circle().fill(chat.ready ? Color.green : Color.orange).frame(width: 6, height: 6)
                        .shadow(color: chat.ready ? .green : .orange, radius: 3)
                    Text(chat.busy ? "thinking…" : chat.status)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
            }
            Spacer()
            Button { chat.setTools(!chat.toolsOn) } label: {
                Image(systemName: "wrench.and.screwdriver.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(chat.toolsOn ? AnyShapeStyle(Theme.cool) : AnyShapeStyle(Color.white.opacity(0.3)))
                    .frame(width: 38, height: 38)
                    .background(.white.opacity(chat.toolsOn ? 0.10 : 0.04), in: Circle())
                    .overlay(Circle().stroke(chat.toolsOn ? Theme.cyan.opacity(0.5) : .clear, lineWidth: 1))
            }
            Button { withAnimation { chat.newChat() } } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Theme.neon, in: Circle())
                    .shadow(color: Theme.magenta.opacity(0.5), radius: 8)
            }
            .disabled(chat.busy)
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
        .background(.ultraThinMaterial.opacity(0.6))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.cool).frame(height: 1).opacity(0.4) }
    }

    var inputBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("", text: $input, prompt: Text(chat.ready ? "Ask anything…" : "Waking up the model…").foregroundColor(.white.opacity(0.35)), axis: .vertical)
                .lineLimit(1...6)
                .font(.system(size: 16, design: .rounded))
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(focused ? AnyShapeStyle(Theme.cool) : AnyShapeStyle(Color.white.opacity(0.12)), lineWidth: 1.2))
                .shadow(color: focused ? Theme.cyan.opacity(0.35) : .clear, radius: 10)
                .focused($focused)
                .disabled(!chat.ready)
            let canSend = chat.ready && (chat.busy || !input.trimmingCharacters(in: .whitespaces).isEmpty)
            Button {
                if chat.busy { chat.stop() } else { chat.send(input); input = "" }
            } label: {
                Image(systemName: chat.busy ? "stop.fill" : "arrow.up")
                    .font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(canSend ? AnyShapeStyle(Theme.neon) : AnyShapeStyle(Color.white.opacity(0.1)), in: Circle())
                    .shadow(color: canSend ? Theme.violet.opacity(0.7) : .clear, radius: 10)
            }
            .disabled(!canSend)
        }
        .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 10)
        .background(.ultraThinMaterial.opacity(0.5))
    }
}

// MARK: empty state

struct EmptyState: View {
    var pick: (String) -> Void
    let ideas = ["What's 18% tip on $64.50?", "Remind me tomorrow at 9am to call the pharmacy", "Set a 10 minute timer for the laundry", "Save a note: wifi password is on the fridge"]
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "sparkles")
                .font(.system(size: 44, weight: .light)).foregroundStyle(Theme.neon)
                .shadow(color: Theme.violet, radius: 16)
                .padding(.top, 60)
            Text("Private. Offline. Yours.")
                .font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(.white)
            Text("Runs entirely on this iPhone. Nothing leaves the device.")
                .font(.system(size: 13, design: .rounded)).foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
            VStack(spacing: 8) {
                ForEach(ideas, id: \.self) { idea in
                    Button { pick(idea) } label: {
                        HStack {
                            Text(idea).font(.system(size: 14, design: .rounded)).foregroundStyle(.white.opacity(0.85))
                            Spacer()
                            Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(Theme.cyan)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 11)
                        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.08)))
                    }
                }
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: bubbles

struct TypingDots: View {
    @State private var on = false
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3) { i in
                Circle().fill(Theme.cool).frame(width: 7, height: 7)
                    .scaleEffect(on ? 1 : 0.5).opacity(on ? 1 : 0.3)
                    .animation(.easeInOut(duration: 0.5).repeatForever().delay(Double(i) * 0.15), value: on)
            }
        }
        .onAppear { on = true }
    }
}

struct Bubble: View {
    let msg: Msg
    var body: some View {
        switch msg.role {
        case .user:
            HStack { Spacer(minLength: 50)
                Text(msg.text)
                    .font(.system(size: 16, design: .rounded)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Theme.neon, in: BubbleShape(mine: true))
                    .shadow(color: Theme.magenta.opacity(0.35), radius: 10, y: 4)
                    .textSelection(.enabled)
            }
        case .assistant:
            let shown = ChatModel.visible(msg.text.replacingOccurrences(of: "</tool>", with: ""))
            HStack(alignment: .top, spacing: 8) {
                Group {
                    if shown.isEmpty { TypingDots().padding(.vertical, 5) }
                    else if let md = try? AttributedString(markdown: shown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) { Text(md) }
                    else { Text(shown) }
                }
                .font(.system(size: 16, design: .rounded)).foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.ultraThinMaterial, in: BubbleShape(mine: false))
                .overlay(BubbleShape(mine: false).stroke(LinearGradient(colors: [Theme.cyan.opacity(0.5), Theme.violet.opacity(0.15)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
                .textSelection(.enabled)
                Spacer(minLength: 40)
            }
        case .tool:
            HStack(spacing: 6) {
                Image(systemName: "bolt.fill").foregroundStyle(Theme.cyan)
                Text(msg.text).lineLimit(3)
            }
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.65))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Theme.cyan.opacity(0.08), in: Capsule())
            .overlay(Capsule().stroke(Theme.cyan.opacity(0.3), lineWidth: 0.8))
        }
    }
}

/// Rounded bubble with one tighter corner, like a speech bubble.
struct BubbleShape: Shape {
    var mine: Bool
    func path(in r: CGRect) -> Path {
        let big: CGFloat = 18, small: CGFloat = 5
        return Path(roundedRect: r, cornerRadii: .init(topLeading: big, bottomLeading: mine ? big : small,
                                                         bottomTrailing: mine ? small : big, topTrailing: big))
    }
}
