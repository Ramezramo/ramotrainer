import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/dictionary_service.dart';
import 'package:ramotrainer/main.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;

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
  final DateTime watchedAt;

  VideoHistoryEntry({
    required this.videoPath,
    required this.videoName,
    required this.position,
    required this.duration,
    this.srtPath,
    this.srtName,
    required this.watchedAt,
  });

  Map<String, dynamic> toJson() => {
        'videoPath': videoPath,
        'videoName': videoName,
        'positionMs': position.inMilliseconds,
        'durationMs': duration.inMilliseconds,
        'srtPath': srtPath,
        'srtName': srtName,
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
        watchedAt: DateTime.parse(j['watchedAt']),
      );

  double get progress => duration.inMilliseconds > 0
      ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
      : 0.0;
}

class VideoHistoryService {
  static const _kKey = 'video_watch_history';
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
    if (items.length > _maxEntries) items.removeLast();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _kKey, jsonEncode(items.map((e) => e.toJson()).toList()));
  }

  static Future<void> remove(String videoPath) async {
    final items = await load();
    items.removeWhere((e) => e.videoPath == videoPath);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _kKey, jsonEncode(items.map((e) => e.toJson()).toList()));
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
      if (start == null || end == null) continue;
      final text = lines.sublist(2).join('\n').trim();
      if (text.isEmpty) continue;
      entries.add(SrtEntry(index: idx, start: start, end: end, text: text));
    }
    return entries;
  }

  static Duration? _parseDuration(String s) {
    final clean = s.replaceAll(',', '.').trim();
    final parts = clean.split(':');
    if (parts.length != 3) return null;
    final hours = int.tryParse(parts[0]) ?? 0;
    final minutes = int.tryParse(parts[1]) ?? 0;
    final secParts = parts[2].split('.');
    final seconds = int.tryParse(secParts[0]) ?? 0;
    final ms = secParts.length > 1
        ? int.tryParse(secParts[1].padRight(3, '0').substring(0, 3)) ?? 0
        : 0;
    return Duration(
        hours: hours, minutes: minutes, seconds: seconds, milliseconds: ms);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Translation history service
// ─────────────────────────────────────────────────────────────────────────────

class TranslationHistoryService {
  static const _kKey = 'subtitle_translation_history';

  static Future<List<SubtitleHistory>> load() async {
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
        items.first.subtitle == entry.subtitle) return;
    items.insert(0, entry);
    if (items.length > 200) items.removeLast();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _kKey, jsonEncode(items.map((e) => e.toJson()).toList()));
  }

  static Future<void> updateAiTranslation(
      String word, String subtitle, String aiTranslation) async {
    final items = await load();
    for (int i = 0; i < items.length; i++) {
      if (items[i].word == word && items[i].subtitle == subtitle) {
        items[i].aiTranslation = aiTranslation;
        break;
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _kKey, jsonEncode(items.map((e) => e.toJson()).toList()));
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
  static Future<String> translate(String text,
      {String from = 'auto', String to = 'ar'}) async {
    try {
      final url = Uri.parse(
          'https://translate.googleapis.com/translate_a/single'
          '?client=gtx&sl=$from&tl=$to&dt=t&q=${Uri.encodeComponent(text)}');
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
  String? _videoUrl;
  List<SrtEntry> _subtitles = [];
  bool _loadingVideo = false;
  bool _loadingSrt = false;
  String? _srtName;
  String? _srtPath;
  final _urlController = TextEditingController();

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _pickVideo() async {
    setState(() => _loadingVideo = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.video,
        allowMultiple: false,
      );
      if (result != null && result.files.single.path != null) {
        setState(() {
          _videoPath = result.files.single.path!;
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
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['srt'],
        allowMultiple: false,
      );
      if (result != null && result.files.single.path != null) {
        final path = result.files.single.path!;
        final content = await File(path).readAsString();
        final parsed = SrtParser.parse(content);
        setState(() {
          _subtitles = parsed;
          _srtName = result.files.single.name;
          _srtPath = path;
        });
      }
    } finally {
      if (mounted) setState(() => _loadingSrt = false);
    }
  }

  void _useUrl() {
    final url = _urlController.text.trim();
    if (url.isEmpty) return;
    setState(() {
      _videoUrl = url;
      _videoPath = null;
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
          subtitles: _subtitles,
          srtPath: _srtPath,
          srtName: _srtName,
          resumePosition: resumePosition,
        ),
      ),
    );
  }

  Future<void> _resumeFromHistory(VideoHistoryEntry entry) async {
    setState(() => _loadingVideo = true);

    _videoPath = entry.videoPath.startsWith('file://')
        ? entry.videoPath.replaceFirst('file://', '')
        : (entry.videoPath.startsWith('/') ? entry.videoPath : null);
    _videoUrl = _videoPath == null ? entry.videoPath : null;

    _subtitles = [];
    _srtName = null;
    _srtPath = null;
    if (entry.srtPath != null && File(entry.srtPath!).existsSync()) {
      try {
        final content = await File(entry.srtPath!).readAsString();
        final parsed = SrtParser.parse(content);
        _subtitles = parsed;
        _srtName = entry.srtName;
        _srtPath = entry.srtPath;
      } catch (_) {}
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
                color: AppTokens.teal.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.subtitles_rounded,
                  color: AppTokens.teal, size: 16),
            ),
            const SizedBox(width: 10),
            const Text(
              'Listening Trainer',
              style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppTokens.textPrimary),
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
                      _VideoHistoryScreen(onResume: _resumeFromHistory)),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.history_rounded, size: 20),
            color: AppTokens.textSecondary,
            tooltip: 'Translation History',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => const _TranslationHistoryScreen()),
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
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppTokens.teal.withOpacity(0.07),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTokens.teal.withOpacity(0.25)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline_rounded,
                      color: AppTokens.teal, size: 18),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Pick a video and its matching .srt subtitle file. '
                      'Tap any word while playing to translate it instantly.',
                      style: TextStyle(
                          fontSize: 13,
                          color: AppTokens.teal.withOpacity(0.9),
                          height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 28),
            _SectionHeader(
                icon: Icons.videocam_rounded,
                label: 'VIDEO SOURCE',
                color: AppTokens.accent),
            const SizedBox(height: 12),
            _PickTile(
              icon: Icons.video_library_rounded,
              label: _videoPath != null
                  ? _videoPath!.split('/').last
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
                        : AppTokens.border),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Row(
                children: [
                  const Icon(Icons.link_rounded,
                      size: 18, color: AppTokens.textSecondary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _urlController,
                      style: const TextStyle(
                          color: AppTokens.textPrimary, fontSize: 14),
                      decoration: const InputDecoration(
                        hintText: 'Or paste a video URL…',
                        hintStyle:
                            TextStyle(color: AppTokens.textMuted, fontSize: 14),
                        border: InputBorder.none,
                        isDense: true,
                      ),
                      onSubmitted: (_) => _useUrl(),
                    ),
                  ),
                  TextButton(
                    onPressed: _useUrl,
                    child: const Text('Use',
                        style: TextStyle(
                            color: AppTokens.accent,
                            fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
            if (_videoUrl != null) ...[
              const SizedBox(height: 6),
              Row(children: [
                const Icon(Icons.check_circle_rounded,
                    color: AppTokens.teal, size: 14),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(_videoUrl!,
                      style: const TextStyle(
                          fontSize: 12, color: AppTokens.textSecondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
                GestureDetector(
                  onTap: () => setState(() => _videoUrl = null),
                  child: const Icon(Icons.close_rounded,
                      size: 14, color: AppTokens.textMuted),
                ),
              ]),
            ],
            const SizedBox(height: 28),
            _SectionHeader(
                icon: Icons.subtitles_rounded,
                label: 'SUBTITLE FILE (.srt)',
                color: AppTokens.gold),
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
                label: const Text('Start Listening Practice',
                    style: TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTokens.teal,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: AppTokens.bgElevated,
                  disabledForegroundColor: AppTokens.textMuted,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
              ),
            ),
            if (!_canStart) ...[
              const SizedBox(height: 10),
              Center(
                child: Text(
                  _subtitles.isEmpty &&
                          _videoPath == null &&
                          _videoUrl == null
                      ? 'Select a video and .srt file to begin'
                      : _subtitles.isEmpty
                          ? 'Still need: .srt subtitle file'
                          : 'Still need: video source',
                  style: const TextStyle(
                      fontSize: 12, color: AppTokens.textMuted),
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
// Video History Screen
// ─────────────────────────────────────────────────────────────────────────────

class _VideoHistoryScreen extends StatefulWidget {
  const _VideoHistoryScreen({required this.onResume});
  final Future<void> Function(VideoHistoryEntry) onResume;

  @override
  State<_VideoHistoryScreen> createState() => _VideoHistoryScreenState();
}

class _VideoHistoryScreenState extends State<_VideoHistoryScreen> {
  List<VideoHistoryEntry> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await VideoHistoryService.load();
    if (mounted) setState(() { _items = items; _loading = false; });
  }

  Future<void> _delete(VideoHistoryEntry entry) async {
    await VideoHistoryService.remove(entry.videoPath);
    setState(() => _items.removeWhere((e) => e.videoPath == entry.videoPath));
  }

  Future<void> _clearAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTokens.bgCard,
        title: const Text('Clear all history?',
            style: TextStyle(color: AppTokens.textPrimary)),
        content: const Text('This cannot be undone.',
            style: TextStyle(color: AppTokens.textSecondary)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Clear all',
                  style: TextStyle(color: AppTokens.danger))),
        ],
      ),
    );
    if (confirmed == true) {
      await VideoHistoryService.clear();
      if (mounted) setState(() => _items = []);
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
              child: const Icon(Icons.video_library_rounded,
                  color: AppTokens.accent, size: 16),
            ),
            const SizedBox(width: 10),
            const Text('Recently Watched',
                style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: AppTokens.textPrimary)),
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
                  color: AppTokens.teal, strokeWidth: 2))
          : _items.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.video_library_outlined,
                          size: 52,
                          color: AppTokens.textMuted.withOpacity(0.4)),
                      const SizedBox(height: 14),
                      const Text('No videos watched yet.',
                          style: TextStyle(
                              color: AppTokens.textMuted, fontSize: 14)),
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
                        child: Icon(Icons.delete_rounded,
                            color: AppTokens.danger),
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
                                  const Icon(Icons.movie_outlined,
                                      size: 14, color: AppTokens.accent),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Text(item.videoName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: AppTokens.textPrimary)),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(_fmtDate(item.watchedAt),
                                      style: const TextStyle(
                                          fontSize: 11,
                                          color: AppTokens.textMuted)),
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
                                    valueColor:
                                        AlwaysStoppedAnimation<Color>(
                                            AppTokens.accent),
                                  ),
                                ),
                                const SizedBox(height: 6),
                              ],
                              Row(
                                children: [
                                  const Icon(Icons.access_time_rounded,
                                      size: 12, color: AppTokens.textMuted),
                                  const SizedBox(width: 4),
                                  Text(
                                    hasDuration
                                        ? '${_fmtPos(item.position)} / ${_fmtPos(item.duration)}'
                                        : _fmtPos(item.position),
                                    style: const TextStyle(
                                        fontSize: 12,
                                        color: AppTokens.textSecondary,
                                        fontFamily: 'monospace'),
                                  ),
                                  const Spacer(),
                                  if (item.srtPath != null &&
                                      File(item.srtPath!).existsSync())
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                          maxWidth: 120),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.subtitles_rounded,
                                              size: 12,
                                              color: AppTokens.teal),
                                          const SizedBox(width: 4),
                                          Flexible(
                                            child: Text(
                                              item.srtName ?? 'SRT',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  color: AppTokens.teal),
                                            ),
                                          ),
                                        ],
                                      ),
                                    )
                                  else if (item.srtPath != null)
                                    const Text('SRT missing',
                                        style: TextStyle(
                                            fontSize: 11,
                                            color: AppTokens.textMuted)),
                                  const SizedBox(width: 10),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: AppTokens.accent.withOpacity(0.1),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                          color: AppTokens.accent
                                              .withOpacity(0.3)),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.play_arrow_rounded,
                                            size: 11, color: AppTokens.accent),
                                        SizedBox(width: 3),
                                        Text('Resume',
                                            style: TextStyle(
                                                fontSize: 11,
                                                color: AppTokens.accent,
                                                fontWeight: FontWeight.w600)),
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
  const _SectionHeader(
      {required this.icon, required this.label, required this.color});
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 7),
        Text(label,
            style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: color,
                letterSpacing: 1.4)),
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
              width: selected ? 1.5 : 1),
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
                          strokeWidth: 2, color: color))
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
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: selected
                              ? AppTokens.textPrimary
                              : AppTokens.textSecondary)),
                  if (sublabel != null) ...[
                    const SizedBox(height: 2),
                    Text(sublabel!,
                        style: TextStyle(fontSize: 11, color: color)),
                  ],
                ],
              ),
            ),
            Icon(
                selected
                    ? Icons.edit_rounded
                    : Icons.arrow_forward_ios_rounded,
                size: 14,
                color: selected ? color : AppTokens.textMuted),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Video Player Screen
