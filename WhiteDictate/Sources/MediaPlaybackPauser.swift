import AppKit
import CoreAudio
import Foundation

@MainActor
final class MediaPlaybackPauser {
    private enum RestoreMethod {
        case coreAudioMute(AudioDeviceID, UInt32)
        case appleScriptMute
    }

    private var activeRestore: RestoreMethod?

    var isCurrentlySilencedByUs: Bool {
        activeRestore != nil
    }

    func silenceIfNeeded(enabled: Bool) {
        activeRestore = nil
        guard enabled else { return }

        // 1. Direct CoreAudio mute (fast, synchronous)
        if let deviceID = Self.defaultOutputDeviceID(),
           let element = Self.settableMuteElement(for: deviceID),
           let wasMuted = Self.getMuteState(deviceID: deviceID, element: element) {
            if wasMuted {
                // Already muted by user — leave it muted and never unmute later
                return
            }
            if Self.setMuteState(true, deviceID: deviceID, element: element) {
                activeRestore = .coreAudioMute(deviceID, element)
                return
            }
        }

        // 2. Fallback via macOS volume scripting (handles virtual/Bluetooth output drivers)
        if let wasMuted = Self.appleScriptIsMuted() {
            if wasMuted {
                return
            }
            if Self.appleScriptSetMuted(true) {
                activeRestore = .appleScriptMute
            }
        }
    }

    func restoreIfSilenced() {
        guard let method = activeRestore else { return }
        activeRestore = nil

        switch method {
        case .coreAudioMute(let deviceID, let element):
            if !Self.setMuteState(false, deviceID: deviceID, element: element) {
                _ = Self.appleScriptSetMuted(false)
            }
        case .appleScriptMute:
            _ = Self.appleScriptSetMuted(false)
        }
    }

    // MARK: - CoreAudio Helpers

    static func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID) == noErr,
              deviceID != AudioDeviceID(kAudioObjectUnknown) else {
            return nil
        }
        return deviceID
    }

    private static func settableMuteElement(for deviceID: AudioDeviceID) -> UInt32? {
        for elem in [UInt32(kAudioObjectPropertyElementMain), 1] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: elem
            )
            guard AudioObjectHasProperty(deviceID, &addr) else { continue }
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr, settable.boolValue {
                return elem
            }
        }
        return nil
    }

    static func getMuteState(deviceID: AudioDeviceID, element: UInt32) -> Bool? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &muted) == noErr else {
            return nil
        }
        return muted != 0
    }

    @discardableResult
    private static func setMuteState(_ mute: Bool, deviceID: AudioDeviceID, element: UInt32) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        var value: UInt32 = mute ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &value) == noErr
    }

    // MARK: - AppleScript Fallback

    static func appleScriptIsMuted() -> Bool? {
        guard let script = NSAppleScript(source: "output muted of (get volume settings)") else {
            return nil
        }
        var err: NSDictionary?
        let desc = script.executeAndReturnError(&err)
        guard err == nil else { return nil }
        return desc.booleanValue
    }

    @discardableResult
    private static func appleScriptSetMuted(_ mute: Bool) -> Bool {
        let cmd = mute ? "set volume with output muted" : "set volume without output muted"
        guard let script = NSAppleScript(source: cmd) else { return false }
        var err: NSDictionary?
        script.executeAndReturnError(&err)
        return err == nil
    }
}
