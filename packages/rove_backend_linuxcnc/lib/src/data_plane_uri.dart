/// Derives the HTTP data-plane base from a control-plane WebSocket URL.
///
/// The file data-plane (`PUT`/`GET /files`, §spec:linuxcnc-program-execution)
/// is the sibling of the WebSocket control channel on the **same port**
/// (§spec:wire-protocol): a `ws://host:port` URL becomes `http://host:port`
/// (and `wss://` becomes `https://`). Sharing this one derivation across the
/// upload and directory-source clients makes the "one seam, one port" invariant
/// enforced, not just documented.
Uri dataPlaneBase(String controlUrl) {
  final control = Uri.parse(controlUrl);
  final httpScheme = switch (control.scheme) {
    'wss' || 'https' => 'https',
    _ => 'http',
  };
  return control.replace(scheme: httpScheme);
}