// ─────────────────────────────────────────────────────────────────────────────

class _VideoPlayerScreen extends StatefulWidget {
  const _VideoPlayerScreen({
    required this.videoPath,
    required this.videoUrl,
    required this.subtitles,
    required this.srtPath,
    required this.srtName,
    this.resumePosition,
  });
  final String? videoPath;
  final String? videoUrl;
  final List<SrtEntry> subtitles;
  final String? srtPath;
  final String? srtName;
  final Duration? resumePosition;

  @override
  State<_VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<_VideoPlayerScreen> {
  Player? _player;
  VideoController? _videoController;

  bool _initialized = false;
  bool _showSubtitles = true;
  int _pinnedSubIndex = -1;
  int _currentSubIndex = -1;
  bool _showControls = true;
  Timer? _hideTimer;
  Timer? _saveTimer;
  int _subtitleOffsetMs = 0;

  final ScrollController _subtitleScrollCtrl = ScrollController();
  static const _itemHeight = 72.0;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _isPlaying = false;

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<bool>? _playSub;
  StreamSubscription<String>? _errorSub;

  @override
  void initState() {
    super.initState();
    _initVideo();
    _loadOffset();
  }

  // ── Offset persistence ──

  Future<void> _loadOffset() async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'subtitle_offset_${widget.videoPath ?? widget.videoUrl}';
    final saved = prefs.getInt(key);
    if (saved != null && mounted) setState(() => _subtitleOffsetMs = saved);
  }

