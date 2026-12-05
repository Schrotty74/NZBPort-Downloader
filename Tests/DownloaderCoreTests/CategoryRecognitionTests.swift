import DownloaderCore
import Testing

@Test(arguments: [
    ("Fixture.S02E01E02.WEB-DL", CategoryRecognition.Kind.series),
    ("Fixture.S02.BluRay", .series),
    ("Fixture.2x103.HDTV", .series),
    ("Fixture.XBOX.Series.X.BluRay", .games),
    ("Fixture.S02.Switch-TENOKE", .games),
    ("Fixture.Early.Access", .games),
    ("Fixture-RUNE", .games),
    ("Fixture.2026.UHD.Blu-Ray", .movies),
    ("Fixture.2026.1080p.WEBRip", .movies),
    ("Fixture.2026.1080p.REMUX", .movies),
    ("Fixture.1080p", .misc),
    ("Fixture.Crossweb", .misc),
    ("Fixture.PS50", .misc)
])
func detectsReleaseTypesLikeUserscript(title: String, kind: CategoryRecognition.Kind) {
    #expect(CategoryRecognition.Kind.detect(in: title) == kind)
}

@Test(arguments: [
    ("Fixture 2099 2026 Complete German DL EAC3 2160p DV HDR10Plus AMZN WEB H265", CategoryRecognition.Kind.series),
    ("blade.runner.2099.2026.complete.amzn.web", .series),
    ("Fixture.Xbox_complete", .series),
    ("Fixture.2026.Complete.AMZN.WEB", .series),
    ("Blade.Runner.2049.2017.BluRay", .movies),
    ("Fixture.Incomplete.WEB", .movies),
    ("Fixture.Completed.WEB", .movies)
])
func completeAsAWholeWordTakesPrecedenceOverOtherMarkers(title: String, kind: CategoryRecognition.Kind) {
    #expect(CategoryRecognition.Kind.detect(in: title) == kind)
}

@Test func categoryRecognitionUsesFirstAvailableTitleRuleAndOnlyFallsBackToMiscForOtherTitles() {
    var recognition = CategoryRecognition()
    recognition[.series] = "TV"
    recognition[.misc] = "*"
    recognition.rules = [
        .init(pattern: " _ ", category: "*"),
        .init(pattern: "example_show", category: "Archive"),
        .init(pattern: "EXAMPLE SHOW", category: "Special"),
        .init(pattern: "example", category: "*")
    ]
    #expect(recognition.suggestion(for: "Example.Show.S01E02", availableCategories: ["Special", "TV", "*"]) == "Special")
    #expect(recognition.suggestion(for: "Other.Show.S01E02", availableCategories: ["TV", "*"]) == "TV")
    #expect(recognition.suggestion(for: "Other.Show.S01E02", availableCategories: ["*"]) == nil)
    #expect(recognition.suggestion(for: "Other.Title", availableCategories: ["*"]) == "*")
}
