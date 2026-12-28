import Foundation

/// Speech-to-text models offered through OpenRouter. The raw value is the
/// OpenRouter model ID.
enum OpenRouterModel: String, CaseIterable, Identifiable {
    case maiTranscribe = "microsoft/mai-transcribe-2.5"
    case grokSTT = "x-ai/grok-stt-2.0"
    case scribe = "elevenlabs/scribe-v3"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .maiTranscribe:
            return "MAI-Transcribe 2.5"
        case .grokSTT:
            return "Grok STT 2.0"
        case .scribe:
            return "ElevenLabs Scribe v3"
        }
    }

    var languages: [SpeechLanguage] {
        switch self {
        case .maiTranscribe:
            return CloudLanguages.maiTranscribe
        case .grokSTT:
            return CloudLanguages.grok
        case .scribe:
            return CloudLanguages.scribe
        }
    }

    /// What custom words cost on top, if anything.
    var customWordsNote: String? {
        self == .scribe ? "ElevenLabs charges about 25% more when you use these." : nil
    }

    /// Whether OpenRouter lists a zero-data-retention endpoint for the model.
    /// Requiring one for a model without it leaves no provider to route to.
    var supportsZeroDataRetention: Bool {
        switch self {
        case .maiTranscribe, .scribe:
            return true
        case .grokSTT:
            return false
        }
    }
}
