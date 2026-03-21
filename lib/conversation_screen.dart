import 'package:flutter/material.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:ramotrainer/marking_service.dart';
import 'main.dart';
import 'dictionary_service.dart';

// ── Shared config ─────────────────────────────────────────────────────────
const String _kModelName = 'gemini-pro';

const String kDefaultPhrase =
    'ich bin sehr technikaffin: Ich arbeite sicher mit Computern. '
    'verschiedenen Programmen und habe praktische Erfahrung in der Anwendungsentwicklung. '
    'Deshalb lerne ich neue Software und Systeme – wie CRM-Tools oder Ticketing-Systeme – sehr schnell';

// ── Models ────────────────────────────────────────────────────────────────
class ScriptLine {
  final String role; // 'A' or 'B'
  final String text;
  ScriptLine(this.role, this.text);
}

enum MessageType { user, ai, coaching, translationHint, result }

class ChatMessage {
  final String text;
  final MessageType type;
  final DateTime time;
  final MarkingResult? markingResult;
  final String? expectedText;

  ChatMessage({
    required this.text,
    required this.type,
    this.markingResult,
    this.expectedText,
  }) : time = DateTime.now();

  bool get isUser            => type == MessageType.user;
  bool get isCoaching        => type == MessageType.coaching;
  bool get isTranslationHint => type == MessageType.translationHint;
  bool get isResult          => type == MessageType.result;
}

// ── Script parser ─────────────────────────────────────────────────────────
List<ScriptLine> parseScript(String script) {
  final lines = <ScriptLine>[];
  for (final raw in script.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('A:'))      lines.add(ScriptLine('A', line.substring(2).trim()));
    else if (line.startsWith('B:')) lines.add(ScriptLine('B', line.substring(2).trim()));
  }
  return lines;
}

// ── AI Service ────────────────────────────────────────────────────────────
class ConversationAiService {
  static Future<String> generateScriptFromText(String text) async {
    final prompt =
        'Convert the text below into a realistic dialogue between two people (A and B).\n\n'
        'Rules:\n'
        '- B always speaks FIRST\n'
        '- A is the learner — use ONLY words/ideas from the original text in A\'s lines\n'
        '- B asks questions/reactions to guide A\n'
        '- Each line starts with A: or B:\n'
        '- One or two sentences per line max\n'
        '- Same language as the text\n'
        '- 10 to 20 lines total\n'
        '- Output ONLY the A:/B: lines, nothing else\n\n'
        'Text:\n\n$text';

    return await AiService.ask(prompt);
  }
}

// ── Setup Screen ──────────────────────────────────────────────────────────
class ConversationSetupScreen extends StatefulWidget {
  final String? initialPhrase;
  const ConversationSetupScreen({super.key, this.initialPhrase});
  @override
  State<ConversationSetupScreen> createState() => _ConversationSetupScreenState();
}

class _ConversationSetupScreenState extends State<ConversationSetupScreen> {
  final _scriptController = TextEditingController();
  bool _loadingExample = false;
  String? _error;

  Future<void> _loadExample() async {
    setState(() { _loadingExample = true; _error = null; });
    try {
      final script = await ConversationAiService.generateScriptFromText(
          widget.initialPhrase ?? kDefaultPhrase);
      if (mounted) setState(() => _scriptController.text = script);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not generate: $e');
    } finally {
      if (mounted) setState(() => _loadingExample = false);
    }
  }

  void _start() {
    final script = _scriptController.text.trim();
    if (script.isEmpty) { setState(() => _error = 'Paste a script first.'); return; }
    final lines = parseScript(script);
    if (lines.isEmpty) { setState(() => _error = 'No valid A: / B: lines found.'); return; }
    Navigator.push(context, MaterialPageRoute(
        builder: (_) => ConversationChatScreen(script: script, scriptLines: lines)));
  }

