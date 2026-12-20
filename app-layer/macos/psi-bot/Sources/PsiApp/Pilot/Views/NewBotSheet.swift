import SwiftUI
import PsiCore

struct NewBotSheet: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isNameFocused: Bool

    @State private var name = ""
    @State private var selectedShape: MascotShape = .starBlob
    @State private var selectedColor: PsiColor = PsiColor(hex: 0x1D9BF0)

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Header
            HStack {
                Text("New Bot")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(PsiTheme.textPrimary)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(PsiTheme.textSecondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(PsiTheme.pillFill))
                }
                .buttonStyle(.plain)
            }

            // Live mascot preview + Name field
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(PsiTheme.railSelectedFill)
                        .frame(width: 68, height: 68)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(PsiTheme.pillBorder, lineWidth: 1)
                        )

                    MascotView(
                        shape: selectedShape,
                        color: selectedColor,
                        size: 46
                    )
                    .animation(.spring(response: 0.25, dampingFraction: 0.8), value: selectedShape)
                    .animation(.easeOut(duration: 0.16), value: selectedColor)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Name")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(PsiTheme.textSecondary)
                    TextField("e.g. Atlas, Research, Code…", text: $name)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .foregroundStyle(PsiTheme.textPrimary)
                        .focused($isNameFocused)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10).fill(PsiTheme.composerFill))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(PsiTheme.pillBorder, lineWidth: 1))
                        .onSubmit {
                            if canCreate { createBot() }
                        }
                }
            }

            // Shape selector
            VStack(alignment: .leading, spacing: 8) {
                Text("Shape")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(PsiTheme.textSecondary)

                HStack(spacing: 8) {
                    ForEach(MascotShape.allCases) { shape in
                        let isSelected = selectedShape == shape
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                selectedShape = shape
                            }
                        } label: {
                            MascotView(shape: shape, color: selectedColor, size: 26)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(isSelected ? PsiTheme.railSelectedFill : PsiTheme.composerFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(
                                            isSelected ? Color.white.opacity(0.65) : PsiTheme.pillBorder,
                                            lineWidth: 1
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                        .help(shape.displayName)
                    }
                }
            }

            // Color selector
            VStack(alignment: .leading, spacing: 8) {
                Text("Color")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(PsiTheme.textSecondary)

                HStack(spacing: 12) {
                    ForEach(PsiColor.swatches, id: \.self) { swatch in
                        let isSelected = selectedColor == swatch
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                selectedColor = swatch
                            }
                        } label: {
                            Circle()
                                .fill(Color(rgb: swatch))
                                .frame(width: 24, height: 24)
                                .overlay(
                                    Circle()
                                        .stroke(Color.white, lineWidth: isSelected ? 2 : 0)
                                        .padding(-3)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(.vertical, 2)
            }

            // Footer actions
            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .buttonStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(PsiTheme.textSecondary)
                .padding(.horizontal, 12)

                Button {
                    createBot()
                } label: {
                    Text("Create Bot")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(canCreate ? Color(hex: 0x111111) : Color(hex: 0x767676))
                        .padding(.horizontal, 16)
                        .frame(height: 32)
                        .background(Capsule().fill(canCreate ? Color.white : Color(hex: 0x262626)))
                }
                .buttonStyle(.plain)
                .disabled(!canCreate)
                .animation(.easeOut(duration: 0.14), value: canCreate)
            }
        }
        .padding(22)
        .frame(width: 430)
        .background(PsiTheme.canvasBackground)
        .preferredColorScheme(.dark)
        .onAppear {
            isNameFocused = true
        }
    }

    private var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func createBot() {
        store.addBot(
            name: name,
            shape: selectedShape,
            color: selectedColor
        )
        dismiss()
    }
}
