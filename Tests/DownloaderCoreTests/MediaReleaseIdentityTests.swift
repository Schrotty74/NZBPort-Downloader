import DownloaderCore
import Testing

@Test func identifiesSameMovieAcrossResolutionsAndCorrectionTags() {
    let standard = MediaReleaseIdentity(title: "Blade.Runner.2049.2017.German.1080p.WEB.H265")
    let fourK = MediaReleaseIdentity(title: "Blade Runner 2049 2017 German 2160p WEB H265")
    let corrected = MediaReleaseIdentity(title: "Blade.Runner.2049.2017.German.2160p.WEB.PROPER.H265")
    #expect(standard == fourK)
    #expect(standard == corrected)
    #expect(MediaReleaseIdentity.isCorrection("Blade.Runner.2049.2017.German.2160p.WEB.PROPER.H265"))
}

@Test func requiresMovieYearAndExplicitResolutionAndKeepsYearInTitleDistinct() {
    let first = MediaReleaseIdentity(title: "Blade.Runner.2049.2017.1080p.WEB")
    let otherYear = MediaReleaseIdentity(title: "Blade.Runner.2049.1982.2160p.WEB")
    #expect(first != otherYear)
    #expect(MediaReleaseIdentity(title: "Blade.Runner.2049.1080p.WEB") == nil)
    #expect(MediaReleaseIdentity(title: "Blade.Runner.2049.2017.WEB") == nil)
    #expect(MediaReleaseIdentity(title: "Example.Game.2024.1080p.PC.Game") == nil)
}

@Test func identifiesExactSingleEpisodeAcrossResolutionsAndCorrectionTags() {
    let one = MediaReleaseIdentity(title: "Bad.Monkey.2024.S02E02.German.720p.WEB")
    let two = MediaReleaseIdentity(title: "Bad Monkey 2024 2x02 German 2160p WEB REPACK2")
    let otherEpisode = MediaReleaseIdentity(title: "Bad.Monkey.2024.S02E03.German.1080p.WEB")
    #expect(one == two)
    #expect(one != otherEpisode)
    #expect(MediaReleaseIdentity.isCorrection("Bad.Monkey.2024.S02E02.German.720p.WEB.REPACK2"))
}

@Test(arguments: [
    "Example.Show.S02E01E02.2024.1080p.WEB",
    "Example.Show.S02E01-E02.2024.1080p.WEB",
    "Example.Show.S02.2024.1080p.WEB",
    "Example.Show.S02E01.2024.1080p.WEB.Extended",
    "Example.Show.S02E01.2024.1080p.WEB.Directors.Cut"
])
func rejectsAmbiguousOrDistinctSeriesReleases(title: String) {
    #expect(MediaReleaseIdentity(title: title) == nil)
}

@Test func correctionDetectionPreservesOrdinaryTitleWords() {
    #expect(!MediaReleaseIdentity.isCorrection("Real.Madrid.2024.1080p.WEB"))
    #expect(!MediaReleaseIdentity.isCorrection("A.Proper.Title.2024.1080p.WEB"))
    #expect(MediaReleaseIdentity.isCorrection("A.Title.2024.1080p.WEB.REAL"))
    #expect(MediaReleaseIdentity(title: "A.Proper.Title.2024.1080p.WEB") != nil)
    #expect(MediaReleaseIdentity(title: "Real.Madrid.2024.1080p.WEB")
        != MediaReleaseIdentity(title: "Madrid.2024.1080p.WEB.REAL"))
    #expect(MediaReleaseIdentity(title: "A.Proper.Title.2024.1080p.WEB")
        != MediaReleaseIdentity(title: "A.Title.2024.1080p.WEB"))
}
