// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import ChronoCarCore

/// Camera/simulator feed with pixel-accurate aspect-fit mapping for the finish line,
/// corridor band, live car detection boxes, debug mask, and click/drag car calibration.
struct LiveCameraOverlay: View {
    @ObservedObject var viewModel: RaceViewModel
    var eyedropperTargetCarIndex: Int? = nil

    @State private var dragStart: CGPoint? = nil
    @State private var dragCurrent: CGPoint? = nil

    var body: some View {
        GeometryReader { geo in
            let imageSize = viewModel.lastFrameImage?.size ?? CGSize(width: 16, height: 10)
            let videoRect = fittedRect(imageSize: imageSize, in: geo.size)

            ZStack(alignment: .topLeading) {
                Color.black

                if let image = viewModel.lastFrameImage {
                    Image(nsImage: image)
                        .resizable()
                        .frame(width: videoRect.width, height: videoRect.height)
                        .position(x: videoRect.midX, y: videoRect.midY)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "video.slash")
                            .font(.system(size: 28))
                            .foregroundStyle(.secondary)
                        Text(viewModel.cameraAvailable ? "Avvio della fotocamera…" : "Nessuna sorgente video attiva")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if (viewModel.showDebugMask || viewModel.showBackgroundDifference || viewModel.showCalibrationPreview),
                   let mask = viewModel.debugMaskImage {
                    Image(nsImage: mask)
                        .resizable()
                        .frame(width: videoRect.width, height: videoRect.height)
                        .position(x: videoRect.midX, y: videoRect.midY)
                        .opacity(viewModel.showBackgroundDifference ? 0.72 : 0.62)
                        .allowsHitTesting(false)
                }

                // Corridor band + Finish line + Handles inside exact videoRect
                FinishLineOverlay(viewModel: viewModel, videoRect: videoRect)

                // Live detected cars bounding boxes & confidence badges
                DetectionBoxesOverlay(
                    detections: viewModel.latestDetections,
                    roster: viewModel.roster,
                    videoRect: videoRect
                )
                .allowsHitTesting(false)

                // Calibration drag-selection rectangle
                if let start = dragStart, let current = dragCurrent {
                    let selRect = CGRect(
                        x: min(start.x, current.x),
                        y: min(start.y, current.y),
                        width: abs(current.x - start.x),
                        height: abs(current.y - start.y)
                    )
                    Rectangle()
                        .fill(Color.cyan.opacity(0.18))
                        .overlay(Rectangle().stroke(Color.cyan, style: StrokeStyle(lineWidth: 2, dash: [5, 3])))
                        .frame(width: selRect.width, height: selRect.height)
                        .position(x: selRect.midX, y: selRect.midY)
                        .allowsHitTesting(false)
                }

                // Interactive click/drag layer when eyedropper/region sampler is armed
                if let carIndex = eyedropperTargetCarIndex, viewModel.eyedropperArmed {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    if dragStart == nil { dragStart = value.startLocation }
                                    dragCurrent = value.location
                                }
                                .onEnded { value in
                                    let start = dragStart ?? value.startLocation
                                    let end = value.location
                                    dragStart = nil
                                    dragCurrent = nil

                                    let dist = hypot(end.x - start.x, end.y - start.y)
                                    if dist < 8 {
                                        let norm = toNormalizedPoint(end, in: videoRect)
                                        viewModel.eyedrop(at: norm, carIndex: carIndex)
                                    } else {
                                        let p1 = toNormalizedPoint(start, in: videoRect)
                                        let p2 = toNormalizedPoint(end, in: videoRect)
                                        let normRect = CGRect(
                                            x: min(p1.x, p2.x),
                                            y: min(p1.y, p2.y),
                                            width: max(0.015, abs(p2.x - p1.x)),
                                            height: max(0.015, abs(p2.y - p1.y))
                                        )
                                        viewModel.sampleCarRegion(normalizedRect: normRect, carIndex: carIndex)
                                    }
                                }
                        )
                        .overlay(alignment: .topLeading) {
                            HStack(spacing: 6) {
                                Image(systemName: "scope")
                                Text("Modalità campionamento attiva — clicca o trascina sull'auto")
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().stroke(Color.cyan.opacity(0.8), lineWidth: 1))
                            .padding(10)
                        }
                }

                // Negative sample layer ("this is not a car"): click or drag an object to ignore.
                if viewModel.negativeSampleArmed {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    if dragStart == nil { dragStart = value.startLocation }
                                    dragCurrent = value.location
                                }
                                .onEnded { value in
                                    let start = dragStart ?? value.startLocation
                                    let end = value.location
                                    dragStart = nil
                                    dragCurrent = nil

                                    let dist = hypot(end.x - start.x, end.y - start.y)
                                    let normRect: CGRect
                                    if dist < 8 {
                                        let norm = toNormalizedPoint(end, in: videoRect)
                                        normRect = CGRect(
                                            x: max(0.0, norm.x - 0.02),
                                            y: max(0.0, norm.y - 0.02),
                                            width: 0.04,
                                            height: 0.04
                                        )
                                    } else {
                                        let p1 = toNormalizedPoint(start, in: videoRect)
                                        let p2 = toNormalizedPoint(end, in: videoRect)
                                        normRect = CGRect(
                                            x: min(p1.x, p2.x),
                                            y: min(p1.y, p2.y),
                                            width: max(0.015, abs(p2.x - p1.x)),
                                            height: max(0.015, abs(p2.y - p1.y))
                                        )
                                    }
                                    viewModel.addNegativeSample(normalizedRect: normRect)
                                }
                        )
                        .overlay(alignment: .topLeading) {
                            HStack(spacing: 6) {
                                Image(systemName: "nosign")
                                Text("Clicca o trascina l'oggetto da ignorare (non è un'auto)")
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().stroke(Color.orange.opacity(0.8), lineWidth: 1))
                            .padding(10)
                        }
                }

                // Latency / FPS HUD pill
                HStack(spacing: 8) {
                    Circle()
                        .fill(viewModel.snapshot.status == .running ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(String(format: "%.1f ms", viewModel.processingLatencyMs))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                    Text("·")
                    Text("\(viewModel.latestDetections.count) rilevate")
                        .font(.system(size: 10, weight: .medium))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(.black.opacity(0.65), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.15), lineWidth: 1))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(10)
                .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(.white.opacity(0.14), lineWidth: 1)
            )
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
    }

    private func fittedRect(imageSize: CGSize, in container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, container.width > 0, container.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(
            x: (container.width - w) * 0.5,
            y: (container.height - h) * 0.5,
            width: w,
            height: h
        )
    }

    private func toNormalizedPoint(_ pt: CGPoint, in rect: CGRect) -> NormalizedPoint {
        NormalizedPoint(
            x: (pt.x - rect.minX) / max(1, rect.width),
            y: (pt.y - rect.minY) / max(1, rect.height)
        )
    }
}

