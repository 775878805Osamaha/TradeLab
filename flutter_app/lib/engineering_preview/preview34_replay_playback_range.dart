/// A stop close is a playback ceiling, not proof that the archive has a row
/// there. Every step still requires verification by the Replay driver.
int? preview34PlaybackStop({
  required int requestedClose,
  required int displayedClose,
  required int step,
  required int sealedThrough,
}) {
  if (step <= 0 || displayedClose < 0 ||
      requestedClose <= displayedClose || requestedClose > sealedThrough ||
      (requestedClose - displayedClose) % step != 0) {
    return null;
  }
  return requestedClose;
}

int? preview34NextPlaybackClose({
  required int displayedClose,
  required int step,
  required int sealedThrough,
  int? stop,
}) {
  final ceiling = stop != null && stop < sealedThrough ? stop : sealedThrough;
  if (step <= 0 || displayedClose < 0 || ceiling < displayedClose ||
      ceiling - displayedClose < step) {
    return null;
  }
  return displayedClose + step;
}