  @override
  void dispose() { _scriptController.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgCard,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          color: AppTokens.textPrimary,
          onPressed: () => Navigator.pop(context),
        ),
        title: Row(children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: AppTokens.teal.withOpacity(0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(Icons.forum_rounded, color: AppTokens.teal, size: 16),
          ),
          const SizedBox(width: 10),
          const Text('Conversation Practice',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppTokens.textPrimary)),
        ]),
        actions: [
          IconButton(
            icon: const Icon(Icons.menu_book_rounded, size: 20),
            color: AppTokens.gold,
            tooltip: 'My Dictionary',
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const DictionaryScreen())),
          ),
        ],
        bottom: const PreferredSize(
            preferredSize: Size.fromHeight(1),
            child: Divider(height: 1, color: AppTokens.border)),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Info card ────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppTokens.bgCard,
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  border: Border.all(color: AppTokens.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      const Icon(Icons.info_outline_rounded,
                          size: 14, color: AppTokens.textSecondary),
                      const SizedBox(width: 6),
                      const Text('How it works',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTokens.textSecondary)),
                    ]),
                    const SizedBox(height: 10),
                    _InfoRow(icon: Icons.edit_rounded,
                        text: 'Paste your A:/B: script, or tap Generate'),
                    _InfoRow(icon: Icons.smart_toy_rounded,
                        text: 'B speaks first automatically'),
                    _InfoRow(icon: Icons.translate_rounded,
                        text: 'Arabic hint appears before your turn'),
                    _InfoRow(icon: Icons.rule_rounded,
                        text: 'AI or local marking — toggle in the chat'),
                    _InfoRow(icon: Icons.touch_app_rounded,
                        text: 'Long-press any word to save to dictionary'),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // ── Script header ─────────────────────────────────────────
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Conversation Script',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppTokens.textPrimary)),
                  GestureDetector(
                    onTap: _loadingExample ? null : _loadExample,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: _loadingExample
                            ? AppTokens.bgElevated
                            : AppTokens.teal.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                            color: _loadingExample
                                ? AppTokens.border
                                : AppTokens.teal.withOpacity(0.4)),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        _loadingExample
                            ? const SizedBox(
                                width: 12,
                                height: 12,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: AppTokens.teal))
                            : const Icon(Icons.auto_awesome_rounded,
                                size: 13, color: AppTokens.teal),
                        const SizedBox(width: 5),
                        Text(
                          _loadingExample ? 'Generating…' : 'Generate',
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTokens.teal),
                        ),
                      ]),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // ── Script textarea — shows shimmer while loading ───────
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: _loadingExample
                    ? _ScriptShimmer(key: const ValueKey('shimmer'))
                    : Container(
                        key: const ValueKey('editor'),
                        decoration: BoxDecoration(
                          color: AppTokens.bgCard,
                          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                          border: Border.all(color: AppTokens.border),
                        ),
                        child: TextField(
                          controller: _scriptController,
                          maxLines: 14,
                          style: const TextStyle(
                              color: AppTokens.textPrimary,
                              fontSize: 14,
                              fontFamily: 'monospace',
                              height: 1.6),
                          decoration: const InputDecoration(
                            hintText:
                                'B: Guten Morgen! Wie heißen Sie?\nA: Ich heiße ...\nB: ...',
                            hintStyle: TextStyle(
                                color: AppTokens.textMuted, fontFamily: 'monospace'),
                            contentPadding: EdgeInsets.all(16),
                            border: InputBorder.none,
                          ),
                          onChanged: (_) => setState(() => _error = null),
                        ),
                      ),
              ),
              const SizedBox(height: 6),
              const Text('A: = your lines   B: = AI lines',
                  style: TextStyle(fontSize: 11, color: AppTokens.textMuted)),

              if (_error != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTokens.danger.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    border: Border.all(color: AppTokens.danger.withOpacity(0.35)),
                  ),
                  child: Row(children: [
                    const Icon(Icons.error_outline, color: AppTokens.danger, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(_error!,
                            style: const TextStyle(
                                color: AppTokens.danger, fontSize: 13))),
                  ]),
                ),
              ],
              const SizedBox(height: 20),

              // ── Start button ──────────────────────────────────────────
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: _start,
                  icon: const Icon(Icons.play_arrow_rounded, size: 22),
                  label: const Text('Start Conversation',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTokens.teal,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTokens.radiusMd)),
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

// ── Shimmer placeholder for the script textarea ───────────────────────────
class _ScriptShimmer extends StatefulWidget {
  const _ScriptShimmer({super.key});
  @override
  State<_ScriptShimmer> createState() => _ScriptShimmerState();
}

class _ScriptShimmerState extends State<_ScriptShimmer>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _anim;

  // Fake lines: (isB, widthFraction)
  static const _lines = [
    (true, 0.72), (false, 0.55), (true, 0.65), (false, 0.48),
    (true, 0.78), (false, 0.60), (true, 0.50), (false, 0.70),
  ];

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1200));
    _anim = Tween(begin: 0.3, end: 1.0)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
    _ctrl.repeat(reverse: true);
  }

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: AppTokens.border),
      ),
      child: AnimatedBuilder(
        animation: _anim,
        builder: (_, __) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (isB, w) in _lines) ...[
              Row(children: [
                // Role badge placeholder
                Container(
                  width: 22,
                  height: 16,
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(
                    color: (isB ? AppTokens.teal : AppTokens.accent)
                        .withOpacity(0.15 * _anim.value),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                // Text line placeholder
                Expanded(
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: w,
                    child: Container(
                      height: 13,
                      decoration: BoxDecoration(
                        color: AppTokens.bgElevated
                            .withOpacity(0.6 + 0.4 * _anim.value),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                ),
              ]),
              const SizedBox(height: 14),
            ],
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.icon, required this.text});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(children: [
        Icon(icon, size: 13, color: AppTokens.teal),
        const SizedBox(width: 8),
        Expanded(
            child: Text(text,
                style: const TextStyle(
                    fontSize: 13,
                    color: AppTokens.textSecondary,
                    height: 1.4))),
      ]),
    );
  }
}

// ── Chat Screen ───────────────────────────────────────────────────────────
class ConversationChatScreen extends StatefulWidget {
  final String script;
  final List<ScriptLine> scriptLines;
  const ConversationChatScreen(
      {super.key, required this.script, required this.scriptLines});
  @override
  State<ConversationChatScreen> createState() => _ConversationChatScreenState();
}

