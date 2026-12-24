import SwiftUI

@main
struct PhotoCullApp: App {
    @StateObject private var vm = PhotoCullViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(vm)
                .preferredColorScheme(.dark)
        }
    }
}
