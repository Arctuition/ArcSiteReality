//
//  ARFencePhotoPreviewPanel.swift
//  ArcSite
//
//  Created by Joey Zhu on 2026/6/8.
//  Copyright © 2026 Arctuition, Inc. All rights reserved.
//

import SwiftUI

struct ARFencePhotoPreviewPanel: View, DeviceCompatibility {
    let photos: [ARFenceViewModel.TakePhoto]
    let onDeletePhoto: (ARFenceViewModel.TakePhoto) -> Void
    let onSavePhoto: (ARFenceViewModel.TakePhoto) -> Void
    let onSharePhoto: (ARFenceViewModel.TakePhoto, CGRect?) -> Void
    let onSaveAllPhotos: () -> Void
    let onSharePhotos: (CGRect?) -> Void
    let onOpenPhoto: (ARFenceViewModel.TakePhoto) -> Void

    @State private var photoPendingDeletion: ARFenceViewModel.TakePhoto?
    @State private var isSaveAllConfirmationPresented = false

    private let columns = [
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 12),
        GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: 12),
    ]

    private func deleteConfirmationBinding(for photo: ARFenceViewModel.TakePhoto) -> Binding<Bool> {
        Binding {
            photoPendingDeletion?.id == photo.id
        } set: { isPresented in
            if !isPresented, photoPendingDeletion?.id == photo.id {
                photoPendingDeletion = nil
            }
        }
    }

    var body: some View {
        ZStack {
            if isPad() {
                panelContent
            } else {
                GeometryReader { p in
                    VStack {
                        Spacer()
                        panelContent
                            .frame(height: p.size.height * 0.6 + p.safeAreaInsets.bottom)
                            .cornerRadius(10, corners: [.topLeft, .topRight])
                    }
                    .ignoresSafeArea(edges: .bottom)
                }
            }
        }
        .alert("Save all photos?", isPresented: $isSaveAllConfirmationPresented) {
            Button("Save") {
                onSaveAllPhotos()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("All photos will be saved to the Photos app on this device.")
        }
    }

    private var panelContent: some View {
        VStack(spacing: 0) {
            if !isPad() {
                Capsule()
                    .fill(Color(red: 0.26, green: 0.26, blue: 0.26, opacity: 0.3))
                    .frame(width: 36, height: 5)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
            }

            header

            if photos.isEmpty {
                emptyView
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(photos, id: \.id) { photo in
                            photoCard(photo)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 16)
                    .padding(.bottom, isPad() ? 20 : 28)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(red: 0.94, green: 0.96, blue: 0.95))
    }

    private var header: some View {
        ZStack {
            Text("Photo Gallery")
                .foregroundColor(.black.opacity(0.85))
                .font(.system(size: 17, weight: isPad() ? .heavy : .semibold))

            HStack {
                Button {
                    isSaveAllConfirmationPresented = true
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(photos.isEmpty ? Constants.ARMeasure.colorLabelGrayTransparencyQuaternary : Constants.ARFence.colorLabelActionPrimary)
                        .frame(width: 44, height: 32)
                }
                .disabled(photos.isEmpty)

                Spacer()

                shareAllButton
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, isPad() ? 16 : 0)
        .padding(.bottom, 6)
    }

    private var shareAllButton: some View {
        GeometryReader { p in
            Button {
                onSharePhotos(p.frame(in: .global))
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(photos.isEmpty ? Constants.ARMeasure.colorLabelGrayTransparencyQuaternary : Constants.ARFence.colorLabelActionPrimary)
                    .frame(width: 44, height: 32)
            }
            .disabled(photos.isEmpty)
        }
        .frame(width: 44, height: 32)
    }

    private var emptyView: some View {
        VStack {
            Spacer()
            Text("No Photos")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.black.opacity(0.45))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func photoCard(_ photo: ARFenceViewModel.TakePhoto) -> some View {
        GeometryReader { p in
            ZStack {
                Image(uiImage: photo.image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: p.size.width, height: p.size.height)
                    .clipped()

                photoActionButtons(for: photo)
                    .padding(8)
                    .frame(width: p.size.width, height: p.size.height)
            }
            .frame(width: p.size.width, height: p.size.height)
        }
        .aspectRatio(1.33, contentMode: .fit)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.black.opacity(0.1), lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            onOpenPhoto(photo)
        }
    }

    private func photoActionButtons(for photo: ARFenceViewModel.TakePhoto) -> some View {
        VStack {
            HStack {
                Spacer()
                photoShareButton(for: photo)
            }

            Spacer()

            HStack {
                photoIconButton(iconName: "trash", backgroundColor: .red.opacity(0.85)) {
                    photoPendingDeletion = photo
                }
                .confirmationDialog(
                    "Delete this photo?",
                    isPresented: deleteConfirmationBinding(for: photo),
                    titleVisibility: .visible,
                ) {
                    Button("Delete", role: .destructive) {
                        onDeletePhoto(photo)
                        photoPendingDeletion = nil
                    }
                    Button("Cancel", role: .cancel) {
                        photoPendingDeletion = nil
                    }
                } message: {
                    Text("It will be removed from the gallery and won't be exported.")
                }

                Spacer()

                photoIconButton(iconName: "square.and.arrow.down") {
                    onSavePhoto(photo)
                }
            }
        }
    }

    private func photoIconButton(
        iconName: String,
        backgroundColor: Color = .black.opacity(0.45),
        action: @escaping () -> Void,
    ) -> some View {
        Button(action: action) {
            Image(systemName: iconName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 30, height: 30)
                .background(backgroundColor)
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private func photoShareButton(for photo: ARFenceViewModel.TakePhoto) -> some View {
        GeometryReader { p in
            photoIconButton(iconName: "square.and.arrow.up") {
                onSharePhoto(photo, p.frame(in: .global))
            }
        }
        .frame(width: 30, height: 30)
    }

}

struct ARFencePhotoEnlargedView: View, DeviceCompatibility {
    let photos: [ARFenceViewModel.TakePhoto]
    @Binding var selectedPhoto: ARFenceViewModel.TakePhoto?
    let onDeletePhoto: (ARFenceViewModel.TakePhoto) -> Void
    let onSavePhoto: (ARFenceViewModel.TakePhoto) -> Void
    let onSharePhoto: (ARFenceViewModel.TakePhoto, CGRect?) -> Void

    @State private var photoPendingDeletion: ARFenceViewModel.TakePhoto?

    private let actionButtonSize: CGFloat = 44

    private var currentIndex: Int? {
        guard let selectedPhoto else { return nil }
        return photos.firstIndex { $0.id == selectedPhoto.id }
    }

    private func deleteConfirmationBinding(for photo: ARFenceViewModel.TakePhoto) -> Binding<Bool> {
        Binding {
            photoPendingDeletion?.id == photo.id
        } set: { isPresented in
            if !isPresented, photoPendingDeletion?.id == photo.id {
                photoPendingDeletion = nil
            }
        }
    }

    var body: some View {
        GeometryReader { p in
            if let index = currentIndex, photos.indices.contains(index) {
                let photo = photos[index]
                let imageHorizontalPadding: CGFloat = isPad() ? 48 : 12
                let imageTopInset = p.safeAreaInsets.top + (isPad() ? CGFloat(24) : CGFloat(12))
                let imageBottomInset = p.safeAreaInsets.bottom + (isPad() ? CGFloat(24) : CGFloat(12))
                let imageAreaWidth = max(p.size.width - imageHorizontalPadding * 2, 0)
                let imageAreaHeight = max(p.size.height - imageTopInset - imageBottomInset, 0)
                let imageSize = photo.image.size
                let imageAspectRatio = imageSize.height > 0 ? imageSize.width / imageSize.height : 1
                let areaAspectRatio = imageAreaHeight > 0 ? imageAreaWidth / imageAreaHeight : imageAspectRatio
                let displayWidth = imageAspectRatio > areaAspectRatio ? imageAreaWidth : imageAreaHeight * imageAspectRatio
                let displayHeight = imageAspectRatio > areaAspectRatio ? imageAreaWidth / imageAspectRatio : imageAreaHeight

                ZStack {
                    Color.black.opacity(0.82)
                        .ignoresSafeArea()
                        .onTapGesture {
                            selectedPhoto = nil
                        }

                    ZStack {
                        Image(uiImage: photo.image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: displayWidth, height: displayHeight)
                            .clipped()

                        if photos.count > 1 {
                            HStack {
                                pageButton(systemName: "chevron.left", isEnabled: index > 0) {
                                    selectedPhoto = photos[index - 1]
                                }

                                Spacer()

                                pageButton(systemName: "chevron.right", isEnabled: index < photos.count - 1) {
                                    selectedPhoto = photos[index + 1]
                                }
                            }
                            .padding(.horizontal, 18)
                        }

                        closeButton
                            .padding(.top, 16)
                            .padding(.trailing, 16)
                            .frame(width: displayWidth, height: displayHeight, alignment: .topTrailing)

                        HStack(spacing: 20) {
                            actionButton(systemName: "trash", backgroundColor: .red.opacity(0.85)) {
                                photoPendingDeletion = photo
                            }
                            .confirmationDialog(
                                "Delete this photo?",
                                isPresented: deleteConfirmationBinding(for: photo),
                                titleVisibility: .visible,
                            ) {
                                Button("Delete", role: .destructive) {
                                    delete(photo, at: index)
                                }
                                Button("Cancel", role: .cancel) {
                                    photoPendingDeletion = nil
                                }
                            } message: {
                                Text("It will be removed from the gallery and won't be exported.")
                            }

                            actionButton(systemName: "square.and.arrow.down") {
                                onSavePhoto(photo)
                            }

                            shareActionButton(for: photo)
                        }
                        .padding(.bottom, 18)
                        .frame(width: displayWidth, height: displayHeight, alignment: .bottom)
                    }
                    .frame(width: displayWidth, height: displayHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            } else {
                Color.clear
                    .onAppear {
                        selectedPhoto = nil
                    }
            }
        }
        .ignoresSafeArea()
    }

    private var closeButton: some View {
        Button {
            selectedPhoto = nil
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: actionButtonSize, height: actionButtonSize)
                .background(.gray.opacity(0.85))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func pageButton(systemName: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        if photos.count > 1 {
            Button(action: action) {
                Image(systemName: systemName)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(isEnabled ? .white : .white.opacity(0.28))
                    .frame(width: actionButtonSize, height: actionButtonSize)
                    .background(.black.opacity(isEnabled ? 0.45 : 0.25))
                    .clipShape(Circle())
            }
            .disabled(!isEnabled)
            .buttonStyle(.plain)
        }
    }

    private func actionButton(
        systemName: String,
        backgroundColor: Color = .black.opacity(0.5),
        action: @escaping () -> Void,
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: actionButtonSize, height: actionButtonSize)
                .background(backgroundColor)
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private func shareActionButton(for photo: ARFenceViewModel.TakePhoto) -> some View {
        GeometryReader { p in
            actionButton(systemName: "square.and.arrow.up") {
                onSharePhoto(photo, p.frame(in: .global))
            }
        }
        .frame(width: actionButtonSize, height: actionButtonSize)
    }

    private func delete(_ photo: ARFenceViewModel.TakePhoto, at index: Int) {
        let nextPhoto: ARFenceViewModel.TakePhoto?
        if photos.count <= 1 {
            nextPhoto = nil
        } else if index < photos.count - 1 {
            nextPhoto = photos[index + 1]
        } else {
            nextPhoto = photos[index - 1]
        }

        onDeletePhoto(photo)
        selectedPhoto = nextPhoto
        photoPendingDeletion = nil
    }
}
