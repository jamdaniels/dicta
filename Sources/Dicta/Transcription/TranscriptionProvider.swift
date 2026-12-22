import Foundation

enum TranscriptionProvider: String, Codable, CaseIterable, Identifiable {
    case localParakeet
    case localCohere
    case xai
    case openRouter

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .localParakeet:
            return "Local Parakeet"
        case .localCohere:
            return "Local Cohere"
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

struct XAILanguage: Identifiable, Equatable {
    let code: String
    let name: String

    var id: String { code }
}

enum XAILanguages {
    static let supported: [XAILanguage] = [
        XAILanguage(code: "en", name: "English"),
        XAILanguage(code: "ar", name: "Arabic"),
        XAILanguage(code: "cs", name: "Czech"),
        XAILanguage(code: "da", name: "Danish"),
        XAILanguage(code: "nl", name: "Dutch"),
        XAILanguage(code: "fil", name: "Filipino"),
        XAILanguage(code: "fr", name: "French"),
        XAILanguage(code: "de", name: "German"),
        XAILanguage(code: "hi", name: "Hindi"),
        XAILanguage(code: "id", name: "Indonesian"),
        XAILanguage(code: "it", name: "Italian"),
        XAILanguage(code: "ja", name: "Japanese"),
        XAILanguage(code: "ko", name: "Korean"),
        XAILanguage(code: "mk", name: "Macedonian"),
        XAILanguage(code: "ms", name: "Malay"),
        XAILanguage(code: "fa", name: "Persian"),
        XAILanguage(code: "pl", name: "Polish"),
        XAILanguage(code: "pt", name: "Portuguese"),
        XAILanguage(code: "ro", name: "Romanian"),
        XAILanguage(code: "ru", name: "Russian"),
        XAILanguage(code: "es", name: "Spanish"),
        XAILanguage(code: "sv", name: "Swedish"),
        XAILanguage(code: "th", name: "Thai"),
        XAILanguage(code: "tr", name: "Turkish"),
        XAILanguage(code: "vi", name: "Vietnamese")
    ]
}
