import SwiftUI
import PsiMobileKit

@main
struct BotIOSApp: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                BotRootView()
                    .toolbar(.hidden, for: .navigationBar)
            }
        }
    }
}
