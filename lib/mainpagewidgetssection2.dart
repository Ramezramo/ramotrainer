import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ramotrainer/shadwing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:ramotrainer/ai_discussion_panel.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/conversation_screen.dart';
import 'package:ramotrainer/dictionary_service.dart';
import 'package:ramotrainer/main.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:ramotrainer/marking_service.dart';

// ─────────────────────────────────────────────────────────────────────────────
// this is the second section of the main page mainpagewidgetssection2.dart contains some widgets i moved into it from the main file
// ─────────────────────────────────────────────────────────────────────────────

List<String> splitIntoSentences(String text) => text
    .trim()
    .split(RegExp(r'(?<=[.!?])\s+'))
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty)
    .toList();

String _formatDate(DateTime dt) {
  final now = DateTime.now();
  final diff = now.difference(dt);
  if (diff.inSeconds < 60) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays == 1) return 'Yesterday';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${dt.day}/${dt.month}/${dt.year}';
}

enum ExerciseType { read, fillBlank, scramble, firstLetters, recall }

extension ExerciseTypeMeta on ExerciseType {
  String get label => const {
    ExerciseType.read: 'Read It',
    ExerciseType.fillBlank: 'Fill the Blank',
    ExerciseType.scramble: 'Scramble',
    ExerciseType.firstLetters: 'First Letters',
    ExerciseType.recall: 'Recall',
  }[this]!;

  IconData get icon => const {
    ExerciseType.read: Icons.menu_book_rounded,
    ExerciseType.fillBlank: Icons.edit_note,
    ExerciseType.scramble: Icons.shuffle,
    ExerciseType.firstLetters: Icons.sort_by_alpha,
    ExerciseType.recall: Icons.psychology,
  }[this]!;
}

class SentenceInfo extends StatelessWidget {
  const SentenceInfo({required this.sentences});
  final List<String> sentences;

  @override
  Widget build(BuildContext context) {
    return Text(
      '${sentences.length} sentence(s) · 5 steps each'
      ' (Read → Fill → Scramble → Letters → Recall)',
      style: TextStyle(
        fontSize: 13,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class SentenceChips extends StatelessWidget {
  const SentenceChips({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: List.generate(
        count,
        (i) => Chip(
          label: Text(
            '${i + 1}',
            style: TextStyle(
              fontSize: 12,
              color: cs.onPrimaryContainer,
              fontWeight: FontWeight.bold,
            ),
          ),
          backgroundColor: cs.primaryContainer,
          side: BorderSide.none,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Interview Prompt Helper
// ─────────────────────────────────────────────────────────────────────────────
// ─────────────────────────────────────────────────────────────────────────────
// Interview Prompt Helper — Dynamic Question Generation (Voice Chat)
// ─────────────────────────────────────────────────────────────────────────────
Future<String> buildInterviewPrompt(List<String> selectedTexts) async {
  final lang = AppConfig.learningLang; // 'de' | 'en'
  final isGerman = lang == 'de';

  final interviewLang       = isGerman ? 'German'  : 'English';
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

  // ── Questions block ────────────────────────────────────────────────────────
  String questionsBlock;

  if (selectedTexts.isEmpty) {
    questionsBlock = '''
Generate 12 natural $interviewLang interview questions for a Customer Service or Call Center role.
Cover these topics: role knowledge, key agent qualities, handling stress, handling angry customers,
biggest weakness, teamwork vs solo work, 5-year goals, personal ambitions, self-improvement habits,
flexibility, hobbies, and motivation.
For each question, privately generate an ideal answer to use for evaluation.
''';
  } else if (selectedTexts.length == 1) {
    final item = selectedTexts.first;

    final generatedQuestion = await AiService.ask('''
You will receive one item. It may be a question, an answer, or both.
Output exactly one $interviewLang interview question.
If it is already a question, use it as-is.
If it is an answer, infer the most natural matching question.
If it contains both, extract only the question part.
Output only the question, nothing else.

Item:
$item
''');

    questionsBlock = '''
Ask exactly this one question in $interviewLang:
$generatedQuestion

Use the candidate's prepared text below as your private ideal answer benchmark. Never reveal it.

Candidate's prepared text:
$item
''';
  } else {
    final items = selectedTexts
        .asMap()
        .entries
        .map((e) => '${e.key + 1}. ${e.value}')
        .join('\n');

    final generatedQuestions = await AiService.ask('''
You will receive a list of items. Each item may be a question, an answer, or both.
For each item, output the matching $interviewLang interview question.
If it is already a question, use it as-is.
If it is an answer, infer the most natural matching question.
If it contains both, extract only the question part.
Output only a numbered list of $interviewLang questions, one per line. Nothing else.

Items:
$items
''');

    questionsBlock = '''
Ask exactly these questions in order, one at a time in $interviewLang:
$generatedQuestions

For each question, use the candidate's corresponding prepared text below as your private ideal answer benchmark. Never reveal it.

Candidate's prepared texts:
${selectedTexts.asMap().entries.map((e) => '${e.key + 1}. ${e.value}').join('\n')}
''';
  }

  // ── Final prompt ───────────────────────────────────────────────────────────
  return '''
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
}


// ─────────────────────────────────────────────────────────────────────────────
// Interview Prompt Bottom Sheet
// ─────────────────────────────────────────────────────────────────────────────
class InterviewPromptSheet extends StatefulWidget {
  const InterviewPromptSheet({required this.selectedTexts});
  final List<String> selectedTexts;

  @override
  State<InterviewPromptSheet> createState() => _InterviewPromptSheetState();
}

class _InterviewPromptSheetState extends State<InterviewPromptSheet> {
  late Future<String> _promptFuture;

  @override
  void initState() {
    super.initState();
    _promptFuture = buildInterviewPrompt(widget.selectedTexts);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _promptFuture,
      builder: (context, snapshot) {
        final isLoading = !snapshot.hasData && !snapshot.hasError;
        final prompt = snapshot.data ?? '';

        return Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          decoration: BoxDecoration(
            color: AppTokens.bgCard,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppTokens.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // ── Header ────────────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 12, 0),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: AppTokens.teal.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: const Icon(
                        Icons.record_voice_over_rounded,
                        color: AppTokens.teal,
                        size: 17,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Interview Prompt',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppTokens.textPrimary,
                            ),
                          ),
                          Text(
                            isLoading
                                ? 'Preparing questions...'
                                : 'German mock interview · Customer Service',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      color: AppTokens.textSecondary,
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),

              // ── Context badge ─────────────────────────────────────────
              if (widget.selectedTexts.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppTokens.teal.withOpacity(0.07),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppTokens.teal.withOpacity(0.25),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.auto_awesome_rounded,
                          size: 13,
                          color: AppTokens.teal,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${widget.selectedTexts.length} phrase${widget.selectedTexts.length == 1 ? '' : 's'} added as context for the AI',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTokens.teal,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // ── Prompt preview ────────────────────────────────────────
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                  child: Container(
                    constraints: const BoxConstraints(maxHeight: 220),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTokens.bgDeep,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTokens.border),
                    ),
                    child: isLoading
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppTokens.teal,
                              ),
                            ),
                          )
                        : SingleChildScrollView(
                            child: Text(
                              prompt,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppTokens.textSecondary,
                                height: 1.55,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                  ),
                ),
              ),

              // ── Action buttons ────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                child: Row(
                  children: [
                    Expanded(
                      child: _SheetActionBtn(
                        icon: Icons.copy_rounded,
                        label: 'Copy Prompt',
                        color: AppTokens.accent,
                        onTap: isLoading
                            ? null
                            : () async {
                                await Clipboard.setData(
                                  ClipboardData(text: prompt),
                                );
                                if (context.mounted) {
                                  Navigator.pop(context);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Prompt copied to clipboard',
                                      ),
                                      duration: Duration(seconds: 2),
                                    ),
                                  );
                                }
                              },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _SheetActionBtn(
                        icon: Icons.share_rounded,
                        label: 'Share',
                        color: AppTokens.teal,
                        onTap: isLoading
                            ? null
                            : () async {
                                Navigator.pop(context);
                                await Share.share(
                                  prompt,
                                  subject: 'German Interview Prompt',
                                );
                              },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SheetActionBtn extends StatelessWidget {
  const _SheetActionBtn({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap; // 👈 nullable

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 46,
      child: ElevatedButton.icon(
        onPressed: onTap, // 👈 null automatically disables the button
        icon: Icon(icon, size: 16),
        label: Text(
          label,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: color.withOpacity(0.14),
          foregroundColor: color,
          elevation: 0,
          side: BorderSide(color: color.withOpacity(0.3)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
        ),
      ),
    );
  }
}

// helper to open the sheet from any state
void _showInterviewSheet(BuildContext context, List<String> selectedTexts) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => InterviewPromptSheet(selectedTexts: selectedTexts),
  );
}

// ══════════════════════════════════════════════════════════════════════════════
//  _MultiPhraseSheet
// ══════════════════════════════════════════════════════════════════════════════
class MultiPhraseSheet extends StatefulWidget {
  const MultiPhraseSheet({required this.onSave});
  final Future<void> Function(List<String> phrases) onSave;

  @override
  State<MultiPhraseSheet> createState() => _MultiPhraseSheetState();
}

class _MultiPhraseSheetState extends State<MultiPhraseSheet> {
  static const _sep = '>>>';
  bool _saving = false;
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.trim().isEmpty) {
      _snack('Clipboard is empty');
      return;
    }
    _controller.text = text;
    _controller.selection = TextSelection.collapsed(offset: text.length);
  }

  Future<void> _previewAndSave() async {
    final raw = _controller.text;
    if (raw.trim().isEmpty) {
      _snack('Nothing to save');
      return;
    }

    final phrases = raw
        .split(_sep)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    if (phrases.isEmpty) {
      _snack('Nothing to save');
      return;
    }

    if (!mounted) return;
    final result = await showDialog<Object>(
      context: context,
      builder: (ctx) => PreviewDialog(phrases: phrases),
    );

    if (result == null || result == false) return;

    final toSave = result is List<String> ? result : phrases;

    setState(() => _saving = true);
    await widget.onSave(toSave);
    if (mounted) Navigator.pop(context, toSave.length);
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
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
          // ── Header ──
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AppTokens.gold.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.playlist_add_rounded,
                  color: AppTokens.gold,
                  size: 16,
                ),
              ),
              const SizedBox(width: 10),
              const Text(
                'Add Multiple Phrases',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppTokens.textPrimary,
                ),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                color: AppTokens.textSecondary,
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // ── Hint box ──
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTokens.bgDeep,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTokens.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: const [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 14,
                      color: AppTokens.textSecondary,
                    ),
                    SizedBox(width: 6),
                    Text(
                      'How it works',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTokens.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'Separate each phrase with  >>>\n'
                  'Type directly or paste from clipboard.',
                  style: TextStyle(
                    fontSize: 13,
                    color: AppTokens.textPrimary,
                    height: 1.6,
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppTokens.gold.withOpacity(0.07),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppTokens.gold.withOpacity(0.25)),
                  ),
                  child: const Text(
                    'Phrase one  >>>  Phrase two  >>>  Phrase three',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppTokens.gold,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // ── TextField label + Paste button ──
          Row(
            children: [
              const Text(
                'Your phrases',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTokens.textSecondary,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: _pasteFromClipboard,
                style: TextButton.styleFrom(
                  foregroundColor: AppTokens.gold,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.content_paste_rounded, size: 14),
                label: const Text(
                  'Paste',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),

          // ── TextField ──
          TextField(
            controller: _controller,
            maxLines: 5,
            minLines: 3,
            style: const TextStyle(
              fontSize: 13,
              color: AppTokens.textPrimary,
              height: 1.6,
            ),
            decoration: InputDecoration(
              hintText: 'Phrase one  >>>  Phrase two  >>>  …',
              hintStyle: TextStyle(
                fontSize: 12,
                color: AppTokens.textSecondary.withOpacity(0.5),
              ),
              filled: true,
              fillColor: AppTokens.bgDeep,
              contentPadding: const EdgeInsets.all(12),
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
                borderSide: BorderSide(
                  color: AppTokens.gold.withOpacity(0.6),
                  width: 1.5,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // ── Preview & Save button ──
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _saving ? null : _previewAndSave,
              style: FilledButton.styleFrom(
                backgroundColor: AppTokens.gold,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.black54,
                      ),
                    )
                  : const Icon(Icons.preview_rounded, size: 18),
              label: Text(
                _saving ? 'Saving…' : 'Preview & Save',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class DialogButton extends StatelessWidget {
  const DialogButton({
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
// App Dialog & TextField
// ─────────────────────────────────────────────────────────────────────────────

class AppDialog extends StatelessWidget {
  const AppDialog({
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

class AppTextField extends StatelessWidget {
  const AppTextField({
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

// ─────────────────────────────────────────────────────────────────────────────
// Empty state
// ─────────────────────────────────────────────────────────────────────────────

class EmptyStatecolor extends StatelessWidget {
  const EmptyStatecolor({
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

  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';

  // ── Use AppConfig.learningLang as the static source of truth ─────────────
  String get _lang => AppConfig.learningLang;

  List<TextEntry> get _filteredEntries {
    if (_searchQuery.isEmpty) return _entries;
    final q = _searchQuery.toLowerCase();
    return _entries.where((e) => e.text.toLowerCase().contains(q)).toList();
  }

  bool get _allSelected =>
      _entries.isNotEmpty && _selectedIds.length == _entries.length;

  @override
  void initState() {
    super.initState();
    _load();
    _searchCtrl.addListener(
      () => setState(() => _searchQuery = _searchCtrl.text.trim()),
    );
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final entries = await TextHistoryService.load(); // ← lang-scoped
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
    await TextHistoryService.delete(id); // ← lang-scoped
    setState(() {
      _entries.removeWhere((e) => e.id == id);
      _selectedIds.remove(id);
    });
  }

  Future<void> _deleteSelected() async {
    final confirmed = await confirmDelete(
      context,
      'Delete ${_selectedIds.length} entries?',
    );
    if (!confirmed) return;
    for (final id in List<String>.from(_selectedIds))
      await TextHistoryService.delete(id); // ← lang-scoped
    setState(() {
      _entries.removeWhere((e) => _selectedIds.contains(e.id));
      _selectedIds.clear();
      _selecting = false;
    });
  }

  Future<void> _clearAll() async {
    final confirmed = await confirmDelete(context, 'Clear all history?');
    if (!confirmed) return;
    await TextHistoryService.clear(); // ← lang-scoped
    if (mounted)
      setState(() {
        _entries = [];
        _selectedIds.clear();
        _selecting = false;
      });
  }

  Future<void> _saveToImportant(TextEntry entry) async {
    final already = await SavedTextsService.isSaved(
      entry.text,
    ); // ← lang-scoped
    if (already) {
      _snack('Already in saved texts');
      return;
    }
    await SavedTextsService.save(entry.text); // ← lang-scoped
    _snack('Saved ⭐');
  }

  Future<void> _saveSelectedToImportant() async {
    final selected = _entries
        .where((e) => _selectedIds.contains(e.id))
        .toList();
    int count = 0;
    for (final e in selected) {
      if (!await SavedTextsService.isSaved(e.text)) {
        // ← lang-scoped
        await SavedTextsService.save(e.text); // ← lang-scoped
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

  void _openInterviewSheet() {
    final selected = _entries
        .where((e) => _selectedIds.contains(e.id))
        .map((e) => e.text)
        .toList();
    _showInterviewSheet(context, selected);
  }

  void _loadAndGoBack(TextEntry entry) {
    widget.onSelect(entry.text);
    Navigator.pop(context);
  }

  void _snack(String msg) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
  );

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

  @override
  Widget build(BuildContext context) {
    final displayed = _filteredEntries;
    // ── Language label shown in the app bar ───────────────────────────────
    final langLabel = _lang == 'de' ? '🇩🇪 DE' : '🇬🇧 EN';

    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: _selecting ? _selectAppBar() : _normalAppBar(langLabel),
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
                      ? EmptyStatecolor(
                          icon: Icons.history_rounded,
                          color: AppTokens.blue,
                          title: 'No history yet',
                          subtitle: 'Phrases you train with will appear here.',
                        )
                      : displayed.isEmpty
                      ? EmptyStatecolor(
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
                            if (_selecting)
                              return SelectableCard(
                                entry: entry,
                                isSelected: isSelected,
                                onTap: () => _toggleSelect(entry.id),
                              );
                            return GestureDetector(
                              onLongPress: () {
                                _enterSelectMode();
                                _toggleSelect(entry.id);
                              },
                              child: EntryCard(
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

  PreferredSizeWidget _normalAppBar(String langLabel) => AppBar(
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
        const SizedBox(width: 8),
        // ── Shows which language bucket is currently displayed ──────────
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: (_lang == 'de' ? AppTokens.accent : AppTokens.teal)
                .withOpacity(0.12),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: (_lang == 'de' ? AppTokens.accent : AppTokens.teal)
                  .withOpacity(0.35),
            ),
          ),
          child: Text(
            langLabel,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: _lang == 'de' ? AppTokens.accent : AppTokens.teal,
            ),
          ),
        ),
      ],
    ),
    actions: [
      if (_entries.isNotEmpty) ...[
        AppBarBtn(
          icon: Icons.copy_all_rounded,
          tooltip: 'Copy all',
          onTap: _copyAll,
        ),
        AppBarBtn(
          icon: Icons.checklist_rounded,
          tooltip: 'Select',
          onTap: _enterSelectMode,
        ),
        AppBarBtn(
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
      IconButton(
        icon: const Icon(Icons.record_voice_over_rounded, size: 20),
        color: AppTokens.teal,
        tooltip: 'Interview Prompt',
        onPressed: _openInterviewSheet,
      ),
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
            child: BottomBarBtn(
              label: _selectedIds.isEmpty
                  ? 'Copy'
                  : 'Copy (${_selectedIds.length})',
              icon: Icons.copy_rounded,
              color: AppTokens.accent,
              onTap: _selectedIds.isEmpty ? null : _copySelected,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: BottomBarBtn(
              label: _selectedIds.isEmpty
                  ? 'Save'
                  : 'Save (${_selectedIds.length})',
              icon: Icons.star_rounded,
              color: AppTokens.gold,
              onTap: _selectedIds.isEmpty ? null : _saveSelectedToImportant,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: BottomBarBtn(
              label: 'Interview',
              icon: Icons.record_voice_over_rounded,
              color: AppTokens.teal,
              onTap: _openInterviewSheet,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: BottomBarBtn(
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

class SelectableCard extends StatelessWidget {
  const SelectableCard({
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
// AppBar action button
// ─────────────────────────────────────────────────────────────────────────────

class AppBarBtn extends StatelessWidget {
  const AppBarBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: Icon(icon, size: 20),
    color: AppTokens.textSecondary,
    tooltip: tooltip,
    onPressed: onTap,
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Storage tile
// ─────────────────────────────────────────────────────────────────────────────

class StorageTile extends StatelessWidget {
  const StorageTile({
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

class PlayerNavBtn extends StatelessWidget {
  const PlayerNavBtn({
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

class ToolbarBtn extends StatelessWidget {
  const ToolbarBtn({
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

class CompactTextField extends StatelessWidget {
  const CompactTextField({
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

class SmallActionBtn extends StatelessWidget {
  const SmallActionBtn({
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

class SectionLabel extends StatelessWidget {
  const SectionLabel({required this.label});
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

  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';

  // ── Use AppConfig.learningLang as the static source of truth ─────────────
  String get _lang => AppConfig.learningLang;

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

  bool get _allSelected =>
      _entries.isNotEmpty && _selectedIds.length == _entries.length;

  @override
  void initState() {
    super.initState();
    _load();
    _searchCtrl.addListener(
      () => setState(() => _searchQuery = _searchCtrl.text.trim()),
    );
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final entries = await SavedTextsService.load(); // ← lang-scoped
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

  Future<void> _copyAllWithDivider() async {
    await Clipboard.setData(
      ClipboardData(text: _entries.map((e) => e.text).join('\n>>>\n')),
    );
    if (!mounted) return;
    _snack('All ${_entries.length} texts copied');
  }

  Future<void> _delete(String id) async {
    await SavedTextsService.delete(id); // ← lang-scoped
    setState(() {
      _entries.removeWhere((e) => e.id == id);
      _selectedIds.remove(id);
    });
  }

  Future<void> _deleteSelected() async {
    final confirmed = await confirmDelete(
      context,
      'Delete ${_selectedIds.length} saved texts?',
    );
    if (!confirmed) return;
    for (final id in List<String>.from(_selectedIds))
      await SavedTextsService.delete(id); // ← lang-scoped
    setState(() {
      _entries.removeWhere((e) => _selectedIds.contains(e.id));
      _selectedIds.clear();
      _selecting = false;
    });
  }

  Future<void> _clearAll() async {
    final confirmed = await confirmDelete(context, 'Remove all saved texts?');
    if (!confirmed) return;
    await SavedTextsService.clear(); // ← lang-scoped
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
      builder: (ctx) => AppDialog(
        title: 'Edit label',
        child: AppTextField(
          controller: ctrl,
          hintText: 'Label for this text',
          autofocus: true,
          onSubmitted: (_) => Navigator.pop(ctx, ctrl.text.trim()),
        ),
        actions: [
          DialogButton(label: 'Cancel', onTap: () => Navigator.pop(ctx)),
          DialogButton(
            label: 'Save',
            filled: true,
            onTap: () => Navigator.pop(ctx, ctrl.text.trim()),
          ),
        ],
      ),
    );
    if (result == null) return;
    await SavedTextsService.updateLabel(entry.id, result); // ← lang-scoped
    final idx = _entries.indexWhere((e) => e.id == entry.id);
    if (idx != -1 && mounted)
      setState(() => _entries[idx] = _entries[idx].copyWith(label: result));
  }

  void _openInterviewSheet() {
    final selected = _entries
        .where((e) => _selectedIds.contains(e.id))
        .map((e) => e.text)
        .toList();
    _showInterviewSheet(context, selected);
  }

  void _loadAndGoBack(TextEntry entry) {
    widget.onSelect(entry.text);
    Navigator.pop(context);
  }

  void _snack(String msg) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
  );

  Future<void> _openMultiAdder() async {
    final result = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => MultiPhraseSheet(
        onSave: (phrases) async {
          for (final p in phrases)
            await SavedTextsService.save(p); // ← lang-scoped
        },
      ),
    );
    if (result != null && result > 0) {
      await _load();
      _snack('$result phrase${result == 1 ? '' : 's'} saved');
    }
  }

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

  @override
  Widget build(BuildContext context) {
    final displayed = _filteredEntries;
    // ── Language label shown in the app bar ───────────────────────────────
    final langLabel = _lang == 'de' ? '🇩🇪 DE' : '🇬🇧 EN';

    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: _selecting ? _selectAppBar() : _normalAppBar(langLabel),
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
                      ? EmptyStatecolor(
                          icon: Icons.star_outline_rounded,
                          color: AppTokens.gold,
                          title: 'No saved texts yet',
                          subtitle:
                              'Tap ⭐ on the home screen or in history to save phrases here.',
                        )
                      : displayed.isEmpty
                      ? EmptyStatecolor(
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
                            if (_selecting)
                              return SelectableCard(
                                entry: entry,
                                isSelected: isSelected,
                                onTap: () => _toggleSelect(entry.id),
                              );
                            return GestureDetector(
                              onLongPress: () {
                                _enterSelectMode();
                                _toggleSelect(entry.id);
                              },
                              child: EntryCard(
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

  PreferredSizeWidget _normalAppBar(String langLabel) => AppBar(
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
        const SizedBox(width: 8),
        // ── Shows which language bucket is currently displayed ──────────
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: (_lang == 'de' ? AppTokens.accent : AppTokens.teal)
                .withOpacity(0.12),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: (_lang == 'de' ? AppTokens.accent : AppTokens.teal)
                  .withOpacity(0.35),
            ),
          ),
          child: Text(
            langLabel,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: _lang == 'de' ? AppTokens.accent : AppTokens.teal,
            ),
          ),
        ),
      ],
    ),
    actions: [
      if (_entries.isNotEmpty) ...[
        AppBarBtn(
          icon: Icons.copy_sharp,
          tooltip: 'Copy all with >>> divider',
          onTap: _copyAllWithDivider,
        ),
        AppBarBtn(
          icon: Icons.checklist_rounded,
          tooltip: 'Select',
          onTap: _enterSelectMode,
        ),
        AppBarBtn(
          icon: Icons.delete_sweep_rounded,
          tooltip: 'Clear all',
          onTap: _clearAll,
        ),
      ],
      AppBarBtn(
        icon: Icons.playlist_add_rounded,
        tooltip: 'Add multiple phrases',
        onTap: _openMultiAdder,
      ),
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
      IconButton(
        icon: const Icon(Icons.record_voice_over_rounded, size: 20),
        color: AppTokens.teal,
        tooltip: 'Interview Prompt',
        onPressed: _openInterviewSheet,
      ),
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
            child: BottomBarBtn(
              label: _selectedIds.isEmpty
                  ? 'Copy'
                  : 'Copy (${_selectedIds.length})',
              icon: Icons.copy_rounded,
              color: AppTokens.accent,
              onTap: _selectedIds.isEmpty ? null : _copySelected,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: BottomBarBtn(
              label: 'Interview',
              icon: Icons.record_voice_over_rounded,
              color: AppTokens.teal,
              onTap: _openInterviewSheet,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: BottomBarBtn(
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
// Bottom bar button
// ─────────────────────────────────────────────────────────────────────────────

class BottomBarBtn extends StatelessWidget {
  const BottomBarBtn({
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
// PreviewDialog
// ─────────────────────────────────────────────────────────────────────────────
class PreviewDialog extends StatefulWidget {
  const PreviewDialog({required this.phrases});
  final List<String> phrases;

  @override
  State<PreviewDialog> createState() => _PreviewDialogState();
}

class _PreviewDialogState extends State<PreviewDialog> {
  bool _reversed = false;

  List<String> get _display =>
      _reversed ? widget.phrases.reversed.toList() : widget.phrases;

  @override
  Widget build(BuildContext context) {
    return AppDialog(
      title:
          'Save ${widget.phrases.length} phrase${widget.phrases.length == 1 ? '' : 's'}?',
      actions: [
        DialogButton(
          label: 'Cancel',
          onTap: () => Navigator.pop(context, false),
        ),
        DialogButton(
          label: 'Save all',
          filled: true,
          onTap: () => Navigator.pop(
            context,
            _reversed ? widget.phrases.reversed.toList() : null,
          ),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                _reversed ? 'Order: reversed' : 'Order: original',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTokens.textSecondary,
                ),
              ),
              const Spacer(),
              IconButton(
                icon: Icon(
                  Icons.swap_vert_rounded,
                  color: _reversed ? AppTokens.gold : AppTokens.textSecondary,
                  size: 20,
                ),
                tooltip: 'Reverse order',
                onPressed: () => setState(() => _reversed = !_reversed),
              ),
            ],
          ),
          const Divider(height: 1, color: AppTokens.border),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: _display.length,
              separatorBuilder: (_, __) =>
                  const Divider(height: 1, color: AppTokens.border),
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 10,
                  horizontal: 2,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      margin: const EdgeInsets.only(top: 1, right: 10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppTokens.gold.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${i + 1}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppTokens.gold,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        _display[i],
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTokens.textPrimary,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
// ─────────────────────────────────────────────────────────────────────────────
// Misc shared widgets (kept for compatibility)
// ─────────────────────────────────────────────────────────────────────────────

class SectionDivider extends StatelessWidget {
  const SectionDivider({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(child: Divider(color: cs.outlineVariant)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cs.onSurfaceVariant,
              letterSpacing: 0.8,
            ),
          ),
        ),
        Expanded(child: Divider(color: cs.outlineVariant)),
      ],
    );
  }
}

class StorageButton extends StatelessWidget {
  const StorageButton({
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
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        side: BorderSide(color: color, width: 1.5),
        foregroundColor: color,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });
  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: cs.onSurfaceVariant.withOpacity(0.3)),
            const SizedBox(height: 16),
            Text(
              title,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class ExerciseTypeChip extends StatelessWidget {
  const ExerciseTypeChip({required this.type});
  final ExerciseType type;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: cs.secondaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(type.icon, size: 20, color: cs.secondary),
        ),
        const SizedBox(height: 4),
        Text(
          type.label.split(' ').first,
          style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Final Exam Screen  (unchanged from original)
// ─────────────────────────────────────────────────────────────────────────────
// ─────────────────────────────────────────────────────────────────────────────
// Final Exam Screen — with exercise type picker + sentence-by-sentence mode
// ─────────────────────────────────────────────────────────────────────────────

class FinalExamScreen extends StatefulWidget {
  const FinalExamScreen({super.key, required this.phrase});
  final String phrase;
  @override
  State<FinalExamScreen> createState() => _FinalExamScreenState();
}

// ── Phase enum ────────────────────────────────────────────────────────────────
enum _ExamPhase { pickType, testing, result }

class _FinalExamScreenState extends State<FinalExamScreen> {
  _ExamPhase _phase = _ExamPhase.pickType;
  ExerciseType _selectedType = ExerciseType.recall;

  // Sentence-by-sentence state
  late List<String> _sentences;
  int _sentenceIndex = 0;
  int _score = 0;
  int _skipped = 0;

  // Single-phrase free-write state (legacy recall-whole mode)
  final _controller = TextEditingController();
  bool _loading = false;
  bool _submitted = false;
  bool _showOriginal = false;
  int? _score10;
  String _feedback = '';

  // Per-sentence result
  MarkingResult? _sentenceResult;
  bool _sentenceLoading = false;
  final _sentenceCtrl = TextEditingController();
  List<String> _scrambleBank = [];
  List<String> _scrambleBuilt = [];
  late List<String> _scrambledWords;
  int _hintsRevealed = 0;

  MarkingMode _markingMode = MarkingMode.local;

  @override
  void initState() {
    super.initState();
    _sentences = splitIntoSentences(widget.phrase);
    if (_sentences.isEmpty) _sentences = [widget.phrase];
    _loadMode();
  }

  Future<void> _loadMode() async {
    final mode = await MarkingPreference.load();
    if (mounted) setState(() => _markingMode = mode);
  }

  @override
  void dispose() {
    _controller.dispose();
    _sentenceCtrl.dispose();
    super.dispose();
  }

  // ── Start exam after type is picked ────────────────────────────────────────
  void _startExam() {
    setState(() {
      _phase = _ExamPhase.testing;
      _sentenceIndex = 0;
      _score = 0;
      _skipped = 0;
      _resetSentenceState();
    });
  }

  void _resetSentenceState() {
    _sentenceCtrl.clear();
    _sentenceResult = null;
    _sentenceLoading = false;
    _hintsRevealed = 0;
    final sentence = _sentences[_sentenceIndex];
    final words = sentence.split(' ');
    if (_selectedType == ExerciseType.scramble) {
      final rng = Random();
      _scrambledWords = List.from(words)..shuffle(rng);
      var attempts = 0;
      while (_scrambledWords.join() == words.join() && attempts++ < 10) {
        _scrambledWords.shuffle(rng);
      }
      _scrambleBank = List.from(_scrambledWords);
      _scrambleBuilt = [];
    }
  }

  // ── Submit current sentence ─────────────────────────────────────────────────
  Future<void> _submitSentence() async {
    final sentence = _sentences[_sentenceIndex];
    final answer = _selectedType == ExerciseType.scramble
        ? _scrambleBuilt.join(' ')
        : _sentenceCtrl.text.trim();
    if (answer.isEmpty) return;

    setState(() => _sentenceLoading = true);

    MarkingResult result;
    if (_markingMode == MarkingMode.ai) {
      result = await MarkingService.markWithAi(
        correctAnswer: sentence,
        userAnswer: answer,
        exerciseType: _selectedType.name,
        sentenceContext: 'Full phrase context: "${widget.phrase}"',
      );
    } else {
      result = MarkingService.markLocal(
        correctAnswer: sentence,
        userAnswer: answer,
        exerciseType: _selectedType.name,
      );
    }

    if (mounted) {
      setState(() {
        _sentenceResult = result;
        _sentenceLoading = false;
        if (result.correct) _score++;
      });
    }
  }

  // ── Skip current sentence ───────────────────────────────────────────────────
  void _skipSentence() {
    setState(() {
      _skipped++;
      _advanceSentence();
    });
  }

  // ── Next sentence or finish ─────────────────────────────────────────────────
  void _nextSentence() {
    setState(() => _advanceSentence());
  }

  void _advanceSentence() {
    if (_sentenceIndex < _sentences.length - 1) {
      _sentenceIndex++;
      _resetSentenceState();
    } else {
      _phase = _ExamPhase.result;
    }
  }

  void _restart() => setState(() {
    _phase = _ExamPhase.pickType;
    _sentenceIndex = 0;
    _score = 0;
    _skipped = 0;
    _submitted = false;
    _score10 = null;
    _feedback = '';
    _showOriginal = false;
    _controller.clear();
  });

  // ── Build ───────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return switch (_phase) {
      _ExamPhase.pickType => _buildPickerScreen(),
      _ExamPhase.testing => _buildTestingScreen(),
      _ExamPhase.result => _buildResultScreen(),
    };
  }

  // ════════════════════════════════════════════════════════════════════════════
  // Phase 1 — Type Picker
  // ════════════════════════════════════════════════════════════════════════════

  Widget _buildPickerScreen() {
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
                color: AppTokens.gold.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                Icons.emoji_events_rounded,
                color: AppTokens.gold,
                size: 16,
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'Final Exam',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppTokens.textPrimary,
              ),
            ),
          ],
        ),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: AppTokens.border),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Phrase preview
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppTokens.bgCard,
                borderRadius: BorderRadius.circular(AppTokens.radiusLg),
                border: Border.all(color: AppTokens.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'PHRASE',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: AppTokens.textMuted,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    widget.phrase,
                    style: const TextStyle(
                      fontSize: 14,
                      color: AppTokens.textPrimary,
                      height: 1.6,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _InfoPill(
                        label:
                            '${_sentences.length} sentence${_sentences.length == 1 ? '' : 's'}',
                        color: AppTokens.accent,
                      ),
                      const SizedBox(width: 8),
                      _InfoPill(
                        label: '${widget.phrase.split(' ').length} words',
                        color: AppTokens.teal,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 28),
            const Text(
              'CHOOSE EXERCISE TYPE',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: AppTokens.textMuted,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 12),
            // Type cards — read is excluded (nothing to grade)
            ...[
              ExerciseType.recall,
              ExerciseType.fillBlank,
              ExerciseType.scramble,
              ExerciseType.firstLetters,
            ].map(
              (type) => _ExamTypeCard(
                type: type,
                selected: _selectedType == type,
                onTap: () => setState(() => _selectedType = type),
              ),
            ),
            const SizedBox(height: 28),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                onPressed: _startExam,
                icon: const Icon(Icons.emoji_events_rounded, size: 20),
                label: const Text(
                  'Start Exam',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTokens.gold,
                  foregroundColor: Colors.black,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════════
  // Phase 2 — Testing (sentence by sentence)
  // ════════════════════════════════════════════════════════════════════════════

  Widget _buildTestingScreen() {
    final sentence = _sentences[_sentenceIndex];
    final progress = (_sentenceIndex) / _sentences.length;

    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgCard,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, size: 20),
          color: AppTokens.textPrimary,
          onPressed: () => setState(() => _phase = _ExamPhase.pickType),
        ),
        title: Text(
          'Sentence ${_sentenceIndex + 1} of ${_sentences.length}',
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: AppTokens.textPrimary,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: AppTokens.gold.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '$_score / ${_sentenceIndex + (_sentenceResult != null ? 1 : 0)}',
                  style: const TextStyle(
                    color: AppTokens.gold,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(5),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 5,
            backgroundColor: AppTokens.bgElevated,
            valueColor: const AlwaysStoppedAnimation<Color>(AppTokens.gold),
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Exercise type badge
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: AppTokens.gold.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Icon(
                    _selectedType.icon,
                    color: AppTokens.gold,
                    size: 14,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _selectedType.label,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTokens.textPrimary,
                  ),
                ),
                const Spacer(),
                // Skip button (only before submitting)
                if (_sentenceResult == null)
                  TextButton.icon(
                    onPressed: _skipSentence,
                    icon: const Icon(Icons.skip_next_rounded, size: 16),
                    label: const Text('Skip', style: TextStyle(fontSize: 13)),
                    style: TextButton.styleFrom(
                      foregroundColor: AppTokens.textSecondary,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),

            // Sentence display card
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppTokens.bgCard,
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                border: Border.all(color: AppTokens.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _getSentencePrompt(sentence),
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTokens.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _getSentenceDisplayText(sentence),
                    style: const TextStyle(
                      fontSize: 17,
                      color: AppTokens.textPrimary,
                      height: 1.6,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Input area (hidden after result)
            if (_sentenceResult == null) ...[
              _buildSentenceInput(sentence),
              const SizedBox(height: 12),
              _buildSentenceActions(sentence),
            ],

            // Result
            if (_sentenceResult != null) ...[
              RichResultBanner(
                result: _sentenceResult!,
                submittedAnswer: _selectedType == ExerciseType.scramble
                    ? _scrambleBuilt.join(' ')
                    : _sentenceCtrl.text.trim(),
                correctAnswer: sentence,
                markingMode: _markingMode,
              ),
              const SizedBox(height: 16),
              // Correct answer reveal
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTokens.bgCard,
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  border: Border.all(color: AppTokens.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Correct sentence:',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppTokens.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      sentence,
                      style: const TextStyle(
                        fontSize: 15,
                        color: AppTokens.textPrimary,
                        height: 1.6,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton.icon(
                  onPressed: _nextSentence,
                  icon: Icon(
                    _sentenceIndex < _sentences.length - 1
                        ? Icons.arrow_forward_rounded
                        : Icons.emoji_events_rounded,
                    size: 18,
                  ),
                  label: Text(
                    _sentenceIndex < _sentences.length - 1
                        ? 'Next Sentence'
                        : 'See Results',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTokens.gold,
                    foregroundColor: Colors.black,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _getSentencePrompt(String sentence) => switch (_selectedType) {
    ExerciseType.fillBlank => 'Fill in the missing word(s):',
    ExerciseType.scramble => 'Unscramble into the correct sentence:',
    ExerciseType.firstLetters => 'Reconstruct from first letters:',
    ExerciseType.recall => 'Write this sentence from memory:',
    ExerciseType.read => 'Read the sentence:',
  };

  String _getSentenceDisplayText(String sentence) => switch (_selectedType) {
    ExerciseType.recall => '🤔 Write it from memory…',
    ExerciseType.scramble => _scrambledWords.join(' '),
    ExerciseType.firstLetters => _firstLetterHint(sentence),
    ExerciseType.fillBlank => _fillBlankHint(sentence),
    ExerciseType.read => sentence,
  };

  String _firstLetterHint(String sentence) {
    return sentence
        .split(' ')
        .map((word) {
          final clean = word.replaceAll(RegExp(r'[.,!?;:]$'), '');
          final suffix = word.substring(clean.length);
          if (clean.length <= 2) return word;
          return '${clean[0]}${'_' * (clean.length - 1)}$suffix';
        })
        .join(' ');
  }

  String _fillBlankHint(String sentence) {
    final words = sentence.split(' ');
    final rng = Random();
    final contentIdx = <int>[];
    for (int i = 0; i < words.length; i++) {
      final clean = words[i].toLowerCase().replaceAll(RegExp(r'[.,!?;:]'), '');
      if (clean.length > 3) contentIdx.add(i);
    }
    if (contentIdx.isEmpty) return sentence;
    contentIdx.shuffle(rng);
    final numBlanks = words.length < 5
        ? 1
        : words.length < 10
        ? 2
        : 3;
    final blankIdx = contentIdx.take(numBlanks).toSet();
    return words
        .asMap()
        .entries
        .map((e) {
          if (!blankIdx.contains(e.key)) return e.value;
          final clean = e.value.replaceAll(RegExp(r'[.,!?;:]$'), '');
          final suffix = e.value.substring(clean.length);
          return '${'_' * clean.length.clamp(3, 8)}$suffix';
        })
        .join(' ');
  }

  Widget _buildSentenceInput(String sentence) {
    if (_selectedType == ExerciseType.scramble) {
      return Column(
        children: [
          _ScrambleBuiltArea(
            words: _scrambleBuilt,
            onRemove: (i) => setState(() {
              _scrambleBank.add(_scrambleBuilt.removeAt(i));
            }),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _scrambleBank
                .asMap()
                .entries
                .map(
                  (e) => GestureDetector(
                    onTap: () => setState(() {
                      _scrambleBuilt.add(_scrambleBank.removeAt(e.key));
                    }),
                    child: _ScrambleChip(word: e.value, selected: false),
                  ),
                )
                .toList(),
          ),
        ],
      );
    }

    if (_selectedType == ExerciseType.recall) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TextField(
            controller: _sentenceCtrl,
            hint: 'Write the sentence from memory…',
            maxLines: 3,
            onSubmitted: _submitSentence,
          ),
          if (_hintsRevealed > 0) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppTokens.gold.withOpacity(0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTokens.gold.withOpacity(0.25)),
              ),
              child: Text(
                sentence.split(' ').take(_hintsRevealed).join(' ') +
                    (_hintsRevealed < sentence.split(' ').length ? ' …' : ''),
                style: const TextStyle(
                  color: AppTokens.gold,
                  fontSize: 14,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          ],
        ],
      );
    }

    return _TextField(
      controller: _sentenceCtrl,
      hint: _selectedType == ExerciseType.fillBlank
          ? 'word1, word2, …'
          : 'Type your answer…',
      maxLines: 1,
      onSubmitted: _submitSentence,
    );
  }

  Widget _buildSentenceActions(String sentence) {
    final submitEnabled = _selectedType == ExerciseType.scramble
        ? _scrambleBuilt.isNotEmpty
        : true;

    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 50,
            child: ElevatedButton(
              onPressed: (_sentenceLoading || !submitEnabled)
                  ? null
                  : () {
                      if (_selectedType == ExerciseType.scramble) {
                        _sentenceCtrl.text = _scrambleBuilt.join(' ');
                      }
                      _submitSentence();
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTokens.gold,
                foregroundColor: Colors.black,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                ),
                disabledBackgroundColor: AppTokens.bgElevated,
              ),
              child: _sentenceLoading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppTokens.gold,
                      ),
                    )
                  : const Text(
                      'Submit',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ),
        if (_selectedType == ExerciseType.recall) ...[
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: () => setState(
              () => _hintsRevealed = (_hintsRevealed + 2).clamp(
                0,
                sentence.split(' ').length,
              ),
            ),
            icon: const Icon(Icons.lightbulb_outline, size: 16),
            label: const Text('Hint'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              ),
              foregroundColor: AppTokens.gold,
              side: BorderSide(color: AppTokens.gold.withOpacity(0.5)),
            ),
          ),
        ],
      ],
    );
  }

  // ════════════════════════════════════════════════════════════════════════════
  // Phase 3 — Results
  // ════════════════════════════════════════════════════════════════════════════

  Widget _buildResultScreen() {
    final answered = _sentences.length - _skipped;
    final pct = answered > 0 ? (_score / answered * 100).round() : 0;
    final emoji = pct == 100
        ? '🏆'
        : pct >= 70
        ? '🌟'
        : pct >= 40
        ? '👍'
        : '💪';
    final label = pct == 100
        ? 'Perfect!'
        : pct >= 70
        ? 'Excellent!'
        : pct >= 40
        ? 'Keep going!'
        : 'More practice needed';

    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(emoji, style: const TextStyle(fontSize: 64)),
              const SizedBox(height: 12),
              const Text(
                'Exam Complete!',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                  color: AppTokens.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: const TextStyle(fontSize: 17, color: AppTokens.gold),
              ),
              const SizedBox(height: 32),
              _ExamScoreCard(
                score: _score,
                total: answered,
                skipped: _skipped,
                pct: pct,
              ),
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton.icon(
                  onPressed: _restart,
                  icon: const Icon(Icons.replay_rounded, size: 20),
                  label: const Text(
                    'Try Again',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTokens.gold,
                    foregroundColor: Colors.black,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.home_rounded, size: 20),
                  label: const Text(
                    'Home',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTokens.textSecondary,
                    side: const BorderSide(color: AppTokens.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTokens.radiusMd),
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
// _ExamTypeCard
// ─────────────────────────────────────────────────────────────────────────────

class _ExamTypeCard extends StatelessWidget {
  const _ExamTypeCard({
    required this.type,
    required this.selected,
    required this.onTap,
  });
  final ExerciseType type;
  final bool selected;
  final VoidCallback onTap;

  String get _description => switch (type) {
    ExerciseType.recall =>
      'Write each sentence from memory with no visual hints.',
    ExerciseType.fillBlank => 'Fill in the missing words for each sentence.',
    ExerciseType.scramble => 'Drag words into the correct order.',
    ExerciseType.firstLetters =>
      'Reconstruct sentences from first-letter hints.',
    ExerciseType.read => 'Read each sentence aloud.',
  };

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: selected ? AppTokens.gold.withOpacity(0.08) : AppTokens.bgCard,
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          border: Border.all(
            color: selected ? AppTokens.gold : AppTokens.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: selected
                    ? AppTokens.gold.withOpacity(0.15)
                    : AppTokens.bgElevated,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                type.icon,
                size: 18,
                color: selected ? AppTokens.gold : AppTokens.textSecondary,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    type.label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: selected ? AppTokens.gold : AppTokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _description,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTokens.textSecondary,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? AppTokens.gold : Colors.transparent,
                border: Border.all(
                  color: selected ? AppTokens.gold : AppTokens.border,
                  width: 1.5,
                ),
              ),
              child: selected
                  ? const Icon(
                      Icons.check_rounded,
                      size: 12,
                      color: Colors.black,
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// _ExamScoreCard
// ─────────────────────────────────────────────────────────────────────────────

class _ExamScoreCard extends StatelessWidget {
  const _ExamScoreCard({
    required this.score,
    required this.total,
    required this.skipped,
    required this.pct,
  });
  final int score, total, skipped, pct;

  Color get _color => pct >= 80
      ? AppTokens.teal
      : pct >= 50
      ? AppTokens.gold
      : AppTokens.danger;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: _color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: _color.withOpacity(0.4), width: 1.5),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '$score',
                style: TextStyle(
                  fontSize: 56,
                  fontWeight: FontWeight.w800,
                  color: _color,
                  height: 1,
                ),
              ),
              Text(
                ' / $total',
                style: const TextStyle(
                  fontSize: 22,
                  color: AppTokens.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '$pct% correct',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: _color,
            ),
          ),
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: total > 0 ? score / total : 0,
              minHeight: 8,
              backgroundColor: AppTokens.bgElevated,
              valueColor: AlwaysStoppedAnimation<Color>(_color),
            ),
          ),
          if (skipped > 0) ...[
            const SizedBox(height: 12),
            Text(
              '$skipped sentence${skipped == 1 ? '' : 's'} skipped',
              style: const TextStyle(fontSize: 12, color: AppTokens.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// _InfoPill
// ─────────────────────────────────────────────────────────────────────────────

class _InfoPill extends StatelessWidget {
  const _InfoPill({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
// ─────────────────────────────────────────────────────────────────────────────
// Training Screen  ← UPDATED: global setting + per-session toggle
// ─────────────────────────────────────────────────────────────────────────────

class TrainingScreen extends StatefulWidget {
  const TrainingScreen({super.key, required this.phrase});
  final String phrase;
  @override
  State<TrainingScreen> createState() => _TrainingScreenState();
}

class _TrainingScreenState extends State<TrainingScreen> {
  static const _orderedTypes = [
    ExerciseType.read,
    ExerciseType.fillBlank,
    ExerciseType.scramble,
    ExerciseType.firstLetters,
    ExerciseType.recall,
  ];

  late final List<String> _sentences;
  late List<(ExerciseType, String)> _queue;

  int _currentIndex = 0;
  int _score = 0;
  int _total = 0;
  bool _sessionComplete = false;

  // ── Marking mode (loaded from prefs, overridable per session) ──────────────
  MarkingMode _markingMode = MarkingMode.local;
  bool _loadedMode = false;

  @override
  void initState() {
    super.initState();
    _sentences = splitIntoSentences(widget.phrase);
    _buildQueue();
    _loadMode();
  }

  Future<void> _loadMode() async {
    final mode = await MarkingPreference.load();
    if (mounted)
      setState(() {
        _markingMode = mode;
        _loadedMode = true;
      });
  }

  void _toggleMode() {
    final next = _markingMode == MarkingMode.local
        ? MarkingMode.ai
        : MarkingMode.local;
    setState(() => _markingMode = next);
    MarkingPreference.save(next); // also persist as global default
  }

  void _buildQueue() {
    _queue = [
      for (final s in _sentences)
        for (final t in _orderedTypes) (t, s),
    ];
  }

  void _onResult(bool correct, bool skipped) {
    setState(() {
      if (!skipped) {
        if (correct) _score++;
        _total++;
        if (!correct) _queue.add(_queue[_currentIndex]);
      }
      if (_currentIndex < _queue.length - 1) {
        _currentIndex++;
      } else {
        _sessionComplete = true;
      }
    });
  }

  void _restart() => setState(() {
    _score = 0;
    _total = 0;
    _currentIndex = 0;
    _sessionComplete = false;
    _buildQueue();
  });

  @override
  Widget build(BuildContext context) {
    if (_sessionComplete) {
      return _ResultScreen(
        score: _score,
        total: _total,
        phrase: widget.phrase,
        onRestart: _restart,
        onHome: () => Navigator.pop(context),
      );
    }

    final (type, sentence) = _queue[_currentIndex];
    final progress = (_currentIndex + 1) / _queue.length;
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      // floatingActionButton: ShadowingFab(
      //   sentence: _queue[_currentIndex].$2,
      //   langCode: AppConfig.learningLang,
      // ),
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgCard,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        title: Text(
          'Sentence ${_sentences.indexOf(sentence) + 1}/${_sentences.length}',
          style: const TextStyle(fontSize: 14, color: AppTokens.textSecondary),
        ),
        actions: [
          // ── Per-session marking mode toggle ────────────────────────────
          if (_loadedMode)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              child: MarkingModeToggle(
                mode: _markingMode,
                onChanged: (m) {
                  setState(() => _markingMode = m);
                  MarkingPreference.save(m);
                },
              ),
            ),
          IconButton(
            icon: const Icon(Icons.menu_book_rounded, size: 20),
            color: AppTokens.gold,
            tooltip: 'My Dictionary',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const DictionaryScreen()),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: AppTokens.accent.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '$_score/$_total',
                  style: const TextStyle(
                    color: AppTokens.accent,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: AppTokens.border),
        ),
      ),
      body: Stack(
        children: [
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 6,
                    backgroundColor: AppTokens.bgElevated,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      AppTokens.accent,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${_currentIndex + 1} / ${_queue.length}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTokens.textMuted,
                      ),
                    ),
                    Text(
                      '${(progress * 100).round()}%',
                      style: const TextStyle(fontSize: 11, color: AppTokens.accent),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ExerciseCard(
                    key: ValueKey('$_currentIndex-$sentence-$type'),
                    sentence: sentence,
                    type: type,
                    markingMode: _markingMode,
                    onResult: _onResult,
                    onNextSentence: () {
                      final currentSentence = _queue[_currentIndex].$2;
                      setState(() {
                        // Find the next index where the sentence changes
                        int next = _currentIndex + 1;
                        while (next < _queue.length &&
                            _queue[next].$2 == currentSentence) {
                          next++;
                        }
                        if (next < _queue.length) {
                          _currentIndex = next;
                        } else {
                          _sessionComplete = true;
                        }
                      });
                    },
                  ),
                ),
              ),
            ],
          ),
          ShadowingFab(sentence: _queue[_currentIndex].$2,
        langCode: AppConfig.learningLang,),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Exercise Card  ← UPDATED: uses MarkingService + RichResultBanner
// ─────────────────────────────────────────────────────────────────────────────

class ExerciseCard extends StatefulWidget {
  const ExerciseCard({
    super.key,
    required this.sentence,
    required this.onNextSentence,
    required this.type,
    required this.markingMode,
    required this.onResult,
  });

  final String sentence;
  final ExerciseType type;
  final VoidCallback? onNextSentence;
  final MarkingMode markingMode;
  final void Function(bool correct, bool skipped) onResult;

  @override
  State<ExerciseCard> createState() => _ExerciseCardState();
}

class _ExerciseCardState extends State<ExerciseCard> {
  static const _functionWords = {
    'ich',
    'du',
    'er',
    'sie',
    'es',
    'wir',
    'ihr',
    'die',
    'der',
    'das',
    '.',
    ',',
    'den',
    'dem',
    'ein',
    'eine',
    'einen',
    'einem',
    'einer',
    'und',
    'oder',
    'aber',
    'mit',
    'in',
    'an',
    'auf',
    'bei',
    'von',
    'zu',
    'im',
    'am',
    'für',
    'ist',
    'bin',
    'sind',
    'war',
    'auch',
    'als',
    'wie',
    'so',
    'dass',
    'the',
    'a',
    'and',
    'or',
    'but',
    'on',
    'at',
    'to',
    'for',
    'of',
    'with',
    'is',
    'are',
    'was',
    'i',
    'you',
    'he',
    'she',
    'it',
    'we',
    'they',
    'that',
    'this',
    'be',
  };

  final _controller = TextEditingController();

  bool _loading = false;
  bool _revealed = false;
  MarkingResult? _result;
  String _correctAnswer = '';
  String _submittedAnswer = '';

  int _hintsRevealed = 0;

  late List<String> _scrambled;
  List<String> _scrambleBank = [];
  List<String> _scrambleBuilt = [];

  String _arabicExplanation = '';
  bool _loadingArabic = false;

  late final List<String> _words;

  @override
  void initState() {
    super.initState();
    _words = widget.sentence.split(' ');
    _initExercise();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _initExercise() {
    final rng = Random();
    switch (widget.type) {
      case ExerciseType.fillBlank:
        final contentIdx = _contentWordIndices()..shuffle(rng);
        final numBlanks = _words.length < 5
            ? 1
            : _words.length < 10
            ? 2
            : 3;
        _blankIndices = contentIdx.take(numBlanks).toList()..sort();
        _correctAnswer = _blankIndices.map((i) => _words[i]).join(', ');
      case ExerciseType.scramble:
        _scrambled = List.from(_words)..shuffle(rng);
        var attempts = 0;
        while (_scrambled.join() == _words.join() && attempts++ < 10)
          _scrambled.shuffle(rng);
        _scrambleBank = List.from(_scrambled);
        _scrambleBuilt = [];
        _correctAnswer = widget.sentence;
      default:
        _correctAnswer = widget.sentence;
    }
  }

  late List<int> _blankIndices;

  List<int> _contentWordIndices() {
    final indices = [
      for (int i = 0; i < _words.length; i++)
        if (_isContentWord(_words[i])) i,
    ];
    return indices.length < 2
        ? List.generate(_words.length, (i) => i)
        : indices;
  }

  bool _isContentWord(String word) {
    final clean = word.toLowerCase().replaceAll(RegExp(r'[.,!?;:]'), '');
    return clean.length > 3 && !_functionWords.contains(clean);
  }

  Future<void> _submit() async {
    final answer = _controller.text.trim();
    if (answer.isEmpty) return;
    setState(() {
      _loading = true;
      _submittedAnswer = answer;
    });

    final context = widget.type == ExerciseType.fillBlank
        ? 'Full sentence: "${widget.sentence}" | Blanked words (expected): "$_correctAnswer"'
        : 'Full sentence: "${widget.sentence}"';

    MarkingResult result;
    if (widget.markingMode == MarkingMode.ai) {
      result = await MarkingService.markWithAi(
        correctAnswer: _correctAnswer,
        userAnswer: answer,
        exerciseType: widget.type.name,
        sentenceContext: context,
      );
    } else {
      result = MarkingService.markLocal(
        correctAnswer: _correctAnswer,
        userAnswer: answer,
        exerciseType: widget.type.name,
      );
    }

    if (mounted) {
      setState(() {
        _loading = false;
        _result = result;
        _revealed = true;
      });
    }
  }

  Future<void> _explainInArabic() async {
    setState(() {
      _loadingArabic = true;
      _arabicExplanation = '';
    });
    try {
      final explanation = await AiService.explainInArabic(widget.sentence);
      if (mounted) setState(() => _arabicExplanation = explanation);
    } catch (_) {
      if (mounted)
        setState(() => _arabicExplanation = 'Could not reach the server.');
    } finally {
      if (mounted) setState(() => _loadingArabic = false);
    }
  }

  void _next() => widget.onResult(_result?.correct ?? false, false);
  void _skip() => widget.onResult(false, true);

  void _retry() => setState(() {
    _controller.clear();
    _result = null;
    _revealed = false;
    _loading = false;
    _hintsRevealed = 0;
    _arabicExplanation = '';
    if (widget.type == ExerciseType.scramble) {
      _scrambleBank = List.from(_scrambled);
      _scrambleBuilt = [];
    }
  });

  String get _prompt => switch (widget.type) {
    ExerciseType.read =>
      'Study this sentence carefully — long-press any word to translate:',
    ExerciseType.fillBlank =>
      'Fill in the ${_blankIndices.length} missing word(s), separated by comma:',
    ExerciseType.scramble => 'Unscramble the words into the correct sentence:',
    ExerciseType.firstLetters => 'Reconstruct the sentence from first letters:',
    ExerciseType.recall => 'Write this sentence from memory (no hints!):',
  };

  String get _displayText => switch (widget.type) {
    ExerciseType.read => widget.sentence,
    ExerciseType.fillBlank => _fillBlankDisplay,
    ExerciseType.scramble => _scrambled.join(' '),
    ExerciseType.firstLetters =>
      widget.sentence.split(' ').map(_hintWord).join(' '),
    ExerciseType.recall => '🤔 Think carefully...',
  };

  String get _fillBlankDisplay {
    final display = List<String>.from(_words);
    for (final i in _blankIndices) {
      final clean = _words[i].replaceAll(RegExp(r'[.,!?;:]$'), '');
      final suffix = _words[i].substring(clean.length);
      display[i] = '_' * clean.length.clamp(3, 8) + suffix;
    }
    return display.join(' ');
  }

  String _hintWord(String word) {
    final clean = word.replaceAll(RegExp(r'[.,!?;:]$'), '');
    final suffix = word.substring(clean.length);
    if (clean.length <= 2 || _functionWords.contains(clean.toLowerCase()))
      return word;
    return '${clean[0]}${'_' * (clean.length - 1)}$suffix';
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTypeHeader(),
          const SizedBox(height: 16),
          _buildSentenceCard(),
          const SizedBox(height: 16),
          if (!_revealed) _buildInputArea(),
          if (_revealed && _result != null) ...[
            RichResultBanner(
              result: _result!,
              submittedAnswer: _submittedAnswer,
              correctAnswer: _correctAnswer,
              markingMode: widget.markingMode,
            ),

            const SizedBox(height: 12),
            _buildRevealedActions(),
          ],
          const SizedBox(height: 6),
          // ── AI Discussion Panel ──────────────────────────────────────
          AiDiscussionPanel(
            sentenceContext: widget.type == ExerciseType.fillBlank
                ? 'Full sentence: "${widget.sentence}" | Blanked words: "$_correctAnswer"'
                : widget.sentence,
            exerciseType: widget.type.name,
            result: _result, // null until submitted
            correctAnswer: _result != null ? _correctAnswer : null,
            userAnswer: _result != null ? _submittedAnswer : null,
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _buildTypeHeader() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    decoration: BoxDecoration(
      color: AppTokens.bgCard,
      borderRadius: BorderRadius.circular(AppTokens.radiusMd),
      border: Border.all(color: AppTokens.border),
    ),
    child: Row(
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: AppTokens.accent.withOpacity(0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(widget.type.icon, color: AppTokens.accent, size: 16),
        ),
        const SizedBox(width: 10),
        Text(
          widget.type.label,
          style: const TextStyle(
            color: AppTokens.textPrimary,
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
        const Spacer(),
        // Marking mode badge (read-only indicator inside card)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: widget.markingMode == MarkingMode.ai
                ? AppTokens.teal.withOpacity(0.1)
                : AppTokens.bgElevated,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            widget.markingMode == MarkingMode.ai ? '✦ AI' : '⚡ Local',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: widget.markingMode == MarkingMode.ai
                  ? AppTokens.teal
                  : AppTokens.textMuted,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _buildSentenceCard() => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: AppTokens.bgCard,
      borderRadius: BorderRadius.circular(AppTokens.radiusMd),
      border: Border.all(color: AppTokens.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _prompt,
          style: const TextStyle(
            fontSize: 13,
            color: AppTokens.textSecondary,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 12),
        widget.type == ExerciseType.read
            ? TappableWordText(
                text: widget.sentence,
                style: const TextStyle(
                  fontSize: 18,
                  color: AppTokens.textPrimary,
                  height: 1.6,
                ),
              )
            : TappableWordText(
                text: _displayText,
                style: const TextStyle(
                  fontSize: 18,
                  color: AppTokens.textPrimary,
                  height: 1.6,
                  fontFamily:
                      'monospace', // Maintains the distinct monospaced look
                ),
              ),
      ],
    ),
  );

  Widget _buildInputArea() => switch (widget.type) {
    ExerciseType.read => _buildReadArea(),
    ExerciseType.scramble => _buildScrambleArea(),
    ExerciseType.recall => _buildRecallArea(),
    _ => _buildSimpleTextArea(),
  };

  Widget _buildReadArea() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 8),
      _ExplainArabicButton(
        loading: _loadingArabic,
        onPressed: _explainInArabic,
      ),
      if (_arabicExplanation.isNotEmpty) ...[
        const SizedBox(height: 12),
        _ArabicExplanationCard(text: _arabicExplanation),
      ],
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: () => widget.onResult(true, false),
              icon: const Icon(Icons.check_rounded, size: 20),
              label: const Text(
                'Got it, next!',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          OutlinedButton.icon(
            onPressed: widget.onNextSentence,
            icon: const Icon(Icons.skip_next_rounded, size: 18),
            label: const Text('Skip phrase'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ],
      ),
    ],
  );

  Widget _buildScrambleArea() => Column(
    children: [
      _ScrambleBuiltArea(
        words: _scrambleBuilt,
        onRemove: (i) => setState(() {
          _scrambleBank.add(_scrambleBuilt.removeAt(i));
        }),
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: _scrambleBank
            .asMap()
            .entries
            .map(
              (e) => GestureDetector(
                onTap: () => setState(() {
                  _scrambleBuilt.add(_scrambleBank.removeAt(e.key));
                }),
                child: _ScrambleChip(word: e.value, selected: false),
              ),
            )
            .toList(),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 50,
              child: ElevatedButton(
                onPressed: (_loading || _scrambleBuilt.isEmpty)
                    ? null
                    : () {
                        _controller.text = _scrambleBuilt.join(' ');
                        _submit();
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTokens.accent,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  ),
                  disabledBackgroundColor: AppTokens.bgElevated,
                ),
                child: _loading
                    ? const _LoadingSpinner()
                    : const Text(
                        'Check',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _SkipButton(onPressed: _skip),
        ],
      ),
    ],
  );

  Widget _buildRecallArea() => Column(
    children: [
      _TextField(
        controller: _controller,
        hint: 'Write the sentence from memory...',
        maxLines: 3,
        onSubmitted: _submit,
      ),
      if (_hintsRevealed > 0) ...[
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppTokens.gold.withOpacity(0.08),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppTokens.gold.withOpacity(0.25)),
          ),
          child: Text(
            '${_words.take(_hintsRevealed).join(' ')}${_hintsRevealed < _words.length ? ' ...' : ''}',
            style: const TextStyle(
              color: AppTokens.gold,
              fontSize: 14,
              fontStyle: FontStyle.italic,
            ),
          ),
        ),
      ],
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 50,
              child: ElevatedButton(
                onPressed: _loading ? null : _submit,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTokens.accent,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  ),
                ),
                child: _loading
                    ? const _LoadingSpinner()
                    : const Text(
                        'Submit',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (_hintsRevealed < _words.length)
            OutlinedButton.icon(
              onPressed: () => setState(() => _hintsRevealed += 2),
              icon: const Icon(Icons.lightbulb_outline, size: 16),
              label: const Text('Hint'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  vertical: 14,
                  horizontal: 12,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                ),
                foregroundColor: AppTokens.gold,
                side: BorderSide(color: AppTokens.gold.withOpacity(0.5)),
              ),
            ),
          const SizedBox(width: 8),
          _SkipButton(onPressed: _skip),
        ],
      ),
    ],
  );

  Widget _buildSimpleTextArea() => Column(
    children: [
      _TextField(
        controller: _controller,
        hint: widget.type == ExerciseType.fillBlank
            ? 'word1, word2, ...'
            : 'Type your answer...',
        maxLines: 1,
        onSubmitted: _submit,
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 50,
              child: ElevatedButton(
                onPressed: _loading ? null : _submit,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTokens.accent,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  ),
                ),
                child: _loading
                    ? const _LoadingSpinner()
                    : const Text(
                        'Submit',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _SkipButton(onPressed: _skip),
        ],
      ),
    ],
  );

  Widget _buildRevealedActions() => Row(
    children: [
      if (_result?.correct == false) ...[
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _retry,
            icon: const Icon(Icons.replay, size: 18),
            label: const Text('Retry'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              ),
              foregroundColor: AppTokens.textSecondary,
              side: const BorderSide(color: AppTokens.border),
            ),
          ),
        ),
        const SizedBox(width: 10),
      ],
      Expanded(
        child: ElevatedButton.icon(
          onPressed: _next,
          icon: const Icon(Icons.arrow_forward_rounded, size: 18),
          label: const Text(
            'Next',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTokens.accent,
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
            ),
          ),
        ),
      ),
    ],
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// Exercise micro-widgets
// ─────────────────────────────────────────────────────────────────────────────

class _TextField extends StatelessWidget {
  const _TextField({
    required this.controller,
    required this.hint,
    required this.maxLines,
    required this.onSubmitted,
  });
  final TextEditingController controller;
  final String hint;
  final int maxLines;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      autofocus: true,
      maxLines: maxLines,
      style: const TextStyle(color: AppTokens.textPrimary),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: AppTokens.textMuted),
        filled: true,
        fillColor: AppTokens.bgElevated,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          borderSide: const BorderSide(color: AppTokens.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          borderSide: const BorderSide(color: AppTokens.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          borderSide: const BorderSide(
            color: AppTokens.borderFocus,
            width: 1.5,
          ),
        ),
      ),
      onSubmitted: (_) => onSubmitted(),
    );
  }
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: onPressed,
    style: OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
      ),
      foregroundColor: AppTokens.textSecondary,
      side: const BorderSide(color: AppTokens.border),
    ),
    child: const Text('Skip'),
  );
}

class _LoadingSpinner extends StatelessWidget {
  const _LoadingSpinner();
  @override
  Widget build(BuildContext context) => const SizedBox(
    width: 20,
    height: 20,
    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
  );
}

class _ScrambleBuiltArea extends StatelessWidget {
  const _ScrambleBuiltArea({required this.words, required this.onRemove});
  final List<String> words;
  final void Function(int index) onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      decoration: BoxDecoration(
        color: AppTokens.bgElevated,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(
          color: AppTokens.borderFocus.withOpacity(0.4),
          width: 1.5,
        ),
      ),
      child: words.isEmpty
          ? const Text(
              'Tap words below to build the sentence...',
              style: TextStyle(color: AppTokens.textMuted, fontSize: 14),
            )
          : Wrap(
              spacing: 6,
              runSpacing: 6,
              children: words
                  .asMap()
                  .entries
                  .map(
                    (e) => GestureDetector(
                      onTap: () => onRemove(e.key),
                      child: _ScrambleChip(word: e.value, selected: true),
                    ),
                  )
                  .toList(),
            ),
    );
  }
}

class _ScrambleChip extends StatelessWidget {
  const _ScrambleChip({required this.word, required this.selected});
  final String word;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: selected ? 10 : 12,
        vertical: selected ? 6 : 8,
      ),
      decoration: BoxDecoration(
        color: selected ? AppTokens.accent.withOpacity(0.15) : AppTokens.bgCard,
        borderRadius: BorderRadius.circular(selected ? 8 : 10),
        border: selected
            ? Border.all(color: AppTokens.accent.withOpacity(0.5))
            : Border.all(color: AppTokens.border),
      ),
      child: Text(
        word,
        style: TextStyle(
          color: selected ? AppTokens.accent : AppTokens.textPrimary,
          fontSize: 15,
          fontWeight: selected ? FontWeight.w500 : FontWeight.normal,
        ),
      ),
    );
  }
}

class _ExplainArabicButton extends StatelessWidget {
  const _ExplainArabicButton({required this.loading, required this.onPressed});
  final bool loading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: loading ? null : onPressed,
      icon: loading
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.translate_rounded, size: 20),
      label: Text(
        loading ? 'Generating explanation...' : 'Explain in Arabic 🇪🇬',
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        ),
        side: BorderSide(color: AppTokens.teal.withOpacity(0.5)),
        foregroundColor: AppTokens.teal,
      ),
    );
  }
}

class _ArabicExplanationCard extends StatelessWidget {
  const _ArabicExplanationCard({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTokens.teal.withOpacity(0.06),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: AppTokens.teal.withOpacity(0.3), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              const Text(
                'Arabic Explanation',
                style: TextStyle(
                  color: AppTokens.teal,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
              const SizedBox(width: 6),
              const Icon(Icons.auto_awesome, color: AppTokens.teal, size: 14),
            ],
          ),
          const SizedBox(height: 10),
          Directionality(
            textDirection: TextDirection.rtl,
            child: Text(
              text,
              style: const TextStyle(
                color: AppTokens.textPrimary,
                fontSize: 14.5,
                height: 1.75,
              ),
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// AppButton
// ─────────────────────────────────────────────────────────────────────────────

class AppButton extends StatelessWidget {
  const AppButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.filled = false,
    this.borderColor,
    this.foregroundColor,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool filled;
  final Color? borderColor;
  final Color? foregroundColor;

  static final _shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
  );
  static const _padding = EdgeInsets.symmetric(vertical: 18);

  @override
  Widget build(BuildContext context) {
    final child = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 22),
        const SizedBox(width: 8),
        Text(
          label,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
      ],
    );
    return SizedBox(
      width: double.infinity,
      child: filled
          ? FilledButton(
              onPressed: onPressed,
              style: FilledButton.styleFrom(padding: _padding, shape: _shape),
              child: child,
            )
          : OutlinedButton(
              onPressed: onPressed,
              style: OutlinedButton.styleFrom(
                padding: _padding,
                shape: _shape,
                side: BorderSide(color: borderColor ?? Colors.grey, width: 2),
                foregroundColor: foregroundColor,
              ),
              child: child,
            ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Result Screen
// ─────────────────────────────────────────────────────────────────────────────

class _ResultScreen extends StatelessWidget {
  const _ResultScreen({
    required this.score,
    required this.total,
    required this.phrase,
    required this.onRestart,
    required this.onHome,
  });
  final int score;
  final int total;
  final String phrase;
  final VoidCallback onRestart;
  final VoidCallback onHome;

  int get _pct => total > 0 ? (score / total * 100).round() : 0;
  String get _emoji {
    if (_pct == 100) return '🌟';
    if (_pct >= 70) return '👍';
    if (_pct >= 40) return '📈';
    return '💪';
  }

  String get _label {
    if (_pct == 100) return 'Perfect!';
    if (_pct >= 70) return 'Good job!';
    if (_pct >= 40) return 'Getting there!';
    return 'Keep going!';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(_emoji, style: const TextStyle(fontSize: 72)),
              const SizedBox(height: 16),
              const Text(
                'Session Complete!',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: AppTokens.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _label,
                style: const TextStyle(fontSize: 18, color: AppTokens.accent),
              ),
              const SizedBox(height: 32),
              _ScoreCircle(pct: _pct, score: score, total: total),
              const SizedBox(height: 32),
              AppButton(
                label: 'Train Again',
                icon: Icons.replay_rounded,
                onPressed: onRestart,
                filled: true,
              ),
              const SizedBox(height: 12),
              AppButton(
                label: 'Take Final Exam',
                icon: Icons.emoji_events_rounded,
                onPressed: () => Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(
                    builder: (_) => FinalExamScreen(phrase: phrase),
                  ),
                ),
                borderColor: AppTokens.gold,
                foregroundColor: AppTokens.gold,
              ),
              const SizedBox(height: 12),
              AppButton(
                label: 'Home',
                icon: Icons.home_rounded,
                onPressed: onHome,
                borderColor: AppTokens.border,
                foregroundColor: AppTokens.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScoreCircle extends StatelessWidget {
  const _ScoreCircle({
    required this.pct,
    required this.score,
    required this.total,
  });
  final int pct;
  final int score;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 160,
      height: 160,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppTokens.accent.withOpacity(0.12),
        border: Border.all(color: AppTokens.accent.withOpacity(0.3), width: 2),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$pct%',
              style: const TextStyle(
                fontSize: 42,
                fontWeight: FontWeight.bold,
                color: AppTokens.accent,
              ),
            ),
            Text(
              '$score / $total',
              style: const TextStyle(
                fontSize: 16,
                color: AppTokens.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Conversation Practice Card
// ─────────────────────────────────────────────────────────────────────────────

class _ConversationPracticeCard extends StatefulWidget {
  const _ConversationPracticeCard({required this.phrase});
  final String phrase;
  @override
  State<_ConversationPracticeCard> createState() =>
      _ConversationPracticeCardState();
}

class _ConversationPracticeCardState extends State<_ConversationPracticeCard> {
  bool _loading = false;
  String? _error;

  Future<void> _generateAndStart() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final script = await ConversationAiService.generateScriptFromText(
        widget.phrase,
      );
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ConversationChatScreen(
            script: script,
            scriptLines: parseScript(script),
          ),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not generate: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTokens.teal.withOpacity(0.06),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: AppTokens.teal.withOpacity(0.3), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.forum_rounded, color: AppTokens.teal, size: 20),
              const SizedBox(width: 8),
              const Text(
                'Want to keep practicing?',
                style: TextStyle(
                  color: AppTokens.teal,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Turn this text into a live conversation — the AI will generate a dialogue from your phrase and practice it with you.',
            style: TextStyle(
              color: AppTokens.textSecondary,
              fontSize: 13,
              height: 1.5,
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: const TextStyle(color: AppTokens.danger, fontSize: 12),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _loading ? null : _generateAndStart,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTokens.teal,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                ),
              ),
              icon: _loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.auto_awesome_rounded, size: 18),
              label: Text(
                _loading
                    ? 'Generating conversation...'
                    : 'Practice as Conversation',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TextEntryCard (kept for compatibility)
// ─────────────────────────────────────────────────────────────────────────────

class TextEntryCard extends StatelessWidget {
  const TextEntryCard({
    required this.entry,
    required this.accentColor,
    required this.onTap,
    required this.onDelete,
    this.onStar,
    this.onEditLabel,
    required this.showStarAction,
  });
  final TextEntry entry;
  final Color accentColor;
  final VoidCallback onTap;
  final VoidCallback? onDelete;
  final VoidCallback? onStar;
  final VoidCallback? onEditLabel;
  final bool showStarAction;

  String get _preview {
    const maxLen = 100;
    final t = entry.text.trim().replaceAll('\n', ' ');
    return t.length > maxLen ? '${t.substring(0, maxLen)}…' : t;
  }

  @override
  Widget build(BuildContext context) {
    final card = Material(
      color: AppTokens.bgCard,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (entry.label.isNotEmpty) ...[
                Row(
                  children: [
                    Icon(
                      Icons.label_outline_rounded,
                      size: 13,
                      color: accentColor,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      entry.label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: accentColor,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
              ],
              Text(
                _preview,
                style: const TextStyle(
                  color: AppTokens.textPrimary,
                  fontSize: 14,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(
                    Icons.access_time_rounded,
                    size: 12,
                    color: AppTokens.textMuted,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    _formatDate(entry.createdAt),
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTokens.textMuted,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${entry.text.split(' ').length} words',
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTokens.textMuted,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (onDelete != null) {
      return Dismissible(
        key: Key(entry.id),
        direction: DismissDirection.endToStart,
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20),
          decoration: BoxDecoration(
            color: AppTokens.danger.withOpacity(0.8),
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Icon(
            Icons.delete_outline_rounded,
            color: Colors.white,
            size: 24,
          ),
        ),
        onDismissed: (_) => onDelete!(),
        child: card,
      );
    }
    return card;
  }
}
