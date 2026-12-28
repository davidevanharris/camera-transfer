import SwiftUI

/// The app-wide Undo banner at the bottom of the screen: what just happened and an Undo button, for
/// six seconds (longer with VoiceOver). Announced to VoiceOver when it appears.
struct UndoBanner: View {
    @Bindable var center: UndoCenter
    /// ⌘Z undoes while the banner shows (off where a screen has its own ⌘Z, such as Cull).
    var commandZ = true
    /// Side margin (0 when the row adds its own).
    var horizontalPadding: CGFloat = Spacing.l
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        ZStack {
            if let action = center.current {
                content(action)
                .padding(.leading, Spacing.l)
                .padding(.trailing, Spacing.xs)
                .padding(.vertical, Spacing.xs)
                .frame(minHeight: 56)
                .frame(maxWidth: 520)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.card - 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.card - 4, style: .continuous)
                    .strokeBorder(Color.dsSeparator.opacity(0.5), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
                .padding(.horizontal, horizontalPadding)
                .onLongPressGesture(minimumDuration: 0.2, maximumDistance: 30, perform: {}, onPressingChanged: { pressing in
                    center.hold(pressing)
                })
                .onChange(of: focused) { _, isFocused in center.hold(isFocused) }
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .id(action.id)
                .accessibilityElement(children: .contain)
            } else if let note = center.outcomeNote {
                // What the undo really did (it was announced to VoiceOver only).
                Text(note)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Spacing.l)
                    .padding(.vertical, Spacing.s)
                    .frame(minHeight: 44)
                    .frame(maxWidth: 520)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.card - 4, style: .continuous))
                    .padding(.horizontal, horizontalPadding)
                    .onTapGesture { center.clearOutcomeNote() }
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.3), value: center.current?.id)
        .animation(.easeInOut(duration: 0.2), value: center.outcomeNote)
    }

    /// One row; at accessibility sizes the message gets the full width and the buttons go below it
    /// (never a word broken across lines).
    @ViewBuilder
    private func content(_ action: UndoAction) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    icon
                    message(action)
                }
                HStack(spacing: Spacing.m) {
                    undoButton(action)
                    Spacer(minLength: 0)
                    dismissButton
                }
            }
        } else {
            HStack(spacing: Spacing.m) {
                icon
                message(action)
                undoButton(action)
                dismissButton
            }
        }
    }

    private var icon: some View {
        Image(systemName: "arrow.uturn.backward.circle.fill")
            .font(.title3)
            .foregroundStyle(Color.accentColor)
            .accessibilityHidden(true)
    }

    private func message(_ action: UndoAction) -> some View {
        Text(action.title)
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func undoButton(_ action: UndoAction) -> some View {
        Button("Undo") { center.undoCurrent() }
            .font(.subheadline.weight(.bold))
            .lineLimit(1)
            .fixedSize()
            .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
            .keyboardShortcut(commandZ ? KeyShortcuts.undoMessage.keyboardShortcut : nil)
            .accessibilityLabel("Undo \(action.title)")
            .accessibilityFocused($focused)
    }

    private var dismissButton: some View {
        Button {
            center.dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: HitTarget.minimum, height: HitTarget.minimum)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss")
    }
}
