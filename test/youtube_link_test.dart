import 'package:flutter_test/flutter_test.dart';
import 'package:ramotrainer/youtube_link.dart';

void main() {
  const id = 'M7lc1UVf-VE';

  test('accepts YouTube video links and retains their start times', () {
    final examples = {
      'https://www.youtube.com/watch?v=$id&t=42s': 42,
      ' https://youtu.be/$id?t=1m30s ': 90,
      'https://m.youtube.com/shorts/$id': 0,
      'https://www.youtube.com/live/$id#t=20s': 20,
      'https://www.youtube-nocookie.com/embed/$id?start=15': 15,
    };

    for (final example in examples.entries) {
      final link = YoutubeLink.tryParse(example.key);
      expect(link?.videoId, id, reason: example.key);
      expect(link?.startSeconds, example.value, reason: example.key);
      expect(link?.watchUri.queryParameters, {'v': id});
    }
  });

  test('rejects playlist-only, malformed, and non-YouTube links', () {
    for (final url in [
      'https://www.youtube.com/playlist?list=123',
      'https://www.youtube.com/watch?v=too-short',
      'https://youtube.com.example.org/watch?v=$id',
      'https://example.org/video.mp4',
    ]) {
      expect(YoutubeLink.tryParse(url), isNull, reason: url);
    }
  });
}
