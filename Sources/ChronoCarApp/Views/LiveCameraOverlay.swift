// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import ChronoCarCore

/// Camera/simulator feed with an interactive finish-line overlay and optional debug mask.
struct LiveCameraOverlay: View {
    @ObservedObject var viewModel: RaceViewModel
    /// When armed, tapping the preview assigns the sampled color to the selected car.
    var eyedropperTargetCarIndex: Int? = nil
    @State private var lastPreviewSize = CGSize(width: 640, height: 400)

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image = viewModel.lastFrameImage {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    Rectangle().fill(.black)
                }

                FinishLineOverlay(viewModel: viewModel, size: geo.size)

                if viewModel.showDebugMask, let mask = viewModel.debugMaskImage {
                    Image(nsImage: mask)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .opacity(0.55)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onChange(of: geo.size) { _, newSize in
                lastPreviewSize = newSize
            }
        }
        .aspectRatio(16.0 / 10.0, contentMode: .fit)
        .background(.black)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture { location in
            guard let carIndex = eyedropperTargetCarIndex, viewModel.eyedropperArmed else { return }
            viewModel.eyedrop(
                at: NormalizedPoint(x: location.x / max(1, lastPreviewSize.width),
                                   y: location.y / max(1, lastPreviewSize.height)),
                carIndex: carIndex
            )
        }
    }
}

private struct FinishLineOverlay: View {
    @ObservedObject var viewModel: RaceViewModel
    let size: CGSize

    var body: some View {
        let start = viewModel.calibration.finishLineStart
        let end = viewModel.calibration.finishLineEnd
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: start.x * size.width, y: start.y * size.height))
                path.addLine(to: CGPoint(x: end.x * size.width, y: end.y * size.height))
            }
            .stroke(Color.white.opacity(0.9), lineWidth: 2)

            FinishLineHandle(viewModel: viewModel, isStart: true, size: size)
            FinishLineHandle(viewModel: viewModel, isStart: false, size: size)
        }
    }
}

private struct FinishLineHandle: View {
    @ObservedObject var viewModel: RaceViewModel
    let isStart: Bool
    let size: CGSize

    var body: some View {
        let point = isStart ? viewModel.calibration.finishLineStart : viewModel.calibration.finishLineEnd
        Circle()
            .fill(isStart ? Color.green : Color.orange)
            .frame(width: 14, height: 14)
            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
            .position(x: point.x * size.width, y: point.y * size.height)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let point = NormalizedPoint(
                            x: value.location.x / max(1, size.width),
                            y: value.location.y / max(1, size.height)
                        )
                        if isStart {
                            viewModel.calibration.finishLineStart = point
                        } else {
                            viewModel.calibration.finishLineEnd = point
                        }
                    }
            )
    }
}