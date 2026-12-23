/// The wall-clock time of [time] to the second, as `14:32:05`: when an
/// event happened, for History and the Tasks panel.
String clockTime(DateTime time) => [
  time.hour,
  time.minute,
  time.second,
].map((part) => part.toString().padLeft(2, '0')).join(':');
