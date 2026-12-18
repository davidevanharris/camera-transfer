import SwiftUI
import UIKit

/// The editor's slider: drag anywhere on the track to move the value relative to where it was
/// (fine control on a phone), double-tap to reset, a detent click at the default. VoiceOver:
/// adjustable (swipe up or down), with a Reset action.
struct PhotoEditSlider: View {
    let spec: PhotoEditParamSpec
    let value: Double
    /// Shown instead of `spec.format` (RAW Kelvin values, for example).
    var formatted: String? = nil
    var onChange: (Double) -> Void
    var onCommit: () -> Void
    /// Label above the value at accessibility text sizes; always beside it otherwise.
    var showsLabel = true

    @State private var dragStart: Double?
    @State private var lastSide = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isEnabled) private var isEnabled

    private var span: Double { spec.range.upperBound - spec.range.lowerBound }
    private var valueText: String { formatted ?? spec.format(value) }
    private var isDefault: Bool { abs(value - spec.defaultValue) < spec.step / 100 }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if showsLabel {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(spec.title).font(.subheadline.weight(.semibold))
                        Text(valueText).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                } else {
                    HStack {
                        Text(spec.title).font(.subheadline.weight(.semibold))
                        Spacer(minLength: Spacing.s)
                        Text(valueText)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(isDefault ? Color.secondary : Color.primary)
                    }
                }
            }
            track
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spec.title)
        .accessibilityValue(valueText)
        .accessibilityHint(spec.hint)
        .accessibilityIdentifier("editor.slider.\(spec.title)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onChange(spec.clamp(value + spec.step))
            case .decrement: onChange(spec.clamp(value - spec.step))
            @unknown default: break
            }
            onCommit()
        }
        .accessibilityAction(named: "Reset to \(spec.format(spec.defaultValue))") {
            onChange(spec.defaultValue)
            onCommit()
        }
    }

    private var track: some View {
        GeometryReader { geo in
            let width = max(geo.size.width - 24, 1)
            let position = CGFloat((value - spec.range.lowerBound) / span) * width + 12
            let origin = CGFloat((spec.defaultValue - spec.range.lowerBound) / span) * width + 12
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .frame(height: 4)
                    .padding(.horizontal, 12)
                Rectangle()
                    .fill(isEnabled ? Color.accentColor : Color.gray)
                    .frame(width: abs(position - origin), height: 4)
                    .offset(x: min(position, origin))
                if spec.defaultValue > spec.range.lowerBound && spec.defaultValue < spec.range.upperBound {
                    Rectangle()
                        .fill(Color.white.opacity(0.6))
                        .frame(width: 2, height: 12)
                        .offset(x: origin - 1)
                }
                Circle()
                    .fill(Color.white)
                    .frame(width: 22, height: 22)
                    .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                    .offset(x: position - 11)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { drag in
                        let start = dragStart ?? value
                        if dragStart == nil { dragStart = value }
                        let next = spec.clamp(start + Double(drag.translation.width / width) * span)
                        detent(next)
                        onChange(next)
                    }
                    .onEnded { _ in
                        dragStart = nil
                        onCommit()
                    }
            )
            .onTapGesture(count: 2) {
                onChange(spec.defaultValue)
                onCommit()
            }
        }
        .frame(height: HitTarget.minimum)
    }

    /// A light click when the value crosses its default.
    private func detent(_ next: Double) {
        let side = next > spec.defaultValue + spec.step / 100 ? 1 : (next < spec.defaultValue - spec.step / 100 ? -1 : 0)
        if side != lastSide {
            UISelectionFeedbackGenerator().selectionChanged()
            lastSide = side
        }
    }
}

/// A row of parameter names; the chosen one gets the slider (one slider area on a phone).
struct PhotoEditParamChips: View {
    let specs: [PhotoEditParamSpec]
    let selected: PhotoEditParam
    let isChanged: (PhotoEditParam) -> Bool
    let onSelect: (PhotoEditParam) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.s) {
                    ForEach(specs) { spec in
                        let isOn = spec.param == selected
                        Button {
                            onSelect(spec.param)
                        } label: {
                            HStack(spacing: 4) {
                                if isChanged(spec.param) {
                                    Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                                        .accessibilityHidden(true)
                                }
                                Text(spec.title)
                            }
                            .font(.footnote.weight(isOn ? .semibold : .regular))
                            .padding(.horizontal, Spacing.m)
                            .frame(minHeight: 36)
                            .foregroundStyle(isOn ? Color.black : Color.white)
                            .background(isOn ? Color.white : Color.white.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .frame(minHeight: HitTarget.minimum)
                        .id(spec.param)
                        .accessibilityLabel(spec.title + (isChanged(spec.param) ? ", changed" : ""))
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
                .padding(.horizontal, Spacing.l)
            }
            .onAppear { proxy.scrollTo(selected, anchor: .center) }
        }
    }
}
