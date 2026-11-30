import SwiftUI

@main
struct AntigravitySwitcherApp: App {
    @State private var store = AccountStore()

    var body: some Scene {
        WindowGroup("AntiGravity 账号管家") {
            MainWindowView(store: store)
        }
        .defaultSize(width: 520, height: 560)
    }
}