private struct FinishLineOverlay: View {
    @ObservedObject var viewModel: RaceViewModel
    let videoRect: CGRect

    var body: some View {
        let start = viewModel.calibration.finishLineStart
        let end = viewModel.calibration.finishLineEnd
        let pA = CGPoint(x: videoRect.minX + start.x * videoRect.width, y: videoRect.minY + start.y * videoRect.height)
        let pB = CGPoint(x: videoRect.minX + end.x * videoRect.width, y: videoRect.minY + end.y * videoRect.height)

        let dx = pB.x - pA.x
        let dy = pB.y - pA.y
        let len = max(1.0, hypot(dx, dy))
        // Left-hand normal in screen coords matches CalibrationConfig geometry
        let nx = -dy / len
        let ny = dx / len
        let avgScale = (videoRect.width + videoRect.height) * 0.5
        let halfW = CGFloat(viewModel.calibration.corridorHalfWidth) * avgScale

        ZStack {
            // Shaded detection corridor polygon
            Path { path in
                path.move(to: CGPoint(x: pA.x + nx * halfW, y: pA.y + ny * halfW))
                path.addLine(to: CGPoint(x: pB.x + nx * halfW, y: pB.y + ny * halfW))
                path.addLine(to: CGPoint(x: pB.x - nx * halfW, y: pB.y - ny * halfW))
                path.addLine(to: CGPoint(x: pA.x - nx * halfW, y: pA.y - ny * halfW))
                path.closeSubpath()
            }
            .fill(Color.cyan.opacity(0.12))
            .overlay(
                Path { path in
                    path.move(to: CGPoint(x: pA.x + nx * halfW, y: pA.y + ny * halfW))
                    path.addLine(to: CGPoint(x: pB.x + nx * halfW, y: pB.y + ny * halfW))
                    path.move(to: CGPoint(x: pA.x - nx * halfW, y: pA.y - ny * halfW))
                    path.addLine(to: CGPoint(x: pB.x - nx * halfW, y: pB.y - ny * halfW))
                }
                .stroke(Color.cyan.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            )
            .allowsHitTesting(false)

            // Main finish line
            Path { path in
                path.move(to: pA)
                path.addLine(to: pB)
            }
            .stroke(Color.white.opacity(0.95), lineWidth: 2.5)
            .shadow(color: .black.opacity(0.7), radius: 2)
            .allowsHitTesting(false)

            // Direction indicator at midpoint
            if viewModel.calibration.crossingDirection != .either {
                let mid = CGPoint(x: (pA.x + pB.x) * 0.5, y: (pA.y + pB.y) * 0.5)
                let sign: CGFloat = viewModel.calibration.crossingDirection == .forward ? 1 : -1
                let tip = CGPoint(x: mid.x + nx * 18 * sign, y: mid.y + ny * 18 * sign)
                Path { path in
                    path.move(to: mid)
                    path.addLine(to: tip)
                }
                .stroke(Color.yellow, lineWidth: 2.5)
                .allowsHitTesting(false)
            }

            if !viewModel.eyedropperArmed && !viewModel.negativeSampleArmed {
                FinishLineHandle(viewModel: viewModel, isStart: true, videoRect: videoRect)
                FinishLineHandle(viewModel: viewModel, isStart: false, videoRect: videoRect)
            }
        }
    }
}

private struct FinishLineHandle: View {
    @ObservedObject var viewModel: RaceViewModel
    let isStart: Bool
    let videoRect: CGRect

    var body: some View {
        let point = isStart ? viewModel.calibration.finishLineStart : viewModel.calibration.finishLineEnd
        Circle()
            .fill(isStart ? Color.green : Color.orange)
            .frame(width: 14, height: 14)
            .overlay(Circle().stroke(Color.white, lineWidth: 2))
            .shadow(color: .black.opacity(0.6), radius: 2)
            .position(
                x: videoRect.minX + point.x * videoRect.width,
                y: videoRect.minY + point.y * videoRect.height
            )
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let norm = NormalizedPoint(
                            x: (value.location.x - videoRect.minX) / max(1, videoRect.width),
                            y: (value.location.y - videoRect.minY) / max(1, videoRect.height)
                        )
                        if isStart {
                            viewModel.calibration.finishLineStart = norm
                        } else {
                            viewModel.calibration.finishLineEnd = norm
                        }
                    }
                    .onEnded { _ in
                        viewModel.saveCalibration()
                    }
            )
    }
}

private struct DetectionBoxesOverlay: View {
    let detections: [CarDetection]
    let roster: [CarProfile]
    let videoRect: CGRect

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(detections) { det in
                let carColor = roster.first(where: { $0.id == det.carId })?.calibratedColor.swiftUIColor ?? .cyan
                let box = CGRect(
                    x: videoRect.minX + det.boundingBox.minX * videoRect.width,
                    y: videoRect.minY + det.boundingBox.minY * videoRect.height,
                    width: max(18, det.boundingBox.width * videoRect.width),
                    height: max(18, det.boundingBox.height * videoRect.height)
                )

                RoundedRectangle(cornerRadius: 4)
                    .stroke(carColor, lineWidth: 2)
                    .background(carColor.opacity(0.12))
                    .frame(width: box.width, height: box.height)
                    .position(x: box.midX, y: box.midY)

                Text("#\(det.carNumber) \(Int(det.confidence * 100))%")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(carColor.opacity(0.9), in: RoundedRectangle(cornerRadius: 4))
                    .position(x: box.midX, y: max(videoRect.minY + 10, box.minY - 10))
            }
        }
    }
}
