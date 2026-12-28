import FluidAudio
import Foundation
import Testing
@testable import Dicta

@Suite struct ModelFilesTests {
    /// "abc" and "def".
    private let checksums = [
        "a.bin": "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
        "b.bin": "cb8379ac2098aa165029e3938a51da0bcecfc008fd6795f401178647f96c5b34",
    ]

    @Test func refusesChangedAndMissingFiles() async throws {
        try await withFiles { files in
            let dir = files.directory
            #expect(!files.areDownloaded)
            #expect(throws: (any Error).self) { try files.verify() }

            try write("abc", to: "a.bin", in: dir)
            #expect(!files.areDownloaded)
            try write("def", to: "b.bin", in: dir)
            #expect(files.areDownloaded)
            try files.verify()

            // Same size, different content.
            try write("abd", to: "a.bin", in: dir)
            #expect(throws: ModelFiles.VerificationError.self) { try files.verify() }
            try write("abc", to: "a.bin", in: dir)
            try write("def!", to: "b.bin", in: dir)
            #expect(throws: ModelFiles.VerificationError.self) { try files.verify() }
        }
    }

    @Test func modelsWithChangedFilesAreNotLoaded() async throws {
        try await withFiles { files in
            try write("abc", to: "a.bin", in: files.directory)
            try write("changed", to: "b.bin", in: files.directory)
            await #expect(throws: ModelFiles.VerificationError.self) { try await CohereTranscriber(files: files).load() }
            await #expect(throws: ModelFiles.VerificationError.self) { try await FluidAudioTranscriber(files: files).load() }
        }
    }

    @Test func downloadsUseThePinnedVersions() {
        ModelFiles.pinVersions()
        for files in [ModelFiles.parakeet, .cohere] {
            #expect(ModelRegistry.revisionOverrides[files.repo.remotePath] == files.revision)
        }
    }

    private func write(_ text: String, to name: String, in directory: URL) throws {
        try Data(text.utf8).write(to: directory.appendingPathComponent(name))
    }

    /// In a temporary folder, not the real models.
    private func withFiles(_ body: (ModelFiles) async throws -> Void) async throws {
        try await withTemporaryDirectory { dir in
            try await body(ModelFiles(repo: .parakeetV3, revision: "", checksums: checksums, directory: dir))
        }
    }
}
