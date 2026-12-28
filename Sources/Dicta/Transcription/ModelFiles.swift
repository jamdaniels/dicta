import CryptoKit
import FluidAudio
import Foundation

/// The exact files of a local model. FluidAudio would download the newest
/// version and only check sizes, so Dicta names the version and the
/// fingerprint of every file, and loads nothing else.
struct ModelFiles: Sendable {
    enum VerificationError: Error {
        case mismatch(String)
    }

    let repo: Repo
    /// The commit on Hugging Face.
    let revision: String
    /// SHA-256 by path.
    let checksums: [String: String]
    /// Only tests load from another folder. Downloading and deleting always use
    /// the default one.
    let directory: URL

    init(repo: Repo, revision: String, checksums: [String: String], directory: URL? = nil) {
        self.repo = repo
        self.revision = revision
        self.checksums = checksums
        self.directory = directory ?? AppPaths.modelsDirectory.appendingPathComponent(repo.folderName, isDirectory: true)
    }

    /// FluidAudio only gives a file its final name once it is complete.
    func exist(in directory: URL) -> Bool {
        checksums.keys.allSatisfy {
            FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
        }
    }

    static var isAnyModelDownloaded: Bool {
        [parakeet, cohere].contains { $0.exist(in: $0.directory) }
    }

    func verify(in directory: URL) throws {
        for (path, checksum) in checksums {
            let data = try Data(contentsOf: directory.appendingPathComponent(path), options: .alwaysMapped)
            let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard actual == checksum else { throw VerificationError.mismatch(path) }
        }
    }

    func delete() {
        ModelHub.clearCache(for: repo, directory: AppPaths.modelsDirectory)
    }

    func download(
        variant: String,
        additionalNames: Set<String> = [],
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try await ModelHub.download(
            repo,
            to: AppPaths.modelsDirectory,
            variant: variant,
            additionalModelNames: additionalNames,
            // FluidAudio reports the download as the first half of the progress.
            progressHandler: { progress(min(1, $0.fractionCompleted * 2)) }
        )
    }

    /// Makes FluidAudio download the versions named here. Call once at launch.
    static func pinVersions() {
        ModelRegistry.revisionOverrides = [
            "FluidInference/parakeet-tdt-0.6b-v3-coreml": parakeet.revision,
            "FluidInference/cohere-transcribe-2.0-nano-coreml": cohere.revision,
        ]
    }

    static let parakeet = ModelFiles(
        repo: .parakeetV3,
        revision: "7dd20fe6b1797d35f5e3307e8b1732d9a178edfe",
        checksums: [
            "Decoder.mlmodelc/analytics/coremldata.bin":
                "4238c4e81ecd0dc94bd7dfbb60f7e2cc824107c1ffe0387b8607b72833dba350",
            "Decoder.mlmodelc/coremldata.bin":
                "18647af085d87bd8f3121c8a9b4d4564c1ede038dab63d295b4e745cf2d7fb99",
            "Decoder.mlmodelc/metadata.json":
                "a39e93cd8371b8ded92635c7804fcd0590f0d1dd9415c6d19a0484be073077d9",
            "Decoder.mlmodelc/model.mil":
                "ef2a0a281695398a62fde86ac269c68f73d5b578d7ed3b31f2ba91a2d1ea1f35",
            "Decoder.mlmodelc/weights/weight.bin":
                "48adf0f0d47c406c8253d4f7fef967436a39da14f5a65e66d5a4b407be355d41",
            "Encoder.mlmodelc/analytics/coremldata.bin":
                "42e638870d73f26b332918a3496ce36793fbb413a81cbd3d16ba01328637a105",
            "Encoder.mlmodelc/coremldata.bin":
                "d48034a167a82e88fc3df64f60af963ab3983538271175b8319e7d5720a0fb86",
            "Encoder.mlmodelc/metadata.json":
                "da24da9cca943fb29d7fa8e376d57fca7cb3aa08ca51b956b0b0e56813f087e9",
            "Encoder.mlmodelc/model.mil":
                "ed7b19156ca29fa7dfd6891deb9fda4b0e8893f68597c985d135736546a43808",
            "Encoder.mlmodelc/weights/weight.bin":
                "e2020f323703477a5b21d7c2d282c403e371afb5962e79877e3033e73ba6f421",
            "JointDecisionv3.mlmodelc/analytics/coremldata.bin":
                "26def4bf73dd56d29dee21c8ef97cb8969e62f6120ed1adc91e46828e2737b6c",
            "JointDecisionv3.mlmodelc/coremldata.bin":
                "f5fc08b741400f0088492c9e839418b1e18522f19cba28d361dd030c5f398342",
            "JointDecisionv3.mlmodelc/metadata.json":
                "d9307211b9a37e0f0ac260c7660b1571a3de25841035cfdf9b58fd40425f890f",
            "JointDecisionv3.mlmodelc/model.mil":
                "be60732943389a047175111a83f8839f3eb39d4803adafa828a0871b2f39818d",
            "JointDecisionv3.mlmodelc/weights/weight.bin":
                "4e0e63d840032f7f07ddb1d64446051166281e5491bf22da8a945c41f6eedb3e",
            "Preprocessor.mlmodelc/analytics/coremldata.bin":
                "c9beeb989c8d66f8be11df59bc6df277ec76cee404f6865b46243835ef562f6d",
            "Preprocessor.mlmodelc/coremldata.bin":
                "dbde3f2300842c1fd51ef3ff948a0bcffe65ffd2dca10707f2509f32c1d65b1d",
            "Preprocessor.mlmodelc/metadata.json":
                "2a98699e22d279dd37fa1d238aeb1c6db1df0d6fad687775324157689d8f3acf",
            "Preprocessor.mlmodelc/model.mil":
                "4b8518a956450fec57f06c2a21bdffc26973f7f1fa6842fb38fe917f896b6b93",
            "Preprocessor.mlmodelc/weights/weight.bin":
                "129b76e3aeafa8afa3ea76d995b964b145fe83700d579f6ff42c4c38fa0968ea",
            "parakeet_vocab.json":
                "7ec60e05f1b24480736ec0eed40900f4626bce1fa9a60fd700ec7e2a59198735",
        ]
    )

