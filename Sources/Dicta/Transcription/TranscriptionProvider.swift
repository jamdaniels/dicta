import Foundation

enum TranscriptionProvider: String, Codable, CaseIterable, Identifiable {
    case localCohere
    case localParakeet
    case xai
    case openRouter

    static let defaultLocal = TranscriptionProvider.localCohere

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .localParakeet:
            return "Parakeet"
        case .localCohere:
            return "Cohere"
        case .xai:
            return "xAI"
        case .openRouter:
            return "OpenRouter"
        }
    }

    /// Local models are the ones that need no API key.
    var isLocal: Bool { apiKeyStore == nil }

    /// Where a cloud provider's API key is stored; nil for the local models.
    var apiKeyStore: APIKeyStore? {
        switch self {
        case .localParakeet, .localCohere:
            return nil
        case .xai:
            return .xai
        case .openRouter:
            return .openRouter
        }
    }

    /// What a key of this provider looks like; nil for the local models.
    var apiKeyPlaceholder: String? {
        switch self {
        case .localParakeet, .localCohere:
            return nil
        case .xai:
            return "xai-..."
        case .openRouter:
            return "sk-or-..."
        }
    }

    /// Where recordings are processed.
    var privacyNote: String {
        switch self {
        case .localParakeet:
            return "Parakeet runs locally after a one-time download. Audio stays on this Mac."
        case .localCohere:
            return "Cohere Transcribe 2 Nano runs locally after a one-time download. Audio stays on this Mac."
        case .xai:
            return "xAI receives each completed recording for transcription. With Cleanup on, a second request sends it the transcript."
        case .openRouter:
            return "OpenRouter sends each completed recording to the selected model's provider."
        }
    }
}

enum TranscriptionCleanupLevel: String, Codable, CaseIterable, Identifiable {
    case none
    case light
    case readable

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none:
            return "None"
        case .light:
            return "Light Cleanup"
        case .readable:
            return "Readable Rewrite"
        }
    }

    var description: String {
        switch self {
        case .none:
            return "Paste the speech-to-text result as returned."
        case .light:
            return "Fix punctuation, casing, spacing, and obvious slips while preserving wording."
        case .readable:
            return "Smooth phrasing into readable prose while preserving meaning."
        }
    }
}

enum XAILanguages {
    static let supported: [(code: String, name: String)] = [
        ("en", "English"),
        ("ar", "Arabic"),
        ("cs", "Czech"),
        ("da", "Danish"),
        ("nl", "Dutch"),
        ("fil", "Filipino"),
        ("fr", "French"),
        ("de", "German"),
        ("hi", "Hindi"),
        ("id", "Indonesian"),
        ("it", "Italian"),
        ("ja", "Japanese"),
        ("ko", "Korean"),
        ("mk", "Macedonian"),
        ("ms", "Malay"),
        ("fa", "Persian"),
        ("pl", "Polish"),
        ("pt", "Portuguese"),
        ("ro", "Romanian"),
        ("ru", "Russian"),
        ("es", "Spanish"),
        ("sv", "Swedish"),
        ("th", "Thai"),
        ("tr", "Turkish"),
        ("vi", "Vietnamese")
    ]
}
