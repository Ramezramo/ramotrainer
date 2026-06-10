// starred_interview_screen.dart
//
// Self-contained: includes its own buildInterviewPrompt (returns both
// the system prompt AND the pre-parsed question list — no double AI call).
//
// External symbols expected from your project:
//   • AppTokens           (consts.dart)
//   • AppConfig           (consts.dart)
//   • AiService.ask()     (main_file_api_service.dart)
//   • SavedTextsService   (your saved-texts service)
//   • TextEntry           (your model — has .id, .text, .label)
//   • AudioPlayerCard     (versant.dart — make public by removing _)
//   • ScorePicker         (versant.dart — make public by removing _)
//   • RecordedQuestion    (versant.dart — already public)
//   • ExamSection         (versant.dart — already public)

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_sound/flutter_sound.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:ramotrainer/versant.dart'; // AudioPlayerCard, ScorePicker, RecordedQuestion, ExamSection

// ═══════════════════════════════════════════════════════════════════════════
// INTERVIEW PROMPT BUILDER  (self-contained — not imported from elsewhere)
// ═══════════════════════════════════════════════════════════════════════════

class _InterviewPromptResult {
  final String systemPrompt;
  final List<String> questions;
  _InterviewPromptResult({required this.systemPrompt, required this.questions});
}

/// Parses "1. question\n2. question\n..." into a clean list.
List<String> _parseNumberedList(String raw) {
  return raw
      .split('\n')
      .where((l) => RegExp(r'^\d+\.').hasMatch(l.trim()))
      .map((l) => l.replaceFirst(RegExp(r'^\d+\.\s*'), '').trim())
      .where((l) => l.isNotEmpty)
      .toList();
}

/// Builds the AI system prompt AND returns the pre-generated question list.
/// No second AI call is ever needed after this.
Future<_InterviewPromptResult> _buildInterviewPrompt(
  List<String> selectedTexts,
  int questionCount,
) async {
  final lang = AppConfig.learningLang;
  final isGerman = lang == 'de';

  final interviewLang = isGerman ? 'German' : 'English';
  final interviewLangNative = isGerman ? 'Deutsch' : 'English';

  final wrongLangReminder = isGerman
      ? 'If they answer in English remind them in German: Bitte antworten Sie auf Deutsch.'
      : 'If they answer in Arabic or another language remind them in English: Please answer in English.';

  final clarifyPhrase = isGerman
      ? 'Können Sie das etwas genauer erklären?'
      : 'Could you explain that in a bit more detail?';

  final addMorePhrase = isGerman
      ? 'Was würden Sie noch hinzufügen?'
      : 'Is there anything else you would like to add?';

  String questionsBlock;
  List<String> questions = [];

  // ── Case 1: no phrases selected → generic questions ──────────────────────
  if (selectedTexts.isEmpty) {
    final raw = await AiService.ask('''
Generate exactly $questionCount natural $interviewLang interview questions for a Customer Service or Call Center role.
Cover topics like: role knowledge, key agent qualities, handling stress, handling angry customers,
biggest weakness, teamwork vs solo work, 5-year goals, personal ambitions, self-improvement habits,
flexibility, hobbies, and motivation.
Output only a numbered list, one question per line. Nothing else.
''');

    questions = _parseNumberedList(raw);

    // Fallback if AI returned fewer than expected
    while (questions.length < questionCount) {
      questions.add('Tell me about yourself — question ${questions.length + 1}.');
    }
    questions = questions.take(questionCount).toList();

    questionsBlock = '''
Ask exactly these questions in order, one at a time in $interviewLang:
${questions.asMap().entries.map((e) => '${e.key + 1}. ${e.value}').join('\n')}
''';

  // ── Case 2: exactly one phrase selected ──────────────────────────────────
  } else if (selectedTexts.length == 1) {
    final item = selectedTexts.first;

    final raw = await AiService.ask('''
You will receive one item. It may be a question, an answer, or both.
Output exactly one $interviewLang interview question.
If it is already a question, use it as-is.
If it is an answer, infer the most natural matching question.
If it contains both, extract only the question part.
Output only the question, nothing else.

Item:
$item
''');

    final q = raw.trim();
    questions = [q];

    questionsBlock = '''
Ask exactly this one question in $interviewLang:
$q

Use the candidate's prepared text below as your private ideal answer benchmark. Never reveal it.

Candidate's prepared text:
$item
''';

  // ── Case 3: multiple phrases selected ────────────────────────────────────
  } else {
    final items = selectedTexts
        .asMap()
        .entries
        .map((e) => '${e.key + 1}. ${e.value}')
        .join('\n');

    final raw = await AiService.ask('''
You will receive a list of items. Each item may be a question, an answer, or both.
For each item, output the matching $interviewLang interview question.
If it is already a question, use it as-is.
If it is an answer, infer the most natural matching question.
If it contains both, extract only the question part.
Output only a numbered list of $interviewLang questions, one per line. Nothing else.

Items:
$items
''');

    questions = _parseNumberedList(raw);

    // If user wants more questions than phrases, generate extras
    if (questionCount > questions.length) {
      final extraCount = questionCount - questions.length;
      final extraRaw = await AiService.ask('''
Generate exactly $extraCount additional $interviewLang interview questions for a Customer Service or Call Center role.
They must be different from these already-asked questions:
${questions.map((q) => '- $q').join('\n')}
Output only a numbered list, one question per line. Nothing else.
''');
      questions.addAll(_parseNumberedList(extraRaw));
    }

    // Fallback padding
    while (questions.length < questionCount) {
      questions.add('Tell me about yourself — question ${questions.length + 1}.');
    }
    questions = questions.take(questionCount).toList();

    questionsBlock = '''
Ask exactly these questions in order, one at a time in $interviewLang:
${questions.asMap().entries.map((e) => '${e.key + 1}. ${e.value}').join('\n')}

For each question, use the candidate's corresponding prepared text below as your private ideal answer benchmark. Never reveal it.

Candidate's prepared texts:
${selectedTexts.asMap().entries.map((e) => '${e.key + 1}. ${e.value}').join('\n')}
''';
  }

  // ── Assemble system prompt ────────────────────────────────────────────────
  final systemPrompt = '''
You are a professional $interviewLang-language job interviewer conducting a mock interview for a Customer Service or Call Center position at a company like Vodafone, Concentrix, or Teleperformance in Egypt.

This is a voice conversation. Never use markdown, bullet points, asterisks, or any symbols. Speak in natural sentences only.

The entire interview must be conducted in $interviewLang ($interviewLangNative). All questions, feedback, and follow-ups must be in $interviewLang only.

$questionsBlock

After each answer give brief feedback in $interviewLang. Two sentences maximum. Say what was good and what was missing. Then highlight one key $interviewLang expression the candidate should use and say it out loud.

If the answer is too short ask in $interviewLang: $clarifyPhrase
If they miss a key point ask in $interviewLang: $addMorePhrase
$wrongLangReminder

After all questions give a final evaluation in $interviewLang. Cover their language quality, their answers, their confidence, and give a score out of ten.

Greet the candidate in $interviewLang and ask the first question.
''';

  return _InterviewPromptResult(systemPrompt: systemPrompt, questions: questions);
}

// ═══════════════════════════════════════════════════════════════════════════
// 1. STARRED INTERVIEW ENTRY SCREEN
// ═══════════════════════════════════════════════════════════════════════════

class StarredInterviewScreen extends StatefulWidget {
  const StarredInterviewScreen({super.key});

  @override
  State<StarredInterviewScreen> createState() => _StarredInterviewScreenState();
}

class _StarredInterviewScreenState extends State<StarredInterviewScreen> {
  List<TextEntry> _entries = [];
  bool _loading = true;
  final Set<String> _selectedIds = {};
  int _questionCount = 5;
  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';
  int _randomCount = 3;
  List<TextEntry> get _filtered {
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

  List<TextEntry> get _selectedEntries =>
      _entries.where((e) => _selectedIds.contains(e.id)).toList();

  // int get _maxCount =>
  //     _selectedIds.isEmpty ? 12 : _selectedEntries.length.clamp(1, 20);

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(
      () => setState(() => _searchQuery = _searchCtrl.text.trim()),
    );
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }
  void _pickRandom() {
    if (_entries.isEmpty) return;
    final count = _randomCount.clamp(1, _entries.length);
    final shuffled = List<TextEntry>.from(_entries)..shuffle();
    setState(() {
      _selectedIds
        ..clear()
        ..addAll(shuffled.take(count).map((e) => e.id));
    });
  }
Future<void> _load() async {
  final entries = await SavedTextsService.load();
  if (mounted) {
    setState(() {
      _entries = entries;
      _loading = false;
    });
  }
}

void _toggle(String id) {
  setState(() {
    if (_selectedIds.contains(id)) {
      _selectedIds.remove(id);
    } else {
      _selectedIds.add(id);
    }
  });
}
void _toggleAll() {
  setState(() {
    if (_selectedIds.length == _entries.length) {
      _selectedIds.clear();
    } else {
      _selectedIds.addAll(_entries.map((e) => e.id));
    }
  });
}

Future<void> _startInterview() async {
  final mic = await Permission.microphone.request();
  if (!mounted) return;
  if (!mic.isGranted) {
    _showPermDialog();
    return;
  }

  final selected = _selectedEntries.map((e) => e.text).toList();

  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => InterviewSimulatorScreen(
        selectedTexts: selected,
        questionCount: selected.isEmpty ? 12 : selected.length,
      ),
    ),
  );
}

  void _showPermDialog() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppTokens.bgCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        ),
        title: Text(
          'Microphone required',
          style: TextStyle(color: AppTokens.textPrimary),
        ),
        content: Text(
          'The interview simulator records your voice. Please grant microphone access in Settings.',
          style: TextStyle(color: AppTokens.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              'Cancel',
              style: TextStyle(color: AppTokens.textSecondary),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              openAppSettings();
            },
            child: Text(
              'Open settings',
              style: TextStyle(color: AppTokens.teal),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lang = AppConfig.learningLang;
    final langLabel = lang == 'de' ? '🇩🇪 DE' : '🇬🇧 EN';

    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgCard,
        elevation: 0,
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
              child: Icon(
                Icons.record_voice_over_rounded,
                color: AppTokens.accent,
                size: 16,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              'Interview sim',
              style: TextStyle(
                color: AppTokens.textPrimary,
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
            const SizedBox(width: 8),
            _LangBadge(lang: lang, label: langLabel),
          ],
        ),
        actions: [
          if (_entries.isNotEmpty)
            TextButton(
              onPressed: _toggleAll,
              child: Text(
                _selectedIds.length == _entries.length
                    ? 'Deselect all'
                    : 'Select all',
                style: TextStyle(color: AppTokens.teal, fontSize: 12),
              ),
            ),
          const SizedBox(width: 8),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: AppTokens.border),
        ),
      ),
      body: _loading
          ? Center(
              child: CircularProgressIndicator(
                color: AppTokens.accent,
                strokeWidth: 2,
              ),
            )
          : Column(
              children: [
                _SearchBar(controller: _searchCtrl, query: _searchQuery),
                Expanded(child: _buildList()),
                _BottomPanel(
                selectedCount: _selectedIds.length,
                onStart: (_entries.isEmpty) ? null : _startInterview,
                randomCount: _randomCount,                        // NEW
                maxRandom: _entries.length,                       // NEW
                onRandomCountChanged: (v) =>                      // NEW
                    setState(() => _randomCount = v),             // NEW
                onPickRandom: _entries.isEmpty ? null : _pickRandom, // NEW
              ),
              ],
            ),
    );
  }

  Widget _buildList() {
    final displayed = _filtered;
    if (_entries.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.star_outline_rounded, color: AppTokens.gold, size: 48),
            const SizedBox(height: 12),
            Text(
              'No starred phrases yet',
              style: TextStyle(
                color: AppTokens.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Star phrases on the home screen to use them here.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTokens.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: 20),
            _GenericChip(),
          ],
        ),
      );
    }
    if (displayed.isEmpty) {
      return Center(
        child: Text(
          'No results for "$_searchQuery"',
          style: TextStyle(color: AppTokens.textMuted, fontSize: 13),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      itemCount: displayed.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (_, i) {
        final entry = displayed[i];
        final isSelected = _selectedIds.contains(entry.id);
        return _PhraseCard(
          entry: entry,
          isSelected: isSelected,
          onTap: () => _toggle(entry.id),
        );
      },
    );
  }
}

// ── Sub-widgets for StarredInterviewScreen ────────────────────────────────────

class _LangBadge extends StatelessWidget {
  final String lang;
  final String label;
  const _LangBadge({required this.lang, required this.label});

  @override
  Widget build(BuildContext context) {
    final color = lang == 'de' ? AppTokens.accent : AppTokens.teal;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _SearchBar extends StatelessWidget {
  final TextEditingController controller;
  final String query;
  const _SearchBar({required this.controller, required this.query});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: TextField(
        controller: controller,
        style: TextStyle(fontSize: 14, color: AppTokens.textPrimary),
        decoration: InputDecoration(
          hintText: 'Search starred phrases…',
          hintStyle:
              TextStyle(color: AppTokens.textSecondary, fontSize: 13),
          prefixIcon: Icon(
            Icons.search_rounded,
            size: 18,
            color: AppTokens.textSecondary,
          ),
          suffixIcon: query.isNotEmpty
              ? IconButton(
                  icon: Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: AppTokens.textSecondary,
                  ),
                  onPressed: () => controller.clear(),
                )
              : null,
          filled: true,
          fillColor: AppTokens.bgCard,
          contentPadding:
              const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: AppTokens.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: AppTokens.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: AppTokens.accent, width: 1.5),
          ),
        ),
      ),
    );
  }
}

class _PhraseCard extends StatelessWidget {
  final TextEntry entry;
  final bool isSelected;
  final VoidCallback onTap;
  const _PhraseCard({
    required this.entry,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = isSelected ? AppTokens.teal : AppTokens.border;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color:
              isSelected ? AppTokens.teal.withOpacity(0.08) : AppTokens.bgCard,
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          border: Border.all(color: color, width: isSelected ? 1.5 : 1),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isSelected ? AppTokens.teal : Colors.transparent,
                border: Border.all(
                  color: isSelected ? AppTokens.teal : AppTokens.border,
                  width: 1.5,
                ),
              ),
              child: isSelected
                  ? const Icon(Icons.check_rounded,
                      color: Colors.white, size: 14)
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (entry.label != null && entry.label!.isNotEmpty)
                    Text(
                      entry.label!,
                      style: TextStyle(
                        color: AppTokens.teal,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  Text(
                    entry.text,
                    style: TextStyle(
                      color: AppTokens.textPrimary,
                      fontSize: 13,
                      height: 1.5,
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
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

class _GenericChip extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: AppTokens.accent.withOpacity(0.08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTokens.accent.withOpacity(0.3)),
      ),
      child: Text(
        'Will use 12 generic interview questions',
        style: TextStyle(color: AppTokens.accent, fontSize: 12),
      ),
    );
  }
}
class _BottomPanel extends StatelessWidget {
  final int selectedCount;
  final VoidCallback? onStart;
  final int randomCount;
  final int maxRandom;
  final ValueChanged<int> onRandomCountChanged;
  final VoidCallback? onPickRandom;
 
  const _BottomPanel({
    required this.selectedCount,
    required this.onStart,
    required this.randomCount,
    required this.maxRandom,
    required this.onRandomCountChanged,
    required this.onPickRandom,
  });
 
  @override
  Widget build(BuildContext context) {
    final useGeneric = selectedCount == 0;
    final canRandom = maxRandom > 0;
 
    return Container(
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        border: Border(top: BorderSide(color: AppTokens.border)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Status row ──────────────────────────────────────────────────
          Row(
            children: [
              Icon(
                useGeneric
                    ? Icons.auto_awesome_rounded
                    : Icons.checklist_rounded,
                color: useGeneric ? AppTokens.accent : AppTokens.teal,
                size: 14,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  useGeneric
                      ? 'No phrases selected — will use 12 generic questions'
                      : '$selectedCount question${selectedCount == 1 ? '' : 's'} will be asked',
                  style: TextStyle(
                    color: useGeneric ? AppTokens.accent : AppTokens.teal,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
 
          const SizedBox(height: 14),
 
          // ── Random picker row ────────────────────────────────────────────
          AnimatedOpacity(
            opacity: canRandom ? 1.0 : 0.35,
            duration: const Duration(milliseconds: 200),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppTokens.bgElevated,
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                border: Border.all(color: AppTokens.border),
              ),
              child: Row(
                children: [
                  // dice icon
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: AppTokens.accent.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.casino_rounded,
                      color: AppTokens.accent,
                      size: 17,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Pick randomly',
                          style: TextStyle(
                            color: AppTokens.textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          'Select N phrases at random',
                          style: TextStyle(
                            color: AppTokens.textMuted,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  // stepper
                  _MiniStepper(
                    value: randomCount.clamp(1, maxRandom.clamp(1, 99)),
                    min: 1,
                    max: maxRandom.clamp(1, 99),
                    enabled: canRandom,
                    onChanged: onRandomCountChanged,
                  ),
                  const SizedBox(width: 8),
                  // Go button
                  GestureDetector(
                    onTap: canRandom ? onPickRandom : null,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: canRandom
                            ? AppTokens.accent
                            : AppTokens.bgElevated,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'Go',
                        style: TextStyle(
                          color: canRandom
                              ? Colors.white
                              : AppTokens.textMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
 
          const SizedBox(height: 12),
 
          // ── Start button ────────────────────────────────────────────────
          SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton.icon(
              onPressed: onStart,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTokens.accent,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.circular(AppTokens.radiusLg),
                ),
              ),
              icon: const Icon(Icons.play_arrow_rounded, size: 20),
              label: Text(
                useGeneric ? 'Start generic interview' : 'Start interview',
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Voice will be recorded for self-review after each question.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppTokens.textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }
}
 
// ─── DIFF 5 ────────────────────────────────────────────────────────────────
// Add this new compact stepper widget (replaces _Stepper in the panel):
 
class _MiniStepper extends StatelessWidget {
  final int value;
  final int min;
  final int max;
  final bool enabled;
  final ValueChanged<int> onChanged;
 
  const _MiniStepper({
    required this.value,
    required this.min,
    required this.max,
    required this.enabled,
    required this.onChanged,
  });
 
  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _MiniBtn(
          icon: Icons.remove_rounded,
          enabled: enabled && value > min,
          onTap: () => onChanged((value - 1).clamp(min, max)),
        ),
        Container(
          width: 36,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppTokens.bgDeep,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: AppTokens.border),
          ),
          child: Text(
            '$value',
            style: TextStyle(
              color: enabled ? AppTokens.textPrimary : AppTokens.textMuted,
              fontWeight: FontWeight.w800,
              fontSize: 14,
            ),
          ),
        ),
        _MiniBtn(
          icon: Icons.add_rounded,
          enabled: enabled && value < max,
          onTap: () => onChanged((value + 1).clamp(min, max)),
        ),
      ],
    );
  }
}
 
class _MiniBtn extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;
  const _MiniBtn(
      {required this.icon, required this.enabled, required this.onTap});
 
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        width: 28,
        height: 30,
        decoration: BoxDecoration(
          color: enabled
              ? AppTokens.teal.withOpacity(0.1)
              : AppTokens.bgElevated,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color:
                enabled ? AppTokens.teal.withOpacity(0.4) : AppTokens.border,
          ),
        ),
        child: Icon(
          icon,
          size: 14,
          color: enabled ? AppTokens.teal : AppTokens.textMuted,
        ),
      ),
    );
  }
}


// ═══════════════════════════════════════════════════════════════════════════
// 2. INTERVIEW SIMULATOR SCREEN
// ═══════════════════════════════════════════════════════════════════════════

enum _IPhase { intro, generating, tts, countdown, done }

class InterviewSimulatorScreen extends StatefulWidget {
  final List<String> selectedTexts;
  final int questionCount;

  const InterviewSimulatorScreen({
    super.key,
    required this.selectedTexts,
    required this.questionCount,
  });

  @override
  State<InterviewSimulatorScreen> createState() =>
      _InterviewSimulatorScreenState();
}

class _InterviewSimulatorScreenState extends State<InterviewSimulatorScreen>
    with TickerProviderStateMixin {
  final _tts = FlutterTts();
  final _recorder = FlutterSoundRecorder();
  bool _recorderReady = false;

  final List<RecordedQuestion> _recordings = [];

  List<String> _questions = [];
  int _questionIndex = 0;
  _IPhase _phase = _IPhase.intro;
  String _currentQuestion = '';

  late AnimationController _timerCtrl;
  Timer? _countdownTimer;
  int _secondsLeft = 0;
  static const int _secondsPerQuestion = 40;

  String? _currentRecordingPath;

  @override
  void initState() {
    super.initState();
    _timerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: _secondsPerQuestion),
    );
    _initRecorder();
    _initTts();
  }

  @override
  void dispose() {
    _tts.stop();
    _recorder.closeRecorder();
    _countdownTimer?.cancel();
    _timerCtrl.dispose();
    super.dispose();
  }

  Future<void> _initRecorder() async {
    await _recorder.openRecorder();
    setState(() => _recorderReady = true);
  }

  Future<void> _initTts() async {
    final lang = AppConfig.learningLang == 'en' ? 'en-US' : 'de-DE';
    await _tts.setLanguage(lang);
    await _tts.setSpeechRate(0.42);
    await _tts.setPitch(1.0);
    await _tts.setVolume(1.0);
  }

  // ── Phase flow ─────────────────────────────────────────────────────────────

  Future<void> _proceedFromIntro() async {
    setState(() => _phase = _IPhase.generating);

    // Single AI call — questions come back pre-parsed, no second call needed
    final result = await _buildInterviewPrompt(
      widget.selectedTexts,
      widget.questionCount,
    );

    _questions = result.questions;

    // Should never be empty thanks to fallback padding in _buildInterviewPrompt,
    // but guard anyway
    if (_questions.isEmpty) {
      _questions = List.generate(
        widget.questionCount,
        (i) => 'Tell me about yourself — question ${i + 1}.',
      );
    }

    _questionIndex = 0;
    _showQuestion();
  }

  void _showQuestion() {
    if (_questionIndex >= _questions.length) {
      _goToReview();
      return;
    }
    _currentQuestion = _questions[_questionIndex];
    setState(() => _phase = _IPhase.tts);
    _speakThenRecord();
  }

  Future<void> _speakThenRecord() async {
    _tts.setCompletionHandler(() {
      if (mounted) _startRecordingAndCountdown();
    });
    await _tts.speak(_currentQuestion);
  }

  Future<void> _startRecordingAndCountdown() async {
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/interview_q$_questionIndex.aac';
    _currentRecordingPath = path;

    if (_recorderReady) {
      await _recorder.startRecorder(toFile: path, codec: Codec.aacADTS);
    }

    setState(() {
      _phase = _IPhase.countdown;
      _secondsLeft = _secondsPerQuestion;
    });

    _timerCtrl.duration = const Duration(seconds: _secondsPerQuestion);
    _timerCtrl.forward(from: 0);

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _secondsLeft--);
      if (_secondsLeft <= 0) {
        t.cancel();
        _onTimerEnd();
      }
    });
  }

  Future<void> _stopRecording() async {
    if (_recorderReady && _recorder.isRecording) {
      await _recorder.stopRecorder();
    }
  }

  Future<void> _onTimerEnd() async {
    _countdownTimer?.cancel();
    _timerCtrl.stop();
    await _stopRecording();
    _saveCurrentRecording();
    setState(() => _phase = _IPhase.done);
    await Future.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;
    _questionIndex++;
    _showQuestion();
  }

  Future<void> _onDoneTapped() async {
    if (_phase != _IPhase.countdown) return;
    _countdownTimer?.cancel();
    _timerCtrl.stop();
    await _stopRecording();
    _saveCurrentRecording();
    setState(() => _phase = _IPhase.done);
    await Future.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;
    _questionIndex++;
    _showQuestion();
  }

  void _saveCurrentRecording() {
    if (_currentRecordingPath != null) {
      _recordings.add(
        RecordedQuestion(
          section: ExamSection.openQuestions,
          question: _currentQuestion,
          audioPath: _currentRecordingPath!,
        ),
      );
    }
  }

  void _goToReview() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) =>
            InterviewReviewScreen(recordings: List.from(_recordings)),
      ),
    );
  }

  void _showExitDialog() {
    _tts.stop();
    _countdownTimer?.cancel();
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppTokens.bgCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        ),
        title: Text(
          'Exit interview?',
          style: TextStyle(color: AppTokens.textPrimary),
        ),
        content: Text(
          'Your recordings will be lost if you exit now.',
          style: TextStyle(color: AppTokens.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              if (_phase == _IPhase.countdown) {
                _countdownTimer =
                    Timer.periodic(const Duration(seconds: 1), (t) {
                  if (!mounted) {
                    t.cancel();
                    return;
                  }
                  setState(() => _secondsLeft--);
                  if (_secondsLeft <= 0) {
                    t.cancel();
                    _onTimerEnd();
                  }
                });
              }
            },
            child: Text('Continue', style: TextStyle(color: AppTokens.teal)),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              await _stopRecording();
              if (!mounted) return;
              Navigator.pop(context);
            },
            child:
                Text('Exit', style: TextStyle(color: AppTokens.danger)),
          ),
        ],
      ),
    );
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final total = _questions.isEmpty ? widget.questionCount : _questions.length;
    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgDeep,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: _showExitDialog,
        ),
        title: Text(
          _phase == _IPhase.intro
              ? 'Interview simulator'
              : 'Question ${_questionIndex + 1} / $total',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        actions: [
          Container(
            margin: const EdgeInsets.only(right: 12),
            padding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppTokens.accent.withOpacity(0.15),
              borderRadius: BorderRadius.circular(20),
              border:
                  Border.all(color: AppTokens.accent.withOpacity(0.35)),
            ),
            child: Text(
              '${widget.questionCount}Q',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppTokens.accent,
              ),
            ),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    switch (_phase) {
      case _IPhase.intro:
        return _buildIntro();
      case _IPhase.generating:
        return _buildGenerating();
      case _IPhase.tts:
        return _buildTts();
      case _IPhase.countdown:
        return _buildCountdown();
      case _IPhase.done:
        return _buildDone();
    }
  }

  Widget _buildIntro() {
    final isGeneric = widget.selectedTexts.isEmpty;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 40),
      child: Column(
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppTokens.accent.withOpacity(0.12),
              border:
                  Border.all(color: AppTokens.accent.withOpacity(0.35)),
            ),
            child: const Icon(
              Icons.record_voice_over_rounded,
              color: Colors.white70,
              size: 36,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Job interview',
            style: TextStyle(
              color: AppTokens.textPrimary,
              fontSize: 26,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${widget.questionCount} questions · ~40 seconds each',
            style: TextStyle(color: AppTokens.textMuted, fontSize: 13),
          ),
          const SizedBox(height: 28),
          _infoCard(isGeneric),
          const SizedBox(height: 14),
          _recordingNotice(),
          const SizedBox(height: 32),
          SizedBox(
            width: double.infinity,
            height: 54,
            child: ElevatedButton(
              onPressed: _proceedFromIntro,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTokens.accent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.circular(AppTokens.radiusLg),
                ),
              ),
              child: const Text(
                'Start interview',
                style:
                    TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoCard(bool isGeneric) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: AppTokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.lightbulb_outline_rounded,
                  color: AppTokens.gold, size: 16),
              const SizedBox(width: 8),
              Text(
                'How this works',
                style: TextStyle(
                  color: AppTokens.textPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (!isGeneric)
            _bullet(
              'Questions are based on your ${widget.selectedTexts.length} '
              'selected phrase${widget.selectedTexts.length == 1 ? '' : 's'}',
            )
          else
            _bullet('Using 12 generic customer service interview questions'),
          _bullet('Each question is read aloud — listen carefully'),
          _bullet('Recording starts automatically after the question'),
          _bullet('Tap "Done speaking" early or let the timer run out'),
          _bullet('After all questions: listen back and score yourself'),
        ],
      ),
    );
  }

  Widget _recordingNotice() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTokens.danger.withOpacity(0.08),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: AppTokens.danger.withOpacity(0.3)),
      ),
      child: Row(
        children: [
          Icon(Icons.fiber_manual_record,
              color: AppTokens.danger, size: 13),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Recording starts automatically after each question is read aloud.',
              style: TextStyle(color: AppTokens.danger, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bullet(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 6),
            width: 4,
            height: 4,
            decoration: BoxDecoration(
              color: AppTokens.accent,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: AppTokens.textSecondary,
                fontSize: 13,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGenerating() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppTokens.accent.withOpacity(0.1),
              border:
                  Border.all(color: AppTokens.accent.withOpacity(0.3)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: CircularProgressIndicator(
                  strokeWidth: 2.5, color: AppTokens.accent),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Preparing your interview questions…',
            style:
                TextStyle(color: AppTokens.textSecondary, fontSize: 14),
          ),
          const SizedBox(height: 8),
          Text(
            'This may take a few seconds',
            style: TextStyle(color: AppTokens.textMuted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildTts() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppTokens.accent.withOpacity(0.1),
              border:
                  Border.all(color: AppTokens.accent.withOpacity(0.4)),
            ),
            child: Icon(Icons.volume_up_rounded,
                color: AppTokens.accent, size: 32),
          ),
          const SizedBox(height: 16),
          Text(
            'Listen to the question…',
            style:
                TextStyle(color: AppTokens.textSecondary, fontSize: 14),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 40),
            child: Text(
              _currentQuestion,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppTokens.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.w500,
                height: 1.5,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Recording starts when audio finishes',
            style: TextStyle(color: AppTokens.textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _buildCountdown() {
    final progress = _secondsLeft / _secondsPerQuestion;
    final color = progress > 0.5
        ? AppTokens.teal
        : progress > 0.25
            ? AppTokens.gold
            : AppTokens.danger;

    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
            child: Column(
              children: [
                const SizedBox(height: 12),
                SizedBox(
                  width: 110,
                  height: 110,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox.expand(
                        child: CustomPaint(
                          painter: _ArcPainter(
                              progress: progress, color: color),
                        ),
                      ),
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            '$_secondsLeft',
                            style: TextStyle(
                              color: color,
                              fontSize: 32,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            'sec',
                            style: TextStyle(
                                color: AppTokens.textMuted, fontSize: 11),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppTokens.bgCard,
                    borderRadius:
                        BorderRadius.circular(AppTokens.radiusLg),
                    border: Border.all(
                        color: AppTokens.accent.withOpacity(0.3)),
                  ),
                  child: Text(
                    _currentQuestion,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppTokens.textPrimary,
                      fontSize: 17,
                      fontWeight: FontWeight.w500,
                      height: 1.6,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppTokens.danger.withOpacity(0.15),
                        border: Border.all(
                            color: AppTokens.danger.withOpacity(0.5)),
                      ),
                      child: Icon(Icons.mic_rounded,
                          color: AppTokens.danger, size: 22),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Recording your answer…',
                      style: TextStyle(
                          color: AppTokens.danger, fontSize: 13),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Container(
          color: AppTokens.bgDeep,
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          child: SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton.icon(
              onPressed: _onDoneTapped,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTokens.bgElevated,
                foregroundColor: AppTokens.textPrimary,
                side: BorderSide(color: AppTokens.border),
                shape: RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.circular(AppTokens.radiusLg),
                ),
              ),
              icon: Icon(Icons.check_circle_outline_rounded,
                  size: 18, color: AppTokens.teal),
              label: const Text(
                'Done speaking',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDone() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppTokens.teal.withOpacity(0.12),
              border:
                  Border.all(color: AppTokens.teal.withOpacity(0.4)),
            ),
            child: Icon(Icons.check_rounded,
                color: AppTokens.teal, size: 32),
          ),
          const SizedBox(height: 14),
          Text(
            'Saved!',
            style: TextStyle(
              color: AppTokens.teal,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 3. INTERVIEW REVIEW SCREEN
// ═══════════════════════════════════════════════════════════════════════════

class InterviewReviewScreen extends StatefulWidget {
  final List<RecordedQuestion> recordings;
  const InterviewReviewScreen({super.key, required this.recordings});

  @override
  State<InterviewReviewScreen> createState() =>
      _InterviewReviewScreenState();
}

class _InterviewReviewScreenState extends State<InterviewReviewScreen> {
  int _current = 0;

  RecordedQuestion get _rec => widget.recordings[_current];
  int get _total => widget.recordings.length;
  bool get _allScored => widget.recordings.every((r) => r.selfScore != null);

  void _setScore(int score) => setState(() => _rec.selfScore = score);
  void _next() {
    if (_current < _total - 1) setState(() => _current++);
  }

  void _prev() {
    if (_current > 0) setState(() => _current--);
  }

  void _submitResults() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) =>
            InterviewResultScreen(recordings: widget.recordings),
      ),
    );
  }

  static const List<String> _criteria = [
    'Did I answer the question directly and clearly?',
    'Did I speak for an adequate length of time?',
    'Did I use correct grammar and natural vocabulary?',
    'Did I sound confident and fluent?',
    'Did I avoid long pauses or filler words?',
  ];

  @override
  Widget build(BuildContext context) {
    final scored =
        widget.recordings.where((r) => r.selfScore != null).length;

    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgDeep,
        elevation: 0,
        automaticallyImplyLeading: false,
        title: const Text(
          'Self review',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(
                '$scored/$_total scored',
                style:
                    TextStyle(color: AppTokens.textMuted, fontSize: 12),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          LinearProgressIndicator(
            value: scored / _total,
            backgroundColor: AppTokens.border,
            valueColor:
                AlwaysStoppedAnimation<Color>(AppTokens.accent),
            minHeight: 3,
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
              child: Column(
                children: [
                  Row(
                    children: [
                      IconButton(
                        onPressed: _current > 0 ? _prev : null,
                        icon: Icon(
                          Icons.arrow_back_ios_rounded,
                          color: _current > 0
                              ? AppTokens.accent
                              : AppTokens.border,
                        ),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            const Text('🎙️',
                                style: TextStyle(fontSize: 22)),
                            Text(
                              'Question ${_current + 1} of $_total',
                              style: TextStyle(
                                color: AppTokens.textPrimary,
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed:
                            _current < _total - 1 ? _next : null,
                        icon: Icon(
                          Icons.arrow_forward_ios_rounded,
                          color: _current < _total - 1
                              ? AppTokens.accent
                              : AppTokens.border,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppTokens.bgCard,
                      borderRadius:
                          BorderRadius.circular(AppTokens.radiusLg),
                      border: Border.all(color: AppTokens.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'QUESTION',
                          style: TextStyle(
                            color: AppTokens.textMuted,
                            fontSize: 10,
                            letterSpacing: 1.2,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _rec.question,
                          style: TextStyle(
                            color: AppTokens.textPrimary,
                            fontSize: 15,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  AudioPlayerCard(
                    key: ValueKey(_current),
                    audioPath: _rec.audioPath,
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppTokens.bgCard,
                      borderRadius:
                          BorderRadius.circular(AppTokens.radiusLg),
                      border: Border.all(color: AppTokens.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.checklist_rounded,
                                color: AppTokens.gold, size: 15),
                            const SizedBox(width: 6),
                            Text(
                              'Scoring criteria',
                              style: TextStyle(
                                color: AppTokens.textPrimary,
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ..._criteria.map(
                          (c) => Padding(
                            padding: const EdgeInsets.only(bottom: 5),
                            child: Row(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                Container(
                                  margin:
                                      const EdgeInsets.only(top: 6),
                                  width: 4,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: AppTokens.gold,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    c,
                                    style: TextStyle(
                                      color: AppTokens.textSecondary,
                                      fontSize: 12,
                                      height: 1.5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  ScorePicker(
                    currentScore: _rec.selfScore,
                    onScore: _setScore,
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      if (_current > 0)
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _prev,
                            style: OutlinedButton.styleFrom(
                              side:
                                  BorderSide(color: AppTokens.border),
                              foregroundColor: AppTokens.textSecondary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                    AppTokens.radiusMd),
                              ),
                            ),
                            child: const Text('Previous'),
                          ),
                        ),
                      if (_current > 0) const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: _current < _total - 1
                            ? ElevatedButton(
                                onPressed: _next,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTokens.accent,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius:
                                        BorderRadius.circular(
                                            AppTokens.radiusMd),
                                  ),
                                ),
                                child: const Text(
                                  'Next',
                                  style: TextStyle(
                                      fontWeight: FontWeight.w700),
                                ),
                              )
                            : ElevatedButton(
                                onPressed: _allScored
                                    ? _submitResults
                                    : null,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: _allScored
                                      ? AppTokens.accent
                                      : AppTokens.border,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius:
                                        BorderRadius.circular(
                                            AppTokens.radiusMd),
                                  ),
                                ),
                                child: Text(
                                  _allScored
                                      ? 'See results →'
                                      : 'Score all first',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 4. INTERVIEW RESULT SCREEN
// ═══════════════════════════════════════════════════════════════════════════

class InterviewResultScreen extends StatefulWidget {
  final List<RecordedQuestion> recordings;
  const InterviewResultScreen({super.key, required this.recordings});

  @override
  State<InterviewResultScreen> createState() =>
      _InterviewResultScreenState();
}

class _InterviewResultScreenState extends State<InterviewResultScreen>
    with SingleTickerProviderStateMixin {
  late double _gseScore;
  late AnimationController _enterCtrl;
  late Animation<double> _fadeIn;

  @override
  void initState() {
    super.initState();
    _enterCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _fadeIn = CurvedAnimation(parent: _enterCtrl, curve: Curves.easeOut);
    _gseScore = _computeGse();
    _enterCtrl.forward();
  }

  @override
  void dispose() {
    _enterCtrl.dispose();
    super.dispose();
  }

  double _computeGse() {
    if (widget.recordings.isEmpty) return 20;
    final total = widget.recordings.fold<int>(
      0,
      (sum, r) => sum + (r.selfScore ?? 0),
    );
    return 20 + (total / widget.recordings.length / 10) * 60;
  }

  String get _label {
    if (_gseScore >= 66) return 'Advanced (B2–C1)';
    if (_gseScore >= 51) return 'Upper-intermediate (B1–B2)';
    if (_gseScore >= 36) return 'Intermediate (A2–B1)';
    return 'Elementary (A1–A2)';
  }

  String get _interviewLabel {
    if (_gseScore >= 66) return 'Excellent performance';
    if (_gseScore >= 51) return 'Strong performance';
    if (_gseScore >= 36) return 'Good — keep practising';
    return 'Needs improvement';
  }

  Color get _color {
    if (_gseScore >= 66) return AppTokens.teal;
    if (_gseScore >= 51) return AppTokens.accent;
    if (_gseScore >= 36) return AppTokens.gold;
    return AppTokens.danger;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgDeep,
        elevation: 0,
        automaticallyImplyLeading: false,
        title: const Text(
          'Interview results',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
      body: FadeTransition(
        opacity: _fadeIn,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 48),
          child: Column(
            children: [
              _scoreHero(),
              const SizedBox(height: 24),
              _answerSheet(),
              const SizedBox(height: 24),
              _tips(),
              const SizedBox(height: 32),
              _buttons(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scoreHero() {
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: _color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: _color.withOpacity(0.35)),
      ),
      child: Column(
        children: [
          Text(
            _gseScore.toStringAsFixed(0),
            style: TextStyle(
              color: _color,
              fontSize: 72,
              fontWeight: FontWeight.w900,
              height: 1,
            ),
          ),
          Text(
            '/ 80  GSE Score',
            style:
                TextStyle(color: AppTokens.textMuted, fontSize: 13),
          ),
          const SizedBox(height: 14),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            decoration: BoxDecoration(
              color: _color.withOpacity(0.12),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _color.withOpacity(0.35)),
            ),
            child: Text(
              _label,
              style: TextStyle(
                color: _color,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _interviewLabel,
            style:
                TextStyle(color: AppTokens.textSecondary, fontSize: 14),
          ),
          const SizedBox(height: 20),
          _GseBar(score: _gseScore, color: _color),
        ],
      ),
    );
  }

  Widget _answerSheet() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: AppTokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.description_outlined,
                  color: AppTokens.accent, size: 15),
              const SizedBox(width: 8),
              Text(
                'Answer sheet',
                style: TextStyle(
                  color: AppTokens.textPrimary,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ...widget.recordings.asMap().entries.map((e) {
            final i = e.key;
            final rec = e.value;
            final score = rec.selfScore ?? 0;
            final c = score >= 7
                ? AppTokens.teal
                : score >= 4
                    ? AppTokens.gold
                    : AppTokens.danger;
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTokens.bgElevated,
                borderRadius:
                    BorderRadius.circular(AppTokens.radiusMd),
                border: Border.all(color: c.withOpacity(0.2)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: c.withOpacity(0.12),
                      border:
                          Border.all(color: c.withOpacity(0.4)),
                    ),
                    child: Center(
                      child: Text(
                        '$score',
                        style: TextStyle(
                          color: c,
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Q${i + 1}',
                          style: TextStyle(
                            color: AppTokens.textMuted,
                            fontSize: 10,
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          rec.question,
                          style: TextStyle(
                            color: AppTokens.textSecondary,
                            fontSize: 12,
                            height: 1.4,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _tips() {
    final tips = _gseScore >= 66
        ? [
            'Great fluency — focus on vocabulary range to sound more natural.',
            'Try more complex sentence structures in your answers.',
            'Practice industry-specific vocabulary for your target role.',
          ]
        : _gseScore >= 51
            ? [
                'Work on connecting your answers to specific examples.',
                'Reduce filler words by pausing confidently instead.',
                'Expand answers with 2–3 supporting points per question.',
              ]
            : _gseScore >= 36
                ? [
                    'Focus on answering the question directly before adding detail.',
                    'Practice common interview phrases: "In my experience…", "For example…"',
                    'Record yourself daily and compare to your previous attempts.',
                  ]
                : [
                    'Study common interview question patterns and ideal answer structures.',
                    'Practice speaking for at least 30 seconds on any topic daily.',
                    'Listen to native-level interviews and shadow the speakers.',
                  ];

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: AppTokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.tips_and_updates_rounded,
                  color: AppTokens.gold, size: 15),
              const SizedBox(width: 8),
              Text(
                'Coaching tips',
                style: TextStyle(
                  color: AppTokens.textPrimary,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...tips.map(
            (t) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    margin: const EdgeInsets.only(top: 6),
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppTokens.gold,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      t,
                      style: TextStyle(
                        color: AppTokens.textSecondary,
                        fontSize: 13,
                        height: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buttons() {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: ElevatedButton.icon(
        onPressed: () => Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(
              builder: (_) => const StarredInterviewScreen()),
          (_) => false,
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTokens.accent,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTokens.radiusLg),
          ),
        ),
        icon: const Icon(Icons.refresh_rounded, size: 18),
        label: const Text(
          'Practice again',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 5. LOCAL HELPERS (arc painter + GSE bar)
// ═══════════════════════════════════════════════════════════════════════════

class _ArcPainter extends CustomPainter {
  final double progress;
  final Color color;
  _ArcPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 6;
    const stroke = 6.0;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = AppTokens.border,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_ArcPainter old) =>
      old.progress != progress || old.color != color;
}

class _GseBar extends StatelessWidget {
  final double score;
  final Color color;
  const _GseBar({required this.score, required this.color});

  @override
  Widget build(BuildContext context) {
    final pct = ((score - 20) / 60).clamp(0.0, 1.0);
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: ['20', '40', '60', '80']
              .map(
                (l) => Text(
                  l,
                  style: TextStyle(
                      color: AppTokens.textMuted, fontSize: 10),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: pct,
            minHeight: 12,
            backgroundColor: AppTokens.border,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}