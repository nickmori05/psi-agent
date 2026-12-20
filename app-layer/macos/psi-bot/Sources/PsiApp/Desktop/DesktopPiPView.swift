import AppKit
import SwiftUI
import PsiCore

/// Small live VM preview in the top-right, draggable like a video PiP.
/// Expand it to take over mouse/keyboard.
struct DesktopPiPView: View {
    @State private var frame: NSImage?
    @State private var offset: CGSize = .zero
    @State private var expanded = false
    @State private var takeControl = false
    private let service = PsiService()
    private let width: CGFloat = 286
    private let height: CGFloat = 161

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                if !expanded {
                    pip
                        .frame(width: width, height: height)
                        .offset(offset)
                        .padding(.top, 58)
                        .padding(.trailing, 18)
                        .gesture(
                            DragGesture(minimumDistance: 2)
                                .onChanged { value in
                                    offset = CGSize(
                                        width: offset.width + value.translation.width,
                                        height: offset.height + value.translation.height
                                    )
                                }
                                .onEnded { _ in
                                    let maxX = max(0, geo.size.width - width - 118)
                                    let maxY = max(0, geo.size.height - height - 170)
                                    offset.width = min(maxX, max(-40, offset.width))
                                    offset.height = min(maxY, max(-45, offset.height))
                                }
                        )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .task { await poll() }
        .sheet(isPresented: $expanded) {
            DesktopExpandedView(frame: $frame, takeControl: $takeControl)
                .frame(width: 1000, height: 640)
        }
    }

    private var pip: some View {
        ZStack(alignment: .topLeading) {
            if let frame {
                Image(nsImage: frame)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height)
                    .clipped()
            } else {
                Color(red: 0.07, green: 0.09, blue: 0.13)
                    .overlay(
                        VStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Psi VM")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    )
            }

            LinearGradient(
                colors: [.black.opacity(0.6), .clear, .black.opacity(0.55)],
                startPoint: .top,
                endPoint: .bottom
            )

            HStack(spacing: 8) {
                Image(systemName: "rectangle.inset.filled.and.person.filled")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text("PSI VM")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.85))
                Spacer()
                Button {
                    takeControl = true
                    expanded = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .help("Expand and take control")
            }
            .padding(9)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.55), radius: 18, x: 0, y: 8)
        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @MainActor
    private func poll() async {
        while !Task.isCancelled {
            if let data = await service.desktopFrame(width: 640),
               let image = NSImage(data: data) {
                frame = image
            }
            try? await Task.sleep(for: .milliseconds(expanded ? 350 : 750))
        }
    }
}

private struct DesktopExpandedView: View {
    @Binding var frame: NSImage?
    @Binding var takeControl: Bool
    @State private var input = ""
    @State private var key = ""
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss
    private let service = PsiService()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.inset.filled.and.person.filled")
                    .foregroundStyle(.white.opacity(0.8))
                Text("Psi VM")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button(takeControl ? "Take Control: ON" : "Take Control") {
                    takeControl.toggle()
                    if takeControl { typing = true }
                }
                .tint(takeControl ? .green : .blue)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            GeometryReader { geo in
                ZStack {
                    Color.black
                    if let frame {
                        Image(nsImage: frame)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .onContinuousHover { phase in
                                guard takeControl, case let .active(location) = phase else { return }
                                Task { await service.desktopInput(["type": "move", "x": Int(location.x / geo.size.width * 1920.0), "y": Int(location.y / geo.size.height * 1080.0)]) }
                            }
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onEnded { value in
                                        guard takeControl else { return }
                                        let start = map(value.startLocation, in: geo.size)
                                        let end = map(value.location, in: geo.size)
                                        let moved = hypot(value.translation.width, value.translation.height)
                                        if moved < 4 {
                                            Task { await service.desktopInput(["type": "click", "x": start.x, "y": start.y, "button": 1]) }
                                        } else {
                                            Task { await service.desktopInput(["type": "drag", "x1": start.x, "y1": start.y, "x2": end.x, "y2": end.y]) }
                                        }
                                    }
                            )
                    } else {
                        ProgressView()
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if takeControl {
                        Text("Take Control active — click, drag, and type into the VM")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.black.opacity(0.55), in: Capsule())
                            .padding(12)
                    }
                }
            }
            .frame(height: 540)
            .clipped()

            if takeControl {
                HStack(spacing: 10) {
                    TextField("Type into VM…", text: $input)
                        .textFieldStyle(.roundedBorder)
                        .focused($typing)
                        .onSubmit { sendText() }
                    Button("Type") { sendText() }
                    Button("Enter") { sendKey("Return") }
                    Button("Tab") { sendKey("Tab") }
                    Button("Esc") { sendKey("Escape") }
                }
                .padding(12)
            } else {
                Text("Click Take Control to drive the VM.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(12)
            }
        }
        .background(PsiTheme.canvasBackground)
    }

    private func map(_ point: CGPoint, in size: CGSize) -> (x: Int, y: Int) {
        (Int((point.x / max(1, size.width) * 1920.0).rounded()),
         Int((point.y / max(1, size.height) * 1080.0).rounded()))
    }

    private func sendText() {
        let text = input
        guard !text.isEmpty else { return }
        input = ""
        Task { await service.desktopInput(["type": "type", "text": text]) }
    }

    private func sendKey(_ key: String) {
        Task { await service.desktopInput(["type": "key", "key": key]) }
    }
}
