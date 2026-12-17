import Foundation
import HatbandCore
import Testing
@testable import Hatband

/// Pronouns and title in the editors: the draft takes and checks them as a
/// recipient's phone would, the owner blob keeps them, and the persona's
/// company toggle names the title it also carries.
struct PronounsTitleEditorTests {
    private func draft() -> ProfileDraft {
        var draft = ProfileDraft()
        draft.name = "Leopold Bloom"
        return draft
    }

    @Test func bothCommitTrimmedAndLoadBack() throws {
        var d = draft()
        d.pronouns = "  he/him "
        d.title = " Advertisement canvasser "
        let profile = try #require(d.commit().profile)
        #expect(profile.pronouns == "he/him")
        #expect(profile.title == "Advertisement canvasser")
        let reloaded = ProfileDraft(profile: profile)
        #expect(reloaded.pronouns == "he/him")
        #expect(reloaded.title == "Advertisement canvasser")
    }

    @Test func blankIsAbsent() throws {
        var d = draft()
        d.pronouns = "   "
        let profile = try #require(d.commit().profile)
        #expect(profile.pronouns == nil)
        #expect(profile.title == nil)
    }

    /// Over the cap, or carrying a character a card refuses: a problem on
    /// the field, and nothing saved.
    @Test func overLongOrHostileIsRefusedOnItsField() {
        var d = draft()
        d.pronouns = String(repeating: "x", count: Limits.file.pronouns + 1)
        d.title = "CEO\u{202E}"
        let result = d.commit()
        #expect(result.profile == nil)
        #expect(result.problems["pronouns"] != nil)
        #expect(result.problems["title"] != nil)
        #expect(ProfileEditorView.firstProblem(in: result.problems, custom: []) == "pronouns")
        d.pronouns = String(repeating: "x", count: Limits.file.pronouns)
        d.title = String(repeating: "y", count: Limits.file.title)
        #expect(d.commit().problems.isEmpty)
    }

    /// 1.0's owner card never had them; the 1.1 owner blob keeps them.
    @Test func ownerBlobKeepsThem() throws {
        var profile = Profile()
        profile.name = "Molly Bloom"
        profile.pronouns = "she/her"
        profile.title = "Soprano"
        let bytes = OwnerCodec.encode(profile: profile, personas: [], settings: Settings())
        #expect(try OwnerCodec.decode(bytes).profile == profile)
        var alias = Persona(id: [3, 3, 3, 3, 3, 3, 3, 3], label: "Stage", keyIndex: 1)
        alias.aliasProfile = profile
        let withAlias = OwnerCodec.encode(profile: Profile(), personas: [alias], settings: Settings())
        #expect(try OwnerCodec.decode(withAlias).personas.first?.aliasProfile?.title == "Soprano")
    }

    @Test func companyToggleNamesTheTitle() {
        #expect(PersonaEditorView.companyToggleLabel(company: "Freeman's Journal", title: "Canvasser") == "Company and title")
        #expect(PersonaEditorView.companyToggleLabel(company: "Freeman's Journal", title: nil) == "Company")
        #expect(PersonaEditorView.companyToggleLabel(company: nil, title: "Canvasser") == "Title")
        #expect(PersonaEditorView.companyToggleLabel(company: nil, title: nil) == nil)
    }
}
