import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

Future<({String? text, String? error})> importYoutubeTranscript(
  String videoId,
) async {
  final origin = web.window.location.origin;
  if (origin != 'http://localhost:8080' && origin != 'http://127.0.0.1:8080') {
    return (text: null, error: null);
  }
  final id = '$videoId-${DateTime.now().microsecondsSinceEpoch}';
  const prefix = 'ramotrainer-transcript-response:';
  final result = Completer<({String? text, String? error})>();
  Timer? timer;
  final listener = ((web.MessageEvent event) {
    final data = event.data;
    if (event.origin != origin ||
        event.source != web.window ||
        data == null ||
        !data.isA<JSString>())
      return;
    final value = (data as JSString).toDart;
    if (!value.startsWith(prefix) || value.length > 1000000) return;
    try {
      final response = jsonDecode(value.substring(prefix.length));
      if (response is! Map || response['id'] != id || result.isCompleted)
        return;
      if (response['pending'] == true) {
        timer?.cancel();
        timer = Timer(const Duration(seconds: 29), () {
          if (!result.isCompleted) {
            result.complete((
              text: null,
              error: 'YouTube’s transcript took too long to load.',
            ));
          }
        });
        return;
      }
      final text = response['text'];
      final error = response['error'];
      result.complete((
        text: text is String ? text : null,
        error: error is String ? error : null,
      ));
    } on FormatException {
      // Ignore unrelated messages from the page.
    }
  }).toJS;
  web.window.addEventListener('message', listener);
  timer = Timer(const Duration(seconds: 2), () {
    if (!result.isCompleted) result.complete((text: null, error: null));
  });
  try {
    final request = jsonEncode({'id': id, 'videoId': videoId});
    web.window.postMessage(
      'ramotrainer-transcript-request:$request'.toJS,
      origin.toJS,
    );
    return await result.future;
  } finally {
    timer?.cancel();
    web.window.removeEventListener('message', listener);
  }
}

Future<bool> saveSubtitleFile(String name, Uint8List bytes) async {
  final blob = web.Blob(
    <JSAny>[bytes.toJS].toJS,
    web.BlobPropertyBag(type: 'application/x-subrip'),
  );
  final url = web.URL.createObjectURL(blob);
  final link = web.HTMLAnchorElement()
    ..href = url
    ..download = name;
  web.document.body?.appendChild(link);
  link.click();
  link.remove();
  Timer(const Duration(seconds: 1), () => web.URL.revokeObjectURL(url));
  return true;
}
