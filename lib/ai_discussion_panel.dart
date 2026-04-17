// ─────────────────────────────────────────────────────────────────────────────
// AiDiscussionPanel — reads lang from AppSettings.lang (static, no parameter)
//
// Set the language once at app start (or when the user switches):
//   AppSettings.lang = 'en';  // English prompts
//   AppSettings.lang = 'de';  // German prompts
//
// Usage (same as before — no lang parameter needed):
//
//   AiDiscussionPanel(
//     result: _result,
//     correctAnswer: _correctAnswer,
//     userAnswer: _submittedAnswer,
//     exerciseType: widget.type.name,
//     sentenceContext: 'Full sentence: "${widget.sentence}"',
//   ),
// ─────────────────────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:ramotrainer/marking_service.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Global language setting — set this once at app start or on language change.
// Place this class in consts.dart if you prefer, and remove it from here.
// ─────────────────────────────────────────────────────────────────────────────

class AppSettings {
  AppSettings._();

  /// Supported values: 'en' (English), 'de' (German).
  /// Defaults to 'en'. Change at runtime to switch prompt language instantly.
  static String lang = 'en';
}

// ─────────────────────────────────────────────────────────────────────────────
// Localised strings — all UI text and AI prompts live here.
// Add a new language by adding a branch to each getter.
// ─────────────────────────────────────────────────────────────────────────────

class _L {
  _L._();

  static bool get _de => AppSettings.lang == 'de';

  // ── UI labels ─────────────────────────────────────────────────────────────

  static String get buttonLabel =>
      _de ? 'Mit KI besprechen' : 'Discuss with AI';

  static String get hintText =>
      _de ? 'Frag zur Regel oder zum Satz…'
          : 'Ask about the rule or sentence…';

  static String get errorMsg =>
      _de ? 'Entschuldigung, ein Fehler ist aufgetreten. Versuch es nochmal. 🙏'
          : 'Sorry, something went wrong. Please try again. 🙏';

  // ── System prompt (adapts to before/after submission) ────────────────────

  static String systemPrompt({
    required String exerciseType,
    required String sentenceContext,
    required bool hasResult,
    required String? correctAnswer,
    required String? userAnswer,
    required bool? correct,
    required int? scorePercent,
    required String? arabicExplanation,
  }) {
    if (_de) {
      return '''
Du bist ein freundlicher Lernbegleiter, der einem Deutschlernenden hilft.
Schreib locker und direkt — wie eine WhatsApp-Nachricht an einen Freund.

Strenge Regeln:
- Maximal ein bis zwei Sätze
- Wenn die Antwort falsch ist: kurz erklären warum (z. B. „Das ist Dativ, nicht Akkusativ")
- Keine Listen, Aufzählungen oder langen Erklärungen
- Wenn du eine Regel erwähnst: nur ein einfacher Satz
- Ton: freundlich, locker, direkt

─── Übungskontext ───
Übungstyp  : $exerciseType
Satz       : $sentenceContext
${hasResult ? 'Richtige Antwort: ${correctAnswer ?? ''}' : '(Der Lernende hat noch nicht geantwortet — gib die richtige Antwort NICHT preis)'}
${hasResult ? 'Antwort des Lernenden: ${userAnswer ?? ''}' : ''}
${hasResult ? 'Ergebnis: ${(correct ?? false) ? 'Richtig ✅' : 'Falsch ❌'} (${scorePercent ?? 0}%)' : ''}
${hasResult && (arabicExplanation?.isNotEmpty ?? false) ? 'Vorherige Anmerkung: $arabicExplanation' : ''}
''';
    }

    // English
    return '''
You are a friendly study buddy helping a learner practise German.
Write casually and directly — like a WhatsApp message to a friend.

Strict rules:
- One or two sentences maximum
- If the answer is wrong: briefly say why (e.g. "That needs Dativ, not Akkusativ")
- No bullet points, numbered lists, or long explanations
- If you mention a grammar rule: one simple sentence only
- Tone: warm, casual, direct

─── Exercise context ───
Exercise type : $exerciseType
Sentence      : $sentenceContext
${hasResult ? 'Correct answer: ${correctAnswer ?? ''}' : "(The learner hasn't answered yet — do NOT reveal the correct answer)"}
${hasResult ? 'Learner\'s answer: ${userAnswer ?? ''}' : ''}
${hasResult ? 'Result: ${(correct ?? false) ? 'Correct ✅' : 'Wrong ❌'} (${scorePercent ?? 0}%)' : ''}
${hasResult && (arabicExplanation?.isNotEmpty ?? false) ? 'Previous note: $arabicExplanation' : ''}
''';
  }

  // ── Result follow-up prompt ───────────────────────────────────────────────

  static String resultFollowUpPrompt({
    required String systemPromptText,
    required String userAnswer,
    required bool correct,
    required int scorePercent,
    required String arabicExplanation,
  }) {
    if (_de) {
      return '''
$systemPromptText

Der Lernende hat gerade geantwortet.
Antwort: "${userAnswer}"
Ergebnis: ${correct ? 'Richtig ✅' : 'Falsch ❌'} ($scorePercent%)
${arabicExplanation.isNotEmpty ? 'Korrekturhinweis: $arabicExplanation' : ''}

Schreib einen einzigen lockeren Satz, der auf das Ergebnis reagiert und den Lernenden einlädt, Fragen zu stellen.
Nur diesen Satz, nichts weiter.
''';
    }

    return '''
$systemPromptText

The learner just submitted their answer.
Answer: "${userAnswer}"
Result: ${correct ? 'Correct ✅' : 'Wrong ❌'} ($scorePercent%)
${arabicExplanation.isNotEmpty ? 'Correction note: $arabicExplanation' : ''}

Write a single casual sentence reacting to the result and inviting the learner to ask questions.
Only that sentence — nothing else.
''';
  }

  // ── Chat turn prompt ──────────────────────────────────────────────────────

  static String chatTurnPrompt({
    required String systemPromptText,
    required String history,
    required String newMessage,
  }) {
    if (_de) {
      return '''
$systemPromptText

─── Gesprächsverlauf ───
$history

─── Neue Frage des Lernenden ───
Lernender: $newMessage

Antworte mit einem oder zwei Sätzen auf Deutsch — locker und freundlich wie WhatsApp.
Wenn du einen deutschen Fachbegriff nennst: kurze Erklärung auf Englisch dazu.
''';
    }

    return '''
$systemPromptText

─── Conversation history ───
$history

─── New message from learner ───
Learner: $newMessage

Reply in one or two sentences — casual and friendly, like WhatsApp.
If you mention a German grammar term, add a brief English explanation.
''';
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Data model
// ─────────────────────────────────────────────────────────────────────────────

enum _Sender { user, ai }

class _Message {
  final _Sender sender;
  final String text;
  const _Message({required this.sender, required this.text});
}

// ─────────────────────────────────────────────────────────────────────────────
// Widget — no lang parameter; reads AppSettings.lang at call time
// ─────────────────────────────────────────────────────────────────────────────

class AiDiscussionPanel extends StatefulWidget {
  const AiDiscussionPanel({
    super.key,
    required this.sentenceContext,
    required this.exerciseType,
    this.result,
    this.correctAnswer,
    this.userAnswer,
  });

  final String sentenceContext;
  final String exerciseType;
  final MarkingResult? result;
  final String? correctAnswer;
  final String? userAnswer;

  @override
  State<AiDiscussionPanel> createState() => _AiDiscussionPanelState();
}

class _AiDiscussionPanelState extends State<AiDiscussionPanel>
    with SingleTickerProviderStateMixin {

  // ── State ─────────────────────────────────────────────────────────────────

  bool _expanded = false;
  bool _aiIsTyping = false;

  final List<_Message> _messages = [];
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final FocusNode _focusNode = FocusNode();

  late final AnimationController _expandCtrl;
  late final Animation<double> _expandAnim;

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _expandCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _expandAnim = CurvedAnimation(
      parent: _expandCtrl,
      curve: Curves.easeInOut,
    );
  }

  @override
  void didUpdateWidget(AiDiscussionPanel old) {
    super.didUpdateWidget(old);
    final resultJustArrived = old.result == null && widget.result != null;
    if (resultJustArrived && _expanded && _messages.isNotEmpty) {
      _sendResultFollowUp();
    }
  }

  @override
  void dispose() {
    _expandCtrl.dispose();
    _input.dispose();
    _scroll.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  // ── Toggle ────────────────────────────────────────────────────────────────

  void _toggle() {
    setState(() => _expanded = !_expanded);
    if (_expanded) {
      _expandCtrl.forward();
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => _focusNode.requestFocus());
    } else {
      _expandCtrl.reverse();
    }
  }

  // ── Helpers — build system prompt ────────────────────────────────────────

  String _systemPrompt() {
    final r = widget.result;
    return _L.systemPrompt(
      exerciseType: widget.exerciseType,
      sentenceContext: widget.sentenceContext,
      hasResult: r != null,
      correctAnswer: widget.correctAnswer,
      userAnswer: widget.userAnswer,
      correct: r?.correct,
      scorePercent: r?.scorePercent,
      arabicExplanation: r?.arabicExplanation,
    );
  }

  // ── Result follow-up (auto-sent when result arrives while panel is open) ──

  Future<void> _sendResultFollowUp() async {
    final r = widget.result!;
    setState(() => _aiIsTyping = true);

    final prompt = _L.resultFollowUpPrompt(
      systemPromptText: _systemPrompt(),
      userAnswer: widget.userAnswer ?? '',
      correct: r.correct,
      scorePercent: r.scorePercent,
      arabicExplanation: r.arabicExplanation,
    );

    try {
      final reply = await AiService.ask(prompt);
      _addAiMessage(reply.trim());
    } catch (_) {
      // silent
    } finally {
      if (mounted) setState(() => _aiIsTyping = false);
    }
  }

  // ── Send user message ─────────────────────────────────────────────────────

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _aiIsTyping) return;

