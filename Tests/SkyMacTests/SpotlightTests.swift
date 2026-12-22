import Testing
@testable import SkyMac

@Test func rankingPrefersNameMatchesAndDropsNoise() {
    let ranked = SpotlightSearch.rank([
        "/Users/x/vcpkg/buildtrees/a/Zeppelin.png",
        "/Users/x/Library/Caches/Zeppelin plan.pdf",
        "/Users/x/Documents/deep/er/Zeppelin notes.txt",
        "/Users/x/Documents/Zeppelin plan.pdf",
        "/Users/x/Documents/.hidden-Zeppelin",
    ], query: "Zeppelin plan")
    #expect(ranked == ["/Users/x/Documents/Zeppelin plan.pdf", "/Users/x/Documents/deep/er/Zeppelin notes.txt"])
}

@Test func onlyDocumentsCountAsContentMatches() {
    #expect(SpotlightSearch.isDocument("/a/b/Report.PDF"))
    #expect(SpotlightSearch.isDocument("/a/notes.md"))
    #expect(!SpotlightSearch.isDocument("/a/run.py"))
    #expect(!SpotlightSearch.isDocument("/a/stderr.log"))
    #expect(!SpotlightSearch.isDocument("/a/image.png"))
}

@Test func iCloudDriveIsSearchedAlthoughItLivesInLibrary() {
    let icloud = "/Users/x/Library/Mobile Documents/com~apple~CloudDocs/Verträge/Mietvertrag.pdf"
    #expect(SpotlightSearch.rank([icloud, "/Users/x/Library/Caches/Mietvertrag.pdf"], query: "Mietvertrag") == [icloud])
}
