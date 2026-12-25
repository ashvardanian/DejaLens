/**
 *  @file swift/App.swift
 *  @author Ash Vardanian
 *  @date April 13, 2024
 *  @brief Entry point of the camera that finds photos you already have.
 *
 *  One `SearchModel` and one `PhotoLibrary` live as long as the app, and every view reads them from
 *  the environment. Neither does any work until `ContentView` appears and opens them.
 */

import SwiftUI

@main
struct DejaLensApp: App {
    @State private var searchModel = SearchModel()
    @State private var library = PhotoLibrary()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(searchModel)
                .environment(library)
        }
    }
}
