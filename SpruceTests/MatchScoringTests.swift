import Testing
@testable import Spruce

struct MatchScoringTests {
    @Test func exactBundleIdentifierWins() {
        let result = LeftoverAnalyzer.matchScore(
            filename: "com.tinyspeck.slackmacgap.plist",
            normalizedFile: "comtinyspeckslackmacgap",
            bundleID: "com.tinyspeck.slackmacgap",
            normalizedName: "slack",
            normalizedExecutable: "slack",
            developerName: "Slack Technologies"
        )
        #expect(result.score == 100)
    }

    @Test func bundleIdentifierPrefixDoesNotClaimSiblingApplicationData() {
        let result = LeftoverAnalyzer.matchScore(
            filename: "com.google.chrome.canary.plist",
            normalizedFile: "comgooglechromecanary",
            bundleID: "com.google.chrome",
            normalizedName: "googlechrome",
            normalizedExecutable: "googlechrome",
            developerName: "Google"
        )
        #expect(result.score < 50)
    }

    @Test func exactNormalizedNameMatchIsHighConfidence() {
        let result = LeftoverAnalyzer.matchScore(
            filename: "slack",
            normalizedFile: "slack",
            bundleID: "unknown",
            normalizedName: "slack",
            normalizedExecutable: "slack",
            developerName: "Slack Technologies"
        )
        #expect(result.score == 60)
    }

    @Test func exactExecutableNameMatchIsMediumConfidence() {
        let result = LeftoverAnalyzer.matchScore(
            filename: "slackhelper",
            normalizedFile: "slackhelper",
            bundleID: "unknown",
            normalizedName: "slack",
            normalizedExecutable: "slackhelper",
            developerName: "Slack Technologies"
        )
        #expect(result.score == 45)
    }

    @Test func genericTermsNeverQualifyOnTheirOwn() {
        // "office" is a generic term (§8.5) and must not auto-qualify even as an exact
        // executable-name match.
        let result = LeftoverAnalyzer.matchScore(
            filename: "office",
            normalizedFile: "office",
            bundleID: "unknown",
            normalizedName: "microsoftoffice",
            normalizedExecutable: "office",
            developerName: ""
        )
        #expect(result.score < 50)
    }

    @Test func developerNamePlusAppNameIsLowerConfidence() {
        let result = LeftoverAnalyzer.matchScore(
            filename: "spotify by spotify ab",
            normalizedFile: "spotifybyspotifyab",
            bundleID: "unknown",
            normalizedName: "spotify",
            normalizedExecutable: "spotifyhelper",
            developerName: "Spotify AB"
        )
        #expect(result.score == 30)
    }

    @Test func genericShortWordsDoNotAutoQualify() {
        let result = LeftoverAnalyzer.matchScore(
            filename: "code",
            normalizedFile: "code",
            bundleID: "unknown",
            normalizedName: "visualstudiocode",
            normalizedExecutable: "code",
            developerName: "Microsoft"
        )
        #expect(result.score < 50)
    }

    @Test func noSignalsScoresZero() {
        let result = LeftoverAnalyzer.matchScore(
            filename: "randomfile",
            normalizedFile: "randomfile",
            bundleID: "unknown",
            normalizedName: "totallydifferentapp",
            normalizedExecutable: "totallydifferentapp",
            developerName: ""
        )
        #expect(result.score == 0)
    }
}