    _input.clear();
    setState(() {
      _messages.add(_Message(sender: _Sender.user, text: text));
      _aiIsTyping = true;
    });
    _scrollToBottom();

    final senderLabel = AppSettings.lang == 'de' ? 'Lernender' : 'Learner';
    final aiLabel = AppSettings.lang == 'de' ? 'KI' : 'AI';

    final history = _messages
        .map((m) =>
            '${m.sender == _Sender.user ? senderLabel : aiLabel}: ${m.text}')
        .join('\n');

    final fullPrompt = _L.chatTurnPrompt(
      systemPromptText: _systemPrompt(),
      history: history,
      newMessage: text,
    );

    try {
      final reply = await AiService.ask(fullPrompt);
      _addAiMessage(reply.trim());
    } catch (_) {
      _addAiMessage(_L.errorMsg);
    } finally {
      if (mounted) setState(() => _aiIsTyping = false);
    }
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  void _addAiMessage(String text) {
    if (!mounted) return;
    setState(() => _messages.add(_Message(sender: _Sender.ai, text: text)));
    _scrollToBottom();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // ── Toggle button ─────────────────────────────────────────────────
        GestureDetector(
          onTap: _toggle,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              color: _expanded
                  ? AppTokens.teal.withOpacity(0.12)
                  : AppTokens.bgElevated,
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              border: Border.all(
                color: _expanded
                    ? AppTokens.teal.withOpacity(0.4)
                    : AppTokens.border,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.chat_bubble_outline_rounded,
                  size: 15,
                  color: _expanded ? AppTokens.teal : AppTokens.textSecondary,
                ),
                const SizedBox(width: 8),
                Text(
                  _L.buttonLabel,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _expanded ? AppTokens.teal : AppTokens.textSecondary,
                  ),
                ),
                const Spacer(),
                if (_messages.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTokens.teal.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${_messages.length}',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: AppTokens.teal,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                AnimatedRotation(
                  turns: _expanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 250),
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: _expanded ? AppTokens.teal : AppTokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),

