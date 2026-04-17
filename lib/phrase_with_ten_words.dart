// ─────────────────────────────────────────────────────────────────────────────
// phrase_builder_screen.dart
//
// Three-step screen:
//  Step 0 — Pick up to 10 words from saved dictionary (+ Randomize button)
//  Step 1 — AI generates a German example paragraph using all 10 words
//  Step 2 — User writes their own phrase; AI marks which words were used correctly
//
// Entry points:
//  • SavedTab AppBar: add
//      IconButton(
//        icon: const Icon(Icons.edit_note_rounded),
//        onPressed: () => Navigator.push(context,
//            MaterialPageRoute(builder: (_) => const PhraseBuilderScreen())),
//      )
//  • Main nav / drawer: add PhraseBuilderScreen() as a destination
// ─────────────────────────────────────────────────────────────────────────────

import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/dictionary_service.dart';
import 'package:ramotrainer/main_file_api_service.dart';
// import 'package:ramotrainer/dictionary_screen.dart'; // DictionaryService, DictionaryEntry

// ─────────────────────────────────────────────────────────────────────────────
// Internal data models
// ─────────────────────────────────────────────────────────────────────────────

class _WordResult {
  final String word;
  final bool used;
  final bool correct;
  final String? note;

  const _WordResult({
    required this.word,
    required this.used,
    required this.correct,
    this.note,
  });
}

class _MarkingResult {
  final List<_WordResult> words;
  final String overall;
  const _MarkingResult({required this.words, required this.overall});
}

// ─────────────────────────────────────────────────────────────────────────────
// Screen
// ─────────────────────────────────────────────────────────────────────────────

class PhraseBuilderScreen extends StatefulWidget {
  final ValueChanged<String>? onLoadPhrase;
  const PhraseBuilderScreen({super.key, this.onLoadPhrase});

  @override
  State<PhraseBuilderScreen> createState() => _PhraseBuilderScreenState();
}

class _PhraseBuilderScreenState extends State<PhraseBuilderScreen> {
  // Step: 0 = pick words, 1 = AI example, 2 = user turn
  int _step = 0;

  // Step 0
  List<DictionaryEntry> _allWords = [];
  final Set<String> _selected = {};
  bool _loadingWords = true;
  String _search = '';

  // Step 1
  String _aiExample = '';
  String _aiExampleAr = '';
  bool _generatingExample = false;
  String? _exampleError;

  // Step 2
  final TextEditingController _userInput = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  bool _marking = false;
  _MarkingResult? _markingResult;