class _ConversationChatScreenState extends State<ConversationChatScreen> {
  final _controller       = TextEditingController();
  final _scrollController = ScrollController();
  final _inputFocusNode   = FocusNode();
  final List<ChatMessage> _messages = [];

  int  _lineIndex          = 0;
  bool _waitingForUser     = false;
  bool _evaluating         = false;
  bool _finished           = false;
  bool _loadingTranslation = false;
  int  _attemptCount       = 0;

  MarkingMode _markingMode = MarkingMode.local;
  bool _loadedMode = false;

  int _totalAnswered = 0;
  int _totalCorrect  = 0;

  // ── Pinned hint — shown above input bar, not in the message list ──────
  String? _currentHint;
  String? _lastHint; // saved so retry can restore it

  double _lastKeyboardHeight = 0;

  @override
  void initState() {
    super.initState();
    _loadMode();
    _advance();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final keyboardHeight = MediaQuery.of(context).viewInsets.bottom;
    // Keyboard just opened or grew — snap to bottom so last message is visible
    if (keyboardHeight > _lastKeyboardHeight) {
      _scrollToBottom();
    }
    _lastKeyboardHeight = keyboardHeight;
  }

  Future<void> _loadMode() async {
    final mode = await MarkingPreference.load();
    if (mounted) setState(() { _markingMode = mode; _loadedMode = true; });
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  // ── Advance through script ────────────────────────────────────────────
  Future<void> _advance() async {
    final lines = widget.scriptLines;
    while (_lineIndex < lines.length && lines[_lineIndex].role == 'B') {
      _messages.add(
          ChatMessage(text: lines[_lineIndex].text, type: MessageType.ai));
      _lineIndex++;
    }
    if (_lineIndex >= lines.length) {
      _finished = true;
      _messages.add(ChatMessage(
          text: '🎉 Conversation complete! Excellent work!',
          type: MessageType.coaching));
      if (mounted) setState(() {});
      _scrollToBottom();
      return;
    }
    _attemptCount = 0;
    _waitingForUser = false;
    _loadingTranslation = true;
    if (mounted) setState(() {});
    _scrollToBottom();

    final arabic =
        await DictionaryService.quickTranslateToArabic(lines[_lineIndex].text);
    if (!mounted) return;
    setState(() {
      _loadingTranslation = false;
      _currentHint = arabic.isNotEmpty ? arabic : null;
      _lastHint = _currentHint;
      _waitingForUser = true;
    });
    _scrollToBottom();
    // Auto-focus the input when it's the user's turn
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _inputFocusNode.requestFocus());
  }

  // ── Submit answer ─────────────────────────────────────────────────────
  Future<void> _submit() async {
    final userText = _controller.text.trim();
    if (userText.isEmpty || !_waitingForUser || _evaluating) return;

    final expected = widget.scriptLines[_lineIndex].text;
    _controller.clear();
    _attemptCount++;

    setState(() {
      _messages
          .add(ChatMessage(text: userText, type: MessageType.user));
      _waitingForUser = false;
      _evaluating = true;
      _currentHint = null; // hide hint while evaluating
    });
    _scrollToBottom();

    MarkingResult result;
    if (_markingMode == MarkingMode.ai) {
      result = await MarkingService.markWithAi(
        correctAnswer: expected,
        userAnswer: userText,
        exerciseType: 'conversation',
        sentenceContext:
            'Conversation script line. Expected: "$expected"',
      );
    } else {
      result = MarkingService.markLocal(
        correctAnswer: expected,
        userAnswer: userText,
        exerciseType: 'conversation',
      );
    }

    if (!mounted) return;

    _totalAnswered++;
    if (result.correct) _totalCorrect++;

    setState(() {
      _evaluating = false;
      _messages.add(ChatMessage(
        text: userText,
        type: MessageType.result,
        markingResult: result,
        expectedText: expected,
      ));
      if (result.correct) {
        _lineIndex++;
        _advance();
      } else {
        final showFullHint = _attemptCount >= 2;
        if (showFullHint) {
          _messages.add(ChatMessage(
            text: '📝 الجملة الكاملة: "$expected"',
            type: MessageType.coaching,
          ));
        }
        _waitingForUser = true;
        // Restore pinned hint for retry
        _currentHint = _lastHint;
        WidgetsBinding.instance
            .addPostFrameCallback((_) => _inputFocusNode.requestFocus());
      }
    });
    _scrollToBottom();
  }

