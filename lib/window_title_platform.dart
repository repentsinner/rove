/// Desktop platform identity for window-title composition
/// (§spec:window-title). Mobile has no window title (§spec:platform-scope)
/// and is represented by a null platform at the call site.
library;

/// Desktop platforms whose native title convention differs.
enum WindowTitlePlatform { macOS, linux, windows }