  @override
  void initState() {
    super.initState();
    _loadWords();
  }
void _loadIntoEditor() {
  if (_aiExample.isEmpty) return;
  widget.onLoadPhrase?.call(_aiExample);
  Navigator.pop(context);
}
  @override
  void dispose() {
    _userInput.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  Future<void> _loadWords() async {
    final entries = await DictionaryService.loadDictionary();
    if (mounted) setState(() { _allWords = entries; _loadingWords = false; });
  }

  List<DictionaryEntry> get _filtered {
    if (_search.isEmpty) return _allWords;
    final q = _search.toLowerCase();
    return _allWords.where((e) =>
        e.word.toLowerCase().contains(q) ||
        e.arabicTranslation.contains(q)).toList();
  }

  List<DictionaryEntry> get _selectedEntries =>
      _allWords.where((e) => _selected.contains(e.word)).toList();

  void _toggleWord(String word) {
    setState(() {
      if (_selected.contains(word)) {
        _selected.remove(word);
      } else if (_selected.length < 10) {
        _selected.add(word);
      }
    });
  }

  void _randomize() {
    final pool = List<DictionaryEntry>.from(_allWords)..shuffle(Random());
    setState(() {
      _selected
        ..clear()
        ..addAll(pool.take(10).map((e) => e.word));
    });
  }

  Map<String, dynamic> _extractJson(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'```json\s*'), '')
        .replaceAll(RegExp(r'```\s*'), '')
        .trim();
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start == -1 || end == -1) throw Exception('No JSON found');
    return jsonDecode(cleaned.substring(start, end + 1)) as Map<String, dynamic>;
  }

  String _wordListStr() => _selectedEntries
      .map((e) => '${e.article != null ? "${e.article} " : ""}${e.word}')
      .join(', ');

  // ── Step 1: generate AI example ──────────────────────────────────────────

  Future<void> _generateExample() async {
    setState(() {
      _step = 1;
      _generatingExample = true;
      _aiExample = '';
      _aiExampleAr = '';
      _exampleError = null;
    });

    final isGerman = AppConfig.learningLang == 'de';
final targetLang = isGerman ? 'German' : 'English';
final prompt = '''
أنت مدرس ${isGerman ? 'ألماني' : 'إنجليزي'} بيكتب فقرة تعليمية للمتعلمين.

اكتب فقرة ${isGerman ? 'ألمانية' : 'إنجليزية'} قصيرة (3-5 جمل) تستخدم فيها الكلمات دي كلها:
${_wordListStr()}

ثم ترجمها للعربية.

قواعد:
- استخدم كل الكلمات بدون استثناء
- الأسلوب طبيعي ومنطقي ومترابط
${isGerman ? '- لو الكلمة اسم، استخدمها بالـ article الصح' : ''}

رد بـ JSON فقط (من غير markdown):
{"target":"الفقرة بالـ $targetLang","arabic":"الترجمة العربية"}
''';

    try {
      final raw = await AiService.ask(prompt);
      final json = _extractJson(raw);
      if (mounted) {
        setState(() {
          _aiExample = (json['target'] as String? ?? '').trim();
_aiExampleAr = (json['arabic'] as String? ?? '').trim();
          _generatingExample = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _exampleError = 'حصل خطأ. جرب تاني.';
          _generatingExample = false;
        });
      }
    }
  }

  // ── Step 2: mark user phrase ──────────────────────────────────────────────

  Future<void> _markPhrase() async {
    final text = _userInput.text.trim();
    if (text.isEmpty) return;

    setState(() { _marking = true; _markingResult = null; });
    _inputFocus.unfocus();

   final isGerman = AppConfig.learningLang == 'de';
final prompt = '''
أنت مدرس ${isGerman ? 'ألماني' : 'إنجليزي'} بيصحح فقرة طالب مصري.

الكلمات المطلوبة (${_selected.length} كلمة):
${_wordListStr()}

فقرة الطالب:
"$text"

لكل كلمة: هل الطالب استخدمها؟ صح ولا غلط؟
لو غلط أو مستخدمهاش: جملة بسيطة بالعامية المصرية تشرح المشكلة.
تعليق عام جملة أو جملتين بالعامية المصرية.

رد بـ JSON فقط (من غير markdown):
{"words":[{"word":"الكلمة","used":true,"correct":true,"note":null}],"overall":"التعليق العام"}
''';

    try {
      final raw = await AiService.ask(prompt);
      final json = _extractJson(raw);
      final wordResults = (json['words'] as List).map((w) => _WordResult(
        word: (w['word'] as String?) ?? '',
        used: (w['used'] as bool?) ?? false,
        correct: (w['correct'] as bool?) ?? false,
        note: w['note'] as String?,
      )).toList();

      if (mounted) {
        setState(() {
          _markingResult = _MarkingResult(
            words: wordResults,
            overall: (json['overall'] as String?) ?? '',
          );
          _marking = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _markingResult = _MarkingResult(
            words: [],
            overall: 'معلش، حصل خطأ في التصحيح. حاول تاني. 🙏',
          );
          _marking = false;
        });
      }
    }
  }

  void _reset() {
    setState(() {
      _step = 0;
      _selected.clear();
      _aiExample = '';
      _aiExampleAr = '';
      _exampleError = null;
      _userInput.clear();
      _markingResult = null;
      _marking = false;
      _search = '';
    });
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.bgElevated,
      appBar: AppBar(
        backgroundColor: AppTokens.bgElevated,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: _step > 0
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded,
                    color: AppTokens.textPrimary),
                onPressed: () => setState(() {
                  if (_step == 2) {
                    _step = 1;
                    _markingResult = null;
                    _userInput.clear();
                  } else {
                    _step = 0;
                  }
                }),
              )
            : null,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: AppTokens.teal.withOpacity(0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.edit_note_rounded,
                  color: AppTokens.teal, size: 18),
            ),
            const SizedBox(width: 10),
            Text(
              ['Phrase Builder', 'AI Example', 'Your Turn'][_step],
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppTokens.textPrimary,
              ),
            ),
          ],
        ),
        actions: [
          if (_step > 0)
            TextButton.icon(
              onPressed: _reset,
              icon: const Icon(Icons.refresh_rounded,
                  size: 15, color: AppTokens.teal),
              label: const Text('Start Over',
                  style: TextStyle(fontSize: 12, color: AppTokens.teal)),
            ),
        ],
      ),
      body: Column(
        children: [
          _StepIndicator(step: _step),
          Expanded(
            child: _step == 0
                ? _buildPickStep()
                : _step == 1
                    ? _buildAiExampleStep()
                    : _buildUserTurnStep(),
          ),
        ],
      ),
    );
  }

  // ─── Step 0: Pick words ───────────────────────────────────────────────────

  Widget _buildPickStep() {
    if (_loadingWords) return const Center(child: CircularProgressIndicator());

    if (_allWords.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.menu_book_outlined, size: 64,
                  color: AppTokens.textSecondary.withOpacity(0.4)),
              const SizedBox(height: 16),
              Text(
                'No saved words yet.\nSave words in the Dictionary first!',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTokens.textSecondary,
                    fontSize: 14, height: 1.6),
              ),
            ],
          ),
        ),
      );
    }

    final filtered = _filtered;
    return Column(
      children: [
        // Search + Randomize
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => _search = v),
                  style: const TextStyle(fontSize: 13,
                      color: AppTokens.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'Search words…',
                    hintStyle: const TextStyle(fontSize: 13,
                        color: AppTokens.textMuted),
                    prefixIcon: const Icon(Icons.search,
                        size: 18, color: AppTokens.textMuted),
                    filled: true,
                    fillColor: AppTokens.bgElevated,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide:
                            const BorderSide(color: AppTokens.border)),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide:
                            const BorderSide(color: AppTokens.border)),
                    focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                            color: AppTokens.teal.withOpacity(0.5))),
                    contentPadding:
                        const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _RandomizeButton(
                  enabled: _allWords.length >= 10, onTap: _randomize),
            ],
          ),
        ),
        // Counter
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              _CountBadge(count: _selected.length, max: 10),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                 _selected.length >= 1
    ? 'Ready! Tap "Generate" below 🎯'
    : 'Tap to select up to 10 words',
