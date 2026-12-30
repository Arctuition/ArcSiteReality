//
//  ARFenceLookPanel.swift
//  ArcSiteRealityKit
//
//  The development panel that changes the look while the fence is in view (docs/look-tuning.md).
//

import SwiftUI

struct ARFenceLookPanel: View {
    @ObservedObject var tuner: ARFenceLookTuner
    let kit: ARFenceKit?
    var bottomInset: CGFloat = 0
    let onClose: () -> Void
    @State private var copies = 0

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(ARFenceLook.sections, id: \.title) { section in
                        Text(LocalizedStringKey(section.title))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.black.opacity(0.45))
                            .padding(.top, 14)
                            .padding(.bottom, 2)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(section.controls, id: \.key) { row($0) }
                    }
                }
                .padding(.leading, 16)
                .padding(.trailing, 4)
                .padding(.bottom, bottomInset + 8)
            }
        }
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("Look")
                .foregroundColor(.black.opacity(0.85))
                .font(.system(size: 17, weight: .semibold))
            Spacer()
            headerButton("Reset all", action: tuner.resetAll)
                .disabled(tuner.look.changed.isEmpty)
                .opacity(tuner.look.changed.isEmpty ? 0.35 : 1)
            headerButton(copies > 0 ? "Copied" : "Copy") {
                tuner.copy(kit: kit)
                copies += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copies -= 1 }
            }
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.body)
                    .foregroundColor(.black.opacity(0.65))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("Close"))
        }
        .buttonStyle(.plain)
        .lineLimit(1)
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .frame(height: 48)
    }

    private func headerButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Constants.ARFence.colorLabelActionPrimary)
                .padding(.horizontal, 10)
                .frame(minWidth: 72, minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    // MARK: - Rows

    private func row(_ control: ARFenceLook.Control) -> some View {
        let key = control.key
        let hint = kit.flatMap { tuner.look.hint(key, kit: $0) }
        let isChanged = tuner.look.changed[key] != nil
        let value = Binding(get: { tuner.look[key] }, set: { tuner.set(key, $0) })
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(LocalizedStringKey(control.title))
                    .font(.system(size: 14, weight: isChanged ? .semibold : .regular))
                    .foregroundColor(isChanged ? Constants.ARFence.colorLabelActionPrimary : .black.opacity(0.85))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if let hint {
                    Text(LocalizedStringKey(hint))
                        .font(.system(size: 11))
                        .foregroundColor(.black.opacity(0.65))
                        .lineLimit(1)
                }
            }
            .opacity(hint == nil ? 1 : 0.55)
            .frame(maxWidth: control.isSlider ? 112 : .infinity, alignment: .leading)

            switch control.kind {
            case .toggle:
                Toggle("", isOn: Binding(get: { value.wrappedValue != 0 }, set: { value.wrappedValue = $0 ? 1 : 0 }))
                    .labelsHidden()
                    .tint(Constants.ARFence.colorLabelActionPrimary)
                    .disabled(hint != nil)
                    .accessibilityLabel(Text(LocalizedStringKey(control.title)))
            case .slider(let range, _, let text):
                Slider(value: value, in: range)
                    .tint(Constants.ARFence.colorLabelActionPrimary)
                    .disabled(hint != nil)
                    .accessibilityLabel(Text(LocalizedStringKey(control.title)))
                    .accessibilityValue(Text(verbatim: text(value.wrappedValue)))
                Text(verbatim: text(value.wrappedValue))
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundColor(.black.opacity(hint == nil ? 0.65 : 0.3))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: 66, alignment: .trailing)
            }

            Button {
                tuner.reset(key)
            } label: {
                Image(systemName: "arrow.uturn.backward.circle")
                    .font(.system(size: 18))
                    .foregroundColor(Constants.ARFence.colorLabelActionPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isChanged ? 1 : 0)
            .disabled(!isChanged)
            .accessibilityHidden(!isChanged)
            .accessibilityLabel(Text("Reset \(control.title)"))
        }
        .frame(minHeight: 48)
    }
}

private extension ARFenceLook.Control {
    var isSlider: Bool {
        if case .slider = kind { return true }
        return false
    }
}
