import Foundation
import Testing
@testable import Spruce

struct HomebrewCatalogTests {
    // Trimmed to the fields HomebrewCatalog.parse actually reads, but shaped like real
    // `brew info --json=v2 --installed` output (snake_case keys, cask "installed" as a
    // plain string rather than an array).
    private static let fixture = """
    {
      "formulae": [
        {
          "name": "wget",
          "installed": [
            { "version": "1.21.4", "installed_on_request": true }
          ]
        },
        {
          "name": "readline",
          "installed": [
            { "version": "8.2.1", "installed_on_request": false }
          ]
        }
      ],
      "casks": [
        {
          "token": "iterm2",
          "installed": "3.5.6"
        }
      ]
    }
    """.data(using: .utf8)!

    private static let brewExecutable = URL(fileURLWithPath: "/opt/homebrew/bin/brew")

    @Test func parsesFormulaeAndCasks() {
        let packages = HomebrewCatalog.parse(Self.fixture, brewExecutable: Self.brewExecutable)
        #expect(packages.count == 3)
    }

    @Test func flagsExplicitlyRequestedFormula() {
        let packages = HomebrewCatalog.parse(Self.fixture, brewExecutable: Self.brewExecutable)
        let wget = packages.first { $0.name == "wget" }
        #expect(wget?.installedOnRequest == true)
        #expect(wget?.kind == .formula)
    }

    @Test func flagsDependencyFormulaAsNotOnRequest() {
        let packages = HomebrewCatalog.parse(Self.fixture, brewExecutable: Self.brewExecutable)
        let readline = packages.first { $0.name == "readline" }
        #expect(readline?.installedOnRequest == false)
    }

    @Test func casksAreAlwaysTreatedAsOnRequest() {
        let packages = HomebrewCatalog.parse(Self.fixture, brewExecutable: Self.brewExecutable)
        let iterm = packages.first { $0.name == "iterm2" }
        #expect(iterm?.kind == .cask)
        #expect(iterm?.installedOnRequest == true)
        #expect(iterm?.version == "3.5.6")
    }

    @Test func derivesCellarAndCaskroomPathsFromBrewPrefix() {
        let packages = HomebrewCatalog.parse(Self.fixture, brewExecutable: Self.brewExecutable)
        let wget = packages.first { $0.name == "wget" }
        #expect(wget?.path.path == "/opt/homebrew/Cellar/wget/1.21.4")

        let iterm = packages.first { $0.name == "iterm2" }
        #expect(iterm?.path.path == "/opt/homebrew/Caskroom/iterm2/3.5.6")
    }

    @Test func malformedJSONReturnsEmpty() {
        let packages = HomebrewCatalog.parse(Data("not json".utf8), brewExecutable: Self.brewExecutable)
        #expect(packages.isEmpty)
    }
}