style: TextStyle(
  fontSize: 12,
  color: _selected.length >= 1
      ? AppTokens.teal
      : AppTokens.textSecondary,
  fontWeight: _selected.length >= 1
      ? FontWeight.w600
      : FontWeight.normal,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Grid
        Expanded(
          child: filtered.isEmpty
              ? Center(child: Text('No results',
                  style: TextStyle(color: AppTokens.textSecondary)))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
                  itemCount: (filtered.length / 2).ceil(),
                  itemBuilder: (context, row) {
                    final a = filtered[row * 2];
                    final bIdx = row * 2 + 1;
                    final b = bIdx < filtered.length ? filtered[bIdx] : null;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Expanded(child: _WordChip(
                            entry: a,
                            selected: _selected.contains(a.word),
                            disabled: !_selected.contains(a.word) &&
                                _selected.length >= 10,
                            onTap: () => _toggleWord(a.word),
                          )),
                          const SizedBox(width: 8),
                          Expanded(
                            child: b != null
                                ? _WordChip(
                                    entry: b,
                                    selected: _selected.contains(b.word),
                                    disabled: !_selected.contains(b.word) &&
                                        _selected.length >= 10,
                                    onTap: () => _toggleWord(b.word),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        _BottomBar(
          label: 'Generate AI Example',
          icon: Icons.auto_awesome_rounded,
          enabled: _selected.length >= 1,
          onTap: _generateExample,
        ),
      ],
    );
  }

  // ─── Step 1: AI example ───────────────────────────────────────────────────

  Widget _buildAiExampleStep() {
    return Column(
      children: [
        _SelectedWordsStrip(entries: _selectedEntries),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
            child: _generatingExample
                ? const _GeneratingCard()
                : _exampleError != null
                    ? _ErrorCard(message: _exampleError!,
                        onRetry: _generateExample)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _SectionLabel(icon: Icons.auto_awesome_rounded,
                              label: 'AI Example Paragraph',
                              color: AppTokens.teal),
                          const SizedBox(height: 10),
                          _ExampleCard(
                            german: _aiExample,
                            arabic: _aiExampleAr,
                            highlightWords: _selected,
                          ),
                          const SizedBox(height: 20),
                          _SectionLabel(icon: Icons.checklist_rounded,
                              label: 'Words Used', color: AppTokens.teal),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: _selectedEntries
                                .map((e) => _UsedWordBadge(entry: e))
                                .toList(),
                          ),
                        ],
                      ),
          ),
        ),
       if (!_generatingExample && _exampleError == null) ...[
  Container(
    decoration: BoxDecoration(
      color: AppTokens.bgElevated,
      border: const Border(top: BorderSide(color: AppTokens.border)),
    ),
    child: InkWell(
      onTap: _loadIntoEditor,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            const Icon(Icons.input_rounded, size: 15, color: AppTokens.accent),
            const SizedBox(width: 8),
            const Text(
              'Load into Editor & Train',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTokens.accent),
            ),
            const Spacer(),
            Icon(Icons.arrow_forward_ios_rounded, size: 11, color: AppTokens.accent.withOpacity(0.5)),
          ],
        ),
      ),
    ),
  ),
  _BottomBar(
    label: 'Try It Yourself',
    icon: Icons.edit_rounded,
    enabled: true,
    onTap: () => setState(() => _step = 2),
  ),
],
      ],
    );
  }

  // ─── Step 2: User's turn ──────────────────────────────────────────────────

  Widget _buildUserTurnStep() {
    return Column(
      children: [
        _SelectedWordsStrip(entries: _selectedEntries),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Instruction banner
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTokens.teal.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: AppTokens.teal.withOpacity(0.2)),
                  ),
                  child:  Row(
                    children: [
                       Icon(Icons.info_outline_rounded,
                          size: 16, color: AppTokens.teal),
                       SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'اكتب فقرة ${AppConfig.learningLang == 'de' ? 'ألمانية' : 'إنجليزية'} قصيرة (3-5 جمل) تستخدم فيها الكلمات دي كلها (${_selected.length} كلمة):',
                          style: TextStyle(fontSize: 13,
                              color: AppTokens.teal, height: 1.5),
                          textDirection: TextDirection.rtl,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _SectionLabel(icon: Icons.edit_rounded,
                    label: 'Your Paragraph',
                    color: AppTokens.textSecondary),
                const SizedBox(height: 8),
                TextField(
                  controller: _userInput,
                  focusNode: _inputFocus,
                  maxLines: 6,
                  minLines: 4,
                  enabled: !_marking && _markingResult == null,
                  style: const TextStyle(fontSize: 14,
                      color: AppTokens.textPrimary, height: 1.6),
                  decoration: InputDecoration(
                   hintText: 'Write your ${AppConfig.learningLang == 'de' ? 'German' : 'English'} paragraph here…',
                    hintStyle: const TextStyle(fontSize: 13,
                        color: AppTokens.textMuted),
                    filled: true,
                    fillColor: AppTokens.bgElevated,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide:
                            const BorderSide(color: AppTokens.border)),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide:
                            const BorderSide(color: AppTokens.border)),
                    focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                            color: AppTokens.teal.withOpacity(0.5))),
                    contentPadding: const EdgeInsets.all(14),
                  ),
                ),
                const SizedBox(height: 16),
                if (_marking) const _MarkingLoadingCard(),
                if (_markingResult != null)
                  _MarkingResultCard(
                    result: _markingResult!,
                    onTryAgain: () {
                      setState(() {
                        _markingResult = null;
                        _userInput.clear();
                      });
                      WidgetsBinding.instance.addPostFrameCallback(
                          (_) => _inputFocus.requestFocus());
                    },
                  ),
              ],
            ),
          ),
        ),
        if (_markingResult == null)
          _BottomBar(
            label: _marking ? 'Marking…' : 'Submit & Check',
            icon: Icons.check_circle_outline_rounded,
            enabled: !_marking,
            onTap: _markPhrase,
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sub-widgets
// ─────────────────────────────────────────────────────────────────────────────

class _StepIndicator extends StatelessWidget {
  final int step;
  const _StepIndicator({required this.step});

  @override
  Widget build(BuildContext context) {
    const labels = ['Pick Words', 'AI Example', 'Your Turn'];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: List.generate(3, (i) {
          final active = i == step;
          final done = i < step;
          return Expanded(
            child: Padding(
              padding: EdgeInsets.only(right: i < 2 ? 6 : 0),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                height: 36,
                decoration: BoxDecoration(
                  color: done || active
                      ? AppTokens.teal.withOpacity(0.12)
                      : AppTokens.bgElevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: done || active
                        ? AppTokens.teal.withOpacity(0.4)
                        : AppTokens.border,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (done)
                      const Icon(Icons.check_rounded,
                          size: 13, color: AppTokens.teal)
                    else
                      Text('${i + 1}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: active
                                ? AppTokens.teal
                                : AppTokens.textSecondary,
                          )),
                    const SizedBox(width: 5),
                    Text(labels[i],
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: active || done
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: active || done
                              ? AppTokens.teal
                              : AppTokens.textSecondary,
                        )),
                  ],
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

// ── Word chip ─────────────────────────────────────────────────────────────────

class _WordChip extends StatelessWidget {
  final DictionaryEntry entry;
  final bool selected;
  final bool disabled;
  final VoidCallback onTap;
  const _WordChip({required this.entry, required this.selected,
      required this.disabled, required this.onTap});

  Color _articleColor(String? a) {
    switch (a?.toLowerCase()) {
      case 'der': return Colors.blue;
      case 'die': return Colors.pink;
      case 'das': return Colors.green;
      default: return AppTokens.teal;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ac = _articleColor(entry.article);
    return GestureDetector(
      onTap: disabled ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? AppTokens.teal.withOpacity(0.15)
              : disabled
                  ? AppTokens.bgElevated.withOpacity(0.5)
                  : AppTokens.bgElevated,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? AppTokens.teal.withOpacity(0.5)
                : AppTokens.border.withOpacity(disabled ? 0.4 : 1.0),
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 150),
              child: selected
                  ? const Padding(
                      padding: EdgeInsets.only(right: 6),
                      child: Icon(Icons.check_circle_rounded,
                          size: 14, color: AppTokens.teal))
                  : const SizedBox.shrink(),
            ),
            if (entry.article != null)
              Container(
                margin: const EdgeInsets.only(right: 6),
                padding: const EdgeInsets.symmetric(
                    horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: ac.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(entry.article!,
                    style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: ac)),
              ),
            Expanded(
              child: Text(entry.word,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight:
                        selected ? FontWeight.w700 : FontWeight.w500,
                    color: disabled && !selected
                        ? AppTokens.textSecondary.withOpacity(0.4)
                        : selected
                            ? AppTokens.teal
                            : AppTokens.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis),
            ),
            Text(entry.arabicTranslation,
                style: TextStyle(
                  fontSize: 11,
                  color: disabled && !selected
                      ? AppTokens.textMuted.withOpacity(0.4)
                      : AppTokens.textSecondary,
                ),
                textDirection: TextDirection.rtl,
                overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
  }
}

// ── Randomize button ──────────────────────────────────────────────────────────

class _RandomizeButton extends StatelessWidget {
  final bool enabled;
  final VoidCallback onTap;
  const _RandomizeButton({required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: enabled
              ? AppTokens.teal.withOpacity(0.12)
              : AppTokens.bgElevated.withOpacity(0.5),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: enabled
                ? AppTokens.teal.withOpacity(0.4)
                : AppTokens.border.withOpacity(0.4),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.shuffle_rounded,
                size: 15,
                color: enabled
                    ? AppTokens.teal
                    : AppTokens.textSecondary.withOpacity(0.4)),
            const SizedBox(width: 5),
            Text('Random',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: enabled
                      ? AppTokens.teal
                      : AppTokens.textSecondary.withOpacity(0.4),
                )),
          ],
        ),
      ),
    );
  }
}

// ── Count badge ───────────────────────────────────────────────────────────────

class _CountBadge extends StatelessWidget {
  final int count;
  final int max;
  const _CountBadge({required this.count, required this.max});

  @override
  Widget build(BuildContext context) {
    final done = count >= 1;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: done
            ? AppTokens.teal.withOpacity(0.15)
            : AppTokens.bgElevated,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
            color: done ? AppTokens.teal.withOpacity(0.4) : AppTokens.border),
      ),
      child: Text('$count / $max',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: done ? AppTokens.teal : AppTokens.textSecondary,
          )),
    );
  }
}

// ── Selected words strip ──────────────────────────────────────────────────────

class _SelectedWordsStrip extends StatelessWidget {
  final List<DictionaryEntry> entries;
  const _SelectedWordsStrip({required this.entries});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: entries.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, i) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: AppTokens.teal.withOpacity(0.1),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
          ),
          child: Text(entries[i].word,
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTokens.teal)),
        ),
      ),
    );
  }
}

// ── Generating card ───────────────────────────────────────────────────────────

class _GeneratingCard extends StatelessWidget {
  const _GeneratingCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: AppTokens.bgElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTokens.border),
      ),
      child: const Column(
        children: [
          SizedBox(width: 36, height: 36,
              child: CircularProgressIndicator(
                  strokeWidth: 3, color: AppTokens.teal)),
          SizedBox(height: 16),
          Text('AI is writing a paragraph…',
              style: TextStyle(fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppTokens.textPrimary)),
          SizedBox(height: 4),
          Text('Using all 10 of your words',
              style: TextStyle(fontSize: 12,
                  color: AppTokens.textSecondary)),
        ],
      ),
    );
  }
}

// ── Error card ────────────────────────────────────────────────────────────────

class _ErrorCard extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorCard({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.red.withOpacity(0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.red.withOpacity(0.2)),
      ),
      child: Column(
        children: [
          const Icon(Icons.error_outline_rounded,
              color: Colors.red, size: 32),
          const SizedBox(height: 10),
          Text(message,
              style: const TextStyle(fontSize: 13,
                  color: AppTokens.textPrimary, height: 1.5),
              textAlign: TextAlign.center,
              textDirection: TextDirection.rtl),
          const SizedBox(height: 14),
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded,
                size: 16, color: AppTokens.teal),
            label: const Text('Retry',
                style: TextStyle(color: AppTokens.teal)),
          ),
        ],
      ),
    );
  }
}

// ── AI example card with highlights ──────────────────────────────────────────

class _ExampleCard extends StatelessWidget {
  final String german;
  final String arabic;
  final Set<String> highlightWords;

  const _ExampleCard({required this.german, required this.arabic,
      required this.highlightWords});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTokens.bgElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTokens.teal.withOpacity(0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _HighlightedText(text: german, highlights: highlightWords),
          const Divider(height: 20, color: AppTokens.border),
          Directionality(
            textDirection: TextDirection.rtl,
            child: Text(arabic,
                style: const TextStyle(fontSize: 14,
                    color: AppTokens.textSecondary, height: 1.6),
                textAlign: TextAlign.right),
          ),
        ],
      ),
    );
  }
}

class _HighlightedText extends StatelessWidget {
  final String text;
  final Set<String> highlights;
  const _HighlightedText({required this.text, required this.highlights});

  @override
  Widget build(BuildContext context) {
    final lower = highlights.map((w) => w.toLowerCase()).toSet();
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: text.split(' ').map((token) {
        final clean = token.replaceAll(RegExp(r'[.,!?;:"()\n]'), '')
            .toLowerCase();
        final isHit = clean.isNotEmpty && lower.contains(clean);
        if (isHit) {
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              color: AppTokens.teal.withOpacity(0.18),
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: AppTokens.teal.withOpacity(0.4)),
            ),
            child: Text(token,
                style: const TextStyle(fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppTokens.teal, height: 1.6)),
          );
        }
        return Text(token,
            style: const TextStyle(fontSize: 14,
                color: AppTokens.textPrimary, height: 1.6));
      }).toList(),
    );
  }
}

// ── Used word badge ───────────────────────────────────────────────────────────

class _UsedWordBadge extends StatelessWidget {
  final DictionaryEntry entry;
  const _UsedWordBadge({required this.entry});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppTokens.bgElevated,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTokens.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(entry.word,
              style: const TextStyle(fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTokens.textPrimary)),
          const SizedBox(width: 5),
          const Text('·', style: TextStyle(color: AppTokens.textMuted)),
          const SizedBox(width: 5),
          Text(entry.arabicTranslation,
              style: const TextStyle(fontSize: 12,
                  color: AppTokens.textSecondary),
              textDirection: TextDirection.rtl),
        ],
      ),
    );
  }
}

// ── Marking loading card ──────────────────────────────────────────────────────

class _MarkingLoadingCard extends StatelessWidget {
  const _MarkingLoadingCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTokens.bgElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTokens.border),
      ),
      child: Row(
        children: [
          const SizedBox(width: 20, height: 20,
              child: CircularProgressIndicator(
                  strokeWidth: 2.5, color: AppTokens.teal)),
          const SizedBox(width: 12),
          Text('Checking your paragraph…',
              style: TextStyle(fontSize: 13,
                  color: AppTokens.textSecondary)),
        ],
      ),
    );
  }
}

// ── Marking result card ───────────────────────────────────────────────────────

