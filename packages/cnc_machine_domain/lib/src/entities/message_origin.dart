/// Origin of an outbound controller line, for grblHAL message-plane
/// separation (§spec:grblhal-message-routing).
///
/// grblHAL multiplexes operator input and automated system traffic over one
/// channel with no per-line marker. Tagging each sent line at its send site
/// lets the seam attribute replies by order and route the console echo: an
/// operator-typed query echoes its reply to the console, while the identical
/// system poll updates the UI models silently.
enum MessageOrigin {
  /// Operator-typed console input (§spec:mdi-console). Replies echo to the
  /// operator console and update the UI models.
  operator,

  /// Automated system traffic: status / pin / parser polls, connect-time
  /// re-sync. Replies update the UI models silently.
  system,

  /// A query the fact refresh sends (§spec:derived-state). Replies are
  /// silent like system traffic. The seam names a reply to one, so the
  /// refresh counts the answers to its own queries and no others.
  refresh,

  /// A line a sender feeds as part of a run (§spec:program-execution).
  /// Replies are silent like system traffic. The seam hands each one to
  /// the run that sent the line, and to no other.
  program,
}
