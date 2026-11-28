import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/dictionary_service.dart';
import 'package:ramotrainer/main.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:ramotrainer/study_tracker_screen.dart';
import 'package:saf_util/saf_util.dart';
import 'package:saf_stream/saf_stream.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart' as yt;

import 'youtube_link.dart';
import 'youtube_transcript.dart';
import 'subtitle_file_native.dart'
    if (dart.library.js_interop) 'subtitle_file_web.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Data models
// ─────────────────────────────────────────────────────────────────────────────

class SrtEntry {
  final int index;
  final Duration start;
  final Duration end;
  final String text;

  const SrtEntry({
    required this.index,
    required this.start,
    required this.end,
    required this.text,
  });
}

class SubtitleHistory {
  final String word;
  final String subtitle;
  final String googleTranslation;
  String? aiTranslation;
  final DateTime timestamp;

  SubtitleHistory({
    required this.word,
    required this.subtitle,
    required this.googleTranslation,
    this.aiTranslation,
    required this.timestamp,
  });

  Map<String, dynamic> toJson() => {
    'word': word,
    'subtitle': subtitle,
    'googleTranslation': googleTranslation,
    'aiTranslation': aiTranslation,
    'timestamp': timestamp.toIso8601String(),
  };

  factory SubtitleHistory.fromJson(Map<String, dynamic> j) => SubtitleHistory(
    word: j['word'],
    subtitle: j['subtitle'],
    googleTranslation: j['googleTranslation'],
    aiTranslation: j['aiTranslation'],
    timestamp: DateTime.parse(j['timestamp']),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Video history entry + service
// ─────────────────────────────────────────────────────────────────────────────

class VideoHistoryEntry {
  final String videoPath;
  final String videoName;
  final Duration position;
  final Duration duration;
  final String? srtPath;
  final String? srtName;
  final bool saved;
  final DateTime watchedAt;

  VideoHistoryEntry({
    required this.videoPath,
    required this.videoName,
    required this.position,
    required this.duration,
    this.srtPath,
    this.srtName,
    this.saved = false,
    required this.watchedAt,
  });

  Map<String, dynamic> toJson() => {
    'videoPath': videoPath,
    'videoName': videoName,
    'positionMs': position.inMilliseconds,
    'durationMs': duration.inMilliseconds,
    'srtPath': srtPath,
    'srtName': srtName,
    if (saved) 'saved': true,
    'watchedAt': watchedAt.toIso8601String(),
  };

  factory VideoHistoryEntry.fromJson(Map<String, dynamic> j) =>
      VideoHistoryEntry(
        videoPath: j['videoPath'],
        videoName: j['videoName'],
        position: Duration(milliseconds: j['positionMs'] ?? 0),
        duration: Duration(milliseconds: j['durationMs'] ?? 0),
        srtPath: j['srtPath'],
        srtName: j['srtName'],
        saved: j['saved'] == true,
        watchedAt: DateTime.parse(j['watchedAt']),
      );

  double get progress => duration.inMilliseconds > 0
      ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
      : 0.0;
}

class VideoHistoryService {
  static String get _kKey => 'video_watch_history_${AppConfig.learningLang}';
  static const _maxEntries = 50;

  static Future<List<VideoHistoryEntry>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kKey);
    if (raw == null) return [];
    final list = jsonDecode(raw) as List;
    return list.map((e) => VideoHistoryEntry.fromJson(e)).toList();
  }

  static Future<void> save(VideoHistoryEntry entry) async {
    final items = await load();
    items.removeWhere((e) => e.videoPath == entry.videoPath);
    items.insert(0, entry);
    var recentCount = 0;
    items.removeWhere((item) => !item.saved && ++recentCount > _maxEntries);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  static Future<void> remove(String videoPath) async {
    final items = await load();
    items.removeWhere((e) => e.videoPath == videoPath);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kKey);
  }

  static Future<VideoHistoryEntry?> find(String videoPath) async {
    final items = await load();
    try {
      return items.firstWhere((e) => e.videoPath == videoPath);
    } catch (_) {
      return null;
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SRT parser
// ─────────────────────────────────────────────────────────────────────────────

class SrtParser {
  static final _timestamp = RegExp(
    r'^(\d{2,}):([0-5]\d):([0-5]\d)[,.](\d{1,3})(?:\s+.*)?$',
  );

  static List<SrtEntry> parse(String content) {
    final entries = <SrtEntry>[];
    final normalized = content.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final blocks = normalized.trim().split(RegExp(r'\n\s*\n'));

    for (final block in blocks) {
      final lines = block.trim().split('\n');
      if (lines.length < 3) continue;
      final idx = int.tryParse(lines[0].trim());
      if (idx == null) continue;
      final timeParts = lines[1].split('-->');
      if (timeParts.length != 2) continue;
      final start = _parseDuration(timeParts[0].trim());
      final end = _parseDuration(timeParts[1].trim());
      if (start == null || end == null || end <= start) continue;
      final text = lines.sublist(2).join('\n').trim();
      if (text.isEmpty) continue;
      entries.add(SrtEntry(index: idx, start: start, end: end, text: text));
    }
    return entries;
  }

  static Duration? _parseDuration(String s) {
    final time = _timestamp.firstMatch(s);
    if (time == null) return null;
    final hours = int.tryParse(time[1]!);
    if (hours == null) return null;
    return Duration(
      hours: hours,
      minutes: int.parse(time[2]!),
      seconds: int.parse(time[3]!),
      milliseconds: int.parse(time[4]!.padRight(3, '0')),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Translation history service
// ─────────────────────────────────────────────────────────────────────────────

class TranslationHistoryService {
  static String get _kKey =>
      'subtitle_translation_history_${AppConfig.learningLang}';

  static Future<List<SubtitleHistory>> load() async {
    await AppConfig.loadLearningLang(); // ensure lang is loaded
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kKey);
    if (raw == null) return [];
    final list = jsonDecode(raw) as List;
    return list.map((e) => SubtitleHistory.fromJson(e)).toList();
  }

  static Future<void> save(SubtitleHistory entry) async {
    final items = await load();
    if (items.isNotEmpty &&
        items.first.word == entry.word &&
        items.first.subtitle == entry.subtitle)
      return;
    items.insert(0, entry);
    if (items.length > 200) items.removeLast();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  static Future<void> updateAiTranslation(
    String word,
    String subtitle,
    String aiTranslation,
  ) async {
    final items = await load();
    for (int i = 0; i < items.length; i++) {
      if (items[i].word == word && items[i].subtitle == subtitle) {
        items[i].aiTranslation = aiTranslation;
        break;
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kKey);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Google Translate
// ─────────────────────────────────────────────────────────────────────────────

class GoogleTranslateService {
  static Future<String> translate(
    String text, {
    String from = 'auto',
    String to = 'ar',
  }) async {
    try {
      final url = Uri.parse(
        'https://translate.googleapis.com/translate_a/single'
        '?client=gtx&sl=$from&tl=$to&dt=t&q=${Uri.encodeComponent(text)}',
      );
      final resp = await http.get(url).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return 'Translation failed';
      final decoded = jsonDecode(resp.body);
      final buffer = StringBuffer();
      for (final part in decoded[0]) {
        if (part[0] != null) buffer.write(part[0]);
      }
      return buffer.toString();
    } catch (_) {
      return 'Translation unavailable';
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Setup screen
// ─────────────────────────────────────────────────────────────────────────────

class YoutubeTrainerScreen extends StatefulWidget {
  const YoutubeTrainerScreen({super.key});

  @override
  State<YoutubeTrainerScreen> createState() => _YoutubeTrainerScreenState();
}

class _YoutubeTrainerScreenState extends State<YoutubeTrainerScreen> {
  String? _videoPath;
  String? _videoName;
  String? _videoUrl;
  List<SrtEntry> _subtitles = [];
  bool _loadingVideo = false;
  bool _loadingSrt = false;
  String? _srtName;
  String? _srtPath;
  final _urlController = TextEditingController();
  final _youtubeController = TextEditingController();
  String? _youtubeError;

  @override
  void dispose() {
    _urlController.dispose();
    _youtubeController.dispose();
    super.dispose();
  }

  Future<void> _pickVideo() async {
    setState(() => _loadingVideo = true);
    try {
      final picked = await SafUtil().pickFile(mimeTypes: ['video/*']);
      if (picked != null) {
        setState(() {
          _videoPath =
              picked.uri; // a content:// URI, not a path — stays valid forever
          _videoName = picked.name;
          _videoUrl = null;
        });
      }
    } finally {
      if (mounted) setState(() => _loadingVideo = false);
    }
  }

  Future<void> _pickSrt() async {
    setState(() => _loadingSrt = true);
    try {
      final picked = await SafUtil()
          .pickFile(); // SAF has no extension filter, so check after
      if (picked != null && picked.name.toLowerCase().endsWith('.srt')) {
        final bytes = await SafStream().readFileBytes(
          picked.uri,
        ); // tiny file, read straight from source
        final content = utf8.decode(bytes);
        final parsed = SrtParser.parse(content);
        setState(() {
          _subtitles = parsed;
          _srtName = picked.name;
          _srtPath = picked.uri; // content:// URI
        });
      }
    } finally {
      if (mounted) setState(() => _loadingSrt = false);
    }
  }

  void _openYoutubeLink() {
    final link = YoutubeLink.tryParse(_youtubeController.text);
    if (link == null) {
      setState(() => _youtubeError = 'Enter a link to a YouTube video.');
      return;
    }
    FocusScope.of(context).unfocus();
    _showYoutubePlayer(link);
  }

  Future<void> _showYoutubePlayer(
    YoutubeLink link, {
    VideoHistoryEntry? entry,
  }) async {
    final history =
        entry ?? await VideoHistoryService.find(link.watchUri.toString());
    if (!mounted) return;
    final position = link.startSeconds > 0
        ? Duration(seconds: link.startSeconds)
        : history?.position ?? Duration.zero;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _YoutubeLinkPlayer(
          link: link,
          initialPosition: position,
          history: history,
        ),
      ),
    );
  }

  void _useUrl() {
    final url = _urlController.text.trim();
    if (url.isEmpty) return;
    final youtube = YoutubeLink.tryParse(url);
    if (youtube != null) {
      FocusScope.of(context).unfocus();
      _showYoutubePlayer(youtube);
      return;
    }
    setState(() {
      _videoUrl = url;
      _videoPath = null;
      _videoName = null;
    });
  }

  bool get _canStart =>
      (_videoPath != null || _videoUrl != null) && _subtitles.isNotEmpty;

  void _startPlayer({Duration? resumePosition}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _VideoPlayerScreen(
          videoPath: _videoPath,
          videoUrl: _videoUrl,
          videoName: _videoName,
          subtitles: _subtitles,
          srtPath: _srtPath,
          srtName: _srtName,
          resumePosition: resumePosition,
        ),
      ),
    );
  }

  Future<void> _resumeFromHistory(VideoHistoryEntry entry) async {
    final youtube = YoutubeLink.tryParse(entry.videoPath);
    if (youtube != null) {
      await _showYoutubePlayer(youtube, entry: entry);
      return;
    }
    setState(() => _loadingVideo = true);

    final isSafUri = entry.videoPath.startsWith('content://');
    _videoPath = isSafUri ? entry.videoPath : null;
    _videoUrl = isSafUri
        ? null
        : entry.videoPath; // keeps remote-URL history working unchanged
    _videoName = entry.videoName;

    _subtitles = [];
    _srtName = null;
    _srtPath = null;
    if (entry.srtPath != null) {
      final stillThere = await SafUtil().exists(entry.srtPath!, false);
      if (stillThere) {
        final bytes = await SafStream().readFileBytes(entry.srtPath!);
        _subtitles = SrtParser.parse(utf8.decode(bytes));
        _srtName = entry.srtName;
        _srtPath = entry.srtPath;
      }
    }

    setState(() => _loadingVideo = false);

    if (!mounted) return;

    if (_subtitles.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('SRT file not found — please pick it again.'),
          duration: Duration(seconds: 3),
        ),
      );
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _VideoPlayerScreen(
          videoPath: _videoPath,
          videoUrl: _videoUrl,
          videoName: _videoName,
          subtitles: _subtitles,
          srtPath: _srtPath,
          srtName: _srtName,
          resumePosition: entry.position,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgCard,
        elevation: 0,
        surfaceTintColor: const Color.fromRGBO(0, 0, 0, 0),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          color: AppTokens.textPrimary,
          onPressed: () => Navigator.pop(context),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppTokens.teal.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                Icons.subtitles_rounded,
                color: AppTokens.teal,
                size: 16,
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'Listening Trainer',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppTokens.textPrimary,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.video_library_rounded, size: 20),
            color: AppTokens.accent,
            tooltip: 'Recently Watched',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) =>
                    _VideoHistoryScreen(onResume: _resumeFromHistory),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.history_rounded, size: 20),
            color: AppTokens.textSecondary,
            tooltip: 'Translation History',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const _TranslationHistoryScreen(),
              ),
            ),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: AppTokens.border),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Watch from YouTube',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text(
              'Paste a video link. Use the player’s CC button for captions when available.',
              style: TextStyle(color: AppTokens.textSecondary),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _youtubeController,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'YouTube link',
                hintText: 'https://www.youtube.com/watch?v=…',
                prefixIcon: const Icon(Icons.link_rounded),
                border: const OutlineInputBorder(),
                errorText: _youtubeError,
              ),
              onChanged: (_) {
                if (_youtubeError != null) setState(() => _youtubeError = null);
              },
              onSubmitted: (_) => _openYoutubeLink(),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _openYoutubeLink,
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Watch video'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
              ),
            ),
            const SizedBox(height: 24),
            const Divider(),
            const SizedBox(height: 16),
            Text(
              'Practice with an SRT file',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            const Text(
              'Use a local video or a direct media link with matching subtitles to tap words and translate them.',
              style: TextStyle(color: AppTokens.textSecondary),
            ),
            const SizedBox(height: 16),
            _SectionHeader(
              icon: Icons.videocam_rounded,
              label: 'VIDEO SOURCE',
              color: AppTokens.accent,
            ),
            const SizedBox(height: 12),
            _PickTile(
              icon: Icons.video_library_rounded,
              label: _videoPath != null
                  ? (_videoName ?? 'Video selected')
                  : 'Pick from device gallery',
              sublabel: _videoPath != null ? 'Video ready ✓' : null,
              color: AppTokens.accent,
              loading: _loadingVideo,
              selected: _videoPath != null,
              onTap: _pickVideo,
            ),
            const SizedBox(height: 12),
            Container(
              decoration: BoxDecoration(
                color: AppTokens.bgCard,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _videoUrl != null
                      ? AppTokens.accent
                      : AppTokens.border,
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Row(
                children: [
                  const Icon(
                    Icons.link_rounded,
                    size: 18,
                    color: AppTokens.textSecondary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _urlController,
                      style: const TextStyle(
                        color: AppTokens.textPrimary,
                        fontSize: 14,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Or paste a direct media URL',
                        hintStyle: TextStyle(
                          color: AppTokens.textMuted,
                          fontSize: 14,
                        ),
                        border: InputBorder.none,
                        isDense: true,
                      ),
                      onSubmitted: (_) => _useUrl(),
                    ),
                  ),
                  TextButton(
                    onPressed: _useUrl,
                    child: const Text(
                      'Use',
                      style: TextStyle(
                        color: AppTokens.accent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_videoUrl != null) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(
                    Icons.check_circle_rounded,
                    color: AppTokens.teal,
                    size: 14,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _videoUrl!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTokens.textSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  GestureDetector(
                    onTap: () => setState(() => _videoUrl = null),
                    child: const Icon(
                      Icons.close_rounded,
                      size: 14,
                      color: AppTokens.textMuted,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 28),
            _SectionHeader(
              icon: Icons.subtitles_rounded,
              label: 'SUBTITLE FILE (.srt)',
              color: AppTokens.gold,
            ),
            const SizedBox(height: 12),
            _PickTile(
              icon: Icons.file_present_rounded,
              label: _srtName ?? 'Pick .srt file',
              sublabel: _subtitles.isNotEmpty
                  ? '${_subtitles.length} subtitles loaded ✓'
                  : null,
              color: AppTokens.gold,
              loading: _loadingSrt,
              selected: _subtitles.isNotEmpty,
              onTap: _pickSrt,
            ),
            const SizedBox(height: 36),
            SizedBox(
              width: double.infinity,
              height: 54,
              child: ElevatedButton.icon(
                onPressed: _canStart ? () => _startPlayer() : null,
                icon: const Icon(Icons.play_arrow_rounded, size: 24),
                label: const Text(
                  'Start Listening Practice',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTokens.teal,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: AppTokens.bgElevated,
                  disabledForegroundColor: AppTokens.textMuted,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
            if (!_canStart) ...[
              const SizedBox(height: 10),
              Center(
                child: Text(
                  _subtitles.isEmpty && _videoPath == null && _videoUrl == null
                      ? 'Select a video and .srt file to begin'
                      : _subtitles.isEmpty
                      ? 'Still need: .srt subtitle file'
                      : 'Still need: video source',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTokens.textMuted,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// YouTube link player
// ─────────────────────────────────────────────────────────────────────────────

class _YoutubeLinkPlayer extends StatefulWidget {
  const _YoutubeLinkPlayer({
    required this.link,
    required this.initialPosition,
    this.history,
  });

  final YoutubeLink link;
  final Duration initialPosition;
  final VideoHistoryEntry? history;

  @override
  State<_YoutubeLinkPlayer> createState() => _YoutubeLinkPlayerState();
}

class _YoutubeLinkPlayerState extends State<_YoutubeLinkPlayer> {
  yt.YoutubePlayerController? _controller;
  StreamSubscription<yt.YoutubeVideoState>? _progress;
  late Duration _position = widget.initialPosition;
  Duration? _lastSavedPosition;
  Timer? _saveTimer;
  Future<void> _historyWrite = Future<void>.value();
  late bool _saved = widget.history?.saved ?? false;
  bool _saving = false;
  bool _hasPlaybackPosition = false;
  bool _importing = false;
  bool _pickingSrt = false;
  String? _importError;
  StreamSubscription<yt.YoutubePlayerValue>? _playback;
  List<SrtEntry> _captions = [];
  int? _selectedCaption;
  int _activeCaption = -1;
  String _transcriptText = '';

  String get _transcriptKey =>
      'youtube_transcript_${AppConfig.learningLang}_${widget.link.videoId}';

  @override
  void initState() {
    super.initState();
    final supported =
        kIsWeb ||
        const {
          TargetPlatform.android,
          TargetPlatform.iOS,
          TargetPlatform.macOS,
        }.contains(defaultTargetPlatform);
    if (!supported) return;

    final controller = yt.YoutubePlayerController.fromVideoId(
      videoId: widget.link.videoId,
      startSeconds: _position.inMilliseconds / Duration.millisecondsPerSecond,
      params: yt.YoutubePlayerParams(
        captionLanguage: AppConfig.learningLang,
        showFullscreenButton: true,
      ),
    );
    _controller = controller;
    unawaited(_loadOrImportTranscript());
    _playback = controller.stream.listen((value) {
      if (mounted &&
          value.playerState == yt.PlayerState.playing &&
          _selectedCaption != null) {
        setState(() => _selectedCaption = null);
      }
      if (value.playerState == yt.PlayerState.paused ||
          value.playerState == yt.PlayerState.ended) {
        unawaited(_saveProgress());
      }
    });
    _progress = controller.videoStateStream.listen((state) {
      if (state.position > Duration.zero ||
          controller.value.playerState == yt.PlayerState.playing) {
        _hasPlaybackPosition = true;
        _position = state.position;
        final index = _captionAt(state.position);
        if (mounted && index != _activeCaption) {
          setState(() => _activeCaption = index);
        }
      }
    });
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_saveProgress());
    });
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    unawaited(_saveProgress());
    _progress?.cancel();
    _playback?.cancel();
    _controller?.close();
    super.dispose();
  }

  List<SrtEntry> _parseCaptions(String input) {
    final srt = SrtParser.parse(input);
    if (srt.isNotEmpty) return srt;
    final transcript = parseYoutubeTranscript(input);
    return [
      for (var i = 0; i < transcript.length; i++)
        SrtEntry(
          index: i,
          text: transcript[i].text,
          start: transcript[i].start,
          end: i + 1 < transcript.length
              ? transcript[i + 1].start
              : transcript[i].start + const Duration(seconds: 4),
        ),
    ];
  }

  int _captionAt(Duration position) => _captions.lastIndexWhere(
    (caption) => caption.start <= position && position < caption.end,
  );

  void _setTranscript(String text, List<SrtEntry> captions) {
    setState(() {
      _transcriptText = text;
      _captions = captions;
      _selectedCaption = null;
      _activeCaption = _captionAt(_position);
    });
  }

  Future<void> _loadOrImportTranscript() async {
    final prefs = await SharedPreferences.getInstance();
    final text = prefs.getString(_transcriptKey);
    if (!mounted || _transcriptText.isNotEmpty) return;
    if (text != null) {
      final captions = _parseCaptions(text);
      if (captions.isNotEmpty) {
        _setTranscript(text, captions);
        return;
      }
    }
    await _fetchTranscript();
  }

  String get _srtName => 'youtube-${widget.link.videoId}.srt';

  String _srtContents() => encodeSrt(
    _captions.map(
      (caption) => (start: caption.start, end: caption.end, text: caption.text),
    ),
  );

  Future<bool> _storeCaptions(String input, List<SrtEntry> captions) async {
    _setTranscript(input, captions);
    final contents = _srtContents();
    final prefs = await SharedPreferences.getInstance();
    return prefs.setString(_transcriptKey, contents);
  }

  Future<void> _fetchTranscript({bool showUnavailable = false}) async {
    if (_importing) return;
    setState(() {
      _importing = true;
      _importError = null;
    });
    try {
      final result = await importYoutubeTranscript(widget.link.videoId);
      if (!mounted || _captions.isNotEmpty) return;
      final text = result.text;
      final captions = text == null ? const <SrtEntry>[] : _parseCaptions(text);
      if (text == null || captions.isEmpty) {
        final message =
            result.error ??
            (showUnavailable
                ? 'Automatic import needs Android or the RamoTrainer Chrome helper.'
                : null);
        setState(() => _importError = message);
        return;
      }
      if (!await _storeCaptions(text, captions)) {
        _notify('Subtitles loaded, but could not be saved for next time.');
      }
    } catch (_) {
      if (mounted)
        setState(
          () => _importError = 'The transcript could not be loaded or saved.',
        );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<bool> _saveProgress({bool bookmark = false}) {
    final metadata = _controller?.value.metaData;
    final position = _position;
    if (!bookmark &&
        (!_hasPlaybackPosition ||
            _lastSavedPosition == position ||
            (metadata?.videoId.isNotEmpty == true &&
                metadata!.videoId != widget.link.videoId))) {
      return Future.value(true);
    }
    final history = widget.history;
    final entry = VideoHistoryEntry(
      videoPath: widget.link.watchUri.toString(),
      videoName: metadata?.title.isNotEmpty == true
          ? metadata!.title
          : history?.videoName ?? 'YouTube video (${widget.link.videoId})',
      position: position,
      duration: metadata != null && metadata.duration > Duration.zero
          ? metadata.duration
          : history?.duration ?? Duration.zero,
      srtName: _captions.isNotEmpty ? _srtName : history?.srtName,
      watchedAt: DateTime.now(),
      saved: _saved || bookmark,
    );
    _lastSavedPosition = position;
    final save = _historyWrite
        .then((_) async {
          await VideoHistoryService.save(entry);
          return true;
        })
        .catchError((Object error) {
          if (_lastSavedPosition == position) _lastSavedPosition = null;
          return false;
        });
    _historyWrite = save.then((_) {});
    return save;
  }

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _saveVideo() async {
    setState(() {
      _saving = true;
      _saved = true;
    });
    final ok = await _saveProgress(bookmark: true);
    if (!mounted) return;
    setState(() => _saving = false);
    _notify(
      ok ? 'Video saved to Recently Watched.' : 'Could not save the video.',
    );
  }

  Future<void> _exportSrt() async {
    try {
      final saved = await saveSubtitleFile(
        _srtName,
        utf8.encode(_srtContents()),
      );
      if (saved) _notify('Subtitle file exported.');
    } catch (_) {
      _notify('Could not export the subtitle file.');
    }
  }

  Future<void> _importSrt() async {
    setState(() => _pickingSrt = true);
    try {
      // Android file providers may report SRT files as generic documents.
      final useExtensionFilter =
          kIsWeb || defaultTargetPlatform != TargetPlatform.android;
      final selected = await FilePicker.platform.pickFiles(
        type: useExtensionFilter ? FileType.custom : FileType.any,
        allowedExtensions: useExtensionFilter ? const ['srt'] : null,
        withData: true,
      );
      if (!mounted || selected == null) return;
      final file = selected.files.single;
      if (!file.name.toLowerCase().endsWith('.srt')) {
        _notify('Choose an .srt subtitle file.');
        return;
      }
      final bytes = file.bytes;
      if (bytes == null) {
        _notify('Could not read the subtitle file.');
        return;
      }
      final input = utf8.decode(bytes);
      final captions = SrtParser.parse(input);
      if (captions.isEmpty) {
        _notify('This file has no valid SRT subtitles.');
        return;
      }
      final saved = await _storeCaptions(input, captions);
      _notify(
        saved
            ? 'Imported ${captions.length} subtitle lines.'
            : 'Subtitles imported, but could not be saved for next time.',
      );
    } on FormatException {
      _notify('Save the SRT as UTF-8 and try again.');
    } catch (_) {
      _notify('Could not import the subtitle file.');
    } finally {
      if (mounted) setState(() => _pickingSrt = false);
    }
  }

  Future<void> _editTranscript() async {
    var draft = _transcriptText;
    String? error;
    final input = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, updateDialog) => AlertDialog(
          title: const Text('Interactive subtitles'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'On YouTube, open Show transcript and copy the text with its timestamps.',
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: draft,
                onChanged: (value) => draft = value,
                minLines: 4,
                maxLines: 8,
                decoration: InputDecoration(
                  labelText: 'Paste transcript',
                  hintText: '0:00\nHallo und willkommen.',
                  errorText: error,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (_parseCaptions(draft).isEmpty) {
                  updateDialog(() => error = 'Paste text with timestamps.');
                  return;
                }
                Navigator.pop(dialogContext, draft);
              },
              child: const Text('Use subtitles'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || input == null) return;
    try {
      if (!await _storeCaptions(input, _parseCaptions(input))) {
        _notify('Subtitles loaded, but could not be saved for next time.');
      }
    } catch (_) {
      _notify('Subtitles loaded, but could not be saved for next time.');
    }
  }

  Future<void> _stepCaption(int direction) async {
    final controller = _controller;
    if (controller == null || _captions.isEmpty) return;
    final current = _selectedCaption ?? _activeCaption;
    final next = current < 0
        ? 0
        : (current + direction).clamp(0, _captions.length - 1);
    if (next == current) return;
    final start = _captions[next].start;
    setState(() => _selectedCaption = next);
    await controller.pauseVideo();
    if (mounted && _selectedCaption == next) {
      await controller.seekTo(
        seconds: start.inMilliseconds / Duration.millisecondsPerSecond,
        allowSeekAhead: true,
      );
      if (mounted && _selectedCaption == next) {
        _position = start;
        _hasPlaybackPosition = true;
        unawaited(_saveProgress());
      }
    }
  }

  Future<void> _translateCaptionWord(String word, String subtitle) async {
    final controller = _controller;
    final index = _selectedCaption ?? _activeCaption;
    if (controller == null || index < 0) return;

    final state = controller.value.playerState;
    final resume =
        state == yt.PlayerState.playing || state == yt.PlayerState.buffering;
    if (resume) unawaited(controller.pauseVideo());
    await _openWordTranslationSheet(
      context,
      word: word,
      fullSubtitle: subtitle,
      prevSubtitle: index > 0 ? _captions[index - 1].text : null,
      nextSubtitle: index + 1 < _captions.length
          ? _captions[index + 1].text
          : null,
    );
    if (resume && mounted) unawaited(controller.playVideo());
  }

  Widget _buildInteractiveSubtitles() {
    final index = _selectedCaption ?? _activeCaption;
    return Card(
      color: AppTokens.bgCard,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(child: Text('Interactive subtitles')),
                if (_captions.isEmpty) TextButton(
                  onPressed: _pickingSrt ? null : _editTranscript,
                  child: Text(
                    _captions.isEmpty ? 'Paste transcript' : 'Edit transcript',
                  ),
                ),
                if (_captions.isNotEmpty)
                  PopupMenuButton<VoidCallback>(
                    tooltip: 'Subtitle options',
                    onSelected: (action) => action(),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        enabled: !_pickingSrt,
                        value: _importSrt,
                        child: const Text('Import SRT'),
                      ),
                      PopupMenuItem(value: _editTranscript, child: const Text('Edit transcript')),
                      PopupMenuItem(value: _exportSrt, child: const Text('Export SRT')),
                      PopupMenuItem(value: _openDownsub, child: const Text('Open in DownSub')),
                      PopupMenuItem(value: _openOnYoutube, child: const Text('Open on YouTube')),
                    ],
                    icon: const Icon(Icons.more_horiz_rounded),
                  ),
              ],
            ),
            if (_captions.isEmpty) OutlinedButton.icon(
              onPressed: _pickingSrt ? null : _importSrt,
              icon: const Icon(Icons.upload_file_outlined),
              label: Text(_pickingSrt ? 'Opening file picker…' : 'Import SRT'),
            ),
            if (_captions.isEmpty) TextButton.icon(
              onPressed: _openDownsub,
              icon: const Icon(Icons.open_in_new_rounded),
              label: const Text('Open in DownSub'),
            ),
            if (_captions.isEmpty) ...[
              if (_importing)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('Loading the transcript from YouTube…'),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    _importError ??
                        'Load the YouTube transcript to tap words and swipe between lines.',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _pickingSrt
                      ? null
                      : () => _fetchTranscript(showUnavailable: true),
                  icon: const Icon(Icons.subtitles_outlined),
                  label: const Text('Get from YouTube'),
                ),
              ],
            ] else ...[
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragEnd: (details) {
                  final speed = details.primaryVelocity ?? 0;
                  if (speed.abs() > 100) {
                    unawaited(_stepCaption(speed < 0 ? 1 : -1));
                  }
                },
                child: index < 0
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text(
                          'Play the video or jump to the first subtitle.',
                        ),
                      )
                    : _CurrentSubtitleBar(
                        compact: true,
                        entry: _captions[index],
                        onWordTap: (word, subtitle) =>
                            unawaited(_translateCaptionWord(word, subtitle)),
                        isPaused: true,
                      ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: 'Previous subtitle',
                    onPressed: index > 0 ? () => _stepCaption(-1) : null,
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Text('${index + 1} / ${_captions.length}'),
                  IconButton(
                    tooltip: 'Next subtitle',
                    onPressed: index + 1 < _captions.length
                        ? () => _stepCaption(1)
                        : null,
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _openDownsub() async {
    final url = Uri.https('downsub.com', '/', {
      'url': widget.link.watchUri.toString(),
    });
    try {
      final opened = await launchUrl(
        url,
        mode: LaunchMode.externalApplication,
        webOnlyWindowName: '_blank',
      );
      if (!opened) _notify('Could not open DownSub.');
    } catch (_) {
      _notify('Could not open DownSub.');
    }
  }

  Future<void> _openOnYoutube() async {
    final opened = await launchUrl(
      widget.link.playbackUri,
      mode: LaunchMode.externalApplication,
    );
    if (!opened && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Could not open YouTube.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        title: const Text('YouTube Trainer'),
        actions: [
          IconButton(
            tooltip: _saved ? 'Update saved video' : 'Save video',
            onPressed: _saving ? null : _saveVideo,
            icon: Icon(
              _saved ? Icons.bookmark_rounded : Icons.bookmark_add_outlined,
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (controller != null) ...[
                    LayoutBuilder(
                      builder: (context, constraints) => yt.YoutubePlayer(
                        controller: controller,
                        aspectRatio: constraints.maxWidth < 356
                            ? constraints.maxWidth / 200
                            : 16 / 9,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildInteractiveSubtitles(),
                    const SizedBox(height: 8),
                    StreamBuilder<yt.YoutubePlayerValue>(
                      stream: controller.stream,
                      initialData: controller.value,
                      builder: (context, snapshot) {
                        final error = snapshot.data?.error;
                        if (_captions.isNotEmpty &&
                            (error == null || error == yt.YoutubeError.none)) {
                          return const SizedBox.shrink();
                        }
                        final message = switch (error) {
                          null || yt.YoutubeError.none =>
                            'Use CC in the player when captions are available.',
                          yt.YoutubeError.notEmbeddable ||
                          yt.YoutubeError.sameAsNotEmbeddable ||
                          yt.YoutubeError.sameAsNotEmbeddable2 =>
                            'The video owner has disabled playback in other apps.',
                          yt.YoutubeError.videoNotFound ||
                          yt.YoutubeError.cannotFindVideo =>
                            'This video is private or unavailable.',
                          _ => 'YouTube could not play this video here.',
                        };
                        return Text(message, textAlign: TextAlign.center);
                      },
                    ),
                  ] else
                    const Text(
                      'Open the video in YouTube to watch on this platform.',
                      textAlign: TextAlign.center,
                    ),
                  if (_captions.isEmpty) ...[
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton.icon(
                      onPressed: _openOnYoutube,
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: const Text('Open on YouTube'),
                    ),
                  ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Video History Screen
class _VideoHistoryScreen extends StatefulWidget {
  const _VideoHistoryScreen({required this.onResume});
  final Future<void> Function(VideoHistoryEntry) onResume;

  @override
  State<_VideoHistoryScreen> createState() => _VideoHistoryScreenState();
}

class _VideoHistoryScreenState extends State<_VideoHistoryScreen> {
  List<VideoHistoryEntry> _items = [];
  List<bool> _srtExists = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await VideoHistoryService.load();
    // Check each entry's SRT with a live SAF lookup instead of a stale
    // filesystem existsSync() — the old check always failed for content://
    // URIs, which made every history item show "SRT missing".
    final flags = await Future.wait(
      items.map((e) async {
        if (e.srtPath == null) return false;
        try {
          return await SafUtil().exists(e.srtPath!, false);
        } catch (_) {
          return false;
        }
      }),
    );
    if (mounted) {
      setState(() {
        _items = items;
        _srtExists = flags;
        _loading = false;
      });
    }
  }

  Future<void> _delete(VideoHistoryEntry entry) async {
    await VideoHistoryService.remove(entry.videoPath);
    final idx = _items.indexWhere((e) => e.videoPath == entry.videoPath);
    if (idx == -1) return;
    setState(() {
      _items.removeAt(idx);
      _srtExists.removeAt(idx);
    });
  }

  Future<void> _clearAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTokens.bgCard,
        title: const Text(
          'Clear all history?',
          style: TextStyle(color: AppTokens.textPrimary),
        ),
        content: const Text(
          'This cannot be undone.',
          style: TextStyle(color: AppTokens.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Clear all', style: TextStyle(color: AppTokens.danger)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await VideoHistoryService.clear();
      if (mounted) {
        setState(() {
          _items = [];
          _srtExists = [];
        });
      }
    }
  }

  String _fmtPos(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  String _fmtDate(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    if (diff.inDays == 1) return 'Yesterday';
    return '${dt.day}/${dt.month}/${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgCard,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          color: AppTokens.textPrimary,
          onPressed: () => Navigator.pop(context),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppTokens.accent.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                Icons.video_library_rounded,
                color: AppTokens.accent,
                size: 16,
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'Recently Watched',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppTokens.textPrimary,
              ),
            ),
          ],
        ),
        actions: [
          if (_items.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_rounded, size: 20),
              color: AppTokens.danger,
              tooltip: 'Clear all',
              onPressed: _clearAll,
            ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: AppTokens.border),
        ),
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(
                color: AppTokens.teal,
                strokeWidth: 2,
              ),
            )
          : _items.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.video_library_outlined,
                    size: 52,
                    color: AppTokens.textMuted.withOpacity(0.4),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'No videos watched yet.',
                    style: TextStyle(color: AppTokens.textMuted, fontSize: 14),
                  ),
                ],
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              itemCount: _items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final item = _items[i];
                final hasDuration = item.duration.inSeconds > 0;
                final srtOk = i < _srtExists.length && _srtExists[i];
                return Dismissible(
                  key: ValueKey(item.videoPath),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 20),
                    decoration: BoxDecoration(
                      color: AppTokens.danger.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.delete_rounded, color: AppTokens.danger),
                  ),
                  onDismissed: (_) => _delete(item),
                  child: GestureDetector(
                    onTap: () async {
                      Navigator.pop(context);
                      await widget.onResume(item);
                    },
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppTokens.bgCard,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTokens.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.movie_outlined,
                                size: 14,
                                color: AppTokens.accent,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(
                                  item.videoName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: AppTokens.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _fmtDate(item.watchedAt),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTokens.textMuted,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (hasDuration) ...[
                            ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: LinearProgressIndicator(
                                value: item.progress,
                                minHeight: 4,
                                backgroundColor: AppTokens.border,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  AppTokens.accent,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                          ],
                          Row(
                            children: [
                              const Icon(
                                Icons.access_time_rounded,
                                size: 12,
                                color: AppTokens.textMuted,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                hasDuration
                                    ? '${_fmtPos(item.position)} / ${_fmtPos(item.duration)}'
                                    : _fmtPos(item.position),
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTokens.textSecondary,
                                  fontFamily: 'monospace',
                                ),
                              ),
                              const Spacer(),
                              if (item.srtPath != null && srtOk)
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 100,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.subtitles_rounded,
                                        size: 12,
                                        color: AppTokens.teal,
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          item.srtName ?? 'SRT',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: AppTokens.teal,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              else if (item.srtPath != null)
                                const Text(
                                  'SRT missing',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: AppTokens.textMuted,
                                  ),
                                ),
                              const SizedBox(width: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTokens.accent.withOpacity(0.1),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: AppTokens.accent.withOpacity(0.3),
                                  ),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.play_arrow_rounded,
                                      size: 11,
                                      color: AppTokens.accent,
                                    ),
                                    // SizedBox(width: 3),
                                    // Text(
                                    //   'Resume',
                                    //   style: TextStyle(
                                    //     fontSize: 11,
                                    //     color: AppTokens.accent,
                                    //     fontWeight: FontWeight.w600,
                                    //   ),
                                    // ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Reusable setup widgets
// ─────────────────────────────────────────────────────────────────────────────

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.label,
    required this.color,
  });
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 7),
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: color,
            letterSpacing: 1.4,
          ),
        ),
      ],
    );
  }
}

class _PickTile extends StatelessWidget {
  const _PickTile({
    required this.icon,
    required this.label,
    required this.color,
    required this.loading,
    required this.selected,
    required this.onTap,
    this.sublabel,
  });
  final IconData icon;
  final String label;
  final String? sublabel;
  final Color color;
  final bool loading;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: loading ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: selected ? color.withOpacity(0.08) : AppTokens.bgCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? color : AppTokens.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withOpacity(0.12),
                borderRadius: BorderRadius.circular(9),
              ),
              child: loading
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: color,
                      ),
                    )
                  : Icon(
                      selected ? Icons.check_rounded : icon,
                      color: color,
                      size: 18,
                    ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: selected
                          ? AppTokens.textPrimary
                          : AppTokens.textSecondary,
                    ),
                  ),
                  if (sublabel != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      sublabel!,
                      style: TextStyle(fontSize: 11, color: color),
                    ),
                  ],
                ],
              ),
            ),
            Icon(
              selected ? Icons.edit_rounded : Icons.arrow_forward_ios_rounded,
              size: 14,
              color: selected ? color : AppTokens.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Video Player Screen
// ─────────────────────────────────────────────────────────────────────────────
// ─────────────────────────────────────────────────────────────────────────────
// _VideoPlayerScreen — with fullscreen mode
//
// New behaviour:
//   • Double-tap video  →  toggle fullscreen
//   • Fullscreen button in controls overlay  →  toggle fullscreen
//   • Fullscreen: landscape locked, system UI hidden, only subtitle overlay
//   • Exit fullscreen: portrait restored, system UI shown, normal layout back
//
// Required pubspec additions (if not already present):
//   flutter:
//     uses-material-design: true
//   dependencies:
//     wakelock_plus: any          # or remove the wakelock calls if unwanted
//
// Everything else (sync bar, presets, word translation, etc.) is unchanged.
// ─────────────────────────────────────────────────────────────────────────────

class _CurrentSubtitleBar extends StatelessWidget {
  const _CurrentSubtitleBar({
    required this.entry,
    required this.onWordTap,
    required this.isPaused,
    this.isFullscreen = false,
    this.compact = false,
  });
  final SrtEntry? entry;
  final void Function(String word, String subtitle) onWordTap;
  final bool isPaused;
  final bool isFullscreen;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (entry == null) return const SizedBox.shrink();

    final double fontSize = compact ? 13.0 : isFullscreen ? 22.0 : 15.0;
    final EdgeInsets padding = isFullscreen
        ? const EdgeInsets.symmetric(horizontal: 24, vertical: 12)
        : const EdgeInsets.symmetric(horizontal: 16, vertical: 8);

    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                '← swipe →',
                style: TextStyle(
                  fontSize: isFullscreen ? 11 : 9,
                  color: Colors.white.withOpacity(0.5),
                  shadows: const [Shadow(color: Colors.black, blurRadius: 4)],
                ),
              ),
              if (isPaused) ...[
                const Spacer(),
                Text(
                  'tap word to translate',
                  style: TextStyle(
                    fontSize: isFullscreen ? 11 : 9,
                    color: Colors.white.withOpacity(0.6),
                    shadows: const [Shadow(color: Colors.black, blurRadius: 4)],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 4),
          _TappableSubtitleText(
            maxLines: compact ? null : 3,
            text: entry!.text,
            subtitle: entry!.text,
            onWordTap: onWordTap,
            style: TextStyle(
              fontSize: fontSize,
              color: Colors.white,
              fontWeight: compact ? FontWeight.w400 : FontWeight.w600,
              height: 1.4,
              shadows: const [
                Shadow(
                  color: Colors.black,
                  blurRadius: 6,
                  offset: Offset(0, 1),
                ),
                Shadow(color: Colors.black, blurRadius: 12),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// _VideoPlayerScreen
// ─────────────────────────────────────────────────────────────────────────────

class _VideoPlayerScreen extends StatefulWidget {
  const _VideoPlayerScreen({
    required this.videoPath,
    required this.videoUrl,
    this.videoName,
    required this.subtitles,
    required this.srtPath,
    required this.srtName,
    this.resumePosition,
  });
  final String? videoPath;
  final String? videoUrl;
  final String? videoName;
  final List<SrtEntry> subtitles;
  final String? srtPath;
  final String? srtName;
  final Duration? resumePosition;

  @override
  State<_VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}
// ── Helper widget ──────────────────────────────────────────────────────────

class _SheetSyncBtn extends StatelessWidget {
  const _SheetSyncBtn({
    required this.label,
    required this.icon,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: AppTokens.bgDeep,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTokens.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: AppTokens.textSecondary),
              const SizedBox(height: 4),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTokens.textSecondary,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// _VideoPlayerScreenState
// ─────────────────────────────────────────────────────────────────────────────
class _VideoPlayerScreenState extends State<_VideoPlayerScreen> {
  Player? _player;
  VideoController? _videoController;

  bool _initialized = false;
  bool _showSubtitles = true;
  int _pinnedSubIndex = -1;
  int _currentSubIndex = -1;

  bool _showControls = false;
  bool _showSeekBar = false; // ← جديد

  Timer? _hideTimer;
  Timer? _saveTimer;
  Timer? _tapTimer;
  int _subtitleOffsetMs = 0;

  bool _isFullscreen = false;
  Offset _fabOffset = const Offset(16, 200);
  final ScrollController _subtitleScrollCtrl = ScrollController();
  static const _itemHeight = 72.0;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _isPlaying = false;
  DateTime? _sessionStart;

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<bool>? _playSub;
  StreamSubscription<String>? _errorSub;
  int? _videoFd;

  @override
  void initState() {
    super.initState();
    _initVideo();
    _loadOffset();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  // ── Fullscreen ─────────────────────────────────────────────────────────────

  Future<void> _enterFullscreen() async {
    setState(() {
      _isFullscreen = true;
      _showControls = false;
      _showSeekBar = false; // ← أخفِ عند الدخول للشاشة الكاملة
    });
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  Future<void> _exitFullscreen() async {
    setState(() {
      _isFullscreen = false;
      _showControls = false;
    });
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  Future<void> _toggleFullscreen() async {
    _isFullscreen ? await _exitFullscreen() : await _enterFullscreen();
  }

  // ── Tap logic ──────────────────────────────────────────────────────────────

  void _onVideoTap() {
    if (_tapTimer != null && _tapTimer!.isActive) {
      _tapTimer!.cancel();
      _tapTimer = null;
      _toggleFullscreen();
    } else {
      _tapTimer = Timer(const Duration(milliseconds: 280), () {
        _tapTimer = null;
        _togglePlayPause();
      });
    }
  }

  // ── Offset persistence ─────────────────────────────────────────────────────

  Future<void> _loadOffset() async {
    final prefs = await SharedPreferences.getInstance();
    final key =
        'subtitle_offset_${AppConfig.learningLang}_${widget.videoPath ?? widget.videoUrl}';
    final saved = prefs.getInt(key);
    if (saved != null && mounted) setState(() => _subtitleOffsetMs = saved);
  }

  Future<void> _saveOffset() async {
    final prefs = await SharedPreferences.getInstance();
    final key =
        'subtitle_offset_${AppConfig.learningLang}_${widget.videoPath ?? widget.videoUrl}';
    await prefs.setInt(key, _subtitleOffsetMs);
  }

  // ── Player init ────────────────────────────────────────────────────────────

  Future<void> _initVideo() async {
    final player = Player();
    final controller = VideoController(player);

    _errorSub = player.stream.error.listen((error) {
      if (mounted && error.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Playback error: $error'),
            backgroundColor: Colors.red.shade800,
          ),
        );
      }
    });

    _posSub = player.stream.position.listen((pos) {
      if (!mounted) return;
      _position = pos;
      if (_isPlaying) {
        _pinnedSubIndex = -1;
        if (_showSeekBar) setState(() => _showSeekBar = false); // ← جديد
      }
      final idx = _currentSubtitleIndex(pos);
      if (idx != _currentSubIndex) {
        setState(() => _currentSubIndex = idx);
        _autoScrollToSubtitle(idx);
      }
    });

    _durSub = player.stream.duration.listen((dur) {
      if (mounted) setState(() => _duration = dur);
    });

    _playSub = player.stream.playing.listen((playing) {
      if (mounted) setState(() => _isPlaying = playing);
      if (playing && _sessionStart == null) _sessionStart = DateTime.now();
    });

    try {
      // Build the media source. For SAF-picked files we open a *live* file
      // descriptor and hand mpv a /proc/self/fd/<n> path — no copying, no
      // upfront caching, exactly like a normal video player. This whole
      // block is now inside the try/catch so a permission failure or a
      // genuinely-deleted file surfaces the same friendly error below
      // instead of throwing unhandled.
      late final String source;
      if (widget.videoPath != null) {
        _videoFd = await SafUtil().getFileDescriptor(widget.videoPath!);
        source = '/proc/self/fd/$_videoFd';
      } else {
        source = widget.videoUrl!;
      }

      await player.open(Media(source), play: false);

      await player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      await player.dispose();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open video file.'),
            backgroundColor: Colors.red,
          ),
        );
        Navigator.pop(context);
      }
      return;
    }

    if (mounted) {
      setState(() {
        _player = player;
        _videoController = controller;
        _initialized = true;
      });

      if (widget.resumePosition != null &&
          widget.resumePosition! > Duration.zero) {
        await Future.delayed(const Duration(milliseconds: 300));
        await player.seek(widget.resumePosition!);
      }

      player.play();
      _startSaveTimer();
    }
  }

  void _startSaveTimer() {
    _saveTimer?.cancel();
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _saveProgress();
    });
  }

  Future<void> _saveProgress() async {
    if (_player == null) return;
    final videoPath = widget.videoPath ?? widget.videoUrl ?? '';
    // Use the real picked name we captured on the setup screen — the path
    // is now a content:// URI, so deriving a name from it would just be a
    // percent-encoded document ID.
    final videoName = widget.videoName ?? (widget.videoUrl ?? 'Unknown');
    await VideoHistoryService.save(
      VideoHistoryEntry(
        videoPath: videoPath,
        videoName: videoName,
        position: _position,
        duration: _duration,
        srtPath: widget.srtPath,
        srtName: widget.srtName,
        watchedAt: DateTime.now(),
      ),
    );
  }

  int _currentSubtitleIndex(Duration pos) {
    final adjusted = pos - Duration(milliseconds: _subtitleOffsetMs);
    for (int i = 0; i < widget.subtitles.length; i++) {
      final s = widget.subtitles[i];
      if (adjusted >= s.start && adjusted <= s.end) return i;
    }
    return -1;
  }

  void _autoScrollToSubtitle(int idx) {
    if (!_subtitleScrollCtrl.hasClients) return;
    // ارجع للأعلى فقط عند بداية صفحة جديدة
    if (idx % 10 == 0) {
      _subtitleScrollCtrl.jumpTo(0);
    }
  }

  void _togglePlayPause() {
    _player?.playOrPause();
  }

  void _showControlsTemporarily() {
    setState(() => _showControls = true);
    _resetHideTimer();
  }

  void _resetHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _showControls = false);
    });
  }

  void _onSubtitleTap(int idx) {
    if (_player == null) return;
    _player!.seek(widget.subtitles[idx].start);
    if (_isPlaying) _player?.pause();
    setState(() {
      _pinnedSubIndex = idx;
      _currentSubIndex = idx;
    });
  }

  void _onSwipeSubtitle(DragEndDetails details) {
    if (details.primaryVelocity == null) return;
    final base = _pinnedSubIndex >= 0
        ? _pinnedSubIndex
        : (_currentSubIndex >= 0 ? _currentSubIndex : 0);
    if (details.primaryVelocity! < -300) {
      final next = (base + 1).clamp(0, widget.subtitles.length - 1);
      _player?.pause();
      _player?.seek(widget.subtitles[next].start);
      setState(() => _pinnedSubIndex = next);
    } else if (details.primaryVelocity! > 300) {
      final prev = (base - 1).clamp(0, widget.subtitles.length - 1);
      _player?.pause();
      _player?.seek(widget.subtitles[prev].start);
      setState(() => _pinnedSubIndex = prev);
    }
  }

  void _adjustOffset(int ms) {
    setState(() => _subtitleOffsetMs += ms);
    _saveOffset();
  }

  @override
  void dispose() {
    final start = _sessionStart;
    if (start != null) {
      final mins = _position.inSeconds ~/ 60;
      if (mins > 0) {
        // Same fix as _saveProgress(): use the real captured name, not
        // something derived from the (now content://) path.
        final name = widget.videoName ?? (widget.videoUrl ?? 'Video');
        StudyLog.record(
          StudySession(
            type: SessionType.listening,
            startedAt: start,
            durationMinutes: mins,
            subtitle: name.length > 45 ? '${name.substring(0, 45)}…' : name,
          ),
        );
      }
    }
    _saveProgress();
    _saveOffset();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _hideTimer?.cancel();
    _saveTimer?.cancel();
    _tapTimer?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _playSub?.cancel();
    _errorSub?.cancel();
    _player?.dispose();

    // Release the live file descriptor now that the player is closed.
    if (_videoFd != null) {
      SafUtil().closeFileDescriptor(_videoFd!);
    }

    _subtitleScrollCtrl.dispose();
    super.dispose();
  }

  String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  // ── Seek Bar Widget ────────────────────────────────────────────────────────

  Widget _buildSeekBar() {
    return AnimatedOpacity(
      opacity: _showSeekBar ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 200),
      child: IgnorePointer(
        ignoring: !_showSeekBar,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.black.withOpacity(0.55),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withOpacity(0.12)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 2.5,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 7,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 14,
                  ),
                  activeTrackColor: AppTokens.accent,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: Colors.white,
                  overlayColor: Colors.white24,
                ),
                child: Slider(
                  value: _duration.inMilliseconds > 0
                      ? (_position.inMilliseconds / _duration.inMilliseconds)
                            .clamp(0.0, 1.0)
                      : 0.0,
                  onChangeStart: (_) {
                    // إلغاء tapTimer عند بدء السحب لتفادي تفعيل play/pause
                    _tapTimer?.cancel();
                    _tapTimer = null;
                  },
                  onChanged: (v) {
                    if (_player == null) return;
                    _player!.seek(
                      Duration(
                        milliseconds: (v * _duration.inMilliseconds).round(),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _formatDuration(_position),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        fontFamily: 'monospace',
                      ),
                    ),
                    Text(
                      _formatDuration(_duration),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Seek Bar Toggle Button ─────────────────────────────────────────────────

  Widget _buildSeekBarButton() {
    return Positioned(
      top: 4,
      // نضعه بين زر التاريخ وزر الإعدادات
      right: 90,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          _tapTimer?.cancel();
          _tapTimer = null;
          setState(() => _showSeekBar = !_showSeekBar);
        },
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: AppTokens.textSecondary,
            shape: BoxShape.circle,
            border: Border.all(
              color: _showSeekBar
                  ? AppTokens.accent.withOpacity(0.6)
                  : Colors.white.withOpacity(0.15),
            ),
          ),
          child: Icon(
            _showSeekBar
                ? Icons.linear_scale_rounded
                : Icons.linear_scale_rounded,
            color: _showSeekBar ? AppTokens.accent : Colors.white,
            size: 18,
          ),
        ),
      ),
    );
  }

  // ── Sync bottom sheet ──────────────────────────────────────────────────────

  Future<void> _showSyncSheet() async {
    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          void adjust(int ms) {
            setState(() => _subtitleOffsetMs += ms);
            setSheetState(() {});
            _saveOffset();
          }

          void reset() {
            setState(() => _subtitleOffsetMs = 0);
            setSheetState(() {});
            _saveOffset();
          }

          return Container(
            decoration: BoxDecoration(
              color: AppTokens.bgCard,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
              border: Border.all(color: AppTokens.border),
            ),
            padding: EdgeInsets.fromLTRB(
              20,
              12,
              20,
              20 + MediaQuery.of(ctx).padding.bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppTokens.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppTokens.teal.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.sync_rounded,
                        size: 18,
                        color: AppTokens.teal,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Subtitle Sync',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: AppTokens.textPrimary,
                            ),
                          ),
                          Text(
                            'Adjust subtitle timing offset',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTokens.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: AppTokens.textSecondary,
                      ),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Center(
                  child: GestureDetector(
                    onTap: reset,
                    onLongPress: () async {
                      Navigator.pop(ctx);
                      await _showOffsetPresetsSheet();
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 32,
                        vertical: 16,
                      ),
                      decoration: BoxDecoration(
                        color: _subtitleOffsetMs != 0
                            ? AppTokens.teal.withOpacity(0.12)
                            : AppTokens.bgDeep,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: _subtitleOffsetMs != 0
                              ? AppTokens.teal.withOpacity(0.45)
                              : AppTokens.border,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${_subtitleOffsetMs >= 0 ? '+' : ''}${(_subtitleOffsetMs / 1000).toStringAsFixed(1)}s',
                            style: TextStyle(
                              fontSize: 40,
                              fontWeight: FontWeight.w800,
                              fontFamily: 'monospace',
                              letterSpacing: -1,
                              color: _subtitleOffsetMs != 0
                                  ? AppTokens.teal
                                  : AppTokens.textMuted,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _subtitleOffsetMs != 0
                                ? 'tap to reset  •  hold for presets'
                                : 'no offset active',
                            style: TextStyle(
                              fontSize: 11,
                              color: _subtitleOffsetMs != 0
                                  ? AppTokens.teal.withOpacity(0.7)
                                  : AppTokens.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    _SheetSyncBtn(
                      label: '−0.5s',
                      icon: Icons.fast_rewind_rounded,
                      onTap: () => adjust(-500),
                    ),
                    const SizedBox(width: 8),
                    _SheetSyncBtn(
                      label: '−0.1s',
                      icon: Icons.skip_previous_rounded,
                      onTap: () => adjust(-100),
                    ),
                    const SizedBox(width: 8),
                    _SheetSyncBtn(
                      label: '+0.1s',
                      icon: Icons.skip_next_rounded,
                      onTap: () => adjust(100),
                    ),
                    const SizedBox(width: 8),
                    _SheetSyncBtn(
                      label: '+0.5s',
                      icon: Icons.fast_forward_rounded,
                      onTap: () => adjust(500),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _showOffsetPresetsSheet();
                    },
                    icon: const Icon(Icons.bookmark_border_rounded, size: 16),
                    label: const Text(
                      'Manage presets',
                      style: TextStyle(fontSize: 14),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      foregroundColor: AppTokens.textSecondary,
                      side: BorderSide(color: AppTokens.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ── Controls overlay (fullscreen only) ────────────────────────────────────
  Widget _buildControlsOverlay() => const SizedBox.shrink();

  // ── Fullscreen view ────────────────────────────────────────────────────────

  Widget _buildFullscreenView() {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: _initialized && _videoController != null
                ? Video(
                    controller: _videoController!,
                    controls: NoVideoControls,
                    fit: BoxFit.contain,
                  )
                : const Center(
                    child: CircularProgressIndicator(color: AppTokens.accent),
                  ),
          ),
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _onVideoTap,
              child: _buildControlsOverlay(),
            ),
          ),
          if (_showSubtitles)
            Positioned(
              left: 0,
              right: 0,
              bottom: 60,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragEnd: _onSwipeSubtitle,
                onTap: () {},
                child: _CurrentSubtitleBar(
                  entry:
                      (_pinnedSubIndex >= 0
                              ? _pinnedSubIndex
                              : _currentSubIndex) >=
                          0
                      ? widget.subtitles[_pinnedSubIndex >= 0
                            ? _pinnedSubIndex
                            : _currentSubIndex]
                      : null,
                  onWordTap: _showWordTranslation,
                  isPaused: _initialized && !_isPlaying,
                  isFullscreen: true,
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ── Portrait view ──────────────────────────────────────────────────────────

  Widget _buildNormalView() {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                // Video area
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _onVideoTap,
                  child: Stack(
                    children: [
                      // Video
                      AspectRatio(
                        aspectRatio:
                            _initialized &&
                                _player!.state.width != null &&
                                _player!.state.height != null &&
                                _player!.state.height! > 0
                            ? _player!.state.width! / _player!.state.height!
                            : 16 / 9,
                        child: _initialized && _videoController != null
                            ? Video(
                                controller: _videoController!,
                                controls: NoVideoControls,
                              )
                            : Container(
                                color: Colors.black,
                                child: const Center(
                                  child: CircularProgressIndicator(
                                    color: AppTokens.accent,
                                  ),
                                ),
                              ),
                      ),

                      // Subtitles overlaid on video
                      if (_showSubtitles)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onHorizontalDragEnd: _onSwipeSubtitle,
                            onTap: () {},
                            child: _CurrentSubtitleBar(
                              entry:
                                  (_pinnedSubIndex >= 0
                                          ? _pinnedSubIndex
                                          : _currentSubIndex) >=
                                      0
                                  ? widget.subtitles[_pinnedSubIndex >= 0
                                        ? _pinnedSubIndex
                                        : _currentSubIndex]
                                  : null,
                              onWordTap: _showWordTranslation,
                              isPaused: _initialized && !_isPlaying,
                              isFullscreen: false,
                            ),
                          ),
                        ),

                      // Seek Bar
                      if (!_isPlaying)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: _showSubtitles ? 56 : 8,
                          child: _buildSeekBar(),
                        ),

                      // Settings button
                      if (!_isPlaying) _buildSettingsButton(),

                      // Back button
                      if (!_isPlaying)
                        Positioned(
                          top: 4,
                          left: 4,
                          child: IconButton(
                            icon: const Icon(
                              Icons.arrow_back_ios_new_rounded,
                              size: 18,
                            ),
                            color: AppTokens.textPrimary,
                            onPressed: () => Navigator.pop(context),
                          ),
                        ),

                      // History button
                      if (!_isPlaying)
                        Positioned(
                          top: 4,
                          right: 48,
                          child: IconButton(
                            icon: const Icon(Icons.history_rounded, size: 20),
                            color: AppTokens.textSecondary,
                            tooltip: 'Translation History',
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) =>
                                    const _TranslationHistoryScreen(),
                              ),
                            ),
                          ),
                        ),

                      // Seek Bar Toggle Button
                      if (!_isPlaying) _buildSeekBarButton(),
                    ],
                  ),
                ),

                // Subtitle list
                Expanded(
                  child: _SubtitleList(
                    subtitles: widget.subtitles,
                    currentIndex: _pinnedSubIndex >= 0
                        ? _pinnedSubIndex
                        : _currentSubIndex,
                    scrollController: _subtitleScrollCtrl,
                    onTap: _onSubtitleTap,
                    onWordTap: _showWordTranslation,
                  ),
                ),
              ],
            ),

            // ── Draggable play/pause FAB ──────────────────────────────
            Positioned(
              left: _fabOffset.dx,
              top: _fabOffset.dy,
              child: GestureDetector(
                onPanUpdate: (details) {
                  setState(() {
                    final size = MediaQuery.of(context).size;
                    const btnSize = 56.0;
                    _fabOffset = Offset(
                      (_fabOffset.dx + details.delta.dx).clamp(
                        0,
                        size.width - btnSize,
                      ),
                      (_fabOffset.dy + details.delta.dy).clamp(
                        0,
                        size.height - btnSize,
                      ),
                    );
                  });
                },
                onTap: _togglePlayPause,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: _isPlaying
                        ? Colors.black.withOpacity(0.55)
                        : AppTokens.accent.withOpacity(0.92),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _isPlaying
                          ? Colors.white.withOpacity(0.2)
                          : AppTokens.accent,
                      width: 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.35),
                        blurRadius: 8,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Icon(
                    _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 28,
                  ),
                ),
              ),
            ),
            // ─────────────────────────────────────────────────────────
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _isFullscreen ? _buildFullscreenView() : _buildNormalView();
  }

  // ── Settings button widget ─────────────────────────────────────────────────

  Widget _buildSettingsButton() {
    return Positioned(
      top: 8,
      right: 8,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          _tapTimer?.cancel();
          _tapTimer = null;
          _showSyncSheet();
        },
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: Colors.black.withOpacity(0.55),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white.withOpacity(0.15)),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              const Icon(Icons.tune_rounded, color: Colors.white, size: 18),
              if (_subtitleOffsetMs != 0)
                Positioned(
                  top: 5,
                  right: 5,
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: AppTokens.teal,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.black, width: 1.2),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Word translation sheet ─────────────────────────────────────────────────

  void _showWordTranslation(String word, String fullSubtitle) {
    if (_isPlaying) _player?.pause();

    final activeIndex = _pinnedSubIndex >= 0
        ? _pinnedSubIndex
        : _currentSubIndex;

    final prevSubtitle = activeIndex > 0
        ? widget.subtitles[activeIndex - 1].text
        : null;
    final nextSubtitle =
        activeIndex >= 0 && activeIndex < widget.subtitles.length - 1
        ? widget.subtitles[activeIndex + 1].text
        : null;

    unawaited(
      _openWordTranslationSheet(
        context,
        word: word,
        fullSubtitle: fullSubtitle,
        prevSubtitle: prevSubtitle,
        nextSubtitle: nextSubtitle,
      ),
    );
  }

  // ── Offset presets sheet ───────────────────────────────────────────────────

  Future<void> _showOffsetPresetsSheet() async {
    final prefs = await SharedPreferences.getInstance();
    final rawPresets = prefs.getString('subtitle_offset_presets') ?? '{}';
    final Map<String, dynamic> presetsMap = jsonDecode(rawPresets);
    final presets = presetsMap.map((k, v) => MapEntry(k, v as int));

    if (!mounted) return;

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return Container(
            decoration: BoxDecoration(
              color: AppTokens.bgCard,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
              border: Border.all(color: AppTokens.border),
            ),
            padding: EdgeInsets.fromLTRB(
              20,
              12,
              20,
              20 + MediaQuery.of(ctx).padding.bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppTokens.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    const Icon(
                      Icons.bookmark_rounded,
                      size: 16,
                      color: AppTokens.teal,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Sync Presets',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: AppTokens.textPrimary,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        final nameCtrl = TextEditingController();
                        final name = await showDialog<String>(
                          context: ctx,
                          builder: (dctx) => AlertDialog(
                            backgroundColor: AppTokens.bgCard,
                            title: const Text(
                              'Save preset',
                              style: TextStyle(color: AppTokens.textPrimary),
                            ),
                            content: TextField(
                              controller: nameCtrl,
                              autofocus: true,
                              style: const TextStyle(
                                color: AppTokens.textPrimary,
                              ),
                              decoration: InputDecoration(
                                hintText: 'Preset name…',
                                hintStyle: const TextStyle(
                                  color: AppTokens.textMuted,
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: const BorderSide(
                                    color: AppTokens.border,
                                  ),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: const BorderSide(
                                    color: AppTokens.teal,
                                  ),
                                ),
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(dctx),
                                child: const Text('Cancel'),
                              ),
                              TextButton(
                                onPressed: () =>
                                    Navigator.pop(dctx, nameCtrl.text.trim()),
                                child: const Text(
                                  'Save',
                                  style: TextStyle(color: AppTokens.teal),
                                ),
                              ),
                            ],
                          ),
                        );
                        if (name != null && name.isNotEmpty) {
                          presets[name] = _subtitleOffsetMs;
                          await prefs.setString(
                            'subtitle_offset_presets',
                            jsonEncode(presets),
                          );
                          setSheetState(() {});
                        }
                      },
                      icon: const Icon(
                        Icons.save_rounded,
                        size: 14,
                        color: AppTokens.teal,
                      ),
                      label: Text(
                        'Save ${(_subtitleOffsetMs / 1000).toStringAsFixed(1)}s',
                        style: const TextStyle(
                          color: AppTokens.teal,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Divider(color: AppTokens.border),
                const SizedBox(height: 4),
                if (presets.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: Text(
                        'No presets saved yet.\nAdjust the offset and tap "Save".',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppTokens.textMuted,
                          fontSize: 13,
                          height: 1.6,
                        ),
                      ),
                    ),
                  )
                else
                  ...presets.entries.map((e) {
                    final label =
                        '${e.value >= 0 ? '+' : ''}${(e.value / 1000).toStringAsFixed(1)}s';
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppTokens.teal.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: AppTokens.teal.withOpacity(0.3),
                          ),
                        ),
                        child: Text(
                          label,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            fontFamily: 'monospace',
                            color: AppTokens.teal,
                          ),
                        ),
                      ),
                      title: Text(
                        e.key,
                        style: const TextStyle(
                          fontSize: 14,
                          color: AppTokens.textPrimary,
                        ),
                      ),
                      trailing: IconButton(
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: AppTokens.danger,
                        ),
                        onPressed: () async {
                          presets.remove(e.key);
                          await prefs.setString(
                            'subtitle_offset_presets',
                            jsonEncode(presets),
                          );
                          setSheetState(() {});
                        },
                      ),
                      onTap: () {
                        setState(() => _subtitleOffsetMs = e.value);
                        _saveOffset();
                        Navigator.pop(ctx);
                      },
                    );
                  }),
              ],
            ),
          );
        },
      ),
    );
  }
}
// ─────────────────────────────────────────────────────────────────────────────
// Sync button widget
// ─────────────────────────────────────────────────────────────────────────────

class _SyncButton extends StatelessWidget {
  const _SyncButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: AppTokens.bgDeep,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTokens.border),
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: AppTokens.textSecondary,
            fontFamily: 'monospace',
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Subtitle list
// ─────────────────────────────────────────────────────────────────────────────
class _SubtitleList extends StatefulWidget {
  const _SubtitleList({
    required this.subtitles,
    required this.currentIndex,
    required this.scrollController,
    required this.onTap,
    required this.onWordTap,
  });
  final List<SrtEntry> subtitles;
  final int currentIndex;
  final ScrollController scrollController;
  final ValueChanged<int> onTap;
  final void Function(String word, String subtitle) onWordTap;

  @override
  State<_SubtitleList> createState() => _SubtitleListState();
}

class _SubtitleListState extends State<_SubtitleList> {
  static const int _windowSize = 7;
  int? _manualPage; // null = يتبع currentIndex تلقائياً

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void didUpdateWidget(_SubtitleList old) {
    super.didUpdateWidget(old);
    // إذا تغير currentIndex لصفحة مختلفة، نلغي الصفحة اليدوية
    final autoPpage = widget.currentIndex ~/ _windowSize;
    final oldAutoPage = old.currentIndex ~/ _windowSize;
    if (autoPpage != oldAutoPage) {
      _manualPage = null;
    }
  }

  void _swipeNext(int totalPages) {
    final currentPage = _manualPage ?? (widget.currentIndex ~/ _windowSize);
    if (currentPage < totalPages - 1) {
      setState(() => _manualPage = currentPage + 1);
    }
  }

  void _swipePrev() {
    final currentPage = _manualPage ?? (widget.currentIndex ~/ _windowSize);
    if (currentPage > 0) {
      setState(() => _manualPage = currentPage - 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.subtitles.length;
    if (total == 0) return Container(color: AppTokens.bgDeep);

    final totalPages = (total / _windowSize).ceil();
    final autoPage = widget.currentIndex.clamp(0, total - 1) ~/ _windowSize;
    final page = _manualPage ?? autoPage;
    final start = page * _windowSize;
    final end = (start + _windowSize).clamp(0, total);
    final window = widget.subtitles.sublist(start, end);

    return GestureDetector(
      onHorizontalDragEnd: (details) {
        if (details.primaryVelocity == null) return;
        if (details.primaryVelocity! < -300) {
          _swipeNext(totalPages); // سوايب لليسار = الصفحة التالية
        } else if (details.primaryVelocity! > 300) {
          _swipePrev(); // سوايب لليمين = الصفحة السابقة
        }
      },
      child: Container(
        color: AppTokens.bgDeep,
        child: Column(
          children: [
            // ── مؤشر الصفحة ────────────────────────────────────
            // ── مؤشر الصفحة ── بدّل هذا الجزء فقط ────────────────────
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.chevron_left_rounded,
                    size: 16,
                    color: page > 0 ? AppTokens.teal : AppTokens.border,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${page + 1} / $totalPages',
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTokens.textMuted,
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: page < totalPages - 1
                        ? AppTokens.teal
                        : AppTokens.border,
                  ),
                ],
              ),
            ),

            // ── القائمة ─────────────────────────────────────────
            Expanded(
              child: ListView.builder(
                controller: widget.scrollController,
                padding: const EdgeInsets.only(bottom: 24),
                itemCount: window.length,
                itemBuilder: (_, i) {
                  final realIndex = start + i;
                  final entry = window[i];
                  final isCurrent = realIndex == widget.currentIndex;

                  return GestureDetector(
                    onTap: () => widget.onTap(realIndex),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      height: 75,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? AppTokens.teal.withOpacity(0.1)
                            : Colors.transparent,
                        border: Border(
                          left: BorderSide(
                            color: isCurrent
                                ? AppTokens.teal
                                : Colors.transparent,
                            width: 3,
                          ),
                          bottom: BorderSide(
                            color: AppTokens.border.withOpacity(0.4),
                          ),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 42,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  _fmt(entry.start),
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: isCurrent
                                        ? AppTokens.teal
                                        : AppTokens.textMuted,
                                  ),
                                ),
                                Container(
                                  height: 1,
                                  color: AppTokens.border,
                                  margin: const EdgeInsets.symmetric(
                                    vertical: 2,
                                  ),
                                ),
                                Text(
                                  _fmt(entry.end),
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: AppTokens.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            width: 1,
                            height: 36,
                            color: AppTokens.border,
                            margin: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          Expanded(
                            child: isCurrent
                                ? _TappableSubtitleText(
                                    text: entry.text,
                                    subtitle: entry.text,
                                    onWordTap: widget.onWordTap,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      color: AppTokens.textPrimary,
                                      height: 1.4,
                                    ),
                                  )
                                : Text(
                                    entry.text,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      color: AppTokens.textSecondary,
                                      height: 1.4,
                                    ),
                                  ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
// ─────────────────────────────────────────────────────────────────────────────
// Tappable word text
// ─────────────────────────────────────────────────────────────────────────────

class _TappableSubtitleText extends StatelessWidget {
  const _TappableSubtitleText({
    required this.text,
    required this.subtitle,
    required this.onWordTap,
    required this.style,
    this.maxLines = 3,
  });
  final String text;
  final String subtitle;
  final void Function(String word, String subtitle) onWordTap;
  final TextStyle style;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final tokens = text.split(RegExp(r'(?<=\S)(?=\s)|(?<=\s)(?=\S)'));
    final spans = <InlineSpan>[];

    for (final token in tokens) {
      if (token.trim().isEmpty) {
        spans.add(TextSpan(text: token, style: style));
        continue;
      }
      final clean = token.replaceAll(RegExp(r'[.,!?;:"""()\[\]…]'), '').trim();
      if (clean.isEmpty) {
        spans.add(TextSpan(text: token, style: style));
        continue;
      }
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: GestureDetector(
            onTap: () => onWordTap(clean, subtitle),
            child: Text(
              token,
              style: style.copyWith(
                decoration: TextDecoration.underline,
                decorationColor: AppTokens.teal.withOpacity(0.5),
                decorationStyle: TextDecorationStyle.dotted,
              ),
            ),
          ),
        ),
      );
    }

    return RichText(
      text: TextSpan(children: spans),
      maxLines: maxLines,
      overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
    );
  }
}

Future<void> _openWordTranslationSheet(
  BuildContext context, {
  required String word,
  required String fullSubtitle,
  String? prevSubtitle,
  String? nextSubtitle,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => WordTranslationSheet(
      initialWord: word,
      subtitle: fullSubtitle,
      prevSubtitle: prevSubtitle,
      nextSubtitle: nextSubtitle,
      onSaveToDictionary: (w, googleTranslation, aiTranslation) async {
        final arabicExample = await GoogleTranslateService.translate(
          fullSubtitle,
        );
        await DictionaryService.saveEntry(
          TranslationResult(
            word: w,
            arabicTranslation: aiTranslation?.isNotEmpty == true
                ? aiTranslation!
                : googleTranslation,
            article: null,
            exampleSentence: fullSubtitle,
            exampleSentenceArabic: arabicExample,
          ),
        );
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Saved to dictionary 📚'),
              duration: Duration(seconds: 2),
            ),
          );
        }
      },
    ),
  );
}

class WordTranslationSheet extends StatefulWidget {
  const WordTranslationSheet({
    super.key,
    required this.initialWord,
    required this.subtitle,
    required this.onSaveToDictionary,
    this.prevSubtitle,
    this.nextSubtitle,
  });

  final String initialWord;
  final String subtitle;
  final String? prevSubtitle;
  final String? nextSubtitle;
  final Future<void> Function(
    String word,
    String googleTranslation,
    String? aiTranslation,
  )
  onSaveToDictionary;

  @override
  State<WordTranslationSheet> createState() => _WordTranslationSheetState();
}

class _WordTranslationSheetState extends State<WordTranslationSheet> {
  late String _selectedPhrase;
  String? _googleTranslation;
  List<String> _aiMeanings = [];
  int _aiActiveMeaning = 0;
  bool _loadingGoogle = false;
  bool _loadingAi = false;
  bool _aiShown = false;
  bool _saved = false;

  String? _highlightedToken;

  Map<String, String> _allTranslations = {};
  bool _loadingAllTranslations = false;
  bool _allTranslationsShown = false;

  @override
  void initState() {
    super.initState();
    _selectedPhrase = widget.initialWord;
    _fetchGoogle();
  }

  // ── Fetch ──────────────────────────────────────────────────────────────────

  Future<void> _fetchGoogle() async {
    if (_selectedPhrase.isEmpty) return;
    setState(() {
      _loadingGoogle = true;
      _googleTranslation = null;
      _aiMeanings = [];
      _aiShown = false;
      _saved = false;
    });

    final result = await GoogleTranslateService.translate(_selectedPhrase);
    if (!mounted) return;
    setState(() {
      _googleTranslation = result;
      _loadingGoogle = false;
    });

    await TranslationHistoryService.save(
      SubtitleHistory(
        word: _selectedPhrase,
        subtitle: widget.subtitle,
        googleTranslation: result,
        timestamp: DateTime.now(),
      ),
    );
  }

  Future<void> _fetchAi() async {
    setState(() => _loadingAi = true);
    try {
      final buffer = StringBuffer();
      buffer.writeln('أجب بالعربية فقط. كن موجزاً جداً.');
      buffer.writeln('');
      buffer.writeln('السياق (من ترجمة فيديو):');
      if (widget.prevSubtitle != null && widget.prevSubtitle!.isNotEmpty) {
        buffer.writeln('قبلها: "${widget.prevSubtitle}"');
      }
      buffer.writeln('الجملة: "${widget.subtitle}"');
      if (widget.nextSubtitle != null && widget.nextSubtitle!.isNotEmpty) {
        buffer.writeln('بعدها: "${widget.nextSubtitle}"');
      }
      buffer.writeln('');
      buffer.writeln(
        'للكلمة أو العبارة "$_selectedPhrase":\n'
        '1. اذكر ما يصل إلى 3 معاني مختلفة، كل معنى في سطر يبدأ بـ MEANING:\n'
        '2. سطر واحد يبدأ بـ ACTIVE: يحتوي فقط على رقم المعنى المناسب للجملة (1 أو 2 أو 3).\n'
        'لا تضف أي شيء آخر.',
      );

      final result = await AiService.ask(buffer.toString());
      if (!mounted) return;

      final lines = result.split('\n');
      final meanings = <String>[];
      int active = 0;
      for (final line in lines) {
        final trimmed = line.trim();
        if (trimmed.startsWith('MEANING:')) {
          meanings.add(trimmed.replaceFirst('MEANING:', '').trim());
        } else if (trimmed.startsWith('ACTIVE:')) {
          final n = int.tryParse(trimmed.replaceFirst('ACTIVE:', '').trim());
          if (n != null) active = (n - 1).clamp(0, 2);
        }
      }

      setState(() {
        _aiMeanings = meanings;
        _aiActiveMeaning = active;
        _aiShown = true;
      });

      await TranslationHistoryService.updateAiTranslation(
        _selectedPhrase,
        widget.subtitle,
        meanings.join(' | '),
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _aiMeanings = ['فشل تحميل شرح الذكاء الاصطناعي.'];
          _aiShown = true;
        });
      }
    } finally {
      if (mounted) setState(() => _loadingAi = false);
    }
  }

  Future<void> _translateAll() async {
    setState(() {
      _loadingAllTranslations = true;
      _allTranslationsShown = false;
      _allTranslations = {};
    });

    // Join all available lines into one string so Google Translate
    // handles them as a single coherent passage, preserving meaning.
    final lines = [
      if (widget.prevSubtitle != null && widget.prevSubtitle!.isNotEmpty)
        widget.prevSubtitle!,
      widget.subtitle,
      if (widget.nextSubtitle != null && widget.nextSubtitle!.isNotEmpty)
        widget.nextSubtitle!,
    ];

    final joined = lines.join('\n');
    final result = await GoogleTranslateService.translate(joined);

    if (!mounted) return;

    setState(() {
      _allTranslations = result != null ? {'current': result} : {};
      _loadingAllTranslations = false;
      _allTranslationsShown = true;
    });
  }

  Future<void> _save() async {
    await widget.onSaveToDictionary(
      _selectedPhrase,
      _googleTranslation ?? '',
      _aiMeanings.isEmpty ? null : _aiMeanings.join(' | '),
    );
    if (mounted) setState(() => _saved = true);
  }

  // ── Selection helpers ──────────────────────────────────────────────────────

  void _onTokenTapped(String token) {
    final clean = token.replaceAll(RegExp(r"[^a-zA-Z'\-]"), '').trim();
    if (clean.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      _selectedPhrase = clean;
      _highlightedToken = clean;
    });
    _fetchGoogle();
  }

  void _onPhraseSelected(String phrase) {
    final clean = phrase.trim();
    if (clean.isEmpty || clean == _selectedPhrase) return;
    HapticFeedback.selectionClick();
    setState(() {
      _selectedPhrase = clean;
      _highlightedToken = null;
    });
    _fetchGoogle();
  }

  Future<void> _openPhrasePicker() async {
    final phrase = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _PhrasePickerSheet(
        prevSubtitle: widget.prevSubtitle,
        currentSubtitle: widget.subtitle,
        nextSubtitle: widget.nextSubtitle,
      ),
    );
    if (phrase != null && phrase.trim().isNotEmpty) {
      _onPhraseSelected(phrase.trim());
    }
  }

  void _clearSelection() {
    setState(() {
      _selectedPhrase = widget.initialWord;
      _highlightedToken = widget.initialWord;
      _googleTranslation = null;
      _aiMeanings = [];
      _aiShown = false;
      _saved = false;
    });
    _fetchGoogle();
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final bottomPadding = MediaQuery.of(context).padding.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        decoration: BoxDecoration(
          color: AppTokens.bgCard,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: AppTokens.border),
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomPadding),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Drag handle ─────────────────────────────────────
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTokens.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // ── Selected phrase + actions ────────────────────────
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      _selectedPhrase,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: AppTokens.textPrimary,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (_saved)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppTokens.teal.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.check_rounded,
                            size: 14,
                            color: AppTokens.teal,
                          ),
                          SizedBox(width: 4),
                          Text(
                            'Saved',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTokens.teal,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    IconButton(
                      icon: const Icon(
                        Icons.menu_book_rounded,
                        size: 22,
                        color: AppTokens.gold,
                      ),
                      tooltip: 'Save to Dictionary',
                      onPressed: _loadingGoogle ? null : _save,
                    ),
                  IconButton(
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: AppTokens.textSecondary,
                    ),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),

              const SizedBox(height: 4),

              // ── Hint + action buttons row ────────────────────────
              Row(
                children: [
                  Text(
                    'Tap a word ',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppTokens.textMuted.withOpacity(0.6),
                    ),
                  ),
                  const Spacer(),

                  // ── Translate All button ─────────────────────────
                  GestureDetector(
                    onTap: _loadingAllTranslations ? null : _translateAll,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: AppTokens.blue.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: AppTokens.blue.withOpacity(0.3),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_loadingAllTranslations)
                            SizedBox(
                              width: 11,
                              height: 11,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.5,
                                color: AppTokens.blue,
                              ),
                            )
                          else
                            Icon(
                              Icons.translate_rounded,
                              size: 13,
                              color: AppTokens.blue,
                            ),
                          const SizedBox(width: 5),
                          Text(
                            'Translate All',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppTokens.blue,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(width: 8),

                  // ── Select Phrase button ─────────────────────────
                  GestureDetector(
                    onTap: _openPhrasePicker,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: AppTokens.accent.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: AppTokens.accent.withOpacity(0.3),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.text_fields_rounded,
                            size: 13,
                            color: AppTokens.accent,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'Select Phrase',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppTokens.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 10),

              // ── Selectable context box ───────────────────────────
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTokens.bgDeep,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTokens.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.prevSubtitle != null &&
                        widget.prevSubtitle!.isNotEmpty) ...[
                      _SelectableSentence(
                        text: widget.prevSubtitle!,
                        dimmed: true,
                        highlightedToken: _highlightedToken,
                        onTokenTap: _onTokenTapped,
                        onPhraseSelected: _onPhraseSelected,
                      ),
                      const SizedBox(height: 6),
                    ],

                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: AppTokens.teal.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: AppTokens.teal.withOpacity(0.3),
                        ),
                      ),
                      child: _SelectableSentence(
                        text: widget.subtitle,
                        dimmed: false,
                        highlightedToken: _highlightedToken,
                        onTokenTap: _onTokenTapped,
                        onPhraseSelected: _onPhraseSelected,
                      ),
                    ),

                    if (widget.nextSubtitle != null &&
                        widget.nextSubtitle!.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      _SelectableSentence(
                        text: widget.nextSubtitle!,
                        dimmed: true,
                        highlightedToken: _highlightedToken,
                        onTokenTap: _onTokenTapped,
                        onPhraseSelected: _onPhraseSelected,
                      ),
                    ],
                  ],
                ),
              ),

              // ── All-translations result block ────────────────────
              if (_allTranslationsShown && _allTranslations.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTokens.blue.withOpacity(0.06),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTokens.blue.withOpacity(0.2)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '🌐  Full Context Translation',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppTokens.blue,
                          letterSpacing: 0.3,
                        ),
                      ),
                      const SizedBox(height: 8),
                      // Single coherent translation of all lines joined
                      Directionality(
                        textDirection: TextDirection.rtl,
                        child: Text(
                          _allTranslations['current']!,
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppTokens.textPrimary,
                            fontWeight: FontWeight.w500,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 16),

              // ── Google Translate ─────────────────────────────────
              _TranslationBlock(
                label: '🌐  Google Translate',
                translation: _googleTranslation,
                loading: _loadingGoogle,
                color: AppTokens.blue,
              ),

              const SizedBox(height: 12),

              // ── AI Explanation ───────────────────────────────────
              if (_aiShown && _aiMeanings.isNotEmpty)
                _AiMeaningsBlock(
                  meanings: _aiMeanings,
                  activeMeaning: _aiActiveMeaning,
                )
              else
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _loadingAi || _loadingGoogle ? null : _fetchAi,
                    icon: _loadingAi
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTokens.teal,
                            ),
                          )
                        : const Icon(Icons.auto_awesome_rounded, size: 17),
                    label: Text(
                      _loadingAi
                          ? 'Getting AI explanation…'
                          : 'Not satisfied? Ask AI 🇸🇦',
                      style: const TextStyle(fontSize: 14),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      foregroundColor: AppTokens.teal,
                      side: BorderSide(color: AppTokens.teal.withOpacity(0.45)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Selectable sentence — tap a token or drag to select a phrase
// ─────────────────────────────────────────────────────────────────────────────

class _SelectableSentence extends StatelessWidget {
  const _SelectableSentence({
    required this.text,
    required this.dimmed,
    required this.highlightedToken,
    required this.onTokenTap,
    required this.onPhraseSelected,
  });

  final String text;
  final bool dimmed;
  final String? highlightedToken;
  final void Function(String token) onTokenTap;
  final void Function(String phrase) onPhraseSelected;

  @override
  Widget build(BuildContext context) {
    return SelectableText.rich(
      TextSpan(children: _buildSpans(context)),
      onSelectionChanged: (selection, cause) {
        if (selection.isCollapsed) return;
        final start = selection.start.clamp(0, text.length);
        final end = selection.end.clamp(0, text.length);
        if (start >= end) return;
        final phrase = text.substring(start, end).trim();
        if (phrase.split(' ').length > 1) {
          onPhraseSelected(phrase);
        }
      },
      style: TextStyle(
        fontSize: dimmed ? 13 : 14,
        color: dimmed
            ? AppTokens.textMuted.withOpacity(0.6)
            : AppTokens.textPrimary,
        height: 1.55,
        fontStyle: FontStyle.italic,
        fontWeight: dimmed ? FontWeight.normal : FontWeight.w500,
      ),
    );
  }

  List<InlineSpan> _buildSpans(BuildContext context) {
    final spans = <InlineSpan>[];
    final tokens = text.split(RegExp(r'(?<=\s)|(?=\s)'));

    for (final token in tokens) {
      if (token.trim().isEmpty) {
        spans.add(const TextSpan(text: ' '));
        continue;
      }

      final clean = token.replaceAll(RegExp(r"[^a-zA-Z'\-]"), '');
      final isHighlighted =
          highlightedToken != null &&
          clean.toLowerCase() == highlightedToken!.toLowerCase();

      spans.add(
        TextSpan(
          text: token,
          style: TextStyle(
            fontSize: dimmed ? 13 : 14,
            color: isHighlighted
                ? AppTokens.teal
                : dimmed
                ? AppTokens.textMuted.withOpacity(0.6)
                : AppTokens.textPrimary,
            height: 1.55,
            fontStyle: FontStyle.italic,
            fontWeight: isHighlighted
                ? FontWeight.w700
                : dimmed
                ? FontWeight.normal
                : FontWeight.w500,
            backgroundColor: isHighlighted
                ? AppTokens.teal.withOpacity(0.15)
                : null,
          ),
          recognizer: TapGestureRecognizer()..onTap = () => onTokenTap(token),
        ),
      );
    }
    return spans;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Google translation block
// ─────────────────────────────────────────────────────────────────────────────

class _TranslationBlock extends StatelessWidget {
  const _TranslationBlock({
    required this.label,
    required this.translation,
    required this.loading,
    required this.color,
  });

  final String label;
  final String? translation;
  final bool loading;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withOpacity(0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 8),
          loading
              ? Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: color,
                    ),
                  ),
                )
              : Directionality(
                  textDirection: TextDirection.rtl,
                  child: Text(
                    translation ?? '—',
                    style: const TextStyle(
                      fontSize: 16,
                      color: AppTokens.textPrimary,
                      height: 1.6,
                    ),
                    textAlign: TextAlign.right,
                    textDirection: TextDirection.rtl,
                  ),
                ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// AI meanings block — chips with active highlight
// ─────────────────────────────────────────────────────────────────────────────

class _AiMeaningsBlock extends StatelessWidget {
  const _AiMeaningsBlock({required this.meanings, required this.activeMeaning});

  final List<String> meanings;
  final int activeMeaning;

  @override
  Widget build(BuildContext context) {
    final arabicNumerals = ['١', '٢', '٣'];

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTokens.teal.withOpacity(0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTokens.teal.withOpacity(0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '✦  AI Explanation',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppTokens.teal,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 10),
          ...List.generate(meanings.length, (i) {
            final isActive = i == activeMeaning;
            return Padding(
              padding: EdgeInsets.only(bottom: i < meanings.length - 1 ? 8 : 0),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: isActive
                      ? AppTokens.teal.withOpacity(0.12)
                      : AppTokens.bgDeep,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isActive ? AppTokens.teal : AppTokens.border,
                    width: isActive ? 1.5 : 0.5,
                  ),
                ),
                child: Row(
                  children: [
                    // Number bubble
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isActive
                            ? AppTokens.teal
                            : AppTokens.border.withOpacity(0.3),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        arabicNumerals[i],
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: isActive
                              ? Colors.white
                              : AppTokens.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    // Meaning text
                    Expanded(
                      child: Directionality(
                        textDirection: TextDirection.rtl,
                        child: Text(
                          meanings[i],
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.5,
                            color: isActive
                                ? AppTokens.teal
                                : AppTokens.textSecondary,
                            fontWeight: isActive
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Translation History Screen
// ─────────────────────────────────────────────────────────────────────────────

class _TranslationHistoryScreen extends StatefulWidget {
  const _TranslationHistoryScreen();

  @override
  State<_TranslationHistoryScreen> createState() =>
      _TranslationHistoryScreenState();
}

class _TranslationHistoryScreenState extends State<_TranslationHistoryScreen> {
  List<SubtitleHistory> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await TranslationHistoryService.load();
    if (mounted)
      setState(() {
        _items = items;
        _loading = false;
      });
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTokens.bgCard,
        title: const Text(
          'Clear history?',
          style: TextStyle(color: AppTokens.textPrimary),
        ),
        content: const Text(
          'This cannot be undone.',
          style: TextStyle(color: AppTokens.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Clear', style: TextStyle(color: AppTokens.danger)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await TranslationHistoryService.clear();
      if (mounted) setState(() => _items = []);
    }
  }

  String _fmt(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    return '${dt.day}/${dt.month}/${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgCard,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          color: AppTokens.textPrimary,
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'Translation History',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: AppTokens.textPrimary,
          ),
        ),
        actions: [
          if (_items.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_rounded, size: 20),
              color: AppTokens.danger,
              onPressed: _clear,
            ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: AppTokens.border),
        ),
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(
                color: AppTokens.teal,
                strokeWidth: 2,
              ),
            )
          : _items.isEmpty
          ? const Center(
              child: Text(
                'No translation history yet.',
                style: TextStyle(color: AppTokens.textMuted),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              itemCount: _items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final item = _items[i];
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTokens.bgCard,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTokens.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            item.word,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppTokens.textPrimary,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            _fmt(item.timestamp),
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTokens.textMuted,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        item.subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTokens.textSecondary,
                          fontStyle: FontStyle.italic,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const Text('🌐 ', style: TextStyle(fontSize: 12)),
                          Expanded(
                            child: Text(
                              item.googleTranslation,
                              style: const TextStyle(
                                fontSize: 14,
                                color: AppTokens.textPrimary,
                              ),
                              textDirection: TextDirection.rtl,
                            ),
                          ),
                        ],
                      ),
                      if (item.aiTranslation != null) ...[
                        const Divider(height: 12, color: AppTokens.border),
                        Row(
                          children: [
                            const Text(
                              '✦ ',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppTokens.teal,
                              ),
                            ),
                            Expanded(
                              child: Text(
                                item.aiTranslation!,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: AppTokens.textSecondary,
                                  height: 1.4,
                                ),
                                textDirection: TextDirection.rtl,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
    );
  }
}
// ─────────────────────────────────────────────────────────────────────────────
// Phrase Picker Sheet
// ─────────────────────────────────────────────────────────────────────────────

class _TokenEntry {
  final String display; // raw token with punctuation
  final String clean; // stripped word
  final int globalIndex;
  final String sectionKey; // 'prev' | 'current' | 'next'

  const _TokenEntry({
    required this.display,
    required this.clean,
    required this.globalIndex,
    required this.sectionKey,
  });
}

class _PhrasePickerSheet extends StatefulWidget {
  const _PhrasePickerSheet({
    required this.currentSubtitle,
    this.prevSubtitle,
    this.nextSubtitle,
  });

  final String currentSubtitle;
  final String? prevSubtitle;
  final String? nextSubtitle;

  @override
  State<_PhrasePickerSheet> createState() => _PhrasePickerSheetState();
}

class _PhrasePickerSheetState extends State<_PhrasePickerSheet> {
  late final List<_TokenEntry> _allTokens;
  int? _startIndex;
  int? _endIndex;

  @override
  void initState() {
    super.initState();
    _allTokens = _buildTokens();
  }

  List<_TokenEntry> _buildTokens() {
    final tokens = <_TokenEntry>[];
    int globalIndex = 0;

    void addSentence(String text, String key) {
      final words = text.trim().split(RegExp(r'\s+'));
      for (final word in words) {
        if (word.isEmpty) continue;
        final clean = word.replaceAll(RegExp(r'[.,!?;:"""()\[\]…]'), '').trim();
        tokens.add(
          _TokenEntry(
            display: word,
            clean: clean.isEmpty ? word : clean,
            globalIndex: globalIndex++,
            sectionKey: key,
          ),
        );
      }
    }

    if (widget.prevSubtitle != null && widget.prevSubtitle!.isNotEmpty) {
      addSentence(widget.prevSubtitle!, 'prev');
    }
    addSentence(widget.currentSubtitle, 'current');
    if (widget.nextSubtitle != null && widget.nextSubtitle!.isNotEmpty) {
      addSentence(widget.nextSubtitle!, 'next');
    }

    return tokens;
  }

  void _onTokenTap(int globalIndex) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_startIndex == null) {
        _startIndex = globalIndex;
        _endIndex = null;
      } else if (_endIndex == null) {
        if (globalIndex == _startIndex) {
          _startIndex = null;
        } else {
          final lo = globalIndex < _startIndex! ? globalIndex : _startIndex!;
          final hi = globalIndex < _startIndex! ? _startIndex! : globalIndex;
          _startIndex = lo;
          _endIndex = hi;
        }
      } else {
        _startIndex = globalIndex;
        _endIndex = null;
      }
    });
  }

  bool _isInRange(int globalIndex) {
    if (_startIndex == null) return false;
    if (_endIndex == null) return globalIndex == _startIndex;
    return globalIndex >= _startIndex! && globalIndex <= _endIndex!;
  }

  bool _isStart(int globalIndex) => globalIndex == _startIndex;
  bool _isEnd(int globalIndex) => globalIndex == _endIndex;

  String get _selectedPhrase {
    if (_startIndex == null) return '';
    final end = _endIndex ?? _startIndex!;
    return _allTokens
        .where((t) => t.globalIndex >= _startIndex! && t.globalIndex <= end)
        .map((t) => t.display)
        .join(' ');
  }

  bool get _canConfirm =>
      _startIndex != null &&
      (_endIndex != null ? _endIndex! > _startIndex! : false);

  Widget _buildSection(String label, String sectionKey, Color labelColor) {
    final tokens = _allTokens.where((t) => t.sectionKey == sectionKey).toList();
    if (tokens.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 3,
              height: 12,
              decoration: BoxDecoration(
                color: labelColor,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: labelColor,
                letterSpacing: 1.2,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        RichText(
          text: TextSpan(
            children: tokens.map((token) {
              final inRange = _isInRange(token.globalIndex);
              final isEdge =
                  _isStart(token.globalIndex) || _isEnd(token.globalIndex);

              return WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: GestureDetector(
                  onTap: () => _onTokenTap(token.globalIndex),
                  child: Container(
                    decoration: inRange
                        ? BoxDecoration(
                            color: isEdge
                                ? AppTokens.teal
                                : AppTokens.teal.withOpacity(0.18),
                            borderRadius: BorderRadius.circular(4),
                          )
                        : null,
                    child: Text(
                      '${token.display} ',
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.8,
                        fontWeight: inRange
                            ? FontWeight.w700
                            : FontWeight.normal,
                        color: inRange
                            ? (isEdge ? Colors.white : AppTokens.teal)
                            : (sectionKey == 'current'
                                  ? AppTokens.textPrimary
                                  : AppTokens.textSecondary),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final bottomPadding = mediaQuery.padding.bottom;
    // Cap the sheet at 90% of screen height so it never overflows in
    // landscape or on small devices.
    final maxHeight = mediaQuery.size.height * 0.9;
    final hasSelection = _startIndex != null;
    final phrase = _selectedPhrase;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Container(
        decoration: BoxDecoration(
          color: AppTokens.bgCard,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: AppTokens.border),
        ),
        // Let the Column be as tall as needed; scroll handles overflow.
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Drag handle ──────────────────────────────────────
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTokens.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // ── Header (never scrolls away) ──────────────────────
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: AppTokens.accent.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      Icons.text_fields_rounded,
                      size: 16,
                      color: AppTokens.accent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Select a Phrase',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppTokens.textPrimary,
                          ),
                        ),
                        Text(
                          'Tap first word, then last word',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTokens.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    color: AppTokens.textSecondary,
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // ── Scrollable word chips ────────────────────────────
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.prevSubtitle != null &&
                        widget.prevSubtitle!.isNotEmpty) ...[
                      _buildSection('PREVIOUS', 'prev', AppTokens.textMuted),
                      const SizedBox(height: 16),
                    ],
                    _buildSection('CURRENT', 'current', AppTokens.teal),
                    if (widget.nextSubtitle != null &&
                        widget.nextSubtitle!.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _buildSection('NEXT', 'next', AppTokens.textMuted),
                    ],
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),

            // ── Bottom: preview + confirm (never scrolls away) ───
            Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + bottomPadding),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Selected phrase preview
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: hasSelection
                          ? AppTokens.teal.withOpacity(0.07)
                          : AppTokens.bgDeep,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: hasSelection
                            ? AppTokens.teal.withOpacity(0.35)
                            : AppTokens.border,
                      ),
                    ),
                    child: Text(
                      phrase.isEmpty ? 'No phrase selected yet…' : '"$phrase"',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: phrase.isEmpty
                            ? AppTokens.textMuted
                            : AppTokens.textPrimary,
                        fontStyle: phrase.isEmpty
                            ? FontStyle.italic
                            : FontStyle.normal,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Confirm button
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _canConfirm
                          ? () => Navigator.pop(context, phrase)
                          : null,
                      icon: const Icon(Icons.translate_rounded, size: 18),
                      label: const Text(
                        'Translate this phrase',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTokens.teal,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: AppTokens.bgElevated,
                        disabledForegroundColor: AppTokens.textMuted,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
