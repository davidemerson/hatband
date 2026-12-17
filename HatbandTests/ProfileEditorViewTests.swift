import Foundation
import HatbandCore
import Testing
@testable import Hatband

/// Done refused with a problem below the fold looked like a dead button.
/// It now scrolls to the first problem, top to bottom as the form shows them.
struct ProfileEditorViewTests {
    @Test func doneScrollsToTheFirstProblemOnTheForm() {
        let first = ProfileDraft.CustomDraft(id: UUID(), label: "a", value: "", kind: .text)
        let second = ProfileDraft.CustomDraft(id: UUID(), label: "b", value: "", kind: .text)
        let custom = [first, second]
        func firstProblem(_ keys: [String]) -> String? {
            ProfileEditorView.firstProblem(in: Dictionary(uniqueKeysWithValues: keys.map { ($0, "no") }), custom: custom)
        }
        #expect(firstProblem([]) == nil)
        #expect(firstProblem(["gpgKey", "email", "name"]) == "name")
        #expect(firstProblem(["gpgKey", "email"]) == "email")
        #expect(firstProblem(["custom", "custom-\(second.id.uuidString)", "custom-\(first.id.uuidString)"])
            == "custom-\(first.id.uuidString)", "custom rows in the order shown, the count below them")
        #expect(firstProblem(["custom", "ssh"]) == "ssh")
        #expect(firstProblem(["custom"]) == "custom")
    }
}
