import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:ramotrainer/mainpagewidgetssection2.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'conversation_screen.dart';
import 'dictionary_service.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Entry point
// ─────────────────────────────────────────────────────────────────────────────

void main() => runApp(const PhraseTrainerApp());

// ─────────────────────────────────────────────────────────────────────────────
// Configuration
// ─────────────────────────────────────────────────────────────────────────────

class AppConfig {
  AppConfig._();
  static String baseUrl = 'http://192.168.1.10:8080';
  static const String modelName = 'gemini-pro';
}


// ─────────────────────────────────────────────────────────────────────────────
// Domain — TextEntry  (shared by both history and saved)
// ─────────────────────────────────────────────────────────────────────────────

class TextEntry {
  const TextEntry({
    required this.id,
    required this.text,
    required this.createdAt,
    this.label = '',
  });

  final String id;
  final String text;
  final DateTime createdAt;
  final String label; // optional user-defined label for saved texts

  TextEntry copyWith({String? text, String? label}) => TextEntry(
        id: id,
        text: text ?? this.text,
        createdAt: createdAt,
        label: label ?? this.label,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'createdAt': createdAt.toIso8601String(),
        'label': label,
      };

  factory TextEntry.fromJson(Map<String, dynamic> j) => TextEntry(
        id: j['id'] as String,
        text: j['text'] as String,
        createdAt: DateTime.parse(j['createdAt'] as String),
        label: (j['label'] as String?) ?? '',
      );

  factory TextEntry.create(String text, {String label = ''}) => TextEntry(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        text: text,
        createdAt: DateTime.now(),
        label: label,
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Service — Text History  (auto-saved every time user trains)
// ─────────────────────────────────────────────────────────────────────────────

/// Automatically records every phrase the user trains with.
/// Keeps the 50 most recent entries; duplicates (same text) are deduplicated
/// and moved to the top instead of being added again.
class TextHistoryService {
  TextHistoryService._();

  static const _kKey = 'text_history';
  static const _kMaxEntries = 50;

  static Future<List<TextEntry>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => TextEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Records [text]. If the same text already exists it is moved to the top.
  static Future<void> record(String text) async {
    if (text.trim().isEmpty) return;
    final entries = await load();
    // Remove duplicate
    entries.removeWhere((e) => e.text.trim() == text.trim());
    // Prepend
    entries.insert(0, TextEntry.create(text));
    // Trim to limit
    final trimmed = entries.take(_kMaxEntries).toList();
    await _persist(trimmed);
  }

  static Future<void> delete(String id) async {
    final entries = await load();
    entries.removeWhere((e) => e.id == id);
    await _persist(entries);
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kKey);
  }

  static Future<void> _persist(List<TextEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKey, jsonEncode(entries.map((e) => e.toJson()).toList()));
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Service — Saved Texts  (user-curated important texts)
// ─────────────────────────────────────────────────────────────────────────────

/// Stores texts the user explicitly saves as important.
/// Each entry can have an optional label.
class SavedTextsService {
  SavedTextsService._();

  static const _kKey = 'saved_texts';

  static Future<List<TextEntry>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => TextEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Returns true if [text] is already saved.
  static Future<bool> isSaved(String text) async {
    final entries = await load();
    return entries.any((e) => e.text.trim() == text.trim());
  }

  static Future<void> save(String text, {String label = ''}) async {
    if (text.trim().isEmpty) return;
    final entries = await load();
    if (entries.any((e) => e.text.trim() == text.trim())) return;
    entries.insert(0, TextEntry.create(text, label: label));
    await _persist(entries);
  }

  static Future<void> updateLabel(String id, String label) async {
    final entries = await load();
    final idx = entries.indexWhere((e) => e.id == id);
    if (idx == -1) return;
    entries[idx] = entries[idx].copyWith(label: label);
    await _persist(entries);
  }

  static Future<void> delete(String id) async {
    final entries = await load();
    entries.removeWhere((e) => e.id == id);
    await _persist(entries);
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kKey);
  }

  static Future<void> _persist(List<TextEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKey, jsonEncode(entries.map((e) => e.toJson()).toList()));
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Service layer — AI
// ─────────────────────────────────────────────────────────────────────────────

class AiService {
  AiService._();

  static bool _serverAvailable = true;

  static Uri get _generateUri => Uri.parse(
    '${AppConfig.baseUrl}/v1beta/models/${AppConfig.modelName}:generateContent',
  );

  static Future<bool> checkServer() async {
    try {
      final res = await http
          .get(Uri.parse('${AppConfig.baseUrl}/health'))
          .timeout(const Duration(seconds: 5));
      _serverAvailable = res.statusCode == 200;
    } catch (_) {
      _serverAvailable = false;
    }
    return _serverAvailable;
  }

  static Future<(bool correct, String feedback)> markAnswer({
    required String exerciseType,
    required String correctAnswer,
    required String userAnswer,
    String context = '',
  }) async {
    if (_serverAvailable) {
      try {
        return await _markViaServer(exerciseType, correctAnswer, userAnswer, context);
      } catch (e) {
        debugPrint('AI mark failed: $e');
        _serverAvailable = false;
      }
    }
    return _markLocally(correctAnswer, userAnswer);
  }

  static Future<(int score, String feedback)> scorePhrase({
    required String original,
    required String attempt,
  }) async {
    if (_serverAvailable) {
      try {
        return await _scorePhraseViaServer(original, attempt);
      } catch (e) {
        debugPrint('AI score failed: $e');
        _serverAvailable = false;
      }
    }
    return _scorePhraseLocally(original, attempt);
  }

  static Future<String> explainInArabic(String sentence) async {
    final prompt =
        'You are a language teacher. Explain the following sentence clearly '
        'to an Arabic-speaking student.\n\n'
        'Sentence: "$sentence"\n\n'
        'Please explain:\n'
        '1. The overall meaning of the sentence in Arabic\n'
        '2. Any difficult or important vocabulary words with their meanings\n'
        '3. Any useful grammar notes if relevant\n\n'
        'Reply entirely in Arabic, using simple and clear language.';

    final text = await _generate(prompt);
    return text.isEmpty ? 'لم يتمكن الذكاء الاصطناعي من توليد شرح.' : text;
  }

  // ── Private helpers ─────────────────────────────────────────────────────

  static String _normalize(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), '');

  static Future<String> _generate(String prompt) async {
    final body = jsonEncode({
      'contents': [
        {
          'parts': [
            {'text': prompt},
          ],
        },
      ],
    });

    final res = await http
        .post(
          _generateUri,
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 90));

    if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');

    final text = _extractText(jsonDecode(res.body) as Map<String, dynamic>);
    if (text.isEmpty) throw Exception('Empty AI response');

    _serverAvailable = true;
    return text;
  }

  static String _extractText(Map<String, dynamic> data) {
    try {
      final candidates = data['candidates'] as List?;
      if (candidates != null && candidates.isNotEmpty) {
        final parts = candidates[0]['content']['parts'] as List?;
        if (parts != null) {
          return parts
              .whereType<Map>()
              .map((p) => p['text']?.toString() ?? '')
              .join()
              .trim();
        }
      }
    } catch (_) {}
    return '';
  }

  static Future<(bool, String)> _markViaServer(
    String exerciseType,
    String correct,
    String userAnswer,
    String context,
  ) async {
    final contextLine = context.isNotEmpty ? '\nContext: $context\n' : '';
    final prompt =
        'You are a strict but fair language trainer marking an exercise.\n\n'
        'Exercise type: $exerciseType\n'
        'Correct answer (already cleaned): ${_normalize(correct)}\n'
        'Student answer (already cleaned): ${_normalize(userAnswer)}$contextLine\n\n'
        'Both answers have been lowercased and stripped of punctuation. '
        'Do NOT penalize capitalization or punctuation.\n\n'
        'Rules:\n'
        '- fill_blank: check ONLY the missing words; spelling and order must match\n'
        '- scramble: all words present and in correct order\n'
        '- recall: all key words present and correctly spelled\n'
        '- first_letters: full sentence reconstructed with correct spelling\n\n'
        'Respond ONLY in this exact format:\n'
        'RESULT: CORRECT\nFEEDBACK: [one short encouraging line]\n\n'
        'or\n\n'
        'RESULT: WRONG\nFEEDBACK: [one short line naming exactly what was wrong]';

    final text = await _generate(prompt);
    return _parseMarkResult(text);
  }

  static (bool, String) _markLocally(String correct, String userAnswer) {
    String norm(String s) => s
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'[.,!?;:]'), '')
        .replaceAll(RegExp(r' +'), ' ');

    final isCorrect = norm(userAnswer) == norm(correct);
    return (
      isCorrect,
      isCorrect
          ? 'Correct! (checked locally)'
          : 'Not quite — server offline, checked locally.',
    );
  }

  static (bool, String) _parseMarkResult(String response) {
    final isCorrect = response.toUpperCase().contains('RESULT: CORRECT');
    final feedback = _parseLabelledField(response, 'feedback');
    return (
      isCorrect,
      feedback.isEmpty ? (isCorrect ? 'Great job!' : 'Not quite right.') : feedback,
    );
  }

  static Future<(int, String)> _scorePhraseViaServer(
    String original,
    String attempt,
  ) async {
    final prompt =
        'You are a language trainer grading a student\'s recall of a full phrase.\n\n'
        'Original phrase (cleaned):\n${_normalize(original)}\n\n'
        'Student\'s attempt (cleaned):\n${_normalize(attempt)}\n\n'
        'Do NOT penalize capitalization or punctuation.\n\n'
        'Grade 0-10 based on: completeness, accuracy, and word order.\n\n'
        'Respond ONLY in this exact format:\n'
        'SCORE: [0-10]\nFEEDBACK: [2-3 sentences explaining what was good and what was missing]';

    final text = await _generate(prompt);
    return _parseScoreResult(text);
  }

  static (int, String) _scorePhraseLocally(String original, String attempt) {
    String norm(String s) => s
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'[.,!?;:]'), '')
        .replaceAll(RegExp(r' +'), ' ');

    final origWords = norm(original).split(' ');
    final userWords = norm(attempt).split(' ');
    final matches = userWords.where(origWords.contains).length;
    final ratio = origWords.isEmpty ? 0.0 : matches / origWords.length;
    final score = (ratio * 10).round().clamp(0, 10);

    return (
      score,
      'Score calculated locally (server offline). '
          'You matched approximately ${(ratio * 100).round()}% of the words.',
    );
  }

  static (int, String) _parseScoreResult(String response) {
    final scoreMatch = RegExp(r'SCORE:\s*(\d+)').firstMatch(response);
    final score = int.tryParse(scoreMatch?.group(1) ?? '0') ?? 0;
    final feedback = _parseLabelledField(response, 'feedback');
    return (
      score.clamp(0, 10),
      feedback.isEmpty ? 'No feedback available.' : feedback,
    );
  }

  static String _parseLabelledField(String response, String label) {
    final lower = response.toLowerCase();
    final key = '$label:';
    if (!lower.contains(key)) return '';
    final idx = lower.indexOf(key) + key.length;
    return response.substring(idx).trim().replaceAll('\n', ' ').trim();
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// App root
// ─────────────────────────────────────────────────────────────────────────────

class PhraseTrainerApp extends StatelessWidget {
  const PhraseTrainerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Phrase Trainer',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF6C63FF),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Home Screen
// ─────────────────────────────────────────────────────────────────────────────

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _kPhraseKey = 'saved_phrase';

  final _phraseController = TextEditingController();
  bool _editing = false;
  bool? _serverOnline;
  bool _isSaved = false; // whether current phrase is in saved texts

  // ── Lifecycle ────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _loadPhrase();
    _checkServer();
  }

  @override
  void dispose() {
    _phraseController.dispose();
    super.dispose();
  }

  // ── Data ─────────────────────────────────────────────────────────────────

  Future<void> _loadPhrase() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_kPhraseKey);
    if (mounted) {
      setState(() {
        _phraseController.text =
            (saved != null && saved.isNotEmpty) ? saved : kDefaultPhrase;
      });
    }
    await _refreshSavedState();
  }

  Future<void> _savePhrase(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kPhraseKey, value);
    await _refreshSavedState();
  }

  Future<void> _refreshSavedState() async {
    final saved = await SavedTextsService.isSaved(_phraseController.text);
    if (mounted) setState(() => _isSaved = saved);
  }

  Future<void> _checkServer() async {
    setState(() => _serverOnline = null);
    final ok = await AiService.checkServer();
    if (mounted) setState(() => _serverOnline = ok);
  }

  // ── Save / unsave current phrase ─────────────────────────────────────────

  Future<void> _toggleSaved() async {
    final text = _phraseController.text.trim();
    if (text.isEmpty) return;

    if (_isSaved) {
      // Unsave: find and delete by text match
      final entries = await SavedTextsService.load();
      for (final e in entries) {
        if (e.text.trim() == text) {
          await SavedTextsService.delete(e.id);
          break;
        }
      }
      if (mounted) {
        setState(() => _isSaved = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Removed from saved texts'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } else {
      // Show label dialog then save
      final label = await _askLabel();
      await SavedTextsService.save(text, label: label ?? '');
      if (mounted) {
        setState(() => _isSaved = true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Saved to important texts ⭐'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<String?> _askLabel() async {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add a label (optional)'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: 'e.g. "Business German", "Chapter 3"',
            filled: true,
            fillColor: Theme.of(ctx).colorScheme.surfaceContainerHighest,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
          ),
          onSubmitted: (_) => Navigator.pop(ctx, ctrl.text.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('Skip'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  // ── Navigation ───────────────────────────────────────────────────────────

  void _push(Widget screen) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => screen));

  void _startTraining() {
    final phrase = _phraseController.text.trim();
    if (phrase.isEmpty) return;
    // Record in history whenever training starts
    TextHistoryService.record(phrase);
    _push(TrainingScreen(phrase: phrase));
  }

  void _startFinalExam() {
    final phrase = _phraseController.text.trim();
    if (phrase.isEmpty) return;
    TextHistoryService.record(phrase);
    _push(FinalExamScreen(phrase: phrase));
  }

  void _openConversation() =>
      _push(ConversationSetupScreen(initialPhrase: _phraseController.text.trim()));

  void _openDictionary() => _push(const DictionaryScreen());

  void _openHistory() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TextHistoryScreen(
          onSelect: _loadFromEntry,
        ),
      ),
    );
  }

  void _openSavedTexts() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SavedTextsScreen(
          onSelect: _loadFromEntry,
        ),
      ),
    );
  }

  /// Called when a user picks a text from history or saved list.
  void _loadFromEntry(String text) {
    setState(() {
      _phraseController.text = text;
      _editing = false;
    });
    _savePhrase(text);
  }

  // ── Dialogs ──────────────────────────────────────────────────────────────

  void _showEditUrlDialog() {
    final ctrl = TextEditingController(text: AppConfig.baseUrl);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Server URL'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                hintText: 'http://192.168.x.x:8080',
                filled: true,
                fillColor: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Common values:\n'
              '  Same WiFi:          http://192.168.x.x:8080\n'
              '  Android emulator: http://10.0.2.2:8080\n'
              '  iOS simulator:       http://localhost:8080',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(ctx).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final url = ctrl.text.trim();
              if (url.isNotEmpty) {
                AppConfig.baseUrl = url;
                Navigator.pop(ctx);
                _checkServer();
              }
            },
            child: const Text('Save & Test'),
          ),
        ],
      ),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sentences = splitIntoSentences(_phraseController.text);
    final hasPhrase = sentences.isNotEmpty;

    return Scaffold(
      backgroundColor: cs.surface,
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _HomeHeader(onDictionaryTap: _openDictionary),
              const SizedBox(height: 20),
              _ServerStatusBanner(
                serverOnline: _serverOnline,
                onTap: _checkServer,
                onEditUrl: _showEditUrlDialog,
              ),
              const SizedBox(height: 20),
              _PhraseEditor(
                controller: _phraseController,
                editing: _editing,
                isSaved: _isSaved,
                onToggleEdit: () => setState(() => _editing = !_editing),
                onToggleSaved: _toggleSaved,
                onChanged: (v) {
                  setState(() {});
                  _savePhrase(v);
                },
              ),
              const SizedBox(height: 16),
              if (hasPhrase) ...[
                SentenceInfo(sentences: sentences),
                const SizedBox(height: 8),
                SentenceChips(count: sentences.length),
              ],
              const SizedBox(height: 24),
              ExerciseTypesRow(),
              const SizedBox(height: 24),
              AppButton(
                label: 'Start Training',
                icon: Icons.play_arrow_rounded,
                onPressed: hasPhrase ? _startTraining : null,
                filled: true,
              ),
              const SizedBox(height: 12),
              AppButton(
                label: 'Final Exam',
                icon: Icons.emoji_events_rounded,
                onPressed: hasPhrase ? _startFinalExam : null,
                borderColor: cs.primary,
              ),
              const SizedBox(height: 12),
              AppButton(
                label: 'Conversation Practice',
                icon: Icons.forum_rounded,
                onPressed: _openConversation,
                borderColor: cs.tertiary,
                foregroundColor: cs.tertiary,
              ),
              const SizedBox(height: 20),
              // ── Storage section ──────────────────────────────────────────
              SectionDivider(label: 'My Texts'),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: StorageButton(
                      label: 'History',
                      icon: Icons.history_rounded,
                      color: Colors.blueGrey,
                      onPressed: _openHistory,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: StorageButton(
                      label: 'Saved Texts',
                      icon: Icons.star_rounded,
                      color: Colors.amber.shade600,
                      onPressed: _openSavedTexts,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              AppButton(
                label: 'My Dictionary',
                icon: Icons.menu_book_rounded,
                onPressed: _openDictionary,
                borderColor: Colors.amber.shade600,
                foregroundColor: Colors.amber.shade600,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
// ─────────────────────────────────────────────────────────────────────────────
// Text History Screen  (with multi-select + copy)
// ─────────────────────────────────────────────────────────────────────────────

class TextHistoryScreen extends StatefulWidget {
  const TextHistoryScreen({super.key, required this.onSelect});
  final void Function(String text) onSelect;

  @override
  State<TextHistoryScreen> createState() => _TextHistoryScreenState();
}

class _TextHistoryScreenState extends State<TextHistoryScreen> {
  List<TextEntry> _entries = [];
  bool _loading = true;

  // ── multi-select state ──────────────────────────────────────────────────────
  bool _selecting = false;
  final Set<String> _selectedIds = {};

  // ── helpers ─────────────────────────────────────────────────────────────────
  bool get _allSelected =>
      _entries.isNotEmpty && _selectedIds.length == _entries.length;

  void _enterSelectMode() => setState(() {
        _selecting = true;
        _selectedIds.clear();
      });

  void _exitSelectMode() => setState(() {
        _selecting = false;
        _selectedIds.clear();
      });

  void _toggleSelect(String id) => setState(() {
        if (_selectedIds.contains(id)) {
          _selectedIds.remove(id);
        } else {
          _selectedIds.add(id);
        }
      });

  void _toggleSelectAll() => setState(() {
        if (_allSelected) {
          _selectedIds.clear();
        } else {
          _selectedIds.addAll(_entries.map((e) => e.id));
        }
      });

  // Copy selected entries (joined by newlines) to clipboard
  Future<void> _copySelected() async {
    final texts = _entries
        .where((e) => _selectedIds.contains(e.id))
        .map((e) => e.text)
        .join('\n');
    await Clipboard.setData(ClipboardData(text: texts));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${_selectedIds.length} text${_selectedIds.length == 1 ? '' : 's'} copied',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // Copy every entry to clipboard
  Future<void> _copyAll() async {
    final texts = _entries.map((e) => e.text).join('\n');
    await Clipboard.setData(ClipboardData(text: texts));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('All ${_entries.length} texts copied'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ── data ops ────────────────────────────────────────────────────────────────
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entries = await TextHistoryService.load();
    if (mounted) setState(() { _entries = entries; _loading = false; });
  }

  Future<void> _delete(String id) async {
    await TextHistoryService.delete(id);
    setState(() {
      _entries.removeWhere((e) => e.id == id);
      _selectedIds.remove(id);
    });
  }

  Future<void> _deleteSelected() async {
    final confirmed =
        await _confirmClear(context, 'Delete ${_selectedIds.length} selected entries?');
    if (!confirmed) return;
    for (final id in List<String>.from(_selectedIds)) {
      await TextHistoryService.delete(id);
    }
    setState(() {
      _entries.removeWhere((e) => _selectedIds.contains(e.id));
      _selectedIds.clear();
      _selecting = false;
    });
  }

  Future<void> _clearAll() async {
    final confirmed = await _confirmClear(context, 'Clear all history?');
    if (!confirmed) return;
    await TextHistoryService.clear();
    if (mounted) setState(() { _entries = []; _selectedIds.clear(); _selecting = false; });
  }

  Future<void> _saveToImportant(TextEntry entry) async {
    final alreadySaved = await SavedTextsService.isSaved(entry.text);
    if (alreadySaved) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Already in saved texts')),
        );
      }
      return;
    }
    await SavedTextsService.save(entry.text);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Saved to important texts ⭐')),
      );
    }
  }

  // Save all selected entries to important texts
  Future<void> _saveSelectedToImportant() async {
    final selected = _entries.where((e) => _selectedIds.contains(e.id)).toList();
    int savedCount = 0;
    for (final entry in selected) {
      final alreadySaved = await SavedTextsService.isSaved(entry.text);
      if (!alreadySaved) {
        await SavedTextsService.save(entry.text);
        savedCount++;
      }
    }
    if (!mounted) return;
    final skipped = selected.length - savedCount;
    final msg = savedCount == 0
        ? 'All already saved ⭐'
        : skipped > 0
            ? '$savedCount saved, $skipped already existed ⭐'
            : '$savedCount saved to important texts ⭐';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
    );
  }

  // ── build ───────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: _selecting ? _selectingAppBar(cs) : _normalAppBar(cs),
      bottomNavigationBar: _selecting ? _selectBottomBar(cs) : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _entries.isEmpty
              ? EmptyState(
                  icon: Icons.history_rounded,
                  title: 'No history yet',
                  subtitle: 'Phrases you train with will appear here automatically.',
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                  itemCount: _entries.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    final entry = _entries[i];
                    final isSelected = _selectedIds.contains(entry.id);

                    return _selecting
                        // ── selectable card ──
                        ? _SelectableEntryCard(
                            entry: entry,
                            isSelected: isSelected,
                            onTap: () => _toggleSelect(entry.id),
                          )
                        // ── normal card ──
                        : GestureDetector(
                            onLongPress: () {
                              _enterSelectMode();
                              _toggleSelect(entry.id);
                            },
                            child: TextEntryCard(
                              entry: entry,
                              accentColor: const Color.fromARGB(255, 67, 171, 223),
                              onTap: () {
                                widget.onSelect(entry.text);
                                Navigator.pop(context);
                              },
                              onDelete: null, // deletion only via buttons
                              onStar: () => _saveToImportant(entry),
                              showStarAction: true,
                            ),
                          );
                  },
                ),
    );
  }

  // ── normal app bar ──────────────────────────────────────────────────────────
  PreferredSizeWidget _normalAppBar(ColorScheme cs) => AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Row(
          children: [
            Icon(Icons.history_rounded, color: cs.primary, size: 22),
            const SizedBox(width: 8),
            const Text('History', style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        actions: [
          if (_entries.isNotEmpty) ...[
            // Copy All
            IconButton(
              icon: const Icon(Icons.copy_all_rounded),
              tooltip: 'Copy all',
              onPressed: _copyAll,
            ),
            // Select mode
            IconButton(
              icon: const Icon(Icons.checklist_rounded),
              tooltip: 'Select',
              onPressed: _enterSelectMode,
            ),
            // Delete all
            IconButton(
              icon: const Icon(Icons.delete_sweep_rounded),
              tooltip: 'Clear all',
              onPressed: _clearAll,
            ),
          ],
        ],
      );

  // ── selecting app bar ───────────────────────────────────────────────────────
  PreferredSizeWidget _selectingAppBar(ColorScheme cs) => AppBar(
        backgroundColor: cs.primaryContainer,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: _exitSelectMode,
        ),
        title: Text(
          _selectedIds.isEmpty ? 'Select entries' : '${_selectedIds.length} selected',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          TextButton.icon(
            onPressed: _toggleSelectAll,
            icon: Icon(
              _allSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
            ),
            label: Text(_allSelected ? 'Deselect all' : 'Select all'),
          ),
        ],
      );

  // ── bottom action bar (select mode) ─────────────────────────────────────────
  Widget _selectBottomBar(ColorScheme cs) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              // Copy selected
              Expanded(
                child: FilledButton.icon(
                  onPressed: _selectedIds.isEmpty ? null : _copySelected,
                  icon: const Icon(Icons.copy_rounded),
                  label: Text(
                    _selectedIds.isEmpty ? 'Copy' : 'Copy (${_selectedIds.length})',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Save selected to important
              Expanded(
                child: FilledButton.icon(
                  onPressed: _selectedIds.isEmpty ? null : _saveSelectedToImportant,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.amber.shade600,
                  ),
                  icon: const Icon(Icons.star_rounded),
                  label: Text(
                    _selectedIds.isEmpty ? 'Save' : 'Save (${_selectedIds.length})',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Delete selected
              Expanded(
                child: FilledButton.icon(
                  onPressed: _selectedIds.isEmpty ? null : _deleteSelected,
                  style: FilledButton.styleFrom(backgroundColor: Colors.red),
                  icon: const Icon(Icons.delete_rounded),
                  label: Text(
                    _selectedIds.isEmpty ? 'Delete' : 'Delete (${_selectedIds.length})',
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Selectable entry card  (used only in select mode)
// ─────────────────────────────────────────────────────────────────────────────

class _SelectableEntryCard extends StatelessWidget {
  const _SelectableEntryCard({
    required this.entry,
    required this.isSelected,
    required this.onTap,
  });

  final TextEntry entry;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      decoration: BoxDecoration(
        color: isSelected
            ? cs.primaryContainer.withOpacity(0.6)
            : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isSelected ? cs.primary : Colors.transparent,
          width: 2,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 150),
                child: Icon(
                  isSelected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  key: ValueKey(isSelected),
                  color: isSelected ? cs.primary : cs.outline,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  entry.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: cs.onSurface),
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
// Saved Texts Screen  (with multi-select + copy)
// ─────────────────────────────────────────────────────────────────────────────

class SavedTextsScreen extends StatefulWidget {
  const SavedTextsScreen({super.key, required this.onSelect});
  final void Function(String text) onSelect;

  @override
  State<SavedTextsScreen> createState() => _SavedTextsScreenState();
}

class _SavedTextsScreenState extends State<SavedTextsScreen> {
  List<TextEntry> _entries = [];
  bool _loading = true;

  // ── multi-select state ──────────────────────────────────────────────────────
  bool _selecting = false;
  final Set<String> _selectedIds = {};

  // ── helpers ─────────────────────────────────────────────────────────────────
  bool get _allSelected =>
      _entries.isNotEmpty && _selectedIds.length == _entries.length;

  void _enterSelectMode() => setState(() {
        _selecting = true;
        _selectedIds.clear();
      });

  void _exitSelectMode() => setState(() {
        _selecting = false;
        _selectedIds.clear();
      });

  void _toggleSelect(String id) => setState(() {
        if (_selectedIds.contains(id)) {
          _selectedIds.remove(id);
        } else {
          _selectedIds.add(id);
        }
      });

  void _toggleSelectAll() => setState(() {
        if (_allSelected) {
          _selectedIds.clear();
        } else {
          _selectedIds.addAll(_entries.map((e) => e.id));
        }
      });

  // Copy selected entries (joined by newlines) to clipboard
  Future<void> _copySelected() async {
    final texts = _entries
        .where((e) => _selectedIds.contains(e.id))
        .map((e) => e.text)
        .join('\n');
    await Clipboard.setData(ClipboardData(text: texts));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${_selectedIds.length} text${_selectedIds.length == 1 ? '' : 's'} copied',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // Copy every entry to clipboard
  Future<void> _copyAll() async {
    final texts = _entries.map((e) => e.text).join('\n');
    await Clipboard.setData(ClipboardData(text: texts));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('All ${_entries.length} texts copied'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ── data ops ────────────────────────────────────────────────────────────────
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entries = await SavedTextsService.load();
    if (mounted) setState(() { _entries = entries; _loading = false; });
  }

  Future<void> _delete(String id) async {
    await SavedTextsService.delete(id);
    setState(() {
      _entries.removeWhere((e) => e.id == id);
      _selectedIds.remove(id);
    });
  }

  Future<void> _deleteSelected() async {
    final confirmed =
        await _confirmClear(context, 'Delete ${_selectedIds.length} selected texts?');
    if (!confirmed) return;
    for (final id in List<String>.from(_selectedIds)) {
      await SavedTextsService.delete(id);
    }
    setState(() {
      _entries.removeWhere((e) => _selectedIds.contains(e.id));
      _selectedIds.clear();
      _selecting = false;
    });
  }

  Future<void> _clearAll() async {
    final confirmed = await _confirmClear(context, 'Remove all saved texts?');
    if (!confirmed) return;
    await SavedTextsService.clear();
    if (mounted) setState(() { _entries = []; _selectedIds.clear(); _selecting = false; });
  }

  Future<void> _editLabel(TextEntry entry) async {
    final ctrl = TextEditingController(text: entry.label);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit label'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: 'Label for this text',
            filled: true,
            fillColor: Theme.of(ctx).colorScheme.surfaceContainerHighest,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
          ),
          onSubmitted: (_) => Navigator.pop(ctx, ctrl.text.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (result == null) return;
    await SavedTextsService.updateLabel(entry.id, result);
    final idx = _entries.indexWhere((e) => e.id == entry.id);
    if (idx != -1 && mounted) {
      setState(() => _entries[idx] = _entries[idx].copyWith(label: result));
    }
  }

  // ── build ───────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: _selecting ? _selectingAppBar(cs) : _normalAppBar(cs),
      // ── bottom bar shown only in select mode ──
      bottomNavigationBar: _selecting ? _selectBottomBar(cs) : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _entries.isEmpty
              ? EmptyState(
                  icon: Icons.star_outline_rounded,
                  title: 'No saved texts yet',
                  subtitle:
                      'Tap the ⭐ on the home screen or in history to save important phrases here.',
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                  itemCount: _entries.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    final entry = _entries[i];
                    final isSelected = _selectedIds.contains(entry.id);

                    return _selecting
                        // ── selectable card ──
                        ? _SelectableEntryCard(
                            entry: entry,
                            isSelected: isSelected,
                            onTap: () => _toggleSelect(entry.id),
                          )
                        // ── normal card ──
                        : GestureDetector(
                            onLongPress: () {
                              _enterSelectMode();
                              _toggleSelect(entry.id);
                            },
                            child: TextEntryCard(
                              entry: entry,
                              accentColor: Colors.amber.shade600,
                              onTap: () {
                                widget.onSelect(entry.text);
                                Navigator.pop(context);
                              },
                              onDelete: null,
                              onEditLabel: () => _editLabel(entry),
                              showStarAction: false,
                            ),
                          );
                  },
                ),
    );
  }

  // ── normal app bar ──────────────────────────────────────────────────────────
  PreferredSizeWidget _normalAppBar(ColorScheme cs) => AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Row(
          children: [
            Icon(Icons.star_rounded, color: Colors.amber.shade600, size: 22),
            const SizedBox(width: 8),
            const Text('Saved Texts', style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        actions: [
          if (_entries.isNotEmpty) ...[
            // Copy All
            IconButton(
              icon: const Icon(Icons.copy_all_rounded),
              tooltip: 'Copy all',
              onPressed: _copyAll,
            ),
            // Select mode
            IconButton(
              icon: const Icon(Icons.checklist_rounded),
              tooltip: 'Select',
              onPressed: _enterSelectMode,
            ),
            // Delete all
            IconButton(
              icon: const Icon(Icons.delete_sweep_rounded),
              tooltip: 'Clear all',
              onPressed: _clearAll,
            ),
          ],
        ],
      );

  // ── selecting app bar ───────────────────────────────────────────────────────
  PreferredSizeWidget _selectingAppBar(ColorScheme cs) => AppBar(
        backgroundColor: cs.primaryContainer,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: _exitSelectMode,
        ),
        title: Text(
          _selectedIds.isEmpty
              ? 'Select texts'
              : '${_selectedIds.length} selected',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          // Toggle select-all
          TextButton.icon(
            onPressed: _toggleSelectAll,
            icon: Icon(_allSelected
                ? Icons.deselect_rounded
                : Icons.select_all_rounded),
            label: Text(_allSelected ? 'Deselect all' : 'Select all'),
          ),
        ],
      );

  // ── bottom action bar (select mode) ─────────────────────────────────────────
  Widget _selectBottomBar(ColorScheme cs) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              // Copy selected
              Expanded(
                child: FilledButton.icon(
                  onPressed: _selectedIds.isEmpty ? null : _copySelected,
                  icon: const Icon(Icons.copy_rounded),
                  label: Text(
                    _selectedIds.isEmpty
                        ? 'Copy'
                        : 'Copy (${_selectedIds.length})',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // Delete selected
              Expanded(
                child: FilledButton.icon(
                  onPressed: _selectedIds.isEmpty ? null : _deleteSelected,
                  style: FilledButton.styleFrom(backgroundColor: Colors.red),
                  icon: const Icon(Icons.delete_rounded),
                  label: Text(
                    _selectedIds.isEmpty
                        ? 'Delete'
                        : 'Delete (${_selectedIds.length})',
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}


// ─────────────────────────────────────────────────────────────────────────────
// Shared dialog helpers
// ─────────────────────────────────────────────────────────────────────────────

Future<bool> _confirmClear(BuildContext context, String message) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(message),
      content: const Text('This cannot be undone.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(backgroundColor: Colors.red),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  return result ?? false;
}
// ─────────────────────────────────────────────────────────────────────────────
// Home sub-widgets
// ─────────────────────────────────────────────────────────────────────────────

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({required this.onDictionaryTap});
  final VoidCallback onDictionaryTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: cs.primaryContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(Icons.psychology, color: cs.primary, size: 32),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Phrase Trainer',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                  color: cs.onSurface,
                ),
              ),
              Text(
                'Memorize and master phrases',
                style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
        IconButton(
          icon: Icon(Icons.menu_book_rounded, color: cs.primary, size: 26),
          tooltip: 'My Dictionary',
          onPressed: onDictionaryTap,
        ),
      ],
    );
  }
}

/// Phrase editor with an integrated star (save) button.
class _PhraseEditor extends StatelessWidget {
  const _PhraseEditor({
    required this.controller,
    required this.editing,
    required this.isSaved,
    required this.onToggleEdit,
    required this.onToggleSaved,
    required this.onChanged,
  });

  final TextEditingController controller;
  final bool editing;
  final bool isSaved;
  final VoidCallback onToggleEdit;
  final VoidCallback onToggleSaved;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        Row(
          children: [
            Text(
              'Your phrase',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
              ),
            ),
            const Spacer(),
            // Star button — save / unsave current phrase
            IconButton(
              icon: Icon(
                isSaved ? Icons.star_rounded : Icons.star_outline_rounded,
                color: isSaved ? Colors.amber.shade600 : cs.onSurfaceVariant,
              ),
              tooltip: isSaved ? 'Remove from saved' : 'Save as important',
              onPressed: onToggleSaved,
            ),
            IconButton(
              icon: Icon(
                editing ? Icons.check : Icons.edit,
                color: cs.primary,
              ),
              onPressed: onToggleEdit,
            ),
          ],
        ),
        const SizedBox(height: 8),
        AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: editing ? cs.primary : Colors.transparent,
              width: 2,
            ),
          ),
          child: TextField(
            controller: controller,
            enabled: editing,
            maxLines: 5,
            style: TextStyle(color: cs.onSurface, fontSize: 15),
            decoration: const InputDecoration(
              contentPadding: EdgeInsets.all(16),
              border: InputBorder.none,
            ),
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}


class _ServerStatusBanner extends StatelessWidget {
  const _ServerStatusBanner({
    required this.serverOnline,
    required this.onTap,
    required this.onEditUrl,
  });

  final bool? serverOnline;
  final VoidCallback onTap;
  final VoidCallback onEditUrl;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: _bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _borderColor),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: onTap,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    _buildStatusIcon(),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _statusText,
                        style: TextStyle(fontSize: 11, color: _textColor),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.edit, size: 16),
            color: cs.onSurfaceVariant,
            tooltip: 'Edit server URL',
            onPressed: onEditUrl,
          ),
        ],
      ),
    );
  }

  Widget _buildStatusIcon() {
    if (serverOnline == null) {
      return const SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    return Icon(
      serverOnline! ? Icons.wifi : Icons.wifi_off,
      size: 16,
      color: serverOnline! ? Colors.green : Colors.red,
    );
  }

  Color get _bgColor => serverOnline == null
      ? Colors.grey.withOpacity(0.15)
      : serverOnline!
          ? Colors.green.withOpacity(0.12)
          : Colors.red.withOpacity(0.12);

  Color get _borderColor => serverOnline == null
      ? Colors.grey.withOpacity(0.3)
      : serverOnline!
          ? Colors.green.withOpacity(0.4)
          : Colors.red.withOpacity(0.4);

  String get _statusText => serverOnline == null
      ? 'Checking ${AppConfig.baseUrl} ...'
      : serverOnline!
          ? 'Online — ${AppConfig.baseUrl}'
          : 'Unreachable — ${AppConfig.baseUrl}';

  Color get _textColor => serverOnline == null
      ? Colors.grey[400]!
      : serverOnline!
          ? Colors.green[300]!
          : Colors.red[300]!;
}