    static let cohere = ModelFiles(
        repo: .cohereTranscribe2NanoCoreml,
        revision: "e7abe35295a4d6e7cea3d8c81655f7223f10b31f",
        checksums: [
            "cohere_cross_kv.mlmodelc/analytics/coremldata.bin":
                "d0a57fa09e967b8dc6cf4c7eee3f18573851e5fad59f88ec8d9342c87e544393",
            "cohere_cross_kv.mlmodelc/coremldata.bin":
                "31d91870cebca71a254aaac74d610a9bfb5255a69e35314b0c4acaf1979fdf56",
            "cohere_cross_kv.mlmodelc/metadata.json":
                "1a6b24a3e0a9061e104950c7cb67f4aba648f8318973b8477b7ed9abc6392bff",
            "cohere_cross_kv.mlmodelc/model.mil":
                "3da561cffc85ae35d080fd3183a937de2d68f98b15a1b5904d47cc5bb928ed9f",
            "cohere_cross_kv.mlmodelc/weights/weight.bin":
                "9bb78b81803bcbf2e4d194dfebf2e84a96359fc56d94404bab3a80b661d328d7",
            "cohere_decoder_cache_external_v5_int8.mlmodelc/analytics/coremldata.bin":
                "d2db31cba9f1bce69328b494634b0e600c0d3edd6839821d4a143357711fafd3",
            "cohere_decoder_cache_external_v5_int8.mlmodelc/coremldata.bin":
                "a9135d4ea66cc3b0458b91426fd82e574e973ce25ffeb974c14db90043fe8725",
            "cohere_decoder_cache_external_v5_int8.mlmodelc/metadata.json":
                "2b476dae224f26b5ce2b997e81d6426283435165667e347132ac453c19870395",
            "cohere_decoder_cache_external_v5_int8.mlmodelc/model.mil":
                "96d840cbd1117078d602cf2b6015b641f9369322c4acd78f0f2d3f693aed0f86",
            "cohere_decoder_cache_external_v5_int8.mlmodelc/weights/weight.bin":
                "1151b9245a6a68e1fd2479805e6032943ba20e9903d53ec54442602010cf728b",
            "cohere_encoder_v3.mlmodelc/analytics/coremldata.bin":
                "c467108ec9242bedfdc18019cd433fd7af1aeaeee579b1ca7282f7cb78cc0287",
            "cohere_encoder_v3.mlmodelc/coremldata.bin":
                "a8a91233101c67e7cf5b20651960075b78cb84ddfefe5ddcbf2ff364c1505192",
            "cohere_encoder_v3.mlmodelc/metadata.json":
                "35483b73da322692e7900ed793e8aa8430a89da6bc436f021fee4d32a2e4a5ab",
            "cohere_encoder_v3.mlmodelc/model.mil":
                "f3e39a468d1056b3aaab655dc1d4a56fc51052c50f5ca75c647e4e72e7b1461a",
            "cohere_encoder_v3.mlmodelc/weights/weight.bin":
                "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475",
            "vocab.json":
                "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076",
        ]
    )
}
