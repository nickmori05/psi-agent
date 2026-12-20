import Foundation
import PsiCore

@main
struct PsiSmoke {
    static func main() async {
        do {
            try await PsiService().run(text: "Reply with exactly: PILOT ONLINE") { event in
                print("EVENT \(event.name) \(String(data: event.payload, encoding: .utf8) ?? "")")
            }
            print("SMOKE OK")
        } catch {
            print("SMOKE FAILED: \(error.localizedDescription)")
            exit(1)
        }
    }
}
