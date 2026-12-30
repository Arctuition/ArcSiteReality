//
//  ARFenceKitStylePanel.swift
//  ArcSiteRealityKit
//
//  The settings of a kit session that can change its style: style, colour, height and gate width of the whole fence.
//

import SwiftUI

struct ARFenceKitStylePanel: View {
    let pictures: ARFenceStylePictures
    let gates: [ARFenceKit.Gate]
    let selectedGateIndex: Int
    let isBusy: Bool
    let bottomInset: CGFloat
    // The gate is nil when it was left alone.
    let onConfirm: (ARFenceStyleSelection, Int?) -> Void
    @State private var selection: ARFenceStyleSelection
    @State private var pendingGateIndex: Int?

    init(
        selection: ARFenceStyleSelection,
        pictures: ARFenceStylePictures,
        gates: [ARFenceKit.Gate],
        selectedGateIndex: Int,
        isBusy: Bool,
        bottomInset: CGFloat = 0,
        onConfirm: @escaping (ARFenceStyleSelection, Int?) -> Void,
    ) {
        self.pictures = pictures
        self.gates = gates
        self.selectedGateIndex = selectedGateIndex
        self.isBusy = isBusy
        self.bottomInset = bottomInset
        self.onConfirm = onConfirm
        _selection = State(initialValue: selection)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            GeometryReader { p in
                if p.size.width > p.size.height {
                    HStack(spacing: 0) {
                        styleGrid
                        ScrollView(.vertical, showsIndicators: false) { options.padding(.bottom, bottomInset) }
                            .frame(width: min(p.size.width / 2, 380))
                    }
                } else {
                    VStack(spacing: 0) {
                        styleGrid
                        Divider()
                        options.padding(.bottom, bottomInset)
                    }
                }
            }
            .disabled(isBusy)
            .opacity(isBusy ? 0.5 : 1)
        }
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private var header: some View {
        ZStack {
            Text("Fence Style")
                .foregroundColor(.black.opacity(0.85))
                .font(.system(size: 17, weight: .semibold))

            HStack {
                Spacer()
                if isBusy {
                    ProgressView()
                } else {
                    Button("Confirm") {
                        withAnimation { onConfirm(selection, pendingGateIndex) }
                    }
                    .buttonStyle(ConfirmButtonStyle())
                }
            }
        }
        .frame(height: 44)
    }

    // MARK: - Styles

    private var styleGrid: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(selection.styles, id: \.id) { style in
                        styleCard(style)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
                .padding(.bottom, 12)
            }
            .onAppear {
                proxy.scrollTo(selection.choice.styleId, anchor: .center)
            }
        }
    }

    private func styleCard(_ style: ARFenceStyle) -> some View {
        let isSelected = style.id == selection.choice.styleId
        return Button {
            selection.pick(style: style)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ARFenceStylePicture(name: selection.picture(of: style), pictures: pictures)
                    .cornerRadius(6)
                Text(verbatim: style.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.black.opacity(0.85))
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
                    .padding(.horizontal, 3)
            }
            .padding(5)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Constants.ARFence.colorLabelActionPrimary : .black.opacity(0.12), lineWidth: isSelected ? 2 : 1)
            }
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Constants.ARFence.colorLabelActionPrimary)
                        .font(.system(size: 20))
                        .padding(9)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .id(style.id)
    }

    // MARK: - Colour, height and gate

    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let style = selection.style {
                optionRow("Color") {
                    HStack(spacing: 4) {
                        ForEach(style.colors, id: \.name) { swatchButton($0) }
                        Text(verbatim: selection.choice.color)
                            .font(.system(size: 13))
                            .foregroundColor(.black.opacity(0.65))
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                            .padding(.leading, 3)
                    }
                    .padding(.leading, -3)  // the ring in line with the chips
                }
                chipRow("Height") {
                    ForEach(style.heightsFt, id: \.self) { height in
                        ARFenceKitChip(title: "\(height) \("ft".localized)", isSelected: height == selection.choice.heightFt) {
                            selection.pick(heightFt: height)
                        }
                    }
                }
            }
            if !gates.isEmpty {
                chipRow("Gate Width") {
                    ForEach(gates.indices, id: \.self) { index in
                        ARFenceKitChip(title: gates[index].title, isSelected: index == pendingGateIndex ?? selectedGateIndex) {
                            pendingGateIndex = index
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func optionRow<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.black.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 76, alignment: .leading)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func chipRow<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        optionRow(title) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 8)], spacing: 8, content: content)
        }
    }

    private func swatchButton(_ color: ARFenceStyle.Color) -> some View {
        let isSelected = color.name == selection.choice.color
        return Button {
            selection.pick(color: color.name)
        } label: {
            Circle()
                .fill(Color(swatch: color.swatch))
                .overlay(Circle().strokeBorder(.black.opacity(0.2), lineWidth: 1))
                .padding(4)
                .overlay {
                    if isSelected {
                        Circle().strokeBorder(Constants.ARFence.colorLabelActionPrimary, lineWidth: 2)
                    }
                }
                .frame(width: 38, height: 38)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: color.name))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct ConfirmButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .foregroundColor(Constants.ARFence.colorLabelActionPrimary)
            .opacity(configuration.isPressed ? 0.3 : 1)
            .frame(minWidth: 64, minHeight: 44, alignment: .trailing)
            .contentShape(Rectangle())
    }
}

private extension Color {
    // "#C9A06B"; grey when it is something else.
    init(swatch: String) {
        self.init(uiColor: UIColor(hexInt: Int(swatch.drop { $0 == "#" }, radix: 16) ?? 0x999999))
    }
}