  Future<void> _saveOffset() async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'subtitle_offset_${widget.videoPath ?? widget.videoUrl}';
    await prefs.setInt(key, _subtitleOffsetMs);
  }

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
      if (_isPlaying) _pinnedSubIndex = -1;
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
    });

    final source = widget.videoPath != null
        ? 'file://${widget.videoPath}'
        : widget.videoUrl!;

    await player.open(Media(source), play: false);

    try {
      await player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      await player.dispose();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Could not open video file.'),
              backgroundColor: Colors.red),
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
      _resetHideTimer();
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
    final videoName = widget.videoPath != null
        ? widget.videoPath!.split('/').last
        : (widget.videoUrl ?? 'Unknown');
    await VideoHistoryService.save(VideoHistoryEntry(
      videoPath: videoPath,
      videoName: videoName,
      position: _position,
      duration: _duration,
      srtPath: widget.srtPath,
      srtName: widget.srtName,
      watchedAt: DateTime.now(),
    ));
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
    if (idx < 0 || !_subtitleScrollCtrl.hasClients) return;
    final target = (idx * _itemHeight) -
        (_subtitleScrollCtrl.position.viewportDimension / 2) +
        (_itemHeight / 2);
    _subtitleScrollCtrl.animateTo(
      target.clamp(0.0, _subtitleScrollCtrl.position.maxScrollExtent),
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeInOut,
    );
  }

  void _seekToSubtitle(int idx) {
    if (_player == null) return;
    _player!.seek(widget.subtitles[idx].start);
    setState(() {
      _currentSubIndex = idx;
      _pinnedSubIndex = -1;
    });
  }

  void _togglePlayPause() {
    _player?.playOrPause();
    _resetHideTimer();
  }

  void _showControlsTemporarily() {
    setState(() => _showControls = true);
    _resetHideTimer();
  }

  void _resetHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _isPlaying) {
        setState(() => _showControls = false);
      }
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

  @override
  void dispose() {
    _saveProgress();
    _saveOffset();
    _hideTimer?.cancel();
    _saveTimer?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _playSub?.cancel();
    _errorSub?.cancel();
    _player?.dispose();
    _subtitleScrollCtrl.dispose();
    super.dispose();
  }

  String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  // ── Sync bar ──
