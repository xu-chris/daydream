import AVFoundation

/// The one clock the microphone, the camera and the cursor are all timed by, in seconds: the
/// host clock, which audio buffers and camera frames are stamped with.
enum HostClock {
    static var now: Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }
}
