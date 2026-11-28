import 'package:flutter_test/flutter_test.dart';
import 'package:ramotrainer/youtube_trainer_screen.dart' show SrtParser;
import 'package:ramotrainer/youtube_transcript.dart';

void main() {
  test('imports Android or browser SRT text with millisecond timing', () {
    final input =
        '1\r\n00:00:01,125 --> 00:00:03,250\r\n'
        'Grüße!\r\nWie geht es dir?\r\n\r\n'
        '2\r\n00:00:03.250 --> 00:00:05.500\r\nSehr gut.';
    final captions = SrtParser.parse(input);

    expect(captions, hasLength(2));
    expect(captions.first.start, const Duration(milliseconds: 1125));
    expect(captions.first.end, const Duration(milliseconds: 3250));
    expect(captions.first.text, 'Grüße!\nWie geht es dir?');
    expect(
      SrtParser.parse(
        encodeSrt(
          captions.map(
            (caption) =>
                (start: caption.start, end: caption.end, text: caption.text),
          ),
        ),
      ).map((caption) => caption.text),
      ['Grüße!\nWie geht es dir?', 'Sehr gut.'],
    );
  });

  test('rejects SRT cues with invalid or reversed timestamps', () {
    expect(
      SrtParser.parse(
        '1\n00:xx:01,000 --> 00:00:02,000\nInvalid.\n\n'
        '2\n00:00:04,000 --> 00:00:03,000\nReversed.',
      ),
      isEmpty,
    );
  });

  test('exports numbered SRT cues with millisecond timestamps', () {
    expect(
      encodeSrt([
        (
          start: Duration.zero,
          end: const Duration(milliseconds: 1500),
          text: 'Grüße!',
        ),
        (
          start: const Duration(hours: 1),
          end: const Duration(hours: 1, seconds: 3),
          text: 'Tschüss.',
        ),
      ]),
      '1\n00:00:00,000 --> 00:00:01,500\nGrüße!\n\n'
      '2\n01:00:00,000 --> 01:00:03,000\nTschüss.\n\n',
    );
  });

  test('reads copied YouTube lines and preserves their timestamps', () {
    final lines = parseYoutubeTranscript(
      'Transcript\r\n0:00\r\nHallo!\r\n'
      'Wie geht\'s?\r\n[0:12] Gut, danke.\r\n1:02:03\r\nBis bald!',
    );

    expect(lines, [
      (start: Duration.zero, text: "Hallo! Wie geht's?"),
      (start: const Duration(seconds: 12), text: 'Gut, danke.'),
      (
        start: const Duration(hours: 1, minutes: 2, seconds: 3),
        text: 'Bis bald!',
      ),
    ]);
  });

  test('combines matching timestamps and skips untimed input', () {
    expect(parseYoutubeTranscript('No timestamps here'), isEmpty);
    expect(
      parseYoutubeTranscript('0:05 Hallo\n0:05 zusammen\n0:12\n0:20 Tschüss'),
      [
        (start: const Duration(seconds: 5), text: 'Hallo zusammen'),
        (start: const Duration(seconds: 20), text: 'Tschüss'),
      ],
    );
  });
}
