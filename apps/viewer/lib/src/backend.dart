/// The viewer command, as the page sees it. The browser version is in
/// `web_backend.dart`; tests use their own.
abstract interface class Backend {
  /// Connects, and keeps trying when the connection ends.
  void listen({
    required void Function(String message) onMessage,
    required void Function(bool isConnected) onConnection,
  });

  void send(String message);

  /// The body of `/api/[path]`. Throws when it does not exist.
  Future<String> get(String path);

  /// Saves everything the viewer holds as a file.
  void saveSession();

  /// Lets the person choose a session file and opens it. Returns an error.
  Future<String?> openSession();

  void saveText(String fileName, String text);

  /// Lets the person choose a text file. Returns what is in it, or `null`.
  Future<String?> openText();

  /// Which domains the person pinned or hid, kept by the browser.
  String? loadSettings();

  void saveSettings(String settings);
}