Widget _buildSyncBar() {
  return Container(
    margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
    height: 40,
    decoration: BoxDecoration(
      color: AppTokens.bgCard.withOpacity(0.94),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: AppTokens.border),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const SizedBox(width: 10),
        const Icon(Icons.sync_rounded, size: 15, color: AppTokens.textMuted),
        const SizedBox(width: 4),
        const Text(
          'Sync',
          style: TextStyle(
            fontSize: 11,
            color: AppTokens.textSecondary,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(width: 6),

        // Left buttons
        _SyncButton(label: '-.5', onTap: () => _adjustOffset(-500)),
        const SizedBox(width: 3),
        _SyncButton(label: '-.1', onTap: () => _adjustOffset(-100)),
        const SizedBox(width: 6),

        // Center offset display — takes remaining space
        Expanded(
          child: GestureDetector(
            onTap: () {
              setState(() => _subtitleOffsetMs = 0);
              _saveOffset();
            },
            onLongPress: _showOffsetPresetsSheet,
            child: Container(
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: _subtitleOffsetMs != 0
                    ? AppTokens.teal.withOpacity(0.2)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: _subtitleOffsetMs != 0
                      ? AppTokens.teal.withOpacity(0.55)
                      : AppTokens.border,
                ),
              ),
              child: Text(
                '${_subtitleOffsetMs >= 0 ? '+' : ''}${(_subtitleOffsetMs / 1000).toStringAsFixed(1)}s',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  fontFamily: 'monospace',
                  color: _subtitleOffsetMs != 0
                      ? AppTokens.teal
                      : AppTokens.textMuted,
                ),
              ),
            ),
          ),
        ),

        const SizedBox(width: 6),
        // Right buttons
        _SyncButton(label: '+.1', onTap: () => _adjustOffset(100)),
        const SizedBox(width: 3),
        _SyncButton(label: '+.5', onTap: () => _adjustOffset(500)),
        const SizedBox(width: 10),
      ],
    ),
  );
}
// Helper method to reduce code duplication
void _adjustOffset(int ms) {
  setState(() => _subtitleOffsetMs += ms);
  _saveOffset();
}
  // ── Named presets sheet ──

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
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
            decoration: BoxDecoration(
              color: AppTokens.bgCard,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppTokens.border),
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
                        borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Icon(Icons.sync_rounded,
                        size: 16, color: AppTokens.teal),
                    const SizedBox(width: 8),
                    const Text('Sync Presets',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppTokens.textPrimary)),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: () async {
                        final nameCtrl = TextEditingController();
                        final name = await showDialog<String>(
                          context: ctx,
                          builder: (dctx) => AlertDialog(
                            backgroundColor: AppTokens.bgCard,
                            title: const Text('Save preset',
                                style: TextStyle(
                                    color: AppTokens.textPrimary)),
                            content: TextField(
                              controller: nameCtrl,
                              autofocus: true,
                              style: const TextStyle(
                                  color: AppTokens.textPrimary),
                              decoration: InputDecoration(
                                hintText: 'Preset name…',
                                hintStyle: const TextStyle(
                                    color: AppTokens.textMuted),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: const BorderSide(
                                      color: AppTokens.border),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: const BorderSide(
                                      color: AppTokens.teal),
                                ),
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(dctx),
                                child: const Text('Cancel'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(
                                    dctx, nameCtrl.text.trim()),
                                child: const Text('Save',
                                    style:
                                        TextStyle(color: AppTokens.teal)),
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
                      icon: const Icon(Icons.save_rounded,
                          size: 14, color: AppTokens.teal),
                      label: Text(
                        'Save ${(_subtitleOffsetMs / 1000).toStringAsFixed(1)}s',
                        style: const TextStyle(
                            color: AppTokens.teal, fontSize: 13),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const Divider(color: AppTokens.border),
                const SizedBox(height: 4),
                if (presets.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: Text('No presets saved yet.',
                          style: TextStyle(
                              color: AppTokens.textMuted, fontSize: 13)),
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
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppTokens.teal.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                              color: AppTokens.teal.withOpacity(0.3)),
                        ),
                        child: Text(label,
                            style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                fontFamily: 'monospace',
                                color: AppTokens.teal)),
                      ),
                      title: Text(e.key,
                          style: const TextStyle(
                              fontSize: 14,
                              color: AppTokens.textPrimary)),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline_rounded,
                            size: 18, color: AppTokens.danger),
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            GestureDetector(
              onTap: _togglePlayPause,
              child: Stack(
                children: [
                  AspectRatio(
                    aspectRatio: _initialized &&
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
                                  color: AppTokens.accent),
                            ),
                          ),
                  ),
                  if (_showSubtitles)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: GestureDetector(
                        onHorizontalDragEnd: _onSwipeSubtitle,
                        child: _CurrentSubtitleBar(
                          entry: (_pinnedSubIndex >= 0
                                      ? _pinnedSubIndex
                                      : _currentSubIndex) >=
                                  0
                              ? widget.subtitles[_pinnedSubIndex >= 0
                                  ? _pinnedSubIndex
                                  : _currentSubIndex]
                              : null,
                          onWordTap: _showWordTranslation,
                          isPaused: _initialized && !_isPlaying,
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // ── Sync bar: shown only when paused ──
            if (_initialized && !_isPlaying) _buildSyncBar(),

            Expanded(
              child: _SubtitleList(
                subtitles: widget.subtitles,
                currentIndex:
                    _pinnedSubIndex >= 0 ? _pinnedSubIndex : _currentSubIndex,
                scrollController: _subtitleScrollCtrl,
                onTap: _onSubtitleTap,
                onWordTap: _showWordTranslation,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showWordTranslation(String word, String fullSubtitle) {
    if (_isPlaying) _player?.pause();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _WordTranslationSheet(
        word: word,
        subtitle: fullSubtitle,
        onSaveToDictionary: (w, googleTranslation, aiTranslation) async {
          final arabicExample =
              await GoogleTranslateService.translate(fullSubtitle);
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
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                  content: Text('Saved to dictionary 📚'),
                  duration: Duration(seconds: 2)),
            );
          }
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
// Controls overlay
// ─────────────────────────────────────────────────────────────────────────────

class _ControlsOverlay extends StatelessWidget {
  const _ControlsOverlay({
    required this.position,
    required this.duration,
    required this.isPlaying,
    required this.onPlayPause,
    required this.onBack,
    required this.onToggleSubs,
    required this.showSubtitles,
    required this.formatDuration,
    required this.onSeek,
  });

  final Duration position;
  final Duration duration;
  final bool isPlaying;
  final VoidCallback onPlayPause;
  final VoidCallback onBack;
  final VoidCallback onToggleSubs;
  final bool showSubtitles;
  final String Function(Duration) formatDuration;
  final ValueChanged<Duration> onSeek;

  @override
  Widget build(BuildContext context) {
    final progress = duration.inMilliseconds > 0
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xAA000000), Colors.transparent, Color(0xAA000000)],
          stops: [0, 0.4, 1],
        ),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_back_ios_new_rounded,
                      size: 18, color: Colors.white),
                  onPressed: onBack,
                ),
                const Spacer(),
                IconButton(
                  icon: Icon(
                    showSubtitles
                        ? Icons.subtitles_rounded
                        : Icons.subtitles_off_rounded,
                    size: 22,
                    color: showSubtitles ? AppTokens.teal : Colors.white54,
                  ),
                  onPressed: onToggleSubs,
                ),
              ],
            ),
          ),
          const Spacer(),
          GestureDetector(
            onTap: onPlayPause,
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.5),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white30),
              ),
              child: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                color: Colors.white,
                size: 32,
              ),
            ),
          ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Column(
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 6),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 14),
                    activeTrackColor: AppTokens.accent,
                    inactiveTrackColor: Colors.white24,
                    thumbColor: AppTokens.accent,
                  ),
                  child: Slider(
                    value: progress.toDouble(),
                    onChanged: (v) {
                      onSeek(Duration(
                          milliseconds:
                              (v * duration.inMilliseconds).round()));
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(formatDuration(position),
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 11)),
                      Text(formatDuration(duration),
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 11)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Current subtitle bar
// ─────────────────────────────────────────────────────────────────────────────

class _CurrentSubtitleBar extends StatelessWidget {
  const _CurrentSubtitleBar({
    required this.entry,
    required this.onWordTap,
    required this.isPaused,
  });
  final SrtEntry? entry;
  final void Function(String word, String subtitle) onWordTap;
  final bool isPaused;

  @override
  Widget build(BuildContext context) {
    if (entry == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text('← swipe →',
                  style: TextStyle(
                      fontSize: 9,
                      color: Colors.white.withOpacity(0.5),
                      shadows: const [
                        Shadow(color: Colors.black, blurRadius: 4)
                      ])),
              if (isPaused) ...[
                const Spacer(),
                Text('tap word to translate',
                    style: TextStyle(
                        fontSize: 9,
                        color: Colors.white.withOpacity(0.6),
                        shadows: const [
                          Shadow(color: Colors.black, blurRadius: 4)
                        ])),
              ],
            ],
          ),
          const SizedBox(height: 4),
          _TappableSubtitleText(
            text: entry!.text,
            subtitle: entry!.text,
            onWordTap: onWordTap,
            style: const TextStyle(
              fontSize: 15,
              color: Colors.white,
              fontWeight: FontWeight.w600,
              height: 1.4,
              shadows: [
                Shadow(
                    color: Colors.black,
                    blurRadius: 6,
                    offset: Offset(0, 1)),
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
// Subtitle list
// ─────────────────────────────────────────────────────────────────────────────

class _SubtitleList extends StatelessWidget {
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

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppTokens.bgDeep,
      child: ListView.builder(
        controller: scrollController,
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: subtitles.length,
        itemBuilder: (_, i) {
          final entry = subtitles[i];
          final isCurrent = i == currentIndex;
          return GestureDetector(
            onTap: () => onTap(i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              height: 72,
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: isCurrent
                    ? AppTokens.teal.withOpacity(0.1)
                    : Colors.transparent,
                border: Border(
                  left: BorderSide(
                      color: isCurrent ? AppTokens.teal : Colors.transparent,
                      width: 3),
                  bottom: BorderSide(
                      color: AppTokens.border.withOpacity(0.4)),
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
                        Text(_fmt(entry.start),
                            style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: isCurrent
                                    ? AppTokens.teal
                                    : AppTokens.textMuted)),
                        Container(
                            height: 1,
                            color: AppTokens.border,
                            margin:
                                const EdgeInsets.symmetric(vertical: 2)),
                        Text(_fmt(entry.end),
                            style: const TextStyle(
                                fontSize: 10,
                                color: AppTokens.textMuted)),
                      ],
                    ),
                  ),
                  Container(
                      width: 1,
                      height: 36,
                      color: AppTokens.border,
                      margin:
                          const EdgeInsets.symmetric(horizontal: 12)),
                  Expanded(
                    child: isCurrent
                        ? _TappableSubtitleText(
                            text: entry.text,
                            subtitle: entry.text,
                            onWordTap: onWordTap,
                            style: const TextStyle(
                                fontSize: 14,
                                color: AppTokens.textPrimary,
                                height: 1.4),
                          )
                        : Text(
                            entry.text,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 14,
                                color: AppTokens.textSecondary,
                                height: 1.4),
                          ),
                  ),
                ],
              ),
            ),
          );
        },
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
  });
  final String text;
  final String subtitle;
  final void Function(String word, String subtitle) onWordTap;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final tokens =
        text.split(RegExp(r'(?<=\S)(?=\s)|(?<=\s)(?=\S)'));
    final spans = <InlineSpan>[];

    for (final token in tokens) {
      if (token.trim().isEmpty) {
        spans.add(TextSpan(text: token, style: style));
        continue;
      }
      final clean =
          token.replaceAll(RegExp(r'[.,!?;:"""()\[\]…]'), '').trim();
      if (clean.isEmpty) {
        spans.add(TextSpan(text: token, style: style));
        continue;
      }
      spans.add(WidgetSpan(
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
      ));
    }

    return RichText(
      text: TextSpan(children: spans),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Word translation bottom sheet
// ─────────────────────────────────────────────────────────────────────────────

class _WordTranslationSheet extends StatefulWidget {
  const _WordTranslationSheet({
    required this.word,
    required this.subtitle,
    required this.onSaveToDictionary,
  });
  final String word;
  final String subtitle;
  final Future<void> Function(
          String word, String googleTranslation, String? aiTranslation)
      onSaveToDictionary;

  @override
  State<_WordTranslationSheet> createState() => _WordTranslationSheetState();
}

class _WordTranslationSheetState extends State<_WordTranslationSheet> {
  String? _googleTranslation;
  String? _aiTranslation;
  bool _loadingGoogle = true;
  bool _loadingAi = false;
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    _fetchGoogle();
  }

  Future<void> _fetchGoogle() async {
    final result = await GoogleTranslateService.translate(widget.word);
    if (!mounted) return;
    setState(() { _googleTranslation = result; _loadingGoogle = false; });
    await TranslationHistoryService.save(SubtitleHistory(
      word: widget.word,
      subtitle: widget.subtitle,
      googleTranslation: result,
      timestamp: DateTime.now(),
    ));
  }

  Future<void> _fetchAi() async {
    setState(() => _loadingAi = true);
    try {
      final result = await AiService.explainInArabic(
          '${widget.word}\n\nIn the context: "${widget.subtitle}"');
      if (!mounted) return;
      setState(() => _aiTranslation = result);
      await TranslationHistoryService.updateAiTranslation(
          widget.word, widget.subtitle, result);
    } catch (_) {
      if (mounted) setState(() => _aiTranslation = 'AI translation failed.');
    } finally {
      if (mounted) setState(() => _loadingAi = false);
    }
  }

  Future<void> _save() async {
    await widget.onSaveToDictionary(
        widget.word, _googleTranslation ?? '', _aiTranslation);
    setState(() => _saved = true);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottom),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTokens.border),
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
                  borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(widget.word,
                    style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: AppTokens.textPrimary)),
              ),
              if (_saved)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTokens.teal.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_rounded,
                          size: 13, color: AppTokens.teal),
                      SizedBox(width: 4),
                      Text('Saved',
                          style: TextStyle(
                              fontSize: 12,
                              color: AppTokens.teal,
                              fontWeight: FontWeight.w600)),
                    ],
                  ),
                )
              else
                IconButton(
                  icon: const Icon(Icons.menu_book_rounded,
                      size: 20, color: AppTokens.gold),
                  tooltip: 'Save to Dictionary',
                  onPressed: _loadingGoogle ? null : _save,
                ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                color: AppTokens.textSecondary,
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTokens.bgDeep,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTokens.border),
            ),
            child: Text(widget.subtitle,
                style: const TextStyle(
                    fontSize: 13,
                    color: AppTokens.textSecondary,
                    height: 1.5,
                    fontStyle: FontStyle.italic)),
          ),
          _TranslationBlock(
            label: '🌐 Google Translate',
            translation: _googleTranslation,
            loading: _loadingGoogle,
            color: AppTokens.blue,
          ),
          const SizedBox(height: 12),
          if (_aiTranslation != null)
            _TranslationBlock(
              label: '✦ AI Explanation',
              translation: _aiTranslation,
              loading: _loadingAi,
              color: AppTokens.teal,
            )
          else
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _loadingAi ? null : _fetchAi,
                icon: _loadingAi
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppTokens.teal))
                    : const Icon(Icons.auto_awesome_rounded, size: 16),
                label: Text(_loadingAi
                    ? 'Getting AI explanation…'
                    : 'Not satisfied? Ask AI 🇸🇦'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  foregroundColor: AppTokens.teal,
                  side: BorderSide(color: AppTokens.teal.withOpacity(0.4)),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: color,
                  letterSpacing: 0.5)),
          const SizedBox(height: 8),
          loading
              ? Center(
                  child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: color)))
              : Directionality(
                  textDirection: TextDirection.rtl,
                  child: Text(translation ?? '—',
                      style: const TextStyle(
                          fontSize: 16,
                          color: AppTokens.textPrimary,
                          height: 1.6),
                      textAlign: TextAlign.right),
                ),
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