class _MarkingResultCard extends StatelessWidget {
  final _MarkingResult result;
  final VoidCallback onTryAgain;
  const _MarkingResultCard(
      {required this.result, required this.onTryAgain});

  @override
  Widget build(BuildContext context) {
    final correct = result.words.where((w) => w.correct).length;
    final total = result.words.length;
    final perfect = total > 0 && correct == total;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Score header
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: perfect
                ? Colors.green.withOpacity(0.08)
                : AppTokens.teal.withOpacity(0.08),
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(14)),
            border: Border.all(
              color: perfect
                  ? Colors.green.withOpacity(0.3)
                  : AppTokens.teal.withOpacity(0.3),
            ),
          ),
          child: Row(
            children: [
              Icon(
                perfect ? Icons.emoji_events_rounded : Icons.fact_check_rounded,
                color: perfect ? Colors.amber : AppTokens.teal,
                size: 28,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      perfect ? 'ممتاز! كل الكلمات صح 🎉'
                          : '$correct / $total كلمة صح',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: perfect ? Colors.green : AppTokens.teal,
                      ),
                      textDirection: TextDirection.rtl,
                    ),
                    if (result.overall.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(result.overall,
                          style: const TextStyle(fontSize: 13,
                              color: AppTokens.textSecondary, height: 1.5),
                          textDirection: TextDirection.rtl),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),

        // Word breakdown
        if (result.words.isNotEmpty)
          Container(
            decoration: BoxDecoration(
              color: AppTokens.bgElevated,
              borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(14)),
              border: Border.all(color: AppTokens.border),
            ),
            child: Column(
              children: result.words.asMap().entries.map((e) {
                final i = e.key;
                final w = e.value;
                final isLast = i == result.words.length - 1;
                final statusColor = w.correct
                    ? Colors.green
                    : !w.used
                        ? Colors.orange
                        : Colors.red;
                final statusIcon = w.correct
                    ? Icons.check_rounded
                    : !w.used
                        ? Icons.remove_rounded
                        : Icons.close_rounded;
                final statusLabel = w.correct
                    ? '✓ صح'
                    : !w.used
                        ? 'ناقص'
                        : '✗ غلط';
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 11),
                      child: Row(
                        children: [
                          Container(
                            width: 28, height: 28,
                            decoration: BoxDecoration(
                              color: statusColor.withOpacity(0.12),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(statusIcon,
                                size: 15, color: statusColor),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(w.word,
                                    style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: AppTokens.textPrimary)),
                                if (w.note != null && w.note!.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 3),
                                    child: Text(w.note!,
                                        style: const TextStyle(
                                            fontSize: 12,
                                            color: AppTokens.textSecondary,
                                            height: 1.4),
                                        textDirection: TextDirection.rtl),
                                  ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: statusColor.withOpacity(0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(statusLabel,
                                style: TextStyle(fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: statusColor),
                                textDirection: TextDirection.rtl),
                          ),
                        ],
                      ),
                    ),
                    if (!isLast)
                      const Divider(height: 1,
                          indent: 52, endIndent: 14,
                          color: AppTokens.border),
                  ],
                );
              }).toList(),
            ),
          ),

        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: onTryAgain,
          icon: const Icon(Icons.refresh_rounded,
              size: 16, color: AppTokens.teal),
          label: const Text('Try Again',
              style: TextStyle(color: AppTokens.teal, fontSize: 14)),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 13),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
            side: BorderSide(color: AppTokens.teal.withOpacity(0.4)),
          ),
        ),
      ],
    );
  }
}

// ── Bottom action bar ─────────────────────────────────────────────────────────

class _BottomBar extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;
  const _BottomBar({required this.label, required this.icon,
      required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      decoration: const BoxDecoration(
        color: AppTokens.bgElevated,
        border: Border(top: BorderSide(color: AppTokens.border)),
      ),
      child: SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: enabled ? onTap : null,
          icon: Icon(icon, size: 18),
          label: Text(label,
              style: const TextStyle(
                  fontSize: 15, fontWeight: FontWeight.w600)),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTokens.teal,
            foregroundColor: Colors.white,
            disabledBackgroundColor: AppTokens.teal.withOpacity(0.3),
            disabledForegroundColor: Colors.white60,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14)),
            elevation: 0,
          ),
        ),
      ),
    );
  }
}

// ── Section label ─────────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  const _SectionLabel(
      {required this.icon, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 6),
        Text(label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
              letterSpacing: 0.5,
            )),
      ],
    );
  }
}