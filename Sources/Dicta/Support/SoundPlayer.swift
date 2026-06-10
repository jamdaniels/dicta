import AppKit

@MainActor
enum SoundPlayer {
    private static let blip: NSSound? = {
        guard let url = Bundle.main.url(forResource: "blip", withExtension: "wav") else { return nil }
        return NSSound(contentsOf: url, byReference: true)
    }()

    static func playBlip() {
        blip?.stop()
        blip?.play()
    }
}
