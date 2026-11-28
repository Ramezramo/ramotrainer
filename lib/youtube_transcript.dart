/// A line copied from the timestamped YouTube transcript.
typedef YoutubeTranscriptLine = ({Duration start, String text});

String encodeSrt(Iterable<({Duration start, Duration end, String text})> cues) {
  final output = StringBuffer();
  var index = 1;
  for (final cue in cues) {
    if (cue.end <= cue.start || cue.text.trim().isEmpty) continue;
    output
      ..writeln(index++)
      ..writeln('${_srtTimestamp(cue.start)} --> ${_srtTimestamp(cue.end)}')
      ..writeln(cue.text.trim())
      ..writeln();
  }
  return output.toString();
}

String _srtTimestamp(Duration time) {
  String two(int value) => value.toString().padLeft(2, '0');
  final milliseconds = time.inMilliseconds.remainder(1000);
  return '${two(time.inHours)}:${two(time.inMinutes.remainder(60))}:'
      '${two(time.inSeconds.remainder(60))},'
      '${milliseconds.toString().padLeft(3, '0')}';
}

List<YoutubeTranscriptLine> parseYoutubeTranscript(String input) {
  final timestamp = RegExp(
    r'^\[?(?:(\d+):)?(\d{1,2}):([0-5]\d)\]?(?:\s+(.*))?$',
  );
  final lines = <YoutubeTranscriptLine>[];
  final text = <String>[];
  Duration? start;

  void finishLine() {
    final time = start;
    if (time != null && text.isNotEmpty) {
      final sentence = text.join(' ');
      if (lines.isEmpty || time > lines.last.start) {
        lines.add((start: time, text: sentence));
      } else if (time == lines.last.start) {
        lines.last = (start: time, text: '${lines.last.text} $sentence');
      }
    }
    text.clear();
  }

  for (final raw in input.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final match = timestamp.firstMatch(line);
    if (match == null) {
      if (start != null) text.add(line);
      continue;
    }
    finishLine();
    start = Duration(
      hours: int.tryParse(match[1] ?? '') ?? 0,
      minutes: int.parse(match[2]!),
      seconds: int.parse(match[3]!),
    );
    final inlineText = match[4]?.trim();
    if (inlineText != null && inlineText.isNotEmpty) text.add(inlineText);
  }
  finishLine();
  return lines;
}
