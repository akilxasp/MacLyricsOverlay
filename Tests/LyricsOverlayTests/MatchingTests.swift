import XCTest
@testable import LyricsOverlay

/// The parsing and matching rules that decide which lyrics and which album art a track gets.
final class MatchingTests: XCTestCase {
    func testLRCParserSortsAndSplitsMultiTimestampLines() {
        let lines = LRCParser.parse("""
            [ar:Someone]
            [00:01.50]Hello
            [00:03.00][00:10.00]Chorus
            not a lyric line
            [00:05.00]
            """)
        XCTAssertEqual(lines.map(\.time), [1.5, 3, 5, 10])
        XCTAssertEqual(lines.map(\.text), ["Hello", "Chorus", "", "Chorus"])
        XCTAssertEqual(lines.map(\.id), [0, 1, 2, 3])
    }

    func testCleanTitleDropsVersionNotes() {
        XCTAssertEqual(LyricsService.cleanTitle("Song (Remastered 2011) - Live"), "Song")
        XCTAssertEqual(LyricsService.cleanTitle("Song [Explicit]"), "Song")
        XCTAssertEqual(LyricsService.cleanTitle("Plain Title"), "Plain Title")
    }

    func testNormalize() {
        XCTAssertEqual(ArtworkSearch.normalize("Abbey Road (Remastered 2019)"), "abbey road")
        XCTAssertEqual(ArtworkSearch.normalize("Thriller - Single"), "thriller")
        XCTAssertEqual(ArtworkSearch.normalize("Song (feat. Someone)"), "song")
        XCTAssertEqual(ArtworkSearch.normalize("Rock & Roll"), "rock and roll")
        XCTAssertEqual(ArtworkSearch.normalize("Don’t Stop"), "dont stop")
        XCTAssertEqual(ArtworkSearch.normalize("Beyoncé"), "beyonce")
    }

    func testPrimaryArtistIsTheFirstCreditOnBothSides() {
        XCTAssertEqual(ArtworkSearch.primaryArtist("A feat. B"), "a")
        XCTAssertEqual(ArtworkSearch.primaryArtist("Earth, Wind & Fire"), "earth")
        // The player and iTunes may credit the same act differently; both must reduce to the same key.
        XCTAssertEqual(ArtworkSearch.primaryArtist("Simon & Garfunkel"), ArtworkSearch.primaryArtist("Simon and Garfunkel"))
        XCTAssertEqual(ArtworkSearch.primaryArtist("Radiohead"), "radiohead")
    }

    func testOverlap() {
        XCTAssertEqual(ArtworkSearch.overlap("a b c", "a b d"), 2.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(ArtworkSearch.overlap("", "a"), 0)
    }

    func testReadableColorsKeepWhiteTextLegible() {
        for c in [Palette.RGB(r: 1, g: 1, b: 1), Palette.RGB(r: 1, g: 1, b: 0), Palette.RGB(r: 0, g: 0, b: 0)] {
            XCTAssertGreaterThanOrEqual(Palette.contrastWithWhite(Palette.readable(c)), 2.3, "\(c)")
        }
    }
}
