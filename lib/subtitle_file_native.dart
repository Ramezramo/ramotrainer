import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

Future<({String? text, String? error})> importYoutubeTranscript(
  String videoId,
) async {
  if (!Platform.isAndroid) return (text: null, error: null);

  final url = Uri.https('www.youtube.com', '/watch', {'v': videoId});
  bool isRequestedPage(String? address) {
    final uri = Uri.tryParse(address ?? '');
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host == url.host &&
        uri.path == url.path &&
        uri.queryParameters['v'] == videoId;
  }

  final done = Completer<({String? text, String? error})>();
  void fail(String message) {
    if (!done.isCompleted) done.complete((text: null, error: message));
  }

  final controller = WebViewController();
  const channel = 'RamoTrainerTranscript';
  var started = false;
  try {
    final script = await rootBundle.loadString(
      'tools/youtube_transcript_extension/youtube_dom.js',
    );
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setUserAgent(
      'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    );
    await controller.addJavaScriptChannel(
      channel,
      onMessageReceived: (message) async {
        if (done.isCompleted ||
            message.message.length > 1000000 ||
            !isRequestedPage(await controller.currentUrl()))
          return;
        try {
          final response = jsonDecode(message.message);
          if (response is! Map || done.isCompleted) return;
          final text = response['text'];
          final error = response['error'];
          done.complete((
            text: text is String ? text : null,
            error: error is String ? error : null,
          ));
        } on FormatException {
          fail('YouTube returned an unreadable transcript.');
        }
      },
    );
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) {
          if (!request.isMainFrame || isRequestedPage(request.url)) {
            return NavigationDecision.navigate;
          }
          fail(
            'YouTube redirected the transcript page. Open the video to check availability.',
          );
          return NavigationDecision.prevent;
        },
        onWebResourceError: (error) {
          if (error.isForMainFrame == true)
            fail('YouTube’s transcript page could not load.');
        },
        onPageFinished: (address) async {
          if (started || done.isCompleted || !isRequestedPage(address)) return;
          started = true;
          try {
            await controller.runJavaScript(
              '$script\n'
              'globalThis.ramoReadYoutubeTranscript(${jsonEncode(videoId)})'
              '.then(result => $channel.postMessage(JSON.stringify(result)))'
              '.catch(() => $channel.postMessage(JSON.stringify({error: '
              '"The YouTube transcript panel could not be read."})));',
            );
          } catch (_) {
            fail('Android could not read the YouTube transcript.');
          }
        },
      ),
    );
    await controller.loadRequest(url);
    return await done.future.timeout(
      const Duration(seconds: 25),
      onTimeout: () =>
          (text: null, error: 'YouTube’s transcript took too long to load.'),
    );
  } catch (_) {
    return (
      text: null,
      error: 'Android could not open the YouTube transcript.',
    );
  } finally {
    fail('The transcript request ended.');
    try {
      await controller.removeJavaScriptChannel(channel);
      await controller.setNavigationDelegate(NavigationDelegate());
      await controller.loadHtmlString('<!doctype html><title></title>');
    } catch (_) {
      // The WebView can already be gone if the app is closing.
    }
  }
}

Future<bool> saveSubtitleFile(String name, Uint8List bytes) async {
  final path = await FilePicker.platform.saveFile(
    dialogTitle: 'Save subtitles',
    fileName: name,
    bytes: bytes,
  );
  if (path == null) return false;
  if (!Platform.isAndroid && !Platform.isIOS) {
    await File(path).writeAsBytes(bytes);
  }
  return true;
}
