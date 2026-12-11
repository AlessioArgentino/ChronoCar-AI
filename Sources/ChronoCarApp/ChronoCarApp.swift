// Copyright 2026 Alessio Argentino
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import ChronoCarCore

@main
struct ChronoCarApp: App {
    @State private var viewModel = RaceViewModel()

    var body: some Scene {
        WindowGroup("ChronoCar") {
            MainWindow(viewModel: viewModel)
        }
        .defaultSize(width: 1180, height: 780)
    }
}