//
// Copyright (c) Ash Vardanian
//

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