  void _skip() {
    if (!_waitingForUser || _finished) return;
    final expected = widget.scriptLines[_lineIndex].text;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTokens.bgCard,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTokens.radiusMd)),
        title: const Text('Skip this line?',
            style: TextStyle(
                color: AppTokens.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w700)),
        content: Text(
          '"$expected"',
          style: const TextStyle(
              color: AppTokens.textSecondary, fontSize: 13, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel',
                style: TextStyle(color: AppTokens.textMuted)),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              setState(() {
                _messages.add(ChatMessage(
                    text: '⏭ Skipped — the line was: "$expected"',
                    type: MessageType.coaching));
                _lineIndex++;
                _waitingForUser = false;
              });
              _advance();
            },
            child: const Text('Skip',
                style: TextStyle(
                    color: AppTokens.danger, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  void _restart() {
    setState(() {
      _messages.clear();
      _lineIndex = 0;
      _waitingForUser = false;
      _evaluating = false;
      _finished = false;
      _loadingTranslation = false;
      _attemptCount = 0;
      _totalAnswered = 0;
      _totalCorrect = 0;
      _controller.clear();
      _currentHint = null;
      _lastHint = null;
    });
    _advance();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _showScript() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTokens.bgCard,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppTokens.teal.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.article_rounded,
                      color: AppTokens.teal, size: 14),
                ),
                const SizedBox(width: 10),
                const Text('Full Script',
                    style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: AppTokens.textPrimary)),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  color: AppTokens.textSecondary,
                  onPressed: () => Navigator.pop(ctx),
                ),
              ]),
              const SizedBox(height: 4),
              Row(children: [
                const Icon(Icons.touch_app, size: 11, color: AppTokens.textMuted),
                const SizedBox(width: 4),
                const Text('long-press any word to save to dictionary',
                    style: TextStyle(fontSize: 10, color: AppTokens.textMuted)),
              ]),
              const SizedBox(height: 14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 340),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: widget.script.split('\n').map((line) {
                      final t = line.trim();
                      if (t.isEmpty) return const SizedBox(height: 4);
                      final isA = t.startsWith('A:');
                      final isB = t.startsWith('B:');
                      final prefix  = (isA || isB) ? t.substring(0, 2) : '';
                      final content = (isA || isB) ? t.substring(2).trim() : t;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (prefix.isNotEmpty)
                                Container(
                                  margin:
                                      const EdgeInsets.only(right: 8, top: 1),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: isA
                                        ? AppTokens.accent.withOpacity(0.15)
                                        : AppTokens.teal.withOpacity(0.15),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(prefix,
                                      style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: isA
                                              ? AppTokens.accent
                                              : AppTokens.teal)),
                                ),
                              Expanded(
                                  child: TappableWordText(
                                      text: content,
                                      style: const TextStyle(
                                          color: AppTokens.textPrimary,
                                          fontSize: 13,
                                          height: 1.6))),
                            ]),
                      );
                    }).toList(),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTokens.teal,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTokens.radiusSm)),
                  ),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total    = widget.scriptLines.length;
    final progress = total == 0 ? 0.0 : _lineIndex / total;
    final accuracy = _totalAnswered == 0
        ? null
        : (_totalCorrect / _totalAnswered * 100).round();

    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgCard,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          color: AppTokens.textPrimary,
          onPressed: () => Navigator.pop(context),
        ),
        title: Row(children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: AppTokens.teal.withOpacity(0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child:
                const Icon(Icons.forum_rounded, color: AppTokens.teal, size: 14),
          ),
          const SizedBox(width: 10),
          const Text('Conversation',
              style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppTokens.textPrimary)),
        ]),
        actions: [
          if (_loadedMode)
            Padding(
              padding:
                  const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              child: MarkingModeToggle(
                mode: _markingMode,
                onChanged: (m) {
                  setState(() => _markingMode = m);
                  MarkingPreference.save(m);
                },
              ),
            ),
          IconButton(
            icon: const Icon(Icons.article_outlined, size: 20),
            color: AppTokens.textSecondary,
            tooltip: 'View script',
            onPressed: _showScript,
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, size: 20),
            color: AppTokens.textSecondary,
            tooltip: 'Restart',
            onPressed: _restart,
          ),
          IconButton(
            icon: const Icon(Icons.menu_book_rounded, size: 20),
            color: AppTokens.gold,
            tooltip: 'My Dictionary',
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const DictionaryScreen())),
          ),
        ],
        bottom: const PreferredSize(
            preferredSize: Size.fromHeight(1),
            child: Divider(height: 1, color: AppTokens.border)),
      ),
      body: Column(
        children: [
          // ── Progress + stats bar ──────────────────────────────────────
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            color: AppTokens.bgCard,
            child: Column(children: [
              Row(children: [
                _RoleBadge(label: 'You', role: 'A', color: AppTokens.accent),
                const SizedBox(width: 6),
                const Icon(Icons.swap_horiz,
                    size: 14, color: AppTokens.textMuted),
                const SizedBox(width: 6),
                _RoleBadge(label: 'AI', role: 'B', color: AppTokens.teal),
                const Spacer(),
                if (accuracy != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: accuracy >= 70
                          ? AppTokens.teal.withOpacity(0.12)
                          : AppTokens.danger.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text('$accuracy% acc',
                        style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: accuracy >= 70
                                ? AppTokens.teal
                                : AppTokens.danger)),
                  ),
                  const SizedBox(width: 8),
                ],
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppTokens.bgElevated,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text('$_lineIndex / $total',
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppTokens.textSecondary)),
                ),
              ]),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  backgroundColor: AppTokens.bgElevated,
                  valueColor:
                      const AlwaysStoppedAnimation<Color>(AppTokens.teal),
                ),
              ),
            ]),
          ),

          // ── Messages list ─────────────────────────────────────────────
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              itemCount: _messages.length +
                  (_evaluating || _loadingTranslation ? 1 : 0),
              itemBuilder: (_, i) {
                if (i == _messages.length)
                  return _TypingBubble(
                      label: _evaluating ? 'Checking…' : 'Translating…');
                return _buildMessage(_messages[i]);
              },
            ),
          ),

          // ── Pinned translation hint — always above the input bar ──────
          if (_currentHint != null && !_finished)
            _PinnedHintBar(text: _currentHint!),

          // ── Input area ────────────────────────────────────────────────
          if (!_finished) _buildInputBar(),
          if (_finished) _buildFinishedBar(),
        ],
      ),
    );
  }

  Widget _buildMessage(ChatMessage msg) {
    switch (msg.type) {
      case MessageType.translationHint:
        return const SizedBox.shrink(); // never added to list anymore
      case MessageType.coaching:
        return _CoachingBubble(text: msg.text);
      case MessageType.result:
        return _ResultBubble(msg: msg, markingMode: _markingMode);
      case MessageType.ai:
        return _AiBubble(text: msg.text, time: msg.time);
      case MessageType.user:
        return _UserBubble(text: msg.text, time: msg.time);
    }
  }

  // ── Input bar — glows teal when it's the user's turn ──────────────────
  Widget _buildInputBar() {
    final isActive = _waitingForUser && !_evaluating;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
      padding: const EdgeInsets.fromLTRB(8, 6, 12, 16),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        border: Border(
          top: BorderSide(
            color: isActive
                ? AppTokens.teal.withOpacity(0.55)
                : AppTokens.border,
            width: isActive ? 1.5 : 1.0,
          ),
        ),
        boxShadow: isActive
            ? [
                BoxShadow(
                  color: AppTokens.teal.withOpacity(0.08),
                  blurRadius: 12,
                  offset: const Offset(0, -3),
                ),
              ]
            : [],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── "Your turn" label ───────────────────────────────────────
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: isActive
                  ? Padding(
                      key: const ValueKey('yourturn'),
                      padding: const EdgeInsets.only(left: 14, bottom: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: AppTokens.teal,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _attemptCount > 0
                                ? 'Try again  •  Attempt ${_attemptCount + 1}'
                                : 'Your turn ✍️',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppTokens.teal,
                            ),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(key: ValueKey('empty')),
            ),

            // ── Row: skip | field | hint | send ────────────────────────
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Skip
                IconButton(
                  onPressed: isActive ? _skip : null,
                  icon: const Icon(Icons.skip_next_rounded),
                  color: AppTokens.textMuted,
                  tooltip: 'Skip this line',
                ),
                // Text field
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: isActive
                          ? [
                              BoxShadow(
                                color: AppTokens.teal.withOpacity(0.15),
                                blurRadius: 8,
                                spreadRadius: 0,
                              ),
                            ]
                          : [],
                    ),
                    child: TextField(
                      controller: _controller,
                      focusNode: _inputFocusNode,
                      enabled: isActive,
                      style: const TextStyle(
                          color: AppTokens.textPrimary, fontSize: 15),
                      maxLines: null,
                      minLines: 1,
                      keyboardType: TextInputType.multiline,
                      textCapitalization: TextCapitalization.sentences,
                      // ── Submit on keyboard "done/send" key ────────────
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        hintText: _loadingTranslation
                            ? 'Loading translation…'
                            : isActive
                                ? 'Type your line…'
                                : 'Wait for B…',
                        hintStyle:
                            const TextStyle(color: AppTokens.textMuted),
                        filled: true,
                        fillColor: AppTokens.bgElevated,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide(
                            color: isActive
                                ? AppTokens.teal.withOpacity(0.4)
                                : Colors.transparent,
                            width: 1.5,
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: const BorderSide(
                              color: AppTokens.teal, width: 1.5),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                // Hint
                IconButton(
                  tooltip: 'Show what to say',
                  color: isActive
                      ? AppTokens.gold
                      : AppTokens.textMuted.withOpacity(0.4),
                  onPressed: isActive ? _showHint : null,
                  icon: const Icon(Icons.lightbulb_outline_rounded),
                ),
                const SizedBox(width: 2),
                // Send
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  child: ElevatedButton(
                    onPressed: isActive ? _submit : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTokens.accent,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: AppTokens.bgElevated,
                      elevation: 0,
                      shape: const CircleBorder(),
                      padding: const EdgeInsets.all(14),
                    ),
                    child: const Icon(Icons.send_rounded, size: 18),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFinishedBar() {
    final pct = _totalAnswered == 0
        ? 0
        : (_totalCorrect / _totalAnswered * 100).round();
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      decoration: const BoxDecoration(
        color: AppTokens.bgCard,
        border: Border(top: BorderSide(color: AppTokens.border)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: AppTokens.teal.withOpacity(0.08),
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                border:
                    Border.all(color: AppTokens.teal.withOpacity(0.3)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text('🎉', style: TextStyle(fontSize: 20)),
                  const SizedBox(width: 10),
                  Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Session complete',
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppTokens.teal)),
                        Text(
                            '$_totalCorrect / $_totalAnswered correct  ·  $pct%',
                            style: const TextStyle(
                                fontSize: 11,
                                color: AppTokens.textSecondary)),
                      ]),
                ],
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: OutlinedButton.icon(
                onPressed: _restart,
                icon: const Icon(Icons.replay_rounded, size: 18),
                label: const Text('Practice Again',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTokens.teal,
                  side:
                      BorderSide(color: AppTokens.teal.withOpacity(0.5)),
                  shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(AppTokens.radiusSm)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showHint() {
    final expected = widget.scriptLines[_lineIndex].text;
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTokens.bgCard,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AppTokens.gold.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.lightbulb_rounded,
                    color: AppTokens.gold, size: 14),
              ),
              const SizedBox(width: 10),
              const Text('What you should say:',
                  style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      color: AppTokens.textPrimary)),
            ]),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTokens.gold.withOpacity(0.07),
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                border:
                    Border.all(color: AppTokens.gold.withOpacity(0.3)),
              ),
              child: TappableWordText(
                text: expected,
                style: const TextStyle(
                    color: AppTokens.textPrimary,
                    fontSize: 16,
                    height: 1.5,
                    fontWeight: FontWeight.w500),
              ),
            ),
            const SizedBox(height: 8),
            const Text('💡 Long-press any word to save it',
                style:
                    TextStyle(fontSize: 11, color: AppTokens.textMuted)),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(ctx),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTokens.gold,
                  foregroundColor: Colors.black,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(AppTokens.radiusSm)),
                ),
                child: const Text('Got it',
                    style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Message bubble widgets
// ─────────────────────────────────────────────────────────────────────────────

class _UserBubble extends StatelessWidget {
  const _UserBubble({required this.text, required this.time});
  final String text;
  final DateTime time;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 10),
                  decoration: const BoxDecoration(
                    color: AppTokens.accent,
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(18),
                      topRight: Radius.circular(18),
                      bottomLeft: Radius.circular(18),
                      bottomRight: Radius.circular(4),
                    ),
                  ),
                  child: Text(text,
                      style: const TextStyle(
                          color: Colors.white, fontSize: 15, height: 1.4)),
                ),
                const SizedBox(height: 2),
                Text(_fmt(time),
                    style: const TextStyle(
                        fontSize: 10, color: AppTokens.textMuted)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          CircleAvatar(
            radius: 15,
            backgroundColor: AppTokens.accent.withOpacity(0.2),
            child: const Text('A',
                style: TextStyle(
                    color: AppTokens.accent,
                    fontSize: 11,
                    fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}

class _AiBubble extends StatelessWidget {
  const _AiBubble({required this.text, required this.time});
  final String text;
  final DateTime time;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          CircleAvatar(
            radius: 15,
            backgroundColor: AppTokens.teal.withOpacity(0.2),
            child: const Text('B',
                style: TextStyle(
                    color: AppTokens.teal,
                    fontSize: 11,
                    fontWeight: FontWeight.bold)),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTokens.bgCard,
                    border: Border.all(color: AppTokens.border),
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(18),
                      topRight: Radius.circular(18),
                      bottomRight: Radius.circular(18),
                      bottomLeft: Radius.circular(4),
                    ),
                  ),
                  child: TappableWordText(
                      text: text,
                      style: const TextStyle(
                          color: AppTokens.textPrimary,
                          fontSize: 15,
                          height: 1.4)),
                ),
                const SizedBox(height: 2),
                Text(_fmt(time),
                    style: const TextStyle(
                        fontSize: 10, color: AppTokens.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Rich result bubble — Arabic explanation collapsed by default ──────────────
class _ResultBubble extends StatefulWidget {
  const _ResultBubble({required this.msg, required this.markingMode});
  final ChatMessage msg;
  final MarkingMode markingMode;

  @override
  State<_ResultBubble> createState() => _ResultBubbleState();
}

class _ResultBubbleState extends State<_ResultBubble>
    with SingleTickerProviderStateMixin {
  bool _arabicExpanded = false;
  late AnimationController _expandCtrl;
  late Animation<double> _expandAnim;

  @override
  void initState() {
    super.initState();
    _expandCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 220));
    _expandAnim =
        CurvedAnimation(parent: _expandCtrl, curve: Curves.easeInOut);
  }

  @override
  void dispose() { _expandCtrl.dispose(); super.dispose(); }

  void _toggleArabic() {
    setState(() => _arabicExpanded = !_arabicExpanded);
    _arabicExpanded ? _expandCtrl.forward() : _expandCtrl.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final result    = widget.msg.markingResult!;
    final expected  = widget.msg.expectedText!;
    final isCorrect = result.correct;
    final color     = isCorrect ? AppTokens.teal : AppTokens.danger;
    final hasArabic = !isCorrect && result.arabicExplanation.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        decoration: BoxDecoration(
          color: color.withOpacity(0.06),
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          border: Border.all(color: color.withOpacity(0.35), width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Status row — single compact line ───────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
              child: Row(children: [
                Icon(
                  isCorrect
                      ? Icons.check_circle_rounded
                      : Icons.cancel_rounded,
                  color: color,
                  size: 16,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(result.feedback,
                      style: TextStyle(
                          color: color,
                          fontSize: 13,
                          fontWeight: FontWeight.w600)),
                ),
                // AI badge
                if (widget.markingMode == MarkingMode.ai) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTokens.teal.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: const Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.auto_awesome_rounded,
                          size: 9, color: AppTokens.teal),
                      SizedBox(width: 2),
                      Text('AI',
                          style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: AppTokens.teal)),
                    ]),
                  ),
                  const SizedBox(width: 6),
                ],
                // Score pill
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: color.withOpacity(0.4)),
                  ),
                  child: Text('${result.scorePercent}%',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: color)),
                ),
              ]),
            ),

            // ── Diff tokens ────────────────────────────────────────────
            if (result.diff.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: result.diff.map((dw) {
                    Color bg; Color fg; bool strike = false;
                    switch (dw.status) {
                      case DiffStatus.correct:
                        bg = AppTokens.teal.withOpacity(0.1);
                        fg = AppTokens.teal;
                      case DiffStatus.wrong:
                        bg = AppTokens.danger.withOpacity(0.12);
                        fg = AppTokens.danger;
                        strike = true;
                      case DiffStatus.missing:
                        bg = AppTokens.orange.withOpacity(0.12);
                        fg = AppTokens.orange;
                    }
                    return Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(5)),
                      child: Text(dw.word,
                          style: TextStyle(
                              color: fg,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              decoration: strike
                                  ? TextDecoration.lineThrough
                                  : null,
                              decorationColor: fg)),
                    );
                  }).toList(),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: Text(widget.msg.text,
                    style: const TextStyle(
                        color: AppTokens.textSecondary,
                        fontSize: 13,
                        fontStyle: FontStyle.italic)),
              ),

            // ── Correct answer (if wrong) ──────────────────────────────
            if (!isCorrect) ...[
              const Divider(height: 1, color: AppTokens.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                child: const Text('Correct answer:',
                    style:
                        TextStyle(fontSize: 10, color: AppTokens.textMuted)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
                child: TappableWordText(
                    text: expected,
                    style: const TextStyle(
                        color: AppTokens.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        height: 1.4)),
              ),
            ],

            // ── Arabic explanation — collapsible ───────────────────────
            if (hasArabic) ...[
              const Divider(height: 1, color: AppTokens.border),
              // Tap header to toggle
              InkWell(
                onTap: _toggleArabic,
                borderRadius: const BorderRadius.only(
                  bottomLeft: Radius.circular(AppTokens.radiusMd - 2),
                  bottomRight: Radius.circular(AppTokens.radiusMd - 2),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  child: Row(children: [
                    const Icon(Icons.lightbulb_rounded,
                        size: 13, color: AppTokens.gold),
                    const SizedBox(width: 6),
                    const Text('ليه غلط؟',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppTokens.gold)),
                    const Spacer(),
                    AnimatedRotation(
                      turns: _arabicExpanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 220),
                      child: const Icon(Icons.keyboard_arrow_down_rounded,
                          size: 16, color: AppTokens.gold),
                    ),
                  ]),
                ),
              ),
              // Animated expand
              SizeTransition(
                sizeFactor: _expandAnim,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTokens.gold.withOpacity(0.06),
                      borderRadius:
                          BorderRadius.circular(AppTokens.radiusSm),
                      border: Border.all(
                          color: AppTokens.gold.withOpacity(0.25)),
                    ),
                    child: Directionality(
                      textDirection: TextDirection.rtl,
                      child: Text(
                        result.arabicExplanation,
                        style: const TextStyle(
                            color: AppTokens.textPrimary,
                            fontSize: 13,
                            height: 1.6),
                        textAlign: TextAlign.right,
                      ),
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
}

// ── Pinned hint bar — fixed above the input, never scrolls away ──────────────

class _PinnedHintBar extends StatefulWidget {
  const _PinnedHintBar({required this.text});
  final String text;

  @override
  State<_PinnedHintBar> createState() => _PinnedHintBarState();
}

class _PinnedHintBarState extends State<_PinnedHintBar>
    with SingleTickerProviderStateMixin {
  bool _expanded = false;
  late AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 220));
    _anim = CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut);
  }

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    _expanded ? _ctrl.forward() : _ctrl.reverse();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTokens.gold.withOpacity(0.08),
        border: Border(
          top: BorderSide(color: AppTokens.gold.withOpacity(0.35)),
          bottom: BorderSide(color: AppTokens.gold.withOpacity(0.2)),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Tap row ────────────────────────────────────────────────────
          InkWell(
            onTap: _toggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(children: [
                const Icon(Icons.translate_rounded,
                    size: 13, color: AppTokens.gold),
                const SizedBox(width: 7),
                const Expanded(
                  child: Text(
                    'ما يجب أن تقوله — tap to see Arabic hint',
                    style: TextStyle(
                        fontSize: 11,
                        color: AppTokens.gold,
                        fontWeight: FontWeight.w600),
                  ),
                ),
                AnimatedRotation(
                  turns: _expanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 220),
                  child: const Icon(Icons.keyboard_arrow_down_rounded,
                      size: 16, color: AppTokens.gold),
                ),
              ]),
            ),
          ),

          // ── Arabic text — slides open ──────────────────────────────────
          SizeTransition(
            sizeFactor: _anim,
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: TappableWordText(
                  text: widget.text,
                  style: const TextStyle(
                      color: AppTokens.textPrimary,
                      fontSize: 16,
                      height: 1.55,
                      fontWeight: FontWeight.w500),
                  textDirection: TextDirection.rtl,
                  alignment: WrapAlignment.start,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Translation hint bubble — collapsible ─────────────────────────────────────

class _TranslationHintBubble extends StatefulWidget {
  const _TranslationHintBubble({required this.text});
  final String text;

  @override
  State<_TranslationHintBubble> createState() => _TranslationHintBubbleState();
}

class _TranslationHintBubbleState extends State<_TranslationHintBubble>
    with SingleTickerProviderStateMixin {
  bool _expanded = false;
  late AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 220));
    _anim = CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    _expanded ? _ctrl.forward() : _ctrl.reverse();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Container(
        decoration: BoxDecoration(
          color: AppTokens.gold.withOpacity(0.07),
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          border: Border.all(color: AppTokens.gold.withOpacity(0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Tap header ──────────────────────────────────────────────
            InkWell(
              onTap: _toggle,
              borderRadius: BorderRadius.vertical(
                top: const Radius.circular(AppTokens.radiusMd - 1),
                bottom: Radius.circular(
                    _expanded ? 0 : AppTokens.radiusMd - 1),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: 14, vertical: 11),
                child: Row(children: [
                  const Icon(Icons.translate_rounded,
                      size: 13, color: AppTokens.gold),
                  const SizedBox(width: 6),
                  const Expanded(
                    child: Text(
                      'ما يجب أن تقوله — tap to see hint',
                      style: TextStyle(
                          fontSize: 11,
                          color: AppTokens.gold,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 220),
                    child: const Icon(Icons.keyboard_arrow_down_rounded,
                        size: 16, color: AppTokens.gold),
                  ),
                ]),
              ),
            ),

            // ── Arabic text — animated expand ───────────────────────────
            SizeTransition(
              sizeFactor: _anim,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Divider(
                      height: 1,
                      color: AppTokens.gold.withOpacity(0.25)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                    child: Directionality(
                      textDirection: TextDirection.rtl,
                      child: TappableWordText(
                        text: widget.text,
                        style: const TextStyle(
                            color: AppTokens.textPrimary,
                            fontSize: 17,
                            height: 1.5,
                            fontWeight: FontWeight.w500),
                        textDirection: TextDirection.rtl,
                        alignment: WrapAlignment.start,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(
                        left: 14, right: 14, bottom: 10),
                    child: Text(
                      'now say it in the lesson language ↑',
                      style: TextStyle(
                          fontSize: 10,
                          color: AppTokens.gold.withOpacity(0.7),
                          fontStyle: FontStyle.italic),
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

// ── Coaching bubble ───────────────────────────────────────────────────────────

class _CoachingBubble extends StatelessWidget {
  const _CoachingBubble({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppTokens.bgElevated,
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          border: Border.all(color: AppTokens.border),
        ),
        child: TappableWordText(
          text: text,
          style: const TextStyle(
              color: AppTokens.textSecondary,
              fontSize: 13,
              fontStyle: FontStyle.italic,
              height: 1.5),
        ),
      ),
    );
  }
}

// ── Typing indicator ──────────────────────────────────────────────────────────

class _TypingBubble extends StatelessWidget {
  const _TypingBubble({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          CircleAvatar(
            radius: 15,
            backgroundColor: AppTokens.teal.withOpacity(0.2),
            child: const Text('B',
                style: TextStyle(
                    color: AppTokens.teal,
                    fontSize: 11,
                    fontWeight: FontWeight.bold)),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppTokens.bgCard,
              border: Border.all(color: AppTokens.border),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(18),
                topRight: Radius.circular(18),
                bottomRight: Radius.circular(18),
                bottomLeft: Radius.circular(4),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Dot(delay: 0),
                const SizedBox(width: 4),
                _Dot(delay: 150),
                const SizedBox(width: 4),
                _Dot(delay: 300),
                if (label.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(label,
                      style: const TextStyle(
                          fontSize: 11, color: AppTokens.textMuted)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Dot extends StatefulWidget {
  final int delay;
  const _Dot({required this.delay});
  @override
  State<_Dot> createState() => _DotState();
}

class _DotState extends State<_Dot> with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 600));
    _anim = Tween(begin: 0.3, end: 1.0)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
    Future.delayed(Duration(milliseconds: widget.delay),
        () { if (mounted) _ctrl.repeat(reverse: true); });
  }

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _anim,
      child: Container(
          width: 7,
          height: 7,
          decoration: const BoxDecoration(
              color: AppTokens.textMuted, shape: BoxShape.circle)),
    );
  }
}

// ── Role badge ────────────────────────────────────────────────────────────────

class _RoleBadge extends StatelessWidget {
  const _RoleBadge(
      {required this.label, required this.role, required this.color});
  final String label, role;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircleAvatar(
          radius: 10,
          backgroundColor: color.withOpacity(0.18),
          child: Text(role,
              style: TextStyle(
                  color: color,
                  fontSize: 10,
                  fontWeight: FontWeight.bold)),
        ),
        const SizedBox(width: 5),
        Text(label,
            style: TextStyle(
                fontSize: 12,
                color: color,
                fontWeight: FontWeight.w600)),
      ],
    );
  }
}

// ── Helpers ───────────────────────────────────────────────────────────────────

String _fmt(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';