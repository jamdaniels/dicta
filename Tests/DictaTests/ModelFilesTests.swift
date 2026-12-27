import Foundation
import Testing
@testable import Dicta

@Suite struct ModelFilesTests {
    @Test func refusesChangedAndMissingFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("weights.bin")
        let files = ModelFiles(repo: .parakeetV3, revision: "", checksums: [
            "weights.bin": "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        ])
        #expect(!files.exist(in: dir))
        #expect(throws: (any Error).self) { try files.verify(in: dir) }

        try Data("abc".utf8).write(to: url)
        #expect(files.exist(in: dir))
        try files.verify(in: dir)

        // Same size, different content.
        try Data("abd".utf8).write(to: url)
        #expect(throws: ModelFiles.VerificationError.self) { try files.verify(in: dir) }
    }
}
