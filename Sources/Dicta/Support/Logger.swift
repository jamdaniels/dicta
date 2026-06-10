import OSLog

enum AppLog {
    static let subsystem = "com.dicta.app"
    static let app = Logger(subsystem: subsystem, category: "app")
    static let permissions = Logger(subsystem: subsystem, category: "permissions")
    static let recording = Logger(subsystem: subsystem, category: "recording")
    static let transcription = Logger(subsystem: subsystem, category: "transcription")
    static let paste = Logger(subsystem: subsystem, category: "paste")
    static let model = Logger(subsystem: subsystem, category: "model")
}
