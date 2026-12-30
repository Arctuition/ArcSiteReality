//
//  ARFenceKitGatePanel.swift
//  ArcSiteRealityKit
//
//  The settings of a kit session without styles: only the gate, since the style, colour and height were picked before AR
//  opened.
//

import SwiftUI

extension ARFenceKit.Gate {
    var title: String {
        let width = "\(String(format: "%g", widthFt)) \("ft".localized)"
        return leaf == .double ? "\(width) \("Double".localized)" : width
    }
}

struct ARFenceKitGatePanel: View {
    static let height: CGFloat = 260

    let gates: [ARFenceKit.Gate]
    let selectedIndex: Int
    let onConfirm: (Int) -> Void
    @State private var pendingIndex: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ZStack {
                Text("Gate Width")
                    .foregroundColor(.black.opacity(0.85))
                    .font(.system(size: 17, weight: .semibold))
                    .frame(maxWidth: .infinity)

                HStack {
                    Spacer()
                    Button("Confirm") {
                        withAnimation { onConfirm(pendingIndex ?? selectedIndex) }
                    }
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(Constants.ARFence.colorLabelActionPrimary)
                }
            }

            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 12) {
                    ForEach(gates.indices, id: \.self) { index in
                        gateButton(index)
                    }
                }
                .padding(1)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(red: 0.94, green: 0.96, blue: 0.95))
    }

    private func gateButton(_ index: Int) -> some View {
        ARFenceKitChip(title: gates[index].title, isSelected: index == pendingIndex ?? selectedIndex) {
            pendingIndex = index
        }
    }
}

struct ARFenceKitChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                .foregroundColor(isSelected ? Constants.ARFence.colorLabelActionPrimary : .black.opacity(0.65))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(isSelected ? Constants.ARFence.colorLabelActionPrimary : .black.opacity(0.1), lineWidth: isSelected ? 2 : 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
