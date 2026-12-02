import Foundation

/// Pure playback decisions, kept UI-free so a later client can share them.
public enum PlaybackRules {
  /// Resume only inside the body of the item: not at zero, not inside the last 30 seconds,
  /// and never when the server already considers it played.
  public static func startPositionSeconds(
    positionTicks: Int64,
    durationTicks: Int64?,
    played: Bool,
    resume: Bool
  ) -> Double {
    guard resume, !played, positionTicks > 0 else { return 0 }
    let position = Ticks.ToSeconds(positionTicks)
    guard position > 0 else { return 0 }
    if let durationTicks, durationTicks > 0 {
      let duration = Ticks.ToSeconds(durationTicks)
      guard position < duration - 30 else { return 0 }
    }
    return position
  }

  /// 90% of the runtime counts as finished.
  public static func played(positionTicks: Int64, durationTicks: Int64) -> Bool {
    guard durationTicks > 0 else { return false }
    return positionTicks >= (durationTicks * 9) / 10
  }
}