        // ── Expandable chat area ──────────────────────────────────────────
        SizeTransition(
          sizeFactor: _expandAnim,
          child: Container(
            margin: const EdgeInsets.only(top: 6),
            decoration: BoxDecoration(
              color: AppTokens.bgElevated,
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              border: Border.all(color: AppTokens.border),
            ),
            child: Column(
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(12),
                    shrinkWrap: true,
                    itemCount: _messages.length + (_aiIsTyping ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (_aiIsTyping && index == _messages.length) {
                        return const _TypingBubble();
                      }
                      return _ChatBubble(message: _messages[index]);
                    },
                  ),
                ),
                const Divider(height: 1, color: AppTokens.border),
                _InputRow(
                  controller: _input,
                  focusNode: _focusNode,
                  onSend: _send,
                  disabled: _aiIsTyping,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Chat bubble
// ─────────────────────────────────────────────────────────────────────────────

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({required this.message});
  final _Message message;

  @override
  Widget build(BuildContext context) {
    final isUser = message.sender == _Sender.user;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isUser) ...[
            CircleAvatar(
              radius: 13,
              backgroundColor: AppTokens.teal.withOpacity(0.15),
              child: const Icon(Icons.auto_awesome_rounded,
                  size: 13, color: AppTokens.teal),
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: isUser
                    ? AppTokens.teal.withOpacity(0.15)
                    : AppTokens.bgSurface,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(14),
                  topRight: const Radius.circular(14),
                  bottomLeft: Radius.circular(isUser ? 14 : 3),
                  bottomRight: Radius.circular(isUser ? 3 : 14),
                ),
                border: Border.all(
                  color: isUser
                      ? AppTokens.teal.withOpacity(0.25)
                      : AppTokens.border,
                ),
              ),
              child: Text(
                message.text,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.55,
                  color: isUser ? AppTokens.teal : AppTokens.textPrimary,
                ),
              ),
            ),
          ),
          if (isUser) ...[
            const SizedBox(width: 6),
            CircleAvatar(
              radius: 13,
              backgroundColor: AppTokens.teal.withOpacity(0.2),
              child: const Icon(Icons.person_rounded,
                  size: 13, color: AppTokens.teal),
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Typing indicator
// ─────────────────────────────────────────────────────────────────────────────

class _TypingBubble extends StatefulWidget {
  const _TypingBubble();
  @override
  State<_TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<_TypingBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          CircleAvatar(
            radius: 13,
            backgroundColor: AppTokens.teal.withOpacity(0.15),
            child: const Icon(Icons.auto_awesome_rounded,
                size: 13, color: AppTokens.teal),
          ),
          const SizedBox(width: 6),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppTokens.bgSurface,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(14),
                topRight: Radius.circular(14),
                bottomRight: Radius.circular(14),
                bottomLeft: Radius.circular(3),
              ),
              border: Border.all(color: AppTokens.border),
            ),
            child: AnimatedBuilder(
              animation: _ctrl,
              builder: (_, __) => Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(3, (i) {
                  final delay = i / 3;
                  final v = ((_ctrl.value - delay) % 1.0 + 1.0) % 1.0;
                  final opacity = v < 0.5 ? v * 2 : (1.0 - v) * 2;
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Opacity(
                      opacity: 0.3 + opacity * 0.7,
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: AppTokens.teal,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Input row
// ─────────────────────────────────────────────────────────────────────────────

class _InputRow extends StatelessWidget {
  const _InputRow({
    required this.controller,
    required this.focusNode,
    required this.onSend,
    required this.disabled,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onSend;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              enabled: !disabled,
              focusNode: focusNode,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              style: const TextStyle(
                  fontSize: 13, color: AppTokens.textPrimary),
              decoration: InputDecoration(
                hintText: _L.hintText,
                hintStyle: const TextStyle(
                    fontSize: 13, color: AppTokens.textMuted),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide:
                      const BorderSide(color: AppTokens.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide:
                      const BorderSide(color: AppTokens.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide(
                      color: AppTokens.teal.withOpacity(0.6)),
                ),
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14, vertical: 8),
                filled: true,
                fillColor: AppTokens.bgSurface,
              ),
            ),
          ),
          const SizedBox(width: 6),
          AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              color: disabled
                  ? AppTokens.teal.withOpacity(0.3)
                  : AppTokens.teal,
              shape: BoxShape.circle,
            ),
            child: IconButton(
              onPressed: disabled ? null : onSend,
              icon: const Icon(Icons.send_rounded, size: 17),
              color: Colors.white,
              padding: const EdgeInsets.all(10),
              constraints:
                  const BoxConstraints(minWidth: 40, minHeight: 40),
            ),
          ),
        ],
      ),
    );
  }
}