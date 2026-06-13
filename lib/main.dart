import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:ramotrainer/Interview_question_screen.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/conversation_youtube.dart';
import 'package:ramotrainer/daily_lesson_screen.dart';
import 'package:ramotrainer/expert_pdf.dart' hide TextEntry;
import 'package:ramotrainer/gemini_settings_screen.dart';
import 'package:ramotrainer/how_to_say.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:ramotrainer/mainpagewidgetssection2.dart';
import 'package:ramotrainer/phrase_chat_screen.dart';
import 'package:ramotrainer/phrase_generator_screen.dart';
import 'package:ramotrainer/phrase_with_ten_words.dart';
import 'package:ramotrainer/rollen_spiel.dart';
import 'package:ramotrainer/sentence_checker.dart';
import 'package:ramotrainer/serverstatus.dart';
import 'package:ramotrainer/shadwing.dart';
import 'package:ramotrainer/shadowing_full_phrase_screen.dart';
import 'package:ramotrainer/starred_interview_screen.dart';
import 'package:ramotrainer/study_tracker_screen.dart';
import 'package:ramotrainer/translator_screen.dart';
import 'package:ramotrainer/versant.dart';
import 'package:ramotrainer/word_coach_screen.dart';
import 'package:ramotrainer/youtube_trainer_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'conversation_screen.dart';
import 'dictionary_service.dart';
import 'phrase_explain_screen.dart';

// ─────────────────────────────────────────────────────────────────────────────
// TextEntry model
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
  final String label;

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
// PhrasePairService  — bidirectional DE ↔ EN pairing
// ─────────────────────────────────────────────────────────────────────────────

class PhrasePairService {
  PhrasePairService._();

  static const _kKey = 'phrase_pairs';

  /// Returns the paired phrase for [text], or null if none exists.
  static Future<String?> getPair(String text) async {
    final map = await _load();
    return map[text.trim()];
  }

  /// Links [textA] ↔ [textB] bidirectionally.
  static Future<void> setPair(String textA, String textB) async {
    final map = await _load();
    map[textA.trim()] = textB.trim();
    map[textB.trim()] = textA.trim();
    await _persist(map);
  }

  /// Removes all pairs that involve [text].
  static Future<void> removePairsFor(String text) async {
    final map = await _load();
    final pair = map.remove(text.trim());
    if (pair != null) map.remove(pair);
    await _persist(map);
  }

  static Future<Map<String, String>> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kKey);
    if (raw == null || raw.isEmpty) return {};
    return Map<String, String>.from(jsonDecode(raw) as Map);
  }

  static Future<void> _persist(Map<String, String> map) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKey, jsonEncode(map));
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TextHistoryService
// ─────────────────────────────────────────────────────────────────────────────
class TextHistoryService {
  TextHistoryService._();
  static const _kMaxEntries = 50;

  static String get _key => 'text_history_${AppConfig.learningLang}';

  static Future<List<TextEntry>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => TextEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  static Future<void> record(String text) async {
    if (text.trim().isEmpty) return;
    final entries = await load();
    entries.removeWhere((e) => e.text.trim() == text.trim());
    entries.insert(0, TextEntry.create(text));
    await _persist(entries.take(_kMaxEntries).toList());
  }

  static Future<void> delete(String id) async {
    final entries = await load();
    entries.removeWhere((e) => e.id == id);
    await _persist(entries);
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }

  static Future<void> _persist(List<TextEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(entries.map((e) => e.toJson()).toList()),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Entry point
// ─────────────────────────────────────────────────────────────────────────────

void main() {
  MediaKit.ensureInitialized();
  runApp(const PhraseTrainerApp());
}

// ─────────────────────────────────────────────────────────────────────────────
// PlayerService
// ─────────────────────────────────────────────────────────────────────────────

enum PlayerSource { saved, history }

class PlayerService {
  PlayerService._();
  static const _kSavedIndex = 'player_index_saved';
  static const _kHistoryIndex = 'player_index_history';
  static const _kSource = 'player_source';

  static Future<PlayerSource> loadSource() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getString(_kSource) == 'history')
        ? PlayerSource.history
        : PlayerSource.saved;
  }

  static Future<void> saveSource(PlayerSource source) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kSource,
      source == PlayerSource.history ? 'history' : 'saved',
    );
  }

  static Future<int> loadIndex(PlayerSource source) async {
    final prefs = await SharedPreferences.getInstance();
    final key = source == PlayerSource.saved ? _kSavedIndex : _kHistoryIndex;
    return prefs.getInt(key) ?? 0;
  }

  static Future<void> saveIndex(PlayerSource source, int index) async {
    final prefs = await SharedPreferences.getInstance();
    final key = source == PlayerSource.saved ? _kSavedIndex : _kHistoryIndex;
    await prefs.setInt(key, index);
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
      theme: _buildTheme(),
      home: const _AppLoader(),
    );
  }

  ThemeData _buildTheme() {
    return ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: AppTokens.bgDeep,
      colorScheme: const ColorScheme.dark(
        surface: AppTokens.bgDeep,
        primary: AppTokens.accent,
        secondary: AppTokens.teal,
        tertiary: AppTokens.gold,
        onSurface: AppTokens.textPrimary,
        onSurfaceVariant: AppTokens.textSecondary,
        surfaceContainerHighest: AppTokens.bgElevated,
        primaryContainer: Color(0xFF1E1E35),
        outline: AppTokens.border,
      ),
      fontFamily: 'SF Pro Display',
      useMaterial3: true,
      cardTheme: const CardThemeData(color: AppTokens.bgCard),
      dividerColor: AppTokens.border,
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: AppTokens.bgElevated,
        contentTextStyle: TextStyle(color: AppTokens.textPrimary),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppTokens.radiusMd)),
          side: BorderSide(color: AppTokens.border),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// App Loader  ← UPDATED: holds current lang as state; passes key + callback
// ─────────────────────────────────────────────────────────────────────────────

class _AppLoader extends StatefulWidget {
  const _AppLoader();
  @override
  State<_AppLoader> createState() => _AppLoaderState();
}

class _AppLoaderState extends State<_AppLoader> {
  bool _ready = false;
  String _lang = ''; // tracks current lang so key can change

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    await AppConfig.loadSavedUrl();
    await AppConfig.loadLearningLang();
    if (mounted) {
      setState(() {
        _ready = true;
        _lang = AppConfig.learningLang;
      });
    }
  }

  /// Called by HomeScreen after it has persisted the new language.
  /// Changing [_lang] gives HomeScreen a new ValueKey, which makes
  /// Flutter tear down the old widget tree and build a fresh one —
  /// identical to a cold app restart on that language.
  void _onLangChanged(String newLang) {
    if (mounted) setState(() => _lang = newLang);
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Scaffold(
        body: Center(
          child: CircularProgressIndicator(
            color: AppTokens.accent,
            strokeWidth: 2,
          ),
        ),
      );
    }
    return HomeScreen(
      key: ValueKey(_lang), // ← forces full rebuild on lang switch
      onLangChanged: _onLangChanged, // ← callback so HomeScreen can notify us
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SavedTextsService
// ─────────────────────────────────────────────────────────────────────────────

class SavedTextsService {
  SavedTextsService._();
  static Future<List<TextEntry>> loadForLang(String lang) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('saved_texts_$lang');
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => TextEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  static String get _key => 'saved_texts_${AppConfig.learningLang}';

  static Future<void> updateText(String id, String newText) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return;
    final list = jsonDecode(raw) as List;
    final updated = list.map((e) {
      final entry = TextEntry.fromJson(e as Map<String, dynamic>);
      if (entry.id == id) return entry.copyWith(text: newText).toJson();
      return entry.toJson();
    }).toList();
    await prefs.setString(_key, jsonEncode(updated));
  }

  static Future<List<TextEntry>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => TextEntry.fromJson(e as Map<String, dynamic>))
        .toList();
  }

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
    await prefs.remove(_key);
  }

  static Future<void> _persist(List<TextEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(entries.map((e) => e.toJson()).toList()),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Home Screen  ← UPDATED: accepts onLangChanged callback
// ─────────────────────────────────────────────────────────────────────────────

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.onLangChanged, // ← NEW
  });

  final ValueChanged<String> onLangChanged; // ← NEW

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String get _kPhraseKey => 'saved_phrase_$_learningLang';

  static const _kSentenceCountKey = 'sentence_count_override';

  final _phraseController = TextEditingController();
  bool _editing = false;
  bool? _serverOnline;
  bool _isSaved = false;
  int? _sentenceCountOverride;
  String _learningLang = AppConfig.learningLang;
  List<TextEntry> _playerEntries = [];
  int _playerIndex = 0;
  PlayerSource _playerSource = PlayerSource.saved;

  @override
  void initState() {
    super.initState();
    _loadPhrase();
    _checkServer();
    _initPlayer();
    _loadSentenceCount();
  }

  // ── Language toggle ────────────────────────────────────────────────────────
  // Saves the new lang (and paired phrase if any), then notifies _AppLoader
  // which changes HomeScreen's key → full widget tree teardown + rebuild.
  Future<void> _toggleLearningLang() async {
    final currentText = _phraseController.text.trim();
    final targetLang = _learningLang == 'de' ? 'en' : 'de';

    final pair = currentText.isNotEmpty
        ? await PhrasePairService.getPair(currentText)
        : null;

    await AppConfig.saveLearningLang(targetLang);

    final prefs = await SharedPreferences.getInstance();

    if (pair != null && pair.isNotEmpty) {
      await prefs.setString('saved_phrase_$targetLang', pair);
    } else {
      // ← pass targetLang explicitly, NOT AppConfig.learningLang
      final prefs2 = await SharedPreferences.getInstance();
      final raw = prefs2.getString('saved_texts_$targetLang');
      List<TextEntry> starred = [];
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw) as List;
        starred = list
            .map((e) => TextEntry.fromJson(e as Map<String, dynamic>))
            .toList();
      }

      if (starred.isNotEmpty) {
        await prefs.setString('saved_phrase_$targetLang', starred.first.text);
      } else {
        await prefs.remove('saved_phrase_$targetLang');
      }
    }

    if (mounted) widget.onLangChanged(targetLang);
  }

  // ── Phrase-pair toggle (editor card 🔀 button) ─────────────────────────────
  Future<void> _togglePhraseLang(String currentText) async {
    final text = _phraseController.text.trim();
    if (text.isEmpty) return;

    final pair = await PhrasePairService.getPair(text);

    if (pair != null) {
      final otherLang = _learningLang == 'de' ? 'en' : 'de';
      await AppConfig.saveLearningLang(otherLang);
      // Pre-save the paired phrase for the target lang
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('saved_phrase_$otherLang', pair);
      // Full rebuild via parent key change
      if (mounted) widget.onLangChanged(otherLang);
      return;
    }

    // No pair yet — ask the user for the other-language version
    final otherLang = _learningLang == 'de' ? 'en' : 'de';
    final flag = otherLang == 'de' ? '🇩🇪' : '🇬🇧';
    final langName = otherLang == 'de' ? 'German' : 'English';

    final ctrl = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AppDialog(
        title: 'Add $flag $langName version',
        subtitle: 'Paste or type the $langName translation of this phrase',
        child: AppTextField(
          controller: ctrl,
          hintText: 'Enter the $langName phrase…',
          autofocus: true,
          onSubmitted: (_) => Navigator.pop(ctx, ctrl.text.trim()),
        ),
        actions: [
          DialogButton(label: 'Cancel', onTap: () => Navigator.pop(ctx, null)),
          DialogButton(
            label: 'Link & Switch',
            filled: true,
            onTap: () => Navigator.pop(ctx, ctrl.text.trim()),
          ),
        ],
      ),
    );

    if (result == null || result.isEmpty) return;

    // Persist the bidirectional pair
    await PhrasePairService.setPair(text, result);

    // Pre-save the new phrase for the target lang, then rebuild
    await AppConfig.saveLearningLang(otherLang);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('saved_phrase_$otherLang', result);

    if (mounted) {
      widget.onLangChanged(otherLang);
    }
  }

  Future<void> _loadSentenceCount() async {
    final prefs = await SharedPreferences.getInstance();
    final val = prefs.getInt(_kSentenceCountKey);
    if (mounted) setState(() => _sentenceCountOverride = val);
  }

  void _openAiSettings() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const GeminiSettingsScreen()),
    );
  }

  void _openPhraseBuilder() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PhraseBuilderScreen(onLoadPhrase: _loadFromEntry),
      ),
    );
  }

  void _openSentenceChecker() {
    final phrase = _phraseController.text.trim();
    if (phrase.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SentenceCheckerScreen(initialText: phrase),
      ),
    );
  }

  void _openDailyLesson() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DailyLessonScreen(onLoadPhrase: _loadFromEntry),
      ),
    );
  }

  void _openPdfConvertor() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const ExportPdfPage()),
    );
  }
  void _openVersant() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) =>  VersantApp()),
    );
  }

  void _openHowToSay() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const HowToSay()),
    );
  }

  void _openInterviewQuestion() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => InterviewQuestionScreen(onLoadPhrase: _loadFromEntry),
      ),
    );
  }

  void _openYoutubeTrainerScreen() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => YoutubeTrainerScreen()),
    );
  }
  void _openConversationRecordScreen() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ConversationPracticeScreen()),
    );
  }
  void _openRollenSpiel() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => RollenspielTrainer()),
    );
  }

  Future<void> _saveSentenceCount(int? val) async {
    final prefs = await SharedPreferences.getInstance();
    if (val == null) {
      await prefs.remove(_kSentenceCountKey);
    } else {
      await prefs.setInt(_kSentenceCountKey, val);
    }
    if (mounted) setState(() => _sentenceCountOverride = val);
  }

  @override
  void dispose() {
    _phraseController.dispose();
    super.dispose();
  }

  Future<void> _initPlayer({PlayerSource? forceSource}) async {
    final source = forceSource ?? await PlayerService.loadSource();
    final entries = source == PlayerSource.saved
        ? await SavedTextsService.load()
        : await TextHistoryService.load();
    final savedIndex = await PlayerService.loadIndex(source);
    if (!mounted) return;
    setState(() {
      _playerSource = source;
      _playerEntries = entries;
      _playerIndex = savedIndex.clamp(
        0,
        entries.isEmpty ? 0 : entries.length - 1,
      );
    });
  }

  Future<void> _switchPlayerSource(PlayerSource source) async {
    await PlayerService.saveSource(source);
    await _initPlayer(forceSource: source);
  }

  Future<void> _playerPrev() async {
    if (_playerEntries.isEmpty) return;
    await _playerJumpTo((_playerIndex - 1).clamp(0, _playerEntries.length - 1));
  }

  Future<void> _playerNext() async {
    if (_playerEntries.isEmpty) return;
    await _playerJumpTo((_playerIndex + 1).clamp(0, _playerEntries.length - 1));
  }

  Future<void> _playerJumpTo(int index) async {
    final entry = _playerEntries[index];
    setState(() {
      _playerIndex = index;
      _phraseController.text = entry.text;
      _editing = false;
    });
    await PlayerService.saveIndex(_playerSource, index);
    await _savePhrase(entry.text);
  }

  Future<void> _loadPhrase() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_kPhraseKey);

    String phraseToLoad;

    if (saved != null && saved.isNotEmpty) {
      phraseToLoad = saved;
    } else {
      final starred = await SavedTextsService.load();
      phraseToLoad = starred.isNotEmpty
          ? starred.first.text
          : defaultPhraseFor(_learningLang);
    }

    if (mounted) {
      setState(() => _phraseController.text = phraseToLoad);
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

  Future<void> _toggleSaved() async {
    final text = _phraseController.text.trim();
    if (text.isEmpty) return;
    if (_isSaved) {
      final entries = await SavedTextsService.load();
      for (final e in entries) {
        if (e.text.trim() == text) {
          await SavedTextsService.delete(e.id);
          break;
        }
      }
      if (mounted) {
        setState(() => _isSaved = false);
        _showSnack('Removed from saved texts');
      }
      await _initPlayer(forceSource: _playerSource);
    } else {
      final label = await _askLabel();
      await SavedTextsService.save(text, label: label ?? '');
      if (mounted) {
        setState(() => _isSaved = true);
        _showSnack('Saved ⭐');
      }
      await _initPlayer(forceSource: _playerSource);
    }
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  Future<String?> _askLabel() async {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AppDialog(
        title: 'Add a label',
        subtitle: 'Optional — helps you find it later',
        child: AppTextField(
          controller: ctrl,
          hintText: 'e.g. "Business German", "Chapter 3"',
          autofocus: true,
          onSubmitted: (_) => Navigator.pop(ctx, ctrl.text.trim()),
        ),
        actions: [
          DialogButton(label: 'Skip', onTap: () => Navigator.pop(ctx, '')),
          DialogButton(
            label: 'Save',
            filled: true,
            onTap: () => Navigator.pop(ctx, ctrl.text.trim()),
          ),
        ],
      ),
    );
  }

  void _push(Widget screen) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => screen));

  void _startTraining() {
    final phrase = _phraseController.text.trim();
    if (phrase.isEmpty) return;
    TextHistoryService.record(phrase);
    _push(TrainingScreen(phrase: phrase));
  }

  void _openPhraseGenerator() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PhraseGeneratorScreen(onImport: _loadFromEntry),
      ),
    );
  }

  void _startFinalExam() {
    final phrase = _phraseController.text.trim();
    if (phrase.isEmpty) return;
    TextHistoryService.record(phrase);
    _push(FinalExamScreen(phrase: phrase));
  }

  void _openConversation() => _push(
    ConversationSetupScreen(initialPhrase: _phraseController.text.trim()),
  );

  void _openDictionary() => _push(const DictionaryScreen());

  void _openHistory() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TextHistoryScreen(onSelect: _loadFromEntry),
      ),
    );
    await _initPlayer(forceSource: _playerSource);
  }

  void _openSavedTexts() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SavedTextsScreen(onSelect: _loadFromEntry),
      ),
    );
    await _initPlayer(forceSource: _playerSource);
  }
  void _openStarredInterviewScreen() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StarredInterviewScreen(),
      ),
    );
    await _initPlayer(forceSource: _playerSource);
  }
  void _openExplain() {
    final phrase = _phraseController.text.trim();
    if (phrase.isEmpty) return;
    _push(PhraseExplainScreen(phrase: phrase, url: AppConfig.baseUrl));
  }

  void _openAiDiscussion() {
    final phrase = _phraseController.text.trim();
    if (phrase.isEmpty) return;
    _push(PhraseChatScreen(phrase: phrase));
  }
void _openStudyTracker() {
  Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => const StudyTrackerScreen()),
  );
}
  void _openShadowing() {
    final phrase = _phraseController.text.trim();
    if (phrase.isEmpty) return;
    _push(ShadowingFullPhraseScreen(
      phrase: phrase,
      langCode: AppConfig.learningLang,
    ));
  }

  void _loadFromEntry(String text) {
    setState(() {
      _phraseController.text = text;
      _editing = false;
    });
    _savePhrase(text);
  }

  void _onPhraseCommitted(String text) {
    setState(() {
      _phraseController.text = text;
      _editing = false;
    });
    _savePhrase(text);
  }

  void _showEditUrlDialog() {
    final ctrl = TextEditingController(text: AppConfig.baseUrl);
    showDialog(
      context: context,
      builder: (ctx) => AppDialog(
        title: 'Server URL',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppTextField(
              controller: ctrl,
              hintText: 'http://192.168.x.x:8080',
              autofocus: true,
              keyboardType: TextInputType.url,
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTokens.bgDeep,
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                border: Border.all(color: AppTokens.border),
              ),
              child: const Text(
                'Same WiFi:           http://192.168.x.x:8080\n'
                'Android emulator: http://10.0.2.2:8080\n'
                'iOS simulator:       http://localhost:8080',
                style: TextStyle(
                  fontSize: 11,
                  color: AppTokens.textMuted,
                  fontFamily: 'monospace',
                  height: 1.7,
                ),
              ),
            ),
          ],
        ),
        actions: [
          DialogButton(label: 'Cancel', onTap: () => Navigator.pop(ctx)),
          DialogButton(
            label: 'Save & Test',
            filled: true,
            onTap: () async {
              final url = ctrl.text.trim();
              if (url.isNotEmpty) {
                await AppConfig.saveUrl(url);
                if (ctx.mounted) Navigator.pop(ctx);
                _checkServer();
              }
            },
          ),
        ],
      ),
    );
  }

  void _showInterviewSheet(BuildContext context, List<String> selectedTexts) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => InterviewPromptSheet(selectedTexts: selectedTexts),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sentences = splitIntoSentences(_phraseController.text);
    final hasPhrase = _phraseController.text.trim().isNotEmpty;

    final displaySentences = _sentenceCountOverride != null
        ? splitIntoSentences(_phraseController.text)
        : sentences;

    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Header ────────────────────────────────────────────────
              _HomeHeader(
                onDictionaryTap: _openDictionary,
                learningLang: _learningLang,
                onLangToggle: _toggleLearningLang,
              ),
              const SizedBox(height: 16),

              // ── Server status ──────────────────────────────────────────
              ServerStatusBanner(
                serverOnline: _serverOnline,
                onTap: _checkServer,
                onOpenAiSettings: _openAiSettings,
                onEditUrl: _showEditUrlDialog,
              ),
              const SizedBox(height: 12),

              // ── Tools grid ────────────────────────────────────────────
              _ToolsGrid(
                enabled: const {
                  AppTool.interviewQuestion,
                  AppTool.wordCoach,
                  AppTool.translator,
                  AppTool.history,
                  AppTool.savedTexts,
                  AppTool.dictionary,
                  AppTool.howToSay,
                  AppTool.rollenSpiel,
                  AppTool.pdfConvertor,
                  AppTool.phraseBuilder,
                  AppTool.sentenceChecker,
                  AppTool.versant,
                  AppTool.starredInterview,
                  // AppTool.conversationWithVideoRecord,
                },
                onTap: (tool) {
                  switch (tool) {
                    case AppTool.conversationWithVideoRecord:
                      _openConversationRecordScreen();

                    case AppTool.versant:
                      _openVersant();
                    case AppTool.sentenceChecker:
                      _openSentenceChecker();
                    case AppTool.pdfConvertor:
                      _openPdfConvertor();
                    case AppTool.phraseBuilder:
                      _openPhraseBuilder();
                    case AppTool.howToSay:
                      _openHowToSay();
                    case AppTool.interviewQuestion:
                      _openInterviewQuestion();
                    case AppTool.wordCoach:
                      _push(const WordCoachScreen());
                    case AppTool.translator:
                      _push(const TranslatorScreen());
                    case AppTool.history:
                      _openHistory();
                    case AppTool.starredInterview:
                      _openStarredInterviewScreen();
                    case AppTool.savedTexts:
                      _openSavedTexts();
                    case AppTool.dictionary:
                      _openDictionary();
                    case AppTool.rollenSpiel:
                      _openRollenSpiel();
                    case AppTool.grammarCheck:
                    case AppTool.pronunciation:
                    case AppTool.flashcards:
                    case AppTool.notes:
                    case AppTool.quiz:
                    case AppTool.streak:
                      break;
                  }
                },
              ),
              const SizedBox(height: 16),
              // ── Study tracker banner ───────────────────────────────────
              const StudyTrackerBanner(),
              const SizedBox(height: 12),

              // ── Phrase editor card ─────────────────────────────────────
              _PhraseEditorCard(
                initialText: _phraseController.text,
                isSaved: _isSaved,
                onToggleSaved: _toggleSaved,
                onExplain: _openExplain,
                onAiDiscussion: _openAiDiscussion,
                onAiInterviewPrompt: () {
                  final phrase = _phraseController.text.trim();
                  if (phrase.isEmpty) return;
                  _showInterviewSheet(context, [phrase]);
                },
                onCommit: _onPhraseCommitted,
                playerTotal: _playerEntries.length,
                playerIndex: _playerIndex,
                playerSource: _playerSource,
                onPlayerPrev: _playerPrev,
                onPlayerNext: _playerNext,
                onSwitchSource: _switchPlayerSource,
                sentenceCountOverride: _sentenceCountOverride,
                onSentenceCountChanged: _saveSentenceCount,
                serverOnline: _serverOnline ?? false,
                learningLang: _learningLang,
                onTogglePhraseLang: _togglePhraseLang,
              ),

              if (hasPhrase) ...[
                const SizedBox(height: 12),
                SentenceInfo(sentences: displaySentences),
                const SizedBox(height: 6),
                SentenceChips(count: displaySentences.length),
              ],
              const SizedBox(height: 16),

              // ── Primary actions ────────────────────────────────────────
              GridView.extent(
                maxCrossAxisExtent: 130,
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 1.65,
                children: [
                  
                   PrimaryActionButton(
                    label: 'Study tracker',
                    icon: Icons.access_alarms_sharp,
                    color: AppTokens.accent,
                    onPressed:  _openStudyTracker ,
                    isPrimary: true,
                  ),
                  PrimaryActionButton(
                    label: 'Start Training',
                    icon: Icons.play_arrow_rounded,
                    color: AppTokens.accent,
                    onPressed: hasPhrase ? _startTraining : null,
                    isPrimary: true,
                  ),
                  PrimaryActionButton(
                    label: 'Final Exam',
                    icon: Icons.emoji_events_rounded,
                    color: AppTokens.gold,
                    onPressed: hasPhrase ? _startFinalExam : null,
                  ),
                  PrimaryActionButton(
                    label: 'Daily Lesson',
                    icon: Icons.wb_sunny_rounded,
                    color: AppTokens.teal,
                    onPressed: _openDailyLesson,
                  ),
                  PrimaryActionButton(
                    label: 'Conversation',
                    icon: Icons.forum_rounded,
                    color: AppTokens.teal,
                    onPressed: _openConversation,
                  ),
                  PrimaryActionButton(
                    label: 'Generator',
                    icon: Icons.auto_awesome_rounded,
                    color: AppTokens.teal,
                    onPressed: _openPhraseGenerator,
                  ),
                  PrimaryActionButton(
                    label: 'YouTube Trainer',
                    icon: Icons.smart_display_rounded,
                    color: AppTokens.teal,
                    onPressed: _openYoutubeTrainerScreen,
                  ),
                  PrimaryActionButton(
                    label: 'Shadowing',
                    icon: Icons.mic_none_rounded,
                    color: const Color(0xFF6C63FF),
                    onPressed: hasPhrase ? _openShadowing : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tools Grid
// ─────────────────────────────────────────────────────────────────────────────

enum AppTool {
  starredInterview,
  conversationWithVideoRecord,
  sentenceChecker,
  phraseBuilder,
  pdfConvertor,
  wordCoach,
  translator,
  rollenSpiel,
  grammarCheck,
  versant,
  howToSay,
  pronunciation,
  interviewQuestion,
  flashcards,
  notes,
  quiz,
  streak,
  history,
  savedTexts,
  dictionary,
}

class _ToolsGrid extends StatelessWidget {
  const _ToolsGrid({
    required this.onTap,
    this.enabled = const {
      AppTool.wordCoach,
      AppTool.translator,
      AppTool.history,
      AppTool.savedTexts,
      AppTool.dictionary,
      AppTool.howToSay,
      AppTool.interviewQuestion,
    },
  });

  final ValueChanged<AppTool> onTap;
  final Set<AppTool> enabled;

  static const _tools = [
    (AppTool.conversationWithVideoRecord, 'Conv. + Video', Icons.video_call_rounded, AppTokens.textMuted),
        (
      AppTool.versant,
      'Vercant',
      Icons.volume_up_rounded,
      AppTokens.teal,
    ),
    (
      AppTool.starredInterview,
      'Starred Interview',
      Icons.star_rounded,
      AppTokens.gold,
    ),
    (
      AppTool.wordCoach,
      'Word Coach',
      Icons.fitness_center_rounded,
      AppTokens.accent,
    ),
    (AppTool.translator, 'Translator', Icons.translate_rounded, AppTokens.teal),
    (
      AppTool.interviewQuestion,
      'Interview Q',
      Icons.question_answer_rounded,
      AppTokens.teal,
    ),
    (
      AppTool.howToSay,
      'How to Say',
      Icons.volume_up_rounded,
      AppTokens.tealSoft,
    ),
    (
      AppTool.rollenSpiel,
      'Rollen Spiel',
      Icons.forum_rounded,
      AppTokens.orange,
    ),
    (AppTool.pdfConvertor, 'Expert PDF', Icons.forum_rounded, AppTokens.orange),
    (
      AppTool.phraseBuilder,
      'Phrase Builder',
      Icons.auto_awesome_rounded,
      AppTokens.orange,
    ),
    (
      AppTool.sentenceChecker,
      'Sentence Checker',
      Icons.check_rounded,
      AppTokens.blue,
    ),
    (AppTool.grammarCheck, 'Grammar', Icons.spellcheck_rounded, AppTokens.blue),
    (
      AppTool.pronunciation,
      'Pronounce',
      Icons.record_voice_over_rounded,
      AppTokens.teal,
    ),
    (AppTool.flashcards, 'Flashcards', Icons.style_rounded, AppTokens.gold),
    (AppTool.notes, 'Notes', Icons.edit_note_rounded, AppTokens.textSecondary),
    (AppTool.quiz, 'Quiz', Icons.quiz_rounded, AppTokens.orange),
    (
      AppTool.streak,
      'Streak',
      Icons.local_fire_department_rounded,
      AppTokens.danger,
    ),
    (AppTool.history, 'History', Icons.history_rounded, AppTokens.blue),
    (AppTool.savedTexts, 'Saved Texts', Icons.star_rounded, AppTokens.gold),
    (AppTool.dictionary, 'Dictionary', Icons.menu_book_rounded, AppTokens.gold),
  ];

  @override
  Widget build(BuildContext context) {
    final activeTools = _tools.where((t) => enabled.contains(t.$1)).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = constraints.maxWidth > 600 ? 4 : 3;
        return GridView.builder(
          padding: EdgeInsets.zero,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: activeTools.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: constraints.maxWidth / (crossAxisCount * 40),
          ),
          itemBuilder: (context, index) {
            final t = activeTools[index];
            return _ToolChip(
              label: t.$2,
              icon: t.$3,
              color: t.$4,
              onTap: () => onTap(t.$1),
            );
          },
        );
      },
    );
  }
}

class _ToolChip extends StatelessWidget {
  const _ToolChip({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          border: Border.all(color: color.withOpacity(0.22)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Primary action button
// ─────────────────────────────────────────────────────────────────────────────

class PrimaryActionButton extends StatelessWidget {
  const PrimaryActionButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.onPressed,
    this.outlined = false,
    this.isPrimary = false,
  });
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback? onPressed;
  final bool outlined;
  final bool isPrimary;

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null;
    final effectiveColor = disabled ? AppTokens.textMuted : color;

    return GestureDetector(
      onTap: onPressed,
      child: Container(
        decoration: BoxDecoration(
          color: isPrimary && !disabled
              ? color
              : disabled
              ? AppTokens.bgElevated
              : color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          border: Border.all(
            color: disabled
                ? AppTokens.border
                : isPrimary
                ? color
                : color.withOpacity(0.25),
          ),
        ),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 20,
              color: isPrimary && !disabled ? Colors.white : effectiveColor,
            ),
            const SizedBox(height: 5),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: isPrimary && !disabled ? Colors.white : effectiveColor,
                height: 1.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Home Header
// ─────────────────────────────────────────────────────────────────────────────

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({
    required this.onDictionaryTap,
    required this.learningLang,
    required this.onLangToggle,
  });
  final VoidCallback onDictionaryTap;
  final String learningLang;
  final VoidCallback onLangToggle;

  @override
  Widget build(BuildContext context) {
    final isDE = learningLang == 'de';
    final chipColor = isDE ? AppTokens.accent : AppTokens.teal;
    return Container(
      padding: const EdgeInsets.fromLTRB(0, 56, 0, 8),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [AppTokens.accent, Color(0xFF9B5CFF)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: AppTokens.accent.withOpacity(0.35),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: const Icon(
              Icons.psychology_rounded,
              color: Colors.white,
              size: 26,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Phrase Trainer',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: AppTokens.textPrimary,
                    letterSpacing: -0.3,
                  ),
                ),
                const Text(
                  'Memorize and master phrases',
                  style: TextStyle(
                    fontSize: 13,
                    color: AppTokens.textSecondary,
                    letterSpacing: 0.1,
                  ),
                ),
              ],
            ),
          ),
          GestureDetector(
            onTap: onLangToggle,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: chipColor.withOpacity(0.12),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: chipColor.withOpacity(0.35)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    isDE ? '🇩🇪' : '🇬🇧',
                    style: const TextStyle(fontSize: 14),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    isDE ? 'DE' : 'EN',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: chipColor,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.swap_horiz_rounded, size: 12, color: chipColor),
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          maunIconBtn(
            icon: Icons.menu_book_rounded,
            color: AppTokens.gold,
            onTap: onDictionaryTap,
            tooltip: 'My Dictionary',
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Phrase Editor Card
// ─────────────────────────────────────────────────────────────────────────────

class _PhraseEditorCard extends StatefulWidget {
  const _PhraseEditorCard({
    required this.initialText,
    required this.isSaved,
    required this.onToggleSaved,
    required this.onExplain,
    required this.onAiDiscussion,
    required this.onAiInterviewPrompt,
    required this.onCommit,
    required this.playerTotal,
    required this.playerIndex,
    required this.playerSource,
    required this.onPlayerPrev,
    required this.onPlayerNext,
    required this.onSwitchSource,
    required this.sentenceCountOverride,
    required this.onSentenceCountChanged,
    required this.serverOnline,
    required this.learningLang,
    required this.onTogglePhraseLang,
  });

  final String initialText;
  final bool isSaved;
  final VoidCallback onToggleSaved;
  final VoidCallback onExplain;
  final VoidCallback onAiDiscussion;
  final VoidCallback onAiInterviewPrompt;
  final ValueChanged<String> onCommit;
  final int playerTotal;
  final int playerIndex;
  final PlayerSource playerSource;
  final VoidCallback onPlayerPrev;
  final VoidCallback onPlayerNext;
  final ValueChanged<PlayerSource> onSwitchSource;
  final int? sentenceCountOverride;
  final ValueChanged<int?> onSentenceCountChanged;
  final bool serverOnline;
  final String learningLang;
  final Future<void> Function(String currentText) onTogglePhraseLang;

  @override
  State<_PhraseEditorCard> createState() => _PhraseEditorCardState();
}

class _PhraseEditorCardState extends State<_PhraseEditorCard> {
  late TextEditingController _ctrl;
  final FocusNode _focusNode = FocusNode();
  bool _expanded = false;

  final List<String> _undoStack = [];
  final List<String> _redoStack = [];
  static const _kMaxStack = 100;

  bool _showFindReplace = false;
  final TextEditingController _findCtrl = TextEditingController();
  final TextEditingController _replaceCtrl = TextEditingController();
  int _findMatchCount = 0;

  bool _aiReshaping = false;
  final TextEditingController _countCtrl = TextEditingController();

  bool _pairSwitching = false;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialText);
    _countCtrl.text = widget.sentenceCountOverride?.toString() ?? '';
  }

  @override
  void didUpdateWidget(_PhraseEditorCard old) {
    super.didUpdateWidget(old);
    if (old.initialText != widget.initialText) {
      _ctrl.text = widget.initialText;
      if (_expanded) {
        _focusNode.unfocus();
        setState(() {
          _expanded = false;
          _showFindReplace = false;
        });
      } else {
        setState(() {});
      }
    }
    if (old.sentenceCountOverride != widget.sentenceCountOverride) {
      _countCtrl.text = widget.sentenceCountOverride?.toString() ?? '';
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _findCtrl.dispose();
    _replaceCtrl.dispose();
    _countCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _open() {
    setState(() => _expanded = true);
    _focusNode.requestFocus();
    if (_undoStack.isEmpty) _undoStack.add(_ctrl.text);
  }

  void _newPhrase() {
    _pushUndo(_ctrl.text);
    _ctrl.clear();
    setState(() => _showFindReplace = false);
    _focusNode.requestFocus();
    widget.onCommit('');
  }

  void _close() {
    _focusNode.unfocus();
    setState(() {
      _expanded = false;
      _showFindReplace = false;
    });
    widget.onCommit(_ctrl.text);
  }

  void _pushUndo(String text) {
    if (_undoStack.isNotEmpty && _undoStack.last == text) return;
    _undoStack.add(text);
    if (_undoStack.length > _kMaxStack) _undoStack.removeAt(0);
    _redoStack.clear();
    setState(() {});
  }

  void _undo() {
    if (_undoStack.length < 2) return;
    _redoStack.add(_undoStack.removeLast());
    final text = _undoStack.last;
    final offset = _ctrl.selection.baseOffset.clamp(0, text.length);
    _ctrl.text = text;
    _ctrl.selection = TextSelection.collapsed(offset: offset);
    setState(() {});
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    final text = _redoStack.removeLast();
    _undoStack.add(text);
    final offset = _ctrl.selection.baseOffset.clamp(0, text.length);
    _ctrl.text = text;
    _ctrl.selection = TextSelection.collapsed(offset: offset);
    setState(() {});
  }

  void _updateFindCount() {
    final q = _findCtrl.text;
    if (q.isEmpty) {
      setState(() => _findMatchCount = 0);
      return;
    }
    final count = RegExp(
      RegExp.escape(q),
      caseSensitive: false,
    ).allMatches(_ctrl.text).length;
    setState(() => _findMatchCount = count);
  }

  void _replaceNext() {
    final q = _findCtrl.text;
    final r = _replaceCtrl.text;
    if (q.isEmpty) return;
    final match = RegExp(
      RegExp.escape(q),
      caseSensitive: false,
    ).firstMatch(_ctrl.text);
    if (match == null) return;
    _pushUndo(_ctrl.text);
    final newText = _ctrl.text.replaceRange(match.start, match.end, r);
    _ctrl.text = newText;
    _updateFindCount();
    widget.onCommit(newText);
  }

  void _replaceAll() {
    final q = _findCtrl.text;
    final r = _replaceCtrl.text;
    if (q.isEmpty) return;
    _pushUndo(_ctrl.text);
    final newText = _ctrl.text.replaceAll(
      RegExp(RegExp.escape(q), caseSensitive: false),
      r,
    );
    _ctrl.text = newText;
    _updateFindCount();
    widget.onCommit(newText);
  }

  Future<void> _aiReshape() async {
    final countText = _countCtrl.text.trim();
    final count = countText.isEmpty ? null : int.tryParse(countText);
    if (countText.isNotEmpty && (count == null || count < 1 || count > 99)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enter a number between 1 and 99, or leave blank for one block',
          ),
        ),
      );
      return;
    }
    if (!widget.serverOnline) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('AI server is offline')));
      return;
    }
    setState(() => _aiReshaping = true);
    try {
      _pushUndo(_ctrl.text);
      final result = await AiService.reshapeIntoSentences(_ctrl.text, count);
      if (!mounted) return;
      setState(() => _ctrl.text = result);
      widget.onSentenceCountChanged(count);
      widget.onCommit(result);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              count == null
                  ? 'Merged into one block ✓'
                  : 'Reshaped into $count sentence${count == 1 ? "" : "s"} ✓',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('AI reshape failed — try again')),
        );
      }
    } finally {
      if (mounted) setState(() => _aiReshaping = false);
    }
  }

  Future<void> _handlePairToggle() async {
    if (_pairSwitching) return;
    setState(() => _pairSwitching = true);
    try {
      await widget.onTogglePhraseLang(_ctrl.text);
    } finally {
      if (mounted) setState(() => _pairSwitching = false);
    }
  }

  Color get _playerColor => widget.playerSource == PlayerSource.saved
      ? AppTokens.gold
      : AppTokens.blue;
  bool get _hasEntries => widget.playerTotal > 0;

  String _wordCountLabel() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return '0 words · 0 chars';
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    return '$words words · ${text.length} chars';
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeInOutCubic,
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(
          color: _expanded ? AppTokens.borderFocus : AppTokens.border,
          width: _expanded ? 1.5 : 1,
        ),
        boxShadow: _expanded
            ? [
                BoxShadow(
                  color: AppTokens.accent.withOpacity(0.14),
                  blurRadius: 24,
                ),
              ]
            : [],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTopBar(),
          _buildPlayerBar(),
          if (!_expanded) _buildCollapsedPreview(),
          if (_expanded) ...[
            _buildEditorToolbar(),
            _buildTextField(),
            if (_showFindReplace) _buildFindReplace(),
            _buildAiReshapeBar(),
          ],
          Container(height: 1, color: AppTokens.border),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    final isDE = widget.learningLang == 'de';
    final otherFlag = isDE ? '🇬🇧' : '🇩🇪';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 0),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              'YOUR PHRASE',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: AppTokens.textMuted,
                letterSpacing: 1.2,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              maunIconBtn(
                icon: Icons.smart_toy_rounded,
                color: AppTokens.teal,
                onTap: widget.onAiDiscussion,
                tooltip: 'AI Discussion',
              ),
              const SizedBox(width: 2),
              maunIconBtn(
                icon: Icons.mic_rounded,
                color: AppTokens.teal,
                onTap: widget.onAiInterviewPrompt,
                tooltip: 'AI Interview Prompt',
              ),
              const SizedBox(width: 2),
              maunIconBtn(
                icon: Icons.chat_rounded,
                color: AppTokens.teal,
                onTap: widget.onAiDiscussion,
                tooltip: 'Discuss with AI',
              ),
              const SizedBox(width: 2),
              maunIconBtn(
                icon: Icons.translate_rounded,
                color: AppTokens.teal,
                onTap: widget.onExplain,
                tooltip: 'Explain in Arabic',
              ),
              const SizedBox(width: 2),
              _pairSwitching
                  ? const SizedBox(
                      width: 32,
                      height: 32,
                      child: Center(
                        child: SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppTokens.orange,
                          ),
                        ),
                      ),
                    )
                  : Tooltip(
                      message: isDE
                          ? 'Switch to English version'
                          : 'Switch to German version',
                      child: GestureDetector(
                        onTap: _handlePairToggle,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: AppTokens.orange.withOpacity(0.10),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: AppTokens.orange.withOpacity(0.30),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                otherFlag,
                                style: const TextStyle(fontSize: 12),
                              ),
                              const SizedBox(width: 3),
                              const Icon(
                                Icons.swap_horiz_rounded,
                                size: 13,
                                color: AppTokens.orange,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
              const SizedBox(width: 2),
              maunIconBtn(
                icon: widget.isSaved
                    ? Icons.star_rounded
                    : Icons.star_outline_rounded,
                color: widget.isSaved
                    ? AppTokens.gold
                    : AppTokens.textSecondary,
                onTap: widget.onToggleSaved,
                tooltip: widget.isSaved ? 'Remove from saved' : 'Save',
              ),
              const SizedBox(width: 2),
              if (_expanded)
                maunIconBtn(
                  icon: Icons.check_rounded,
                  color: AppTokens.accent,
                  onTap: _close,
                  tooltip: 'Done',
                )
              else
                maunIconBtn(
                  icon: Icons.edit_rounded,
                  color: AppTokens.textSecondary,
                  onTap: _open,
                  tooltip: 'Edit',
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCollapsedPreview() {
    final bool isEmpty = _ctrl.text.trim().isEmpty;

    return GestureDetector(
      onTap: isEmpty ? _open : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        child: isEmpty
            ? Text(
                'Tap to enter a phrase…',
                style: TextStyle(
                  color: AppTokens.textMuted,
                  fontSize: 15,
                  height: 1.6,
                ),
              )
            : TappableWordText(
                text: _ctrl.text,
                style: const TextStyle(
                  fontSize: 16,
                  color: AppTokens.textPrimary,
                  height: 1.5,
                ),
              ),
      ),
    );
  }

  Widget _buildEditorToolbar() {
    final canUndo = _undoStack.length >= 2;
    final canRedo = _redoStack.isNotEmpty;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppTokens.border)),
      ),
      child: Row(
        children: [
          ToolbarBtn(
            icon: Icons.undo_rounded,
            label: 'Undo',
            enabled: canUndo,
            onTap: canUndo ? _undo : null,
          ),
          ToolbarBtn(
            icon: Icons.redo_rounded,
            label: 'Redo',
            enabled: canRedo,
            onTap: canRedo ? _redo : null,
          ),
          Container(
            width: 1,
            height: 20,
            color: AppTokens.border,
            margin: const EdgeInsets.symmetric(horizontal: 6),
          ),
          ToolbarBtn(
            icon: Icons.find_replace_rounded,
            label: 'Find & Replace',
            enabled: true,
            active: _showFindReplace,
            onTap: () => setState(() => _showFindReplace = !_showFindReplace),
          ),
          Container(
            width: 1,
            height: 20,
            color: AppTokens.border,
            margin: const EdgeInsets.symmetric(horizontal: 6),
          ),
          // ← NEW
          ToolbarBtn(
            icon: Icons.add_rounded,
            label: 'New',
            enabled: true,
            onTap: _newPhrase,
          ),
          Container(
            width: 1,
            height: 20,
            color: AppTokens.border,
            margin: const EdgeInsets.symmetric(horizontal: 6),
          ),
          Expanded(
            child: Text(
              _wordCountLabel(),
              style: const TextStyle(fontSize: 11, color: AppTokens.textMuted),
              textAlign: TextAlign.right,
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  Widget _buildTextField() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: TextField(
        controller: _ctrl,
        focusNode: _focusNode,
        maxLines: null,
        minLines: 5,
        style: const TextStyle(
          color: AppTokens.textPrimary,
          fontSize: 15,
          height: 1.6,
        ),
        decoration: const InputDecoration(
          contentPadding: EdgeInsets.fromLTRB(14, 12, 14, 12),
          border: InputBorder.none,
          hintText: 'Type or paste your phrase…',
          hintStyle: TextStyle(color: AppTokens.textMuted),
        ),
        onChanged: (val) {
          _pushUndo(val);
          setState(() {});
        },
      ),
    );
  }

  Widget _buildFindReplace() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: const BoxDecoration(
        color: AppTokens.bgElevated,
        border: Border(
          top: BorderSide(color: AppTokens.border),
          bottom: BorderSide(color: AppTokens.border),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'FIND & REPLACE',
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w700,
              color: AppTokens.textMuted,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: CompactTextField(
                  controller: _findCtrl,
                  hint: 'Find…',
                  onChanged: (_) => _updateFindCount(),
                ),
              ),
              const SizedBox(width: 8),
              if (_findCtrl.text.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: _findMatchCount > 0
                        ? AppTokens.accent.withOpacity(0.15)
                        : AppTokens.danger.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    _findMatchCount == 0
                        ? 'No matches'
                        : '$_findMatchCount match${_findMatchCount == 1 ? "" : "es"}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: _findMatchCount > 0
                          ? AppTokens.accent
                          : AppTokens.danger,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: CompactTextField(
                  controller: _replaceCtrl,
                  hint: 'Replace with…',
                ),
              ),
              const SizedBox(width: 8),
              SmallActionBtn(
                label: 'Next',
                color: AppTokens.accent,
                enabled: _findMatchCount > 0,
                onTap: _findMatchCount > 0 ? _replaceNext : null,
              ),
              const SizedBox(width: 6),
              SmallActionBtn(
                label: 'All',
                color: AppTokens.orange,
                enabled: _findMatchCount > 0,
                onTap: _findMatchCount > 0 ? _replaceAll : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAiReshapeBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppTokens.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: AppTokens.teal.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: const Icon(
                  Icons.auto_fix_high_rounded,
                  color: AppTokens.teal,
                  size: 14,
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'AI Sentence Control',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTokens.textPrimary,
                ),
              ),
              const Spacer(),
              if (widget.sentenceCountOverride != null)
                GestureDetector(
                  onTap: () {
                    widget.onSentenceCountChanged(null);
                    _countCtrl.clear();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppTokens.teal.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: AppTokens.teal.withOpacity(0.3),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${widget.sentenceCountOverride} sentences active',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: AppTokens.teal,
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.close_rounded,
                          size: 11,
                          color: AppTokens.teal,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Set how many sentences the AI should split this text into, or leave blank to merge into one block.',
            style: TextStyle(
              fontSize: 11,
              color: AppTokens.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              SizedBox(
                width: 80,
                child: CompactTextField(
                  controller: _countCtrl,
                  hint: '1–99',
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (v) {
                    final n = int.tryParse(v);
                    widget.onSentenceCountChanged(n);
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: ElevatedButton.icon(
                    onPressed: _aiReshaping ? null : _aiReshape,
                    icon: _aiReshaping
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.auto_fix_high_rounded, size: 16),
                    label: Text(
                      _aiReshaping ? 'Reshaping…' : 'Reshape with AI',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTokens.teal.withOpacity(0.15),
                      foregroundColor: AppTokens.teal,
                      elevation: 0,
                      side: BorderSide(color: AppTokens.teal.withOpacity(0.3)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPlayerBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 2, 10),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => widget.onSwitchSource(
              widget.playerSource == PlayerSource.saved
                  ? PlayerSource.history
                  : PlayerSource.saved,
            ),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: _playerColor.withOpacity(0.1),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: _playerColor.withOpacity(0.3)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    widget.playerSource == PlayerSource.saved
                        ? Icons.star_rounded
                        : Icons.history_rounded,
                    size: 12,
                    color: _playerColor,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    widget.playerSource == PlayerSource.saved
                        ? 'Saved'
                        : 'History',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: _playerColor,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.swap_horiz_rounded, size: 12, color: _playerColor),
                ],
              ),
            ),
          ),
          const Spacer(),
          PlayerNavBtn(
            icon: Icons.skip_previous_rounded,
            enabled: _hasEntries && widget.playerIndex > 0,
            color: _playerColor,
            onTap: (_hasEntries && widget.playerIndex > 0)
                ? widget.onPlayerPrev
                : null,
          ),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 4),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: _hasEntries
                  ? _playerColor.withOpacity(0.1)
                  : AppTokens.bgElevated,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              _hasEntries
                  ? '${widget.playerIndex + 1} / ${widget.playerTotal}'
                  : '— / —',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: _hasEntries ? _playerColor : AppTokens.textMuted,
              ),
            ),
          ),
          PlayerNavBtn(
            icon: Icons.skip_next_rounded,
            enabled: _hasEntries && widget.playerIndex < widget.playerTotal - 1,
            color: _playerColor,
            onTap: (_hasEntries && widget.playerIndex < widget.playerTotal - 1)
                ? widget.onPlayerNext
                : null,
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// EntryCard
// ─────────────────────────────────────────────────────────────────────────────

class EntryCard extends StatelessWidget {
  const EntryCard({
    required this.entry,
    required this.accentColor,
    required this.onTap,
    this.onStar,
    this.onEditLabel,
    this.showStar = false,
  });

  final TextEntry entry;
  final Color accentColor;
  final VoidCallback onTap;
  final VoidCallback? onStar;
  final VoidCallback? onEditLabel;
  final bool showStar;

  @override
  Widget build(BuildContext context) {
    final hasLabel = entry.label.isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: AppTokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AppTokens.radiusMd),
            ),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 3,
                    height: 40,
                    margin: const EdgeInsets.only(right: 12, top: 2),
                    decoration: BoxDecoration(
                      color: accentColor,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (hasLabel) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: accentColor.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              entry.label,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: accentColor,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                          const SizedBox(height: 5),
                        ],
                        Text(
                          entry.text,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTokens.textPrimary,
                            fontSize: 14,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          _formatDate(entry.createdAt),
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppTokens.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    children: [
                      if (showStar && onStar != null)
                        maunIconBtn(
                          icon: Icons.star_outline_rounded,
                          color: AppTokens.gold,
                          onTap: onStar!,
                          tooltip: 'Save',
                        ),
                      if (!showStar && onEditLabel != null)
                        maunIconBtn(
                          icon: Icons.label_outline_rounded,
                          color: AppTokens.textSecondary,
                          onTap: onEditLabel!,
                          tooltip: 'Edit label',
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Container(height: 1, color: AppTokens.border),
          InkWell(
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(AppTokens.radiusMd),
            ),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(
                children: [
                  Icon(Icons.input_rounded, size: 14, color: accentColor),
                  const SizedBox(width: 6),
                  Text(
                    'Load into text bar',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: accentColor,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 11,
                    color: accentColor.withOpacity(0.5),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${dt.day}/${dt.month}/${dt.year}';
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared helpers
// ─────────────────────────────────────────────────────────────────────────────

Future<bool> confirmDelete(BuildContext context, String message) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AppDialog(
      title: message,
      child: const Text(
        'This cannot be undone.',
        style: TextStyle(color: AppTokens.textSecondary, fontSize: 14),
      ),
      actions: [
        DialogButton(label: 'Cancel', onTap: () => Navigator.pop(ctx, false)),
        DialogButton(
          label: 'Delete',
          filled: true,
          onTap: () => Navigator.pop(ctx, true),
        ),
      ],
    ),
  );
  return result ?? false;
}