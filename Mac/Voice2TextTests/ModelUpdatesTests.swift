import Foundation
import Testing
@testable import Voice2Text

struct ModelUpdatesTests {
    private let tree = Data("""
    [
      {"type":"directory","path":"openai_whisper-base","lastCommit":{"date":"2024-10-12T02:12:51.000Z"}},
      {"type":"directory","path":"openai_whisper-small_216MB","lastCommit":{"date":"2025-04-18T04:16:05.000Z"}},
      {"type":"file","path":"README.md","lastCommit":{"date":"2026-08-19T16:57:48.000Z"}},
      {"type":"file","path":".gitattributes","lastCommit":{"date":"2026-08-01T00:00:00Z"}}
    ]
    """.utf8)

    @Test func usesTheModelsOwnFolder() throws {
        let date = try #require(try ModelUpdates.latestDate(in: tree, path: "openai_whisper-base"))
        #expect(date == ISO8601DateFormatter().date(from: "2024-10-12T02:12:51Z"))
    }

    @Test func ignoresReadmeEditsForWholeRepoModels() throws {
        let date = try #require(try ModelUpdates.latestDate(in: tree, path: nil))
        #expect(date == ISO8601DateFormatter().date(from: "2025-04-18T04:16:05Z"))
    }

    @Test func unknownFolderHasNoDate() throws {
        #expect(try ModelUpdates.latestDate(in: tree, path: "nope") == nil)
    }

    @Test func catalogSkipsEntriesThisVersionCantRun() {
        let json = Data("""
        [
          {"id":"a","name":"A","engine":"parakeet","languages":"English","description":"x"},
          {"id":"b","name":"B","engine":"some-future-engine","languages":"English","description":"x"},
          {"id":"c","name":"C"}
        ]
        """.utf8)
        #expect(ModelCatalog.decode(json).map(\.id) == ["a"])
    }

    @Test func bundledCatalogHasRatingsAndSources() {
        for model in ModelCatalog.loadBundled() {
            #expect(model.vendor != nil, "\(model.id) has no vendor")
            #expect(model.languageLabel != nil, "\(model.id) has no language label")
            if model.engine != .apple { #expect(model.hfRepo != nil, "\(model.id) has no hfRepo") }
        }
    }
}
