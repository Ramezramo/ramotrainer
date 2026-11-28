class YoutubeLink {
  const YoutubeLink._(this.videoId, this.startSeconds);

  final String videoId;
  final int startSeconds;

  static final _videoIdPattern = RegExp(r'^[a-zA-Z0-9_-]{11}$');
  static final _timePattern = RegExp(r'^(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?$');

  static YoutubeLink? tryParse(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null || !['http', 'https'].contains(uri.scheme)) return null;

    final segments = uri.pathSegments;
    String? id;
    switch (uri.host) {
      case 'youtu.be':
      case 'www.youtu.be':
        if (segments.length == 1) id = segments.first;
      case 'youtube.com':
      case 'www.youtube.com':
      case 'm.youtube.com':
      case 'music.youtube.com':
        if (uri.path == '/watch') {
          id = uri.queryParameters['v'];
        } else if (segments.length == 2 &&
            ['shorts', 'live', 'embed'].contains(segments.first)) {
          id = segments[1];
        }
      case 'www.youtube-nocookie.com':
      case 'youtube-nocookie.com':
        if (segments.length == 2 && segments.first == 'embed') {
          id = segments[1];
        }
    }
    if (id == null || !_videoIdPattern.hasMatch(id)) return null;
    final time =
        uri.queryParameters['t'] ??
        uri.queryParameters['start'] ??
        (uri.fragment.startsWith('t=') ? uri.fragment.substring(2) : '');
    return YoutubeLink._(id, _parseTime(time));
  }

  static int _parseTime(String value) {
    final simple = int.tryParse(value);
    if (simple != null) return simple < 0 ? 0 : simple;
    final match = _timePattern.firstMatch(value);
    if (match == null) return 0;
    int part(int group) => int.tryParse(match.group(group) ?? '') ?? 0;
    return part(1) * 3600 + part(2) * 60 + part(3);
  }

  YoutubeLink withStart(int seconds) => YoutubeLink._(videoId, seconds);

  Uri get watchUri => Uri.https('www.youtube.com', '/watch', {'v': videoId});

  Uri get playbackUri => startSeconds == 0
      ? watchUri
      : watchUri.replace(
          queryParameters: {'v': videoId, 't': '${startSeconds}s'},
        );
}
