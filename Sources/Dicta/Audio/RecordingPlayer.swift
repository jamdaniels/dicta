import AVFoundation

/// Plays back one saved dictation at a time.
@MainActor
final class RecordingPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playingURL: URL?
    private var player: AVAudioPlayer?

    /// How far playback has come, from 0 to 1.
    var progress: Double {
        guard let player, player.duration > 0 else { return 0 }
        return player.currentTime / player.duration
    }

    func toggle(_ url: URL, audio: PlaybackAudio) {
        let wasPlaying = playingURL == url
        stop()
        guard !wasPlaying else { return }
        do {
            let player = try AVAudioPlayer(data: audio.data)
            player.delegate = self
            guard player.play() else { return }
            self.player = player
            playingURL = url
        } catch {
            AppLog.history.error("recording playback failed: \(String(describing: error), privacy: .public)")
        }
    }

    func stop() {
        player?.stop()
        player = nil
        playingURL = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finished = ObjectIdentifier(player)
        Task { @MainActor in
            // Another recording may have started in the meantime.
            guard let current = self.player, ObjectIdentifier(current) == finished else { return }
            self.stop()
        }
    }
}
