import 'dart:async';
import 'package:flutter/material.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/dictionary_service.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class InterviewQuestionScreen extends StatefulWidget {
  const InterviewQuestionScreen({super.key, this.onLoadPhrase});
  final ValueChanged<String>? onLoadPhrase;

  @override
  State<InterviewQuestionScreen> createState() =>
      _InterviewQuestionScreenState();
}

class _InterviewQuestionScreenState extends State<InterviewQuestionScreen> {
  final _ctrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _contextCtrl = TextEditingController();

  bool _loading = false;
  bool _notesExpanded = false;
  bool _contextExpanded = false;
  String? _answer;

  // Auto-save state
  Timer? _notesDebounce;
  Timer? _contextDebounce;
  bool _notesSaving = false;
  bool _contextSaving = false;

  static const _notesKey = 'interview_user_notes';
  static const _contextKey = 'interview_user_context';

  @override
  void initState() {
    super.initState();
    _loadSaved();
    _notesCtrl.addListener(_onNotesChanged);
    _contextCtrl.addListener(_onContextChanged);
  }

  Future<void> _loadSaved() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _notesCtrl.text = prefs.getString(_notesKey) ?? '';
      _contextCtrl.text = prefs.getString(_contextKey) ?? '';
    });
  }

  void _onNotesChanged() {
    _notesDebounce?.cancel();
    _notesDebounce = Timer(const Duration(seconds: 1), () async {
      if (!mounted) return;
      setState(() => _notesSaving = true);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_notesKey, _notesCtrl.text.trim());
      if (mounted) setState(() => _notesSaving = false);
    });
  }

  void _onContextChanged() {
    _contextDebounce?.cancel();
    _contextDebounce = Timer(const Duration(seconds: 1), () async {
      if (!mounted) return;
      setState(() => _contextSaving = true);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_contextKey, _contextCtrl.text.trim());
      if (mounted) setState(() => _contextSaving = false);
    });
  }

  @override
  void dispose() {
    _notesDebounce?.cancel();
    _contextDebounce?.cancel();
    _notesCtrl.removeListener(_onNotesChanged);
    _contextCtrl.removeListener(_onContextChanged);
    _ctrl.dispose();
    _notesCtrl.dispose();
    _contextCtrl.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final langName = AppConfig.learningLang == 'de' ? 'German' : 'English';
final langCountry = AppConfig.learningLang == 'de'
    ? 'a German-speaking country'
    : 'an English-speaking country';
    final item = _ctrl.text.trim();
    if (item.isEmpty) return;
    final aboutMe = _notesCtrl.text.trim();
    final extraContext = _contextCtrl.text.trim();
    setState(() {
      _loading = true;
      _answer = null;
    });
    try {
      final a = await AiService.ask('''
You are a $langName interview coach.\n
${aboutMe.isNotEmpty ? '''
The following is personal background info about the candidate — use it to personalize the answer:
<candidate_info>
$aboutMe
</candidate_info>
''' : ''}
${extraContext.isNotEmpty ? '''
The candidate also added this extra context or note for this specific question — take it into account:
<extra_context>
$extraContext
</extra_context>
''' : ''}
The user will give you one item: it may be a question, an answer, or both.
Your job:
1. Identify the interview question (if it is an answer, infer the matching question).
2. Write a single, natural, professional model answer in $langName for that question.
   - 3 to 5 sentences.\n'
   - Suitable for a job interview in $langCountry.
   - Sound confident, clear, and human — not robotic.
   - If candidate info is provided, weave relevant details naturally into the answer.
   - If extra context is provided, reflect it naturally in the answer.
   - Start DIRECTLY with the answer. NEVER begin with filler words like
   "Gerne", "Natürlich", "Selbstverständlich", "Sicher", "Sure", "Of course", "Certainly", or any similar opener.
3. Output ONLY the model answer. No label, no preamble, no explanation.

Item:
$item
''');
      if (mounted) setState(() => _answer = a.trim());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ── Auto-save indicator ──────────────────────────────────────────────
  Widget _autoSaveIndicator(bool saving) {
    return AnimatedOpacity(
      opacity: saving ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 300),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: const [
          SizedBox(
            width: 10,
            height: 10,
            child: CircularProgressIndicator(
              strokeWidth: 1.5,
              color: AppTokens.accent,
            ),
          ),
          SizedBox(width: 5),
          Text(
            'Saving…',
            style: TextStyle(
              fontSize: 11,
              color: AppTokens.textMuted,
            ),
          ),
        ],
      ),
    );
  }

  // ── Reusable collapsible header ──────────────────────────────────────
  Widget _collapsibleHeader({
    required String label,
    required IconData icon,
    required bool expanded,
    required bool hasContent,
    required VoidCallback onTap,
    bool saving = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppTokens.bgCard,
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          border: Border.all(
            color: hasContent
                ? AppTokens.accent.withOpacity(0.4)
                : AppTokens.border,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 16,
              color: hasContent ? AppTokens.accent : AppTokens.textMuted,
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: const TextStyle(
                color: AppTokens.textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 6),
            if (hasContent)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTokens.accent.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  'added',
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: AppTokens.accent,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            const SizedBox(width: 8),
            // Auto-save indicator sits inline in the header
            _autoSaveIndicator(saving),
            const Spacer(),
            Icon(
              expanded
                  ? Icons.keyboard_arrow_up_rounded
                  : Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: AppTokens.textMuted,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgDeep,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded,
              color: AppTokens.textPrimary, size: 18),
          onPressed: () => Navigator.pop(context),
        ),
        title:  Text(
          AppConfig.learningLang == 'de' ? 'German Interview Answer' : 'English Interview Answer',
          style: TextStyle(
            color: AppTokens.textPrimary,
            fontWeight: FontWeight.w700,
            fontSize: 17,
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [

            // ── About Me (auto-saved) ──────────────────────────────────
            _collapsibleHeader(
              label: 'About Me',
              icon: Icons.person_outline_rounded,
              expanded: _notesExpanded,
              hasContent: _notesCtrl.text.trim().isNotEmpty,
              saving: _notesSaving,
              onTap: () =>
                  setState(() => _notesExpanded = !_notesExpanded),
            ),
            if (_notesExpanded) ...[
              const SizedBox(height: 8),
              Container(
                decoration: BoxDecoration(
                  color: AppTokens.bgCard,
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  border: Border.all(color: AppTokens.border),
                ),
                child: TextField(
                  controller: _notesCtrl,
                  maxLines: 6,
                  minLines: 4,
                  style: const TextStyle(
                    color: AppTokens.textPrimary,
                    fontSize: 14,
                    height: 1.6,
                  ),
                  decoration: const InputDecoration(
                    contentPadding: EdgeInsets.all(14),
                    border: InputBorder.none,
                    hintText:
                        'e.g. Ich heiße Ramez, ich habe Wirtschaft studiert, '
                        'ich spreche Deutsch auf B1-Niveau…',
                    hintStyle:
                        TextStyle(color: AppTokens.textMuted, fontSize: 13),
                  ),
                ),
              ),
            ],

            const SizedBox(height: 10),

            // ── Question input ─────────────────────────────────────────
            Container(
              decoration: BoxDecoration(
                color: AppTokens.bgCard,
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                border: Border.all(color: AppTokens.border),
              ),
              child: TextField(
                controller: _ctrl,
                maxLines: 5,
                minLines: 3,
                style: const TextStyle(
                  color: AppTokens.textPrimary,
                  fontSize: 15,
                  height: 1.6,
                ),
                decoration: const InputDecoration(
                  contentPadding: EdgeInsets.all(14),
                  border: InputBorder.none,
                  hintText: 'Paste an interview question…',
                  hintStyle:
                      TextStyle(color: AppTokens.textMuted, fontSize: 14),
                ),
              ),
            ),

            const SizedBox(height: 10),

            // ── Extra Context (auto-saved) ─────────────────────────────
            _collapsibleHeader(
              label: 'Extra Context',
              icon: Icons.notes_rounded,
              expanded: _contextExpanded,
              hasContent: _contextCtrl.text.trim().isNotEmpty,
              saving: _contextSaving,
              onTap: () =>
                  setState(() => _contextExpanded = !_contextExpanded),
            ),
            if (_contextExpanded) ...[
              const SizedBox(height: 8),
              Container(
                decoration: BoxDecoration(
                  color: AppTokens.bgCard,
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  border: Border.all(color: AppTokens.border),
                ),
                child: TextField(
                  controller: _contextCtrl,
                  maxLines: 4,
                  minLines: 2,
                  style: const TextStyle(
                    color: AppTokens.textPrimary,
                    fontSize: 14,
                    height: 1.6,
                  ),
                  decoration: const InputDecoration(
                    contentPadding: EdgeInsets.all(14),
                    border: InputBorder.none,
                    hintText:
                        'e.g. focus on teamwork, mention my internship, keep it short…',
                    hintStyle:
                        TextStyle(color: AppTokens.textMuted, fontSize: 13),
                  ),
                ),
              ),
            ],

            const SizedBox(height: 12),

            // ── Generate button ────────────────────────────────────────
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: _loading ? null : _generate,
                icon: _loading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.record_voice_over_rounded, size: 18),
                label: Text(_loading ? 'Generating…' : 'Get Model Answer'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTokens.accent,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  ),
                ),
              ),
            ),

            // ── Answer card ────────────────────────────────────────────
            if (_answer != null) ...[
              const SizedBox(height: 28),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: AppTokens.accent.withOpacity(0.07),
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  border:
                      Border.all(color: AppTokens.accent.withOpacity(0.25)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'QUESTION',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: AppTokens.textMuted,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TappableWordText(
                      text: _ctrl.text.trim(),
                      style: const TextStyle(
                        color: AppTokens.textSecondary,
                        fontSize: 14,
                        fontStyle: FontStyle.italic,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Divider(color: AppTokens.border, height: 1),
                    const SizedBox(height: 14),
                    const Text(
                      'MODEL ANSWER',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: AppTokens.accent,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TappableWordText(
                      text: _answer!,
                      style: const TextStyle(
                        color: AppTokens.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        height: 1.65,
                      ),
                    ),
                    if (widget.onLoadPhrase != null) ...[
                      const SizedBox(height: 14),
                      const Divider(color: AppTokens.border, height: 1),
                      const SizedBox(height: 10),
                      GestureDetector(
                        onTap: () {
                          final question = _ctrl.text.trim();
                          final questionWithMark = question.endsWith('?')
                              ? question
                              : '$question?';
                          final combined = '$questionWithMark $_answer';
                          widget.onLoadPhrase!(combined);
                          Navigator.pop(context);
                        },
                        child: const Row(
                          children: [
                            Icon(Icons.input_rounded,
                                size: 14, color: AppTokens.accent),
                            SizedBox(width: 6),
                            Text(
                              'Load into text bar',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTokens.accent,
                              ),
                            ),
                            Spacer(),
                            Icon(Icons.arrow_forward_ios_rounded,
                                size: 11, color: AppTokens.accent),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}