import AudioToolbox
import Foundation

/// Plays the Finder UI sound effects that macOS ships inside CoreAudio's
/// system sounds folder. AudioServices is used instead of `NSSound` so the
/// clips follow the user's interface-sound-effects and system volume settings.
enum SystemSoundPlayer {
    private static let moveToTrashID: SystemSoundID? = {
        let path = "/System/Library/Components/CoreAudio.component/"
            + "Contents/SharedSupport/SystemSounds/finder/move to trash.aif"
        var soundID: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(
            URL(fileURLWithPath: path) as CFURL, &soundID) == kAudioServicesNoError else {
            // A future macOS may move or drop the sound; degrade to silence.
            return nil
        }
        return soundID
    }()

    /// The crunch Finder plays when an item is moved to the Trash.
    static func playMoveToTrash() {
        guard let moveToTrashID else { return }
        AudioServicesPlaySystemSoundWithCompletion(moveToTrashID, nil)
    }
}