class _TranslationHistoryScreenState
    extends State<_TranslationHistoryScreen> {
  List<SubtitleHistory> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await TranslationHistoryService.load();
    if (mounted) setState(() { _items = items; _loading = false; });
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTokens.bgCard,
        title: const Text('Clear history?',
            style: TextStyle(color: AppTokens.textPrimary)),
        content: const Text('This cannot be undone.',
            style: TextStyle(color: AppTokens.textSecondary)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Clear',
                  style: TextStyle(color: AppTokens.danger))),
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
        title: const Text('Translation History',
            style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppTokens.textPrimary)),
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
                  color: AppTokens.teal, strokeWidth: 2))
          : _items.isEmpty
              ? const Center(
                  child: Text('No translation history yet.',
                      style: TextStyle(color: AppTokens.textMuted)))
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
                              Text(item.word,
                                  style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: AppTokens.textPrimary)),
                              const Spacer(),
                              Text(_fmt(item.timestamp),
                                  style: const TextStyle(
                                      fontSize: 11,
                                      color: AppTokens.textMuted)),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(item.subtitle,
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTokens.textSecondary,
                                  fontStyle: FontStyle.italic),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              const Text('🌐 ',
                                  style: TextStyle(fontSize: 12)),
                              Expanded(
                                child: Text(item.googleTranslation,
                                    style: const TextStyle(
                                        fontSize: 14,
                                        color: AppTokens.textPrimary),
                                    textDirection: TextDirection.rtl),
                              ),
                            ],
                          ),
                          if (item.aiTranslation != null) ...[
                            const Divider(
                                height: 12, color: AppTokens.border),
                            Row(
                              children: [
                                const Text('✦ ',
                                    style: TextStyle(
                                        fontSize: 12,
                                        color: AppTokens.teal)),
                                Expanded(
                                  child: Text(item.aiTranslation!,
                                      style: const TextStyle(
                                          fontSize: 13,
                                          color: AppTokens.textSecondary,
                                          height: 1.4),
                                      textDirection: TextDirection.rtl),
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