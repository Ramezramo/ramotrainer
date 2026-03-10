import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:ramotrainer/mainpagewidgetssection2.dart';
import 'package:ramotrainer/serverstatus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'conversation_screen.dart';
import 'dictionary_service.dart';
import 'phrase_explain_screen.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Entry point
// ─────────────────────────────────────────────────────────────────────────────

void main() => runApp(const PhraseTrainerApp());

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
// App Loader
// ─────────────────────────────────────────────────────────────────────────────

class _AppLoader extends StatefulWidget {
  const _AppLoader();
  @override
  State<_AppLoader> createState() => _AppLoaderState();
}

class _AppLoaderState extends State<_AppLoader> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    await AppConfig.loadSavedUrl();
    if (mounted) setState(() => _ready = true);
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
    return const HomeScreen();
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

  static const _kSentenceCountKey = 'sentence_count_override';

  final _phraseController = TextEditingController();
  bool _editing = false;
  bool? _serverOnline;
  bool _isSaved = false;
  int? _sentenceCountOverride;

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

  Future<void> _loadSentenceCount() async {
    final prefs = await SharedPreferences.getInstance();
    final val = prefs.getInt(_kSentenceCountKey);
    if (mounted) setState(() => _sentenceCountOverride = val);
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
    if (mounted) {
      setState(() {
        _phraseController.text = (saved != null && saved.isNotEmpty)
            ? saved
            : kDefaultPhrase;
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
      builder: (ctx) => _AppDialog(
        title: 'Add a label',
        subtitle: 'Optional — helps you find it later',
        child: _AppTextField(
          controller: ctrl,
          hintText: 'e.g. "Business German", "Chapter 3"',
          autofocus: true,
          onSubmitted: (_) => Navigator.pop(ctx, ctrl.text.trim()),
        ),
        actions: [
          _DialogButton(label: 'Skip', onTap: () => Navigator.pop(ctx, '')),
          _DialogButton(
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

  void _openExplain() {
    final phrase = _phraseController.text.trim();
    if (phrase.isEmpty) return;
    _push(PhraseExplainScreen(phrase: phrase, url: AppConfig.baseUrl));
  }

  void _loadFromEntry(String text) {
    setState(() {
      _phraseController.text = text;
      _editing = false;
    });
    _savePhrase(text);
  }

  /// Called by _PhraseEditorCard both on close AND immediately after AI reshape.
  /// The setState here is what makes SentenceInfo / SentenceChips update in real time.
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
      builder: (ctx) => _AppDialog(
        title: 'Server URL',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _AppTextField(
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
          _DialogButton(label: 'Cancel', onTap: () => Navigator.pop(ctx)),
          _DialogButton(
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

  @override
  Widget build(BuildContext context) {
    // Always split the actual current text (updated after AI reshape via onCommit)
    final sentences = splitIntoSentences(_phraseController.text);
    final hasPhrase = _phraseController.text.trim().isNotEmpty;

    // If user has set a sentence count override, show that number in the UI
    // instead of the natural split count. The actual text is already reshaped
    // by the AI to match that count, so training will use the correct sentences.
    final displayCount = _sentenceCountOverride ?? sentences.length;
    final displaySentences = _sentenceCountOverride != null
        ? splitIntoSentences(
            _phraseController.text,
          ) // re-split the reshaped text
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
              // ── Header ──────────────────────────────────────────────────
              _HomeHeader(onDictionaryTap: _openDictionary),
              const SizedBox(height: 16),

              // ── Server status ────────────────────────────────────────────
              ServerStatusBanner(
                serverOnline: _serverOnline,
                onTap: _checkServer,
                onEditUrl: _showEditUrlDialog,
              ),
              const SizedBox(height: 20),

              // ── Phrase editor card (inline expand) ─────────────────────
              _PhraseEditorCard(
                initialText: _phraseController.text,
                isSaved: _isSaved,
                onToggleSaved: _toggleSaved,
                onExplain: _openExplain,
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
              ),

              if (hasPhrase) ...[
                const SizedBox(height: 12),
                // Use the actual sentences from reshaped text
                SentenceInfo(sentences: displaySentences),
                const SizedBox(height: 6),
                SentenceChips(count: displaySentences.length),
              ],
              const SizedBox(height: 24),
              // ── Primary actions ──────────────────────────────────────────
              _PrimaryActionButton(
                label: 'Start Training',
                icon: Icons.play_arrow_rounded,
                color: AppTokens.accent,
                onPressed: hasPhrase ? _startTraining : null,
              ),
              const SizedBox(height: 10),
              _PrimaryActionButton(
                label: 'Final Exam',
                icon: Icons.emoji_events_rounded,
                color: AppTokens.gold,
                onPressed: hasPhrase ? _startFinalExam : null,
                outlined: true,
              ),
              const SizedBox(height: 10),
              _PrimaryActionButton(
                label: 'Conversation Practice',
                icon: Icons.forum_rounded,
                color: AppTokens.teal,
                onPressed: _openConversation,
                outlined: true,
              ),

              const SizedBox(height: 28),

              // ── My Texts section ─────────────────────────────────────────
              _SectionLabel(label: 'My Texts'),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _StorageTile(
                      label: 'History',
                      icon: Icons.history_rounded,
                      color: AppTokens.blue,
                      onPressed: _openHistory,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _StorageTile(
                      label: 'Saved Texts',
                      icon: Icons.star_rounded,
                      color: AppTokens.gold,
                      onPressed: _openSavedTexts,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _PrimaryActionButton(
                label: 'My Dictionary',
                icon: Icons.menu_book_rounded,
                color: AppTokens.gold,
                onPressed: _openDictionary,
                outlined: true,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Home Header
// ─────────────────────────────────────────────────────────────────────────────

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({required this.onDictionaryTap});
  final VoidCallback onDictionaryTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(0, 56, 0, 8),
      child: Row(
        children: [
          // Logo mark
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
// Phrase Editor Card  (StatefulWidget — inline expand with undo/redo/find-replace/AI)
// ─────────────────────────────────────────────────────────────────────────────

class _PhraseEditorCard extends StatefulWidget {
  const _PhraseEditorCard({
    required this.initialText,
    required this.isSaved,
    required this.onToggleSaved,
    required this.onExplain,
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
  });

  final String initialText;
  final bool isSaved;
  final VoidCallback onToggleSaved;
  final VoidCallback onExplain;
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

  @override
  State<_PhraseEditorCard> createState() => _PhraseEditorCardState();
}

class _PhraseEditorCardState extends State<_PhraseEditorCard> {
  late TextEditingController _ctrl;
  final FocusNode _focusNode = FocusNode();
  bool _expanded = false;

  // Undo/redo stacks
  final List<String> _undoStack = [];
  final List<String> _redoStack = [];
  static const _kMaxStack = 100;

  // Find & replace
  bool _showFindReplace = false;
  final TextEditingController _findCtrl = TextEditingController();
  final TextEditingController _replaceCtrl = TextEditingController();
  int _findMatchCount = 0;

  // AI sentence reshape
  bool _aiReshaping = false;
  final TextEditingController _countCtrl = TextEditingController();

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

  // ── Expand / collapse ──────────────────────────────────────────────────────

  void _open() {
    setState(() => _expanded = true);
    _focusNode.requestFocus();
    if (_undoStack.isEmpty) _undoStack.add(_ctrl.text);
  }

  void _close() {
    _focusNode.unfocus();
    setState(() {
      _expanded = false;
      _showFindReplace = false;
    });
    widget.onCommit(_ctrl.text);
  }

  // ── Undo / Redo ────────────────────────────────────────────────────────────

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

  // ── Find & Replace ─────────────────────────────────────────────────────────

  void _updateFindCount() {
    final q = _findCtrl.text;
    if (q.isEmpty) {
      setState(() {
        _findMatchCount = 0;
      });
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

  // ── AI reshape ─────────────────────────────────────────────────────────────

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
      // Update local text field
      setState(() => _ctrl.text = result);
      // Notify parent IMMEDIATELY so sentence chips / info rebuild in HomeScreen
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
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('AI reshape failed — try again')),
        );
    } finally {
      if (mounted) setState(() => _aiReshaping = false);
    }
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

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

  // ── Build ──────────────────────────────────────────────────────────────────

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
          if (!_expanded) _buildCollapsedPreview(),
          if (_expanded) ...[
            _buildEditorToolbar(),
            _buildTextField(),
            if (_showFindReplace) _buildFindReplace(),
            _buildAiReshapeBar(),
          ],
          Container(height: 1, color: AppTokens.border),
          _buildPlayerBar(),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 0),
      child: Row(
        children: [
          const Text(
            'YOUR PHRASE',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: AppTokens.textMuted,
              letterSpacing: 1.2,
            ),
          ),
          const Spacer(),
          maunIconBtn(
            icon: Icons.translate_rounded,
            color: AppTokens.teal,
            onTap: widget.onExplain,
            tooltip: 'Explain in Arabic',
          ),
          maunIconBtn(
            icon: widget.isSaved
                ? Icons.star_rounded
                : Icons.star_outline_rounded,
            color: widget.isSaved ? AppTokens.gold : AppTokens.textSecondary,
            onTap: widget.onToggleSaved,
            tooltip: widget.isSaved ? 'Remove from saved' : 'Save',
          ),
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
    );
  }

  Widget _buildCollapsedPreview() {
    return GestureDetector(
      onTap: _open,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
        child: Text(
          _ctrl.text.isEmpty ? 'Tap to enter a phrase…' : _ctrl.text,
          maxLines: 6,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: _ctrl.text.isEmpty
                ? AppTokens.textMuted
                : AppTokens.textPrimary,
            fontSize: 15,
            height: 1.6,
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
          _ToolbarBtn(
            icon: Icons.undo_rounded,
            label: 'Undo',
            enabled: canUndo,
            onTap: canUndo ? _undo : null,
          ),
          _ToolbarBtn(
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
          _ToolbarBtn(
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
                child: _CompactTextField(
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
                child: _CompactTextField(
                  controller: _replaceCtrl,
                  hint: 'Replace with…',
                ),
              ),
              const SizedBox(width: 8),
              _SmallActionBtn(
                label: 'Next',
                color: AppTokens.accent,
                enabled: _findMatchCount > 0,
                onTap: _findMatchCount > 0 ? _replaceNext : null,
              ),
              const SizedBox(width: 6),
              _SmallActionBtn(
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
                child: _CompactTextField(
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
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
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
          _PlayerNavBtn(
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
          _PlayerNavBtn(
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
// Toolbar button
// ─────────────────────────────────────────────────────────────────────────────

class _ToolbarBtn extends StatelessWidget {
  const _ToolbarBtn({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
    this.active = false,
  });
  final IconData icon;
  final String label;
  final bool enabled;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = active
        ? AppTokens.accent
        : enabled
        ? AppTokens.textSecondary
        : AppTokens.textMuted;
    return Tooltip(
      message: label,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: active
                ? AppTokens.accent.withOpacity(0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Icon(icon, size: 18, color: color),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Compact inline text field
// ─────────────────────────────────────────────────────────────────────────────

class _CompactTextField extends StatelessWidget {
  const _CompactTextField({
    required this.controller,
    required this.hint,
    this.onChanged,
    this.keyboardType,
    this.inputFormatters,
  });
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      style: const TextStyle(color: AppTokens.textPrimary, fontSize: 13),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: AppTokens.textMuted, fontSize: 13),
        filled: true,
        fillColor: AppTokens.bgInput,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          borderSide: const BorderSide(color: AppTokens.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          borderSide: const BorderSide(color: AppTokens.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          borderSide: const BorderSide(
            color: AppTokens.borderFocus,
            width: 1.5,
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Small action button (Replace Next / All)
// ─────────────────────────────────────────────────────────────────────────────

class _SmallActionBtn extends StatelessWidget {
  const _SmallActionBtn({
    required this.label,
    required this.color,
    required this.enabled,
    required this.onTap,
  });
  final String label;
  final Color color;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 34,
      child: ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: enabled
              ? color.withOpacity(0.14)
              : AppTokens.bgElevated,
          foregroundColor: enabled ? color : AppTokens.textMuted,
          elevation: 0,
          side: BorderSide(
            color: enabled ? color.withOpacity(0.35) : AppTokens.border,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        child: Text(label),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Section label
// ─────────────────────────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Expanded(child: Divider(color: AppTokens.border, height: 1)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: AppTokens.textMuted,
              letterSpacing: 1.5,
            ),
          ),
        ),
        const Expanded(child: Divider(color: AppTokens.border, height: 1)),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Primary action button
// ─────────────────────────────────────────────────────────────────────────────

class _PrimaryActionButton extends StatelessWidget {
  const _PrimaryActionButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.onPressed,
    this.outlined = false,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback? onPressed;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null;

    if (!outlined) {
      return SizedBox(
        width: double.infinity,
        height: 52,
        child: ElevatedButton.icon(
          onPressed: onPressed,
          icon: Icon(icon, size: 20),
          label: Text(
            label,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          style:
              ElevatedButton.styleFrom(
                backgroundColor: disabled ? AppTokens.bgElevated : color,
                foregroundColor: disabled ? AppTokens.textMuted : Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                ),
                shadowColor: color.withOpacity(0.4),
              ).copyWith(
                elevation: disabled
                    ? const WidgetStatePropertyAll(0)
                    : const WidgetStatePropertyAll(0),
              ),
        ),
      );
    }

    return SizedBox(
      width: double.infinity,
      height: 52,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 20),
        label: Text(
          label,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: disabled ? AppTokens.textMuted : color,
          side: BorderSide(
            color: disabled ? AppTokens.border : color.withOpacity(0.5),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Storage tile (History / Saved Texts)
// ─────────────────────────────────────────────────────────────────────────────

class _StorageTile extends StatelessWidget {
  const _StorageTile({
    required this.label,
    required this.icon,
    required this.color,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onPressed,
      child: Container(
        height: 72,
        decoration: BoxDecoration(
          color: AppTokens.bgCard,
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          border: Border.all(color: AppTokens.border),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: color.withOpacity(0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 10),
            Text(
              label,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppTokens.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Reusable small widgets
// ─────────────────────────────────────────────────────────────────────────────

class maunIconBtn extends StatelessWidget {
  const maunIconBtn({
    required this.icon,
    required this.color,
    required this.onTap,
    this.tooltip = '',
    this.size = 20,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final String tooltip;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(icon, color: color, size: size),
        ),
      ),
    );
  }
}

class _PlayerNavBtn extends StatelessWidget {
  const _PlayerNavBtn({
    required this.icon,
    required this.enabled,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Icon(
          icon,
          size: 22,
          color: enabled ? color : AppTokens.textMuted,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// App Dialog & TextField
// ─────────────────────────────────────────────────────────────────────────────

class _AppDialog extends StatelessWidget {
  const _AppDialog({
    required this.title,
    required this.child,
    required this.actions,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final Widget child;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppTokens.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        side: const BorderSide(color: AppTokens.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppTokens.textPrimary,
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                subtitle!,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTokens.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: 18),
            child,
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children:
                  actions.expand((w) => [w, const SizedBox(width: 8)]).toList()
                    ..removeLast(),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppTextField extends StatelessWidget {
  const _AppTextField({
    required this.controller,
    this.hintText = '',
    this.autofocus = false,
    this.keyboardType,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hintText;
  final bool autofocus;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      autofocus: autofocus,
      keyboardType: keyboardType,
      onSubmitted: onSubmitted,
      style: const TextStyle(color: AppTokens.textPrimary, fontSize: 14),
      decoration: InputDecoration(
        hintText: hintText,
        hintStyle: const TextStyle(color: AppTokens.textMuted),
        filled: true,
        fillColor: AppTokens.bgInput,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          borderSide: const BorderSide(color: AppTokens.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          borderSide: const BorderSide(color: AppTokens.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          borderSide: const BorderSide(
            color: AppTokens.borderFocus,
            width: 1.5,
          ),
        ),
      ),
    );
  }
}

class _DialogButton extends StatelessWidget {
  const _DialogButton({
    required this.label,
    required this.onTap,
    this.filled = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    if (filled) {
      return FilledButton(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: AppTokens.accent,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        ),
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      );
    }
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: AppTokens.textSecondary,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      ),
      child: Text(label),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Text History Screen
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
  bool _selecting = false;
  final Set<String> _selectedIds = {};

  // ── Search ──────────────────────────────────────────────────────────────────
  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';

  List<TextEntry> get _filteredEntries {
    if (_searchQuery.isEmpty) return _entries;
    final q = _searchQuery.toLowerCase();
    return _entries.where((e) => e.text.toLowerCase().contains(q)).toList();
  }
  // ────────────────────────────────────────────────────────────────────────────

  bool get _allSelected =>
      _entries.isNotEmpty && _selectedIds.length == _entries.length;

  @override
  void initState() {
    super.initState();
    _load();
    _searchCtrl.addListener(() {
      setState(() => _searchQuery = _searchCtrl.text.trim());
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final entries = await TextHistoryService.load();
    if (mounted)
      setState(() {
        _entries = entries;
        _loading = false;
      });
  }

  void _enterSelectMode() => setState(() {
    _selecting = true;
    _selectedIds.clear();
  });
  void _exitSelectMode() => setState(() {
    _selecting = false;
    _selectedIds.clear();
  });

  void _toggleSelect(String id) => setState(() {
    if (_selectedIds.contains(id))
      _selectedIds.remove(id);
    else
      _selectedIds.add(id);
  });

  void _toggleSelectAll() => setState(() {
    if (_allSelected)
      _selectedIds.clear();
    else
      _selectedIds.addAll(_entries.map((e) => e.id));
  });

  Future<void> _copySelected() async {
    final texts = _entries
        .where((e) => _selectedIds.contains(e.id))
        .map((e) => e.text)
        .join('\n');
    await Clipboard.setData(ClipboardData(text: texts));
    if (!mounted) return;
    _snack(
      '${_selectedIds.length} text${_selectedIds.length == 1 ? '' : 's'} copied',
    );
  }

  Future<void> _copyAll() async {
    await Clipboard.setData(
      ClipboardData(text: _entries.map((e) => e.text).join('\n')),
    );
    if (!mounted) return;
    _snack('All ${_entries.length} texts copied');
  }

  Future<void> _delete(String id) async {
    await TextHistoryService.delete(id);
    setState(() {
      _entries.removeWhere((e) => e.id == id);
      _selectedIds.remove(id);
    });
  }

  Future<void> _deleteSelected() async {
    final confirmed = await _confirmDelete(
      context,
      'Delete ${_selectedIds.length} entries?',
    );
    if (!confirmed) return;
    for (final id in List<String>.from(_selectedIds))
      await TextHistoryService.delete(id);
    setState(() {
      _entries.removeWhere((e) => _selectedIds.contains(e.id));
      _selectedIds.clear();
      _selecting = false;
    });
  }

  Future<void> _clearAll() async {
    final confirmed = await _confirmDelete(context, 'Clear all history?');
    if (!confirmed) return;
    await TextHistoryService.clear();
    if (mounted)
      setState(() {
        _entries = [];
        _selectedIds.clear();
        _selecting = false;
      });
  }

  Future<void> _saveToImportant(TextEntry entry) async {
    final already = await SavedTextsService.isSaved(entry.text);
    if (already) {
      _snack('Already in saved texts');
      return;
    }
    await SavedTextsService.save(entry.text);
    _snack('Saved ⭐');
  }

  Future<void> _saveSelectedToImportant() async {
    final selected = _entries
        .where((e) => _selectedIds.contains(e.id))
        .toList();
    int count = 0;
    for (final e in selected) {
      if (!await SavedTextsService.isSaved(e.text)) {
        await SavedTextsService.save(e.text);
        count++;
      }
    }
    if (!mounted) return;
    final skipped = selected.length - count;
    _snack(
      count == 0
          ? 'All already saved'
          : skipped > 0
          ? '$count saved, $skipped already existed'
          : '$count saved ⭐',
    );
  }

  void _loadAndGoBack(TextEntry entry) {
    widget.onSelect(entry.text);
    Navigator.pop(context);
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  // ── Search bar widget ───────────────────────────────────────────────────────
  Widget _searchBar() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: TextField(
      controller: _searchCtrl,
      style: const TextStyle(fontSize: 14, color: AppTokens.textPrimary),
      decoration: InputDecoration(
        hintText: 'Search history…',
        hintStyle: const TextStyle(
          color: AppTokens.textSecondary,
          fontSize: 14,
        ),
        prefixIcon: const Icon(
          Icons.search_rounded,
          size: 18,
          color: AppTokens.textSecondary,
        ),
        suffixIcon: _searchQuery.isNotEmpty
            ? IconButton(
                icon: const Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: AppTokens.textSecondary,
                ),
                onPressed: () => _searchCtrl.clear(),
              )
            : null,
        filled: true,
        fillColor: AppTokens.bgCard,
        contentPadding: const EdgeInsets.symmetric(
          vertical: 10,
          horizontal: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppTokens.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppTokens.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppTokens.blue, width: 1.5),
        ),
      ),
    ),
  );
  // ────────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final displayed = _filteredEntries;

    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: _selecting ? _selectAppBar() : _normalAppBar(),
      bottomNavigationBar: _selecting ? _bottomBar() : null,
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(
                color: AppTokens.blue,
                strokeWidth: 2,
              ),
            )
          : Column(
              children: [
                if (!_selecting) _searchBar(),
                Expanded(
                  child: _entries.isEmpty
                      ? _EmptyState(
                          icon: Icons.history_rounded,
                          color: AppTokens.blue,
                          title: 'No history yet',
                          subtitle: 'Phrases you train with will appear here.',
                        )
                      : displayed.isEmpty
                      ? _EmptyState(
                          icon: Icons.search_off_rounded,
                          color: AppTokens.textSecondary,
                          title: 'No results',
                          subtitle: 'Try a different search term.',
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                          itemCount: displayed.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (ctx, i) {
                            final entry = displayed[i];
                            final isSelected = _selectedIds.contains(entry.id);
                            if (_selecting) {
                              return _SelectableCard(
                                entry: entry,
                                isSelected: isSelected,
                                onTap: () => _toggleSelect(entry.id),
                              );
                            }
                            return GestureDetector(
                              onLongPress: () {
                                _enterSelectMode();
                                _toggleSelect(entry.id);
                              },
                              child: _EntryCard(
                                entry: entry,
                                accentColor: AppTokens.blue,
                                onTap: () => _loadAndGoBack(entry),
                                onStar: () => _saveToImportant(entry),
                                showStar: true,
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }

  PreferredSizeWidget _normalAppBar() => AppBar(
    backgroundColor: AppTokens.bgCard,
    elevation: 0,
    surfaceTintColor: Colors.transparent,
    titleSpacing: 0,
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
            color: AppTokens.blue.withOpacity(0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Icon(
            Icons.history_rounded,
            color: AppTokens.blue,
            size: 16,
          ),
        ),
        const SizedBox(width: 10),
        const Text(
          'History',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: AppTokens.textPrimary,
          ),
        ),
      ],
    ),
    actions: [
      if (_entries.isNotEmpty) ...[
        _AppBarBtn(
          icon: Icons.copy_all_rounded,
          tooltip: 'Copy all',
          onTap: _copyAll,
        ),
        _AppBarBtn(
          icon: Icons.checklist_rounded,
          tooltip: 'Select',
          onTap: _enterSelectMode,
        ),
        _AppBarBtn(
          icon: Icons.delete_sweep_rounded,
          tooltip: 'Clear all',
          onTap: _clearAll,
        ),
      ],
    ],
    bottom: const PreferredSize(
      preferredSize: Size.fromHeight(1),
      child: Divider(height: 1, color: AppTokens.border),
    ),
  );

  PreferredSizeWidget _selectAppBar() => AppBar(
    backgroundColor: AppTokens.bgCard,
    elevation: 0,
    surfaceTintColor: Colors.transparent,
    leading: IconButton(
      icon: const Icon(Icons.close_rounded),
      color: AppTokens.textPrimary,
      onPressed: _exitSelectMode,
    ),
    title: Text(
      _selectedIds.isEmpty
          ? 'Select entries'
          : '${_selectedIds.length} selected',
      style: const TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w700,
        color: AppTokens.textPrimary,
      ),
    ),
    actions: [
      TextButton.icon(
        onPressed: _toggleSelectAll,
        icon: Icon(
          _allSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
          size: 16,
          color: AppTokens.accent,
        ),
        label: Text(
          _allSelected ? 'Deselect all' : 'Select all',
          style: const TextStyle(color: AppTokens.accent, fontSize: 13),
        ),
      ),
    ],
    bottom: const PreferredSize(
      preferredSize: Size.fromHeight(1),
      child: Divider(height: 1, color: AppTokens.border),
    ),
  );

  Widget _bottomBar() => SafeArea(
    child: Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: const BoxDecoration(
        color: AppTokens.bgCard,
        border: Border(top: BorderSide(color: AppTokens.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _BottomBarBtn(
              label: _selectedIds.isEmpty
                  ? 'Copy'
                  : 'Copy (${_selectedIds.length})',
              icon: Icons.copy_rounded,
              color: AppTokens.accent,
              onTap: _selectedIds.isEmpty ? null : _copySelected,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _BottomBarBtn(
              label: _selectedIds.isEmpty
                  ? 'Save'
                  : 'Save (${_selectedIds.length})',
              icon: Icons.star_rounded,
              color: AppTokens.gold,
              onTap: _selectedIds.isEmpty ? null : _saveSelectedToImportant,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _BottomBarBtn(
              label: _selectedIds.isEmpty
                  ? 'Delete'
                  : 'Delete (${_selectedIds.length})',
              icon: Icons.delete_rounded,
              color: AppTokens.danger,
              onTap: _selectedIds.isEmpty ? null : _deleteSelected,
            ),
          ),
        ],
      ),
    ),
  );
}
// ─────────────────────────────────────────────────────────────────────────────
// Saved Texts Screen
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
  bool _selecting = false;
  final Set<String> _selectedIds = {};

  // ── Search ──────────────────────────────────────────────────────────────────
  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';

  List<TextEntry> get _filteredEntries {
    if (_searchQuery.isEmpty) return _entries;
    final q = _searchQuery.toLowerCase();
    return _entries
        .where(
          (e) =>
              e.text.toLowerCase().contains(q) ||
              (e.label?.toLowerCase().contains(q) ?? false),
        )
        .toList();
  }
  // ────────────────────────────────────────────────────────────────────────────

  bool get _allSelected =>
      _entries.isNotEmpty && _selectedIds.length == _entries.length;

  @override
  void initState() {
    super.initState();
    _load();
    _searchCtrl.addListener(() {
      setState(() => _searchQuery = _searchCtrl.text.trim());
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final entries = await SavedTextsService.load();
    if (mounted)
      setState(() {
        _entries = entries;
        _loading = false;
      });
  }

  void _enterSelectMode() => setState(() {
    _selecting = true;
    _selectedIds.clear();
  });
  void _exitSelectMode() => setState(() {
    _selecting = false;
    _selectedIds.clear();
  });

  void _toggleSelect(String id) => setState(() {
    if (_selectedIds.contains(id))
      _selectedIds.remove(id);
    else
      _selectedIds.add(id);
  });

  void _toggleSelectAll() => setState(() {
    if (_allSelected)
      _selectedIds.clear();
    else
      _selectedIds.addAll(_entries.map((e) => e.id));
  });

  Future<void> _copySelected() async {
    final texts = _entries
        .where((e) => _selectedIds.contains(e.id))
        .map((e) => e.text)
        .join('\n');
    await Clipboard.setData(ClipboardData(text: texts));
    if (!mounted) return;
    _snack(
      '${_selectedIds.length} text${_selectedIds.length == 1 ? '' : 's'} copied',
    );
  }

  Future<void> _copyAll() async {
    await Clipboard.setData(
      ClipboardData(text: _entries.map((e) => e.text).join('\n')),
    );
    if (!mounted) return;
    _snack('All ${_entries.length} texts copied');
  }

  Future<void> _delete(String id) async {
    await SavedTextsService.delete(id);
    setState(() {
      _entries.removeWhere((e) => e.id == id);
      _selectedIds.remove(id);
    });
  }

  Future<void> _deleteSelected() async {
    final confirmed = await _confirmDelete(
      context,
      'Delete ${_selectedIds.length} saved texts?',
    );
    if (!confirmed) return;
    for (final id in List<String>.from(_selectedIds))
      await SavedTextsService.delete(id);
    setState(() {
      _entries.removeWhere((e) => _selectedIds.contains(e.id));
      _selectedIds.clear();
      _selecting = false;
    });
  }

  Future<void> _clearAll() async {
    final confirmed = await _confirmDelete(context, 'Remove all saved texts?');
    if (!confirmed) return;
    await SavedTextsService.clear();
    if (mounted)
      setState(() {
        _entries = [];
        _selectedIds.clear();
        _selecting = false;
      });
  }

  Future<void> _editLabel(TextEntry entry) async {
    final ctrl = TextEditingController(text: entry.label);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => _AppDialog(
        title: 'Edit label',
        child: _AppTextField(
          controller: ctrl,
          hintText: 'Label for this text',
          autofocus: true,
          onSubmitted: (_) => Navigator.pop(ctx, ctrl.text.trim()),
        ),
        actions: [
          _DialogButton(label: 'Cancel', onTap: () => Navigator.pop(ctx)),
          _DialogButton(
            label: 'Save',
            filled: true,
            onTap: () => Navigator.pop(ctx, ctrl.text.trim()),
          ),
        ],
      ),
    );
    if (result == null) return;
    await SavedTextsService.updateLabel(entry.id, result);
    final idx = _entries.indexWhere((e) => e.id == entry.id);
    if (idx != -1 && mounted)
      setState(() => _entries[idx] = _entries[idx].copyWith(label: result));
  }

  void _loadAndGoBack(TextEntry entry) {
    widget.onSelect(entry.text);
    Navigator.pop(context);
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  // ── Search bar widget ───────────────────────────────────────────────────────
  Widget _searchBar() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: TextField(
      controller: _searchCtrl,
      style: const TextStyle(fontSize: 14, color: AppTokens.textPrimary),
      decoration: InputDecoration(
        hintText: 'Search saved texts…',
        hintStyle: const TextStyle(
          color: AppTokens.textSecondary,
          fontSize: 14,
        ),
        prefixIcon: const Icon(
          Icons.search_rounded,
          size: 18,
          color: AppTokens.textSecondary,
        ),
        suffixIcon: _searchQuery.isNotEmpty
            ? IconButton(
                icon: const Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: AppTokens.textSecondary,
                ),
                onPressed: () => _searchCtrl.clear(),
              )
            : null,
        filled: true,
        fillColor: AppTokens.bgCard,
        contentPadding: const EdgeInsets.symmetric(
          vertical: 10,
          horizontal: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppTokens.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppTokens.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppTokens.gold, width: 1.5),
        ),
      ),
    ),
  );
  // ────────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final displayed = _filteredEntries;

    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: _selecting ? _selectAppBar() : _normalAppBar(),
      bottomNavigationBar: _selecting ? _bottomBar() : null,
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(
                color: AppTokens.gold,
                strokeWidth: 2,
              ),
            )
          : Column(
              children: [
                if (!_selecting) _searchBar(),
                Expanded(
                  child: _entries.isEmpty
                      ? _EmptyState(
                          icon: Icons.star_outline_rounded,
                          color: AppTokens.gold,
                          title: 'No saved texts yet',
                          subtitle:
                              'Tap ⭐ on the home screen or in history to save phrases here.',
                        )
                      : displayed.isEmpty
                      ? _EmptyState(
                          icon: Icons.search_off_rounded,
                          color: AppTokens.textSecondary,
                          title: 'No results',
                          subtitle: 'Try a different search term.',
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                          itemCount: displayed.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (ctx, i) {
                            final entry = displayed[i];
                            final isSelected = _selectedIds.contains(entry.id);
                            if (_selecting) {
                              return _SelectableCard(
                                entry: entry,
                                isSelected: isSelected,
                                onTap: () => _toggleSelect(entry.id),
                              );
                            }
                            return GestureDetector(
                              onLongPress: () {
                                _enterSelectMode();
                                _toggleSelect(entry.id);
                              },
                              child: _EntryCard(
                                entry: entry,
                                accentColor: AppTokens.gold,
                                onTap: () => _loadAndGoBack(entry),
                                onEditLabel: () => _editLabel(entry),
                                showStar: false,
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }

  PreferredSizeWidget _normalAppBar() => AppBar(
    backgroundColor: AppTokens.bgCard,
    elevation: 0,
    surfaceTintColor: Colors.transparent,
    titleSpacing: 0,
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
            color: AppTokens.gold.withOpacity(0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Icon(
            Icons.star_rounded,
            color: AppTokens.gold,
            size: 16,
          ),
        ),
        const SizedBox(width: 10),
        const Text(
          'Saved Texts',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: AppTokens.textPrimary,
          ),
        ),
      ],
    ),
    actions: [
      if (_entries.isNotEmpty) ...[
        _AppBarBtn(
          icon: Icons.copy_all_rounded,
          tooltip: 'Copy all',
          onTap: _copyAll,
        ),
        _AppBarBtn(
          icon: Icons.checklist_rounded,
          tooltip: 'Select',
          onTap: _enterSelectMode,
        ),
        _AppBarBtn(
          icon: Icons.delete_sweep_rounded,
          tooltip: 'Clear all',
          onTap: _clearAll,
        ),
      ],
    ],
    bottom: const PreferredSize(
      preferredSize: Size.fromHeight(1),
      child: Divider(height: 1, color: AppTokens.border),
    ),
  );

  PreferredSizeWidget _selectAppBar() => AppBar(
    backgroundColor: AppTokens.bgCard,
    elevation: 0,
    surfaceTintColor: Colors.transparent,
    leading: IconButton(
      icon: const Icon(Icons.close_rounded),
      color: AppTokens.textPrimary,
      onPressed: _exitSelectMode,
    ),
    title: Text(
      _selectedIds.isEmpty ? 'Select texts' : '${_selectedIds.length} selected',
      style: const TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w700,
        color: AppTokens.textPrimary,
      ),
    ),
    actions: [
      TextButton.icon(
        onPressed: _toggleSelectAll,
        icon: Icon(
          _allSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
          size: 16,
          color: AppTokens.gold,
        ),
        label: Text(
          _allSelected ? 'Deselect all' : 'Select all',
          style: const TextStyle(color: AppTokens.gold, fontSize: 13),
        ),
      ),
    ],
    bottom: const PreferredSize(
      preferredSize: Size.fromHeight(1),
      child: Divider(height: 1, color: AppTokens.border),
    ),
  );

  Widget _bottomBar() => SafeArea(
    child: Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: const BoxDecoration(
        color: AppTokens.bgCard,
        border: Border(top: BorderSide(color: AppTokens.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _BottomBarBtn(
              label: _selectedIds.isEmpty
                  ? 'Copy'
                  : 'Copy (${_selectedIds.length})',
              icon: Icons.copy_rounded,
              color: AppTokens.accent,
              onTap: _selectedIds.isEmpty ? null : _copySelected,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _BottomBarBtn(
              label: _selectedIds.isEmpty
                  ? 'Delete'
                  : 'Delete (${_selectedIds.length})',
              icon: Icons.delete_rounded,
              color: AppTokens.danger,
              onTap: _selectedIds.isEmpty ? null : _deleteSelected,
            ),
          ),
        ],
      ),
    ),
  );
}
// ─────────────────────────────────────────────────────────────────────────────
// Shared list item widgets
// ─────────────────────────────────────────────────────────────────────────────

class _EntryCard extends StatelessWidget {
  const _EntryCard({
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
          // ── Main content ──────────────────────────────────────────────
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
                  // Left accent line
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

          // ── Load button ───────────────────────────────────────────────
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

class _SelectableCard extends StatelessWidget {
  const _SelectableCard({
    required this.entry,
    required this.isSelected,
    required this.onTap,
  });

  final TextEntry entry;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      decoration: BoxDecoration(
        color: isSelected
            ? AppTokens.accent.withOpacity(0.08)
            : AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(
          color: isSelected ? AppTokens.accent : AppTokens.border,
          width: isSelected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 150),
                child: Icon(
                  isSelected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  key: ValueKey(isSelected),
                  color: isSelected ? AppTokens.accent : AppTokens.textMuted,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  entry.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isSelected
                        ? AppTokens.textPrimary
                        : AppTokens.textSecondary,
                    fontSize: 14,
                    height: 1.4,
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
// Empty state
// ─────────────────────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: color.withOpacity(0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 32),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppTokens.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                color: AppTokens.textSecondary,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// AppBar action button
// ─────────────────────────────────────────────────────────────────────────────

class _AppBarBtn extends StatelessWidget {
  const _AppBarBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(icon, size: 20),
      color: AppTokens.textSecondary,
      tooltip: tooltip,
      onPressed: onTap,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom bar button
// ─────────────────────────────────────────────────────────────────────────────

class _BottomBarBtn extends StatelessWidget {
  const _BottomBarBtn({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    return SizedBox(
      height: 44,
      child: ElevatedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 16),
        label: Text(
          label,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: disabled
              ? AppTokens.bgElevated
              : color.withOpacity(0.15),
          foregroundColor: disabled ? AppTokens.textMuted : color,
          elevation: 0,
          side: BorderSide(
            color: disabled ? AppTokens.border : color.withOpacity(0.3),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared helpers
// ─────────────────────────────────────────────────────────────────────────────

Future<bool> _confirmDelete(BuildContext context, String message) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => _AppDialog(
      title: message,
      child: const Text(
        'This cannot be undone.',
        style: TextStyle(color: AppTokens.textSecondary, fontSize: 14),
      ),
      actions: [
        _DialogButton(label: 'Cancel', onTap: () => Navigator.pop(ctx, false)),
        _DialogButton(
          label: 'Delete',
          filled: true,
          onTap: () => Navigator.pop(ctx, true),
        ),
      ],
    ),
  );
  return result ?? false;
}
