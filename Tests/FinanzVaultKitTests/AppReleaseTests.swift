import Foundation
import Testing
@testable import FinanzVaultKit

struct AppReleaseTests {
    private func answer(_ tag: String = "v4.4", url: String = "https://github.com/alexanderschubert/finanzvault/releases/download/v4.4/FinanzVault.dmg", digest: String = "sha256:" + String(repeating: "a", count: 64), more: String = "\"draft\":false,\"prerelease\":false", name: String = "FinanzVault.dmg") -> Data {
        Data("{\"tag_name\":\"\(tag)\",\(more),\"body\":\"Text\\r\\n\\r\\n## Installation\\r\\n1. Laden\\r\\n\\r\\n## Neu in 4.4\\r\\n- **Updates** aus der App, siehe [hier](https://example.com)\\r\\n- Zweitens\\r\\n\\r\\n## Mehr\\r\\n- nicht\",\"assets\":[{\"name\":\"\(name)\",\"size\":100,\"digest\":\"\(digest)\",\"browser_download_url\":\"\(url)\"}]}".utf8)
    }

    @Test func versionsCompareByNumber() {
        #expect(AppRelease.isNewer("4.10", than: "4.9"))
        #expect(AppRelease.isNewer("4.3.1", than: "4.3"))
        #expect(AppRelease.isNewer("5", than: "4.9.9"))
        #expect(!AppRelease.isNewer("4.3.0", than: "4.3"))
        #expect(!AppRelease.isNewer("4.2", than: "4.3"))
        #expect(!AppRelease.isNewer("5-beta", than: "4.3"))
        #expect(!AppRelease.isNewer("", than: "4.3"))
    }

    @Test func aReleaseIsRead() throws {
        let release = try #require(try AppRelease.read(answer()))
        #expect(release.version == "4.4" && release.size == 100)
        #expect(release.news == ["Updates aus der App, siehe hier", "Zweitens"])
    }

    @Test func draftsAndOtherFilesAreNoUpdate() throws {
        #expect(try AppRelease.read(answer(more: "\"draft\":true,\"prerelease\":false")) == nil)
        #expect(try AppRelease.read(answer(more: "\"draft\":false,\"prerelease\":true")) == nil)
        #expect(try AppRelease.read(answer(name: "Anderes.dmg")) == nil)
        #expect(try AppRelease.read(answer("nightly")) == nil)
    }

    @Test func onlyTheOwnPlaceWithAChecksum() {
        for url in ["http://github.com/alexanderschubert/finanzvault/releases/download/v4.4/FinanzVault.dmg", "https://github.com/jemand/finanzvault/releases/download/v4.4/FinanzVault.dmg", "https://github.com.example.com/alexanderschubert/finanzvault/releases/download/x", "file:///tmp/x.dmg"] {
            #expect(throws: AppRelease.Problem.self) { try AppRelease.read(answer(url: url)) }
        }
        #expect(throws: AppRelease.Problem.self) { try AppRelease.read(answer(digest: "")) }
        #expect(throws: AppRelease.Problem.self) { try AppRelease.read(Data("<html>".utf8)) }
        #expect(AppRelease.mayLead(to: URL(string: "https://release-assets.githubusercontent.com/x")))
        #expect(!AppRelease.mayLead(to: URL(string: "https://githubusercontent.com.example.com/x")))
        #expect(!AppRelease.mayLead(to: URL(string: "http://github.com/x")))
    }
}
