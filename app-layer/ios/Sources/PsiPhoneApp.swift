import SwiftUI

@main
struct PsiPhoneApp: App {
    @StateObject private var store = PhoneStore()

    var body: some Scene {
        WindowGroup {
            PhoneRootView(store: store)
        }
    }
}
