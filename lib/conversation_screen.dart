import 'package:flutter/material.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:ramotrainer/consts.dart';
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

enum MessageType { user, ai, coaching, translationHint }

class ChatMessage {
  final String text;
  final MessageType type;
  final DateTime time;

  ChatMessage({required this.text, required this.type}) : time = DateTime.now();

  bool get isUser => type == MessageType.user;
  bool get isCoaching => type == MessageType.coaching;
  bool get isTranslationHint => type == MessageType.translationHint;
}

// ── Script parser ─────────────────────────────────────────────────────────
List<ScriptLine> parseScript(String script) {
  final lines = <ScriptLine>[];
  for (final raw in script.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('A:')) {
      lines.add(ScriptLine('A', line.substring(2).trim()));
    } else if (line.startsWith('B:')) {
      lines.add(ScriptLine('B', line.substring(2).trim()));
    }
  }
  return lines;
}

// ── AI Service ────────────────────────────────────────────────────────────
class ConversationAiService {
  static String _extractText(Map<String, dynamic> data) {
    try {
      final c = data['candidates'] as List?;
      if (c != null && c.isNotEmpty) {
        final p = c[0]['content']['parts'] as List?;
        if (p != null) {
          return p
              .whereType<Map>()
              .map((x) => x['text']?.toString() ?? '')
              .join()
              .trim();
        }
      }
    } catch (_) {}
    return '';
  }

  static Future<(bool, String)> evaluate({
    required String expected,
    required String userInput,
  }) async {
    String normalize(String s) => s
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), '');

    final normalizedExpected = normalize(expected);
    final normalizedUserInput = normalize(userInput);

    final prompt =
        'You are a strict language coach evaluating a learner\'s spoken line in a conversation exercise.\n\n'
        'Expected line (already cleaned): "$normalizedExpected"\n'
        'Learner said (already cleaned): "$normalizedUserInput"\n\n'
        'Do NOT penalize capitalization or punctuation.\n\n'
        'Mark CORRECT only if ALL of these are true:\n'
        '- All key words are present with correct spelling\n'
        '- No grammatical errors (verb form, articles, word endings)\n'
        '- The meaning matches\n'
        '- Minor word order differences are OK\n\n'
        'Mark WRONG if ANY of these are true:\n'
        '- Spelling mistakes on key words\n'
        '- Wrong or missing articles\n'
        '- Wrong verb form\n'
        '- Missing important words\n'
        '- Meaning is clearly different\n\n'
        'Respond ONLY in this exact format:\n'
        'RESULT: CORRECT\n'
        'FEEDBACK: [one short encouraging line in the same language as the expected line]\n\n'
        'or\n\n'
        'RESULT: WRONG\n'
        'FEEDBACK: [one short line naming exactly what was wrong, in the same language as the expected line]';

    final url = Uri.parse(
        '${AppConfig.baseUrl}/v1beta/models/$_kModelName:generateContent');
    final body = jsonEncode({
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': prompt}
          ],
        },
      ],
    });

    try {
      final response = await http
          .post(url,
              headers: {
                'Content-Type': 'application/json',
                'Accept': 'application/json',
              },
              body: body)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200)
        throw Exception('HTTP ${response.statusCode}');
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final text = _extractText(data);
      if (text.isEmpty) throw Exception('empty');
      return _parseResult(text);
    } catch (_) {
      return _evaluateLocally(expected, userInput);
    }
  }

  static (bool, String) _evaluateLocally(String expected, String input) {
    String n(String s) => s
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'[.,!?;:]'), '')
        .replaceAll(RegExp(r' +'), ' ');
    final ok = n(input) == n(expected);
    return (
      ok,
      ok ? 'Correct! (checked locally)' : 'Not quite — try again or skip.',
    );
  }

  static (bool, String) _parseResult(String r) {
    final isOk = r.toUpperCase().contains('RESULT: CORRECT');
    String fb = isOk ? 'Great job!' : 'Not quite right.';
    final lo = r.toLowerCase();
    if (lo.contains('feedback:')) {
      final idx = lo.indexOf('feedback:') + 'feedback:'.length;
      fb = r.substring(idx).trim().replaceAll('\n', ' ').trim();
    }
    return (isOk, fb);
  }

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

    final url = Uri.parse(
        '${AppConfig.baseUrl}/v1beta/models/$_kModelName:generateContent');
    final body = jsonEncode({
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': prompt}
          ],
        },
      ],
    });

    final response = await http
        .post(url,
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: body)
        .timeout(const Duration(seconds: 60));

    if (response.statusCode != 200)
      throw Exception('HTTP ${response.statusCode}');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    return _extractText(data);
  }
}

// ── Setup Screen ──────────────────────────────────────────────────────────
class ConversationSetupScreen extends StatefulWidget {
  final String? initialPhrase;
  const ConversationSetupScreen({super.key, this.initialPhrase});

  @override
  State<ConversationSetupScreen> createState() =>
      _ConversationSetupScreenState();
}

class _ConversationSetupScreenState extends State<ConversationSetupScreen> {
  final _scriptController = TextEditingController();
  bool _loadingExample = false;
  String? _error;

  Future<void> _loadExample() async {
    setState(() {
      _loadingExample = true;
      _error = null;
    });
    try {
      final phraseToUse = widget.initialPhrase ?? kDefaultPhrase;
      final script =
          await ConversationAiService.generateScriptFromText(phraseToUse);
      if (mounted) setState(() => _scriptController.text = script);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not generate: $e');
    } finally {
      if (mounted) setState(() => _loadingExample = false);
    }
  }

  void _start() {
    final script = _scriptController.text.trim();
    if (script.isEmpty) {
      setState(() => _error = 'Paste a script first.');
      return;
    }
    final lines = parseScript(script);
    if (lines.isEmpty) {
      setState(() => _error = 'No valid A: / B: lines found.');
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ConversationChatScreen(script: script, scriptLines: lines),
      ),
    );
  }

  @override
  void dispose() {
    _scriptController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Row(
          children: [
            Icon(Icons.forum_rounded, color: cs.primary, size: 22),
            const SizedBox(width: 8),
            const Text('Conversation Practice',
                style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.menu_book_rounded, color: cs.primary),
            tooltip: 'My Dictionary',
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const DictionaryScreen())),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withOpacity(0.5),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: cs.primary.withOpacity(0.3)),
                ),
                child: Text(
                  '1. Paste your A: / B: script, or tap "Generate".\n'
                  '2. B speaks first automatically.\n'
                  '3. An Arabic hint appears before your turn.\n'
                  '4. Type each A: line — AI checks your answer.\n'
                  '💡 Long-press any word to save it to your dictionary.',
                  style: TextStyle(
                      color: cs.onSurface.withOpacity(0.85),
                      fontSize: 13,
                      height: 1.6),
                ),
              ),
              const SizedBox(height: 20),

              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Conversation Script',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface)),
                  TextButton.icon(
                    onPressed: _loadingExample ? null : _loadExample,
                    icon: _loadingExample
                        ? SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: cs.primary))
                        : Icon(Icons.auto_awesome_rounded,
                            size: 14, color: cs.primary),
                    label: Text(
                        _loadingExample ? 'Generating...' : 'Generate',
                        style: TextStyle(fontSize: 12, color: cs.primary)),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                      color: cs.primary.withOpacity(0.4), width: 1.5),
                ),
                child: TextField(
                  controller: _scriptController,
                  maxLines: 14,
                  style: TextStyle(
                      color: cs.onSurface,
                      fontSize: 14,
                      fontFamily: 'monospace',
                      height: 1.6),
                  decoration: InputDecoration(
                    hintText:
                        'B: Guten Morgen! Wie heißen Sie?\nA: Ich heiße ...\nB: ...',
                    hintStyle: TextStyle(
                        color: cs.onSurfaceVariant.withOpacity(0.5),
                        fontFamily: 'monospace'),
                    contentPadding: const EdgeInsets.all(16),
                    border: InputBorder.none,
                  ),
                  onChanged: (_) => setState(() => _error = null),
                ),
              ),
              const SizedBox(height: 6),
              Text('A: = your lines   B: = AI lines',
                  style:
                      TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),

              if (_error != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.red.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                    border:
                        Border.all(color: Colors.red.withOpacity(0.4)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline,
                          color: Colors.red, size: 16),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(_error!,
                              style: const TextStyle(
                                  color: Colors.red, fontSize: 13))),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),

              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _start,
                  icon: const Icon(Icons.play_arrow_rounded, size: 22),
                  label: const Text('Start Conversation',
                      style: TextStyle(
                          fontSize: 17, fontWeight: FontWeight.bold)),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16)),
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

// ── Chat Screen ───────────────────────────────────────────────────────────
class ConversationChatScreen extends StatefulWidget {
  final String script;
  final List<ScriptLine> scriptLines;
  const ConversationChatScreen({
    super.key,
    required this.script,
    required this.scriptLines,
  });

  @override
  State<ConversationChatScreen> createState() =>
      _ConversationChatScreenState();
}

class _ConversationChatScreenState extends State<ConversationChatScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final List<ChatMessage> _messages = [];

  int _lineIndex = 0;
  bool _waitingForUser = false;
  bool _evaluating = false;
  bool _finished = false;
  bool _loadingTranslation = false;
  int _attemptCount = 0;

  @override
  void initState() {
    super.initState();
    _advance();
  }

  /// Advance through B lines, then fetch Arabic hint for the next A line
  Future<void> _advance() async {
    final lines = widget.scriptLines;

    // Consume all consecutive B lines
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

    // Next is an A line — show translation hint first
    _attemptCount = 0;
    _waitingForUser = false;
    _loadingTranslation = true;
    if (mounted) setState(() {});
    _scrollToBottom();

    final expectedLine = lines[_lineIndex].text;
    final arabic =
        await DictionaryService.quickTranslateToArabic(expectedLine);

    if (!mounted) return;
    setState(() {
      _loadingTranslation = false;
      if (arabic.isNotEmpty) {
        _messages.add(ChatMessage(
            text: arabic, type: MessageType.translationHint));
      }
      _waitingForUser = true;
    });
    _scrollToBottom();
  }

  Future<void> _submit() async {
    final userText = _controller.text.trim();
    if (userText.isEmpty || !_waitingForUser || _evaluating) return;

    final expected = widget.scriptLines[_lineIndex].text;
    _controller.clear();
    _attemptCount++;

    setState(() {
      _messages.add(ChatMessage(text: userText, type: MessageType.user));
      _waitingForUser = false;
      _evaluating = true;
    });
    _scrollToBottom();

    final (isCorrect, feedback) = await ConversationAiService.evaluate(
        expected: expected, userInput: userText);

    if (!mounted) return;
    setState(() {
      _evaluating = false;
      if (isCorrect) {
        _messages.add(
            ChatMessage(text: '✓ $feedback', type: MessageType.coaching));
        _lineIndex++;
        _advance();
      } else {
        // After 2nd wrong attempt, reveal the full correct line
        final showFullHint = _attemptCount >= 2;
        final hintText = showFullHint
            ? '💡 $feedback\n📝 الجملة الكاملة: "$expected"'
            : '💡 $feedback\n🔁 Try again!';
        _messages
            .add(ChatMessage(text: hintText, type: MessageType.coaching));
        _waitingForUser = true;
      }
    });
    _scrollToBottom();
  }

  void _skip() {
    if (!_waitingForUser || _finished) return;
    final expected = widget.scriptLines[_lineIndex].text;
    setState(() {
      _messages.add(ChatMessage(
          text: '⏭ Skipped\n📝 The line was: "$expected"',
          type: MessageType.coaching));
      _lineIndex++;
      _waitingForUser = false;
    });
    _advance();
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
      _controller.clear();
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
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return Padding(
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Full Script',
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: cs.onSurface)),
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(Icons.touch_app,
                      size: 11,
                      color: cs.onSurfaceVariant.withOpacity(0.5)),
                  const SizedBox(width: 4),
                  Text('long-press any word to save to dictionary',
                      style: TextStyle(
                          fontSize: 10,
                          color: cs.onSurfaceVariant.withOpacity(0.5))),
                ],
              ),
              const SizedBox(height: 14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: widget.script
                        .split('\n')
                        .map((line) {
                          final trimmed = line.trim();
                          if (trimmed.isEmpty) return const SizedBox(height: 4);

                          String prefix = '';
                          String content = trimmed;
                          if (trimmed.startsWith('A:') ||
                              trimmed.startsWith('B:')) {
                            prefix = trimmed.substring(0, 2);
                            content = trimmed.substring(2).trim();
                          }

                          final isA = prefix == 'A:';

                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (prefix.isNotEmpty)
                                  Container(
                                    margin: const EdgeInsets.only(
                                        right: 6, top: 1),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 5, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: isA
                                          ? cs.primary.withOpacity(0.2)
                                          : cs.tertiary.withOpacity(0.2),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      prefix,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        fontFamily: 'monospace',
                                        color: isA ? cs.primary : cs.tertiary,
                                      ),
                                    ),
                                  ),
                                Expanded(
                                  child: TappableWordText(
                                    text: content,
                                    style: TextStyle(
                                      color: cs.onSurface,
                                      fontSize: 13,
                                      fontFamily: 'monospace',
                                      height: 1.6,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        })
                        .toList(),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Close')),
              ),
            ],
          ),
        ),
      );
    },
  );
}
  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final total = widget.scriptLines.length;
    final progress = total == 0 ? 0.0 : _lineIndex / total;

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Row(
          children: [
            Icon(Icons.forum_rounded, color: cs.primary, size: 20),
            const SizedBox(width: 8),
            const Text('Conversation',
                style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.menu_book_rounded, color: cs.primary),
            tooltip: 'My Dictionary',
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const DictionaryScreen())),
          ),
          IconButton(
              icon: const Icon(Icons.article_outlined),
              tooltip: 'View script',
              onPressed: _showScript),
          IconButton(
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'Restart',
              onPressed: _restart),
        ],
      ),
      body: Column(
        children: [
          // ── Progress bar ──
          Container(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            color: cs.primaryContainer.withOpacity(0.4),
            child: Column(
              children: [
                Row(
                  children: [
                    _RoleBadge(
                        label: 'You', role: 'A', color: cs.primary),
                    const SizedBox(width: 8),
                    Icon(Icons.swap_horiz,
                        size: 16, color: cs.onSurfaceVariant),
                    const SizedBox(width: 8),
                    _RoleBadge(
                        label: 'AI', role: 'B', color: cs.tertiary),
                    const Spacer(),
                    Icon(Icons.touch_app,
                        size: 12,
                        color: cs.onSurfaceVariant.withOpacity(0.6)),
                    const SizedBox(width: 4),
                    Text('long-press to save word',
                        style: TextStyle(
                            fontSize: 10,
                            color:
                                cs.onSurfaceVariant.withOpacity(0.6))),
                    const SizedBox(width: 8),
                    Text('$_lineIndex / $total',
                        style: TextStyle(
                            fontSize: 11,
                            color: cs.onSurfaceVariant)),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 4,
                    backgroundColor: cs.surfaceContainerHighest,
                  ),
                ),
              ],
            ),
          ),

          // ── Messages list ──
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(
                  horizontal: 16, vertical: 12),
              itemCount: _messages.length +
                  (_evaluating || _loadingTranslation ? 1 : 0),
              itemBuilder: (_, i) {
                if (i == _messages.length) {
                  return _TypingBubble(
                    cs: cs,
                    label: _evaluating
                        ? 'Checking...'
                        : 'Translating...',
                  );
                }
                return _MessageBubble(
                    message: _messages[i], cs: cs);
              },
            ),
          ),

          // ── Input area ──
          // ── Input area ──
          if (!_finished)
            Container(
              padding: const EdgeInsets.fromLTRB(8, 8, 12, 16),
              decoration: BoxDecoration(
                color: cs.surface,
                border: Border(
                    top: BorderSide(
                        color: cs.outlineVariant.withOpacity(0.4))),
              ),
              child: SafeArea(
                top: false,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    // ── Skip ──
                    IconButton(
                      onPressed: (_waitingForUser && !_evaluating)
                          ? _skip
                          : null,
                      icon: const Icon(Icons.skip_next_rounded),
                      tooltip: 'Skip this line',
                      color: cs.onSurfaceVariant,
                    ),
                    // ── Text field — grows as user types ──
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        enabled: _waitingForUser && !_evaluating,
                        style: TextStyle(color: cs.onSurface),
                        maxLines: null,        // unlimited growth
                        minLines: 1,
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          hintText: _loadingTranslation
                              ? 'Loading translation...'
                              : _waitingForUser
                                  ? 'Type your line (Role A)...'
                                  : 'Wait for B...',
                          hintStyle:
                              TextStyle(color: cs.onSurfaceVariant),
                          filled: true,
                          fillColor: cs.surfaceContainerHighest,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide:
                                BorderSide(color: cs.primary, width: 2),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    // ── Hint button ──
                    IconButton(
                      tooltip: 'Show what to say',
                      color: (_waitingForUser && !_evaluating)
                          ? Colors.amber.shade600
                          : cs.onSurfaceVariant.withOpacity(0.3),
                      onPressed: (_waitingForUser && !_evaluating)
                          ? () {
                              final expected =
                                  widget.scriptLines[_lineIndex].text;
                              showModalBottomSheet(
                                context: context,
                                backgroundColor:
                                    cs.surfaceContainerHighest,
                                shape: const RoundedRectangleBorder(
                                    borderRadius: BorderRadius.vertical(
                                        top: Radius.circular(20))),
                                builder: (ctx) => Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                              Icons.lightbulb_rounded,
                                              color:
                                                  Colors.amber.shade600,
                                              size: 20),
                                          const SizedBox(width: 8),
                                          Text(
                                            'What you should say:',
                                            style: TextStyle(
                                                fontWeight:
                                                    FontWeight.bold,
                                                fontSize: 15,
                                                color: cs.onSurface),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 16),
                                      Container(
                                        width: double.infinity,
                                        padding:
                                            const EdgeInsets.all(14),
                                        decoration: BoxDecoration(
                                          color: cs.primaryContainer
                                              .withOpacity(0.4),
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          border: Border.all(
                                              color: cs.primary
                                                  .withOpacity(0.3)),
                                        ),
                                        child: TappableWordText(
                                          text: expected,
                                          style: TextStyle(
                                              color: cs.onSurface,
                                              fontSize: 16,
                                              height: 1.5,
                                              fontWeight:
                                                  FontWeight.w500),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        '💡 Long-press any word to save it',
                                        style: TextStyle(
                                            fontSize: 11,
                                            color: cs.onSurfaceVariant
                                                .withOpacity(0.6)),
                                      ),
                                      const SizedBox(height: 16),
                                      SizedBox(
                                        width: double.infinity,
                                        child: FilledButton(
                                          onPressed: () =>
                                              Navigator.pop(ctx),
                                          child: const Text('Got it'),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }
                          : null,
                      icon: const Icon(Icons.lightbulb_outline_rounded),
                    ),
                    const SizedBox(width: 4),
                    // ── Send ──
                    FilledButton(
                      onPressed: (_waitingForUser && !_evaluating)
                          ? _submit
                          : null,
                      style: FilledButton.styleFrom(
                        shape: const CircleBorder(),
                        padding: const EdgeInsets.all(14),
                      ),
                      child: const Icon(Icons.send_rounded, size: 20),
                    ),
                  ],
                ),
              ),
            ),
          if (_finished)
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _restart,
                  icon: const Icon(Icons.replay_rounded),
                  label: const Text('Practice Again'),
                  style: OutlinedButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ── Message Bubble ────────────────────────────────────────────────────────
class _MessageBubble extends StatelessWidget {
  final ChatMessage message;
  final ColorScheme cs;
  const _MessageBubble({required this.message, required this.cs});

  @override
  Widget build(BuildContext context) {
    // ── Arabic translation hint bubble ──
    if (message.isTranslationHint) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.amber.withOpacity(0.12),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.amber.withOpacity(0.5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Label row (always LTR) ──
              Row(
                children: [
                  Icon(Icons.translate_rounded,
                      size: 14, color: Colors.amber.shade700),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'ما يجب أن تقوله — now say it in the lesson language:',
                      style: TextStyle(
                          fontSize: 11,
                          color: Colors.amber.shade800,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // ── Arabic text — RTL + long-press to save ──
              Directionality(
                textDirection: TextDirection.rtl,
                child: TappableWordText(
                  text: message.text,
                  style: TextStyle(
                      color: cs.onSurface,
                      fontSize: 17,
                      height: 1.5,
                      fontWeight: FontWeight.w500),
                  textDirection: TextDirection.rtl,
                  alignment: WrapAlignment.start,
                ),
              ),
            ],
          ),
        ),
      );
    }

    // ── Coaching / feedback bubble ──
    if (message.isCoaching) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: cs.secondaryContainer.withOpacity(0.6),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cs.secondary.withOpacity(0.3)),
          ),
          child: TappableWordText(
            text: message.text,
            style: TextStyle(
                color: cs.onSecondaryContainer,
                fontSize: 13,
                fontStyle: FontStyle.italic,
                height: 1.5),
          ),
        ),
      );
    }

    // ── Normal chat bubbles ──
    final isUser = message.isUser;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isUser) ...[
            CircleAvatar(
              radius: 16,
              backgroundColor: cs.tertiaryContainer,
              child: Text('B',
                  style: TextStyle(
                      color: cs.onTertiaryContainer,
                      fontSize: 12,
                      fontWeight: FontWeight.bold)),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Column(
              crossAxisAlignment:
                  isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: isUser ? cs.primary : cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.only(
                      topLeft: const Radius.circular(18),
                      topRight: const Radius.circular(18),
                      bottomLeft: Radius.circular(isUser ? 18 : 4),
                      bottomRight: Radius.circular(isUser ? 4 : 18),
                    ),
                  ),
                  child: isUser
                      ? Text(message.text,
                          style: TextStyle(
                              color: cs.onPrimary,
                              fontSize: 15,
                              height: 1.4))
                      : TappableWordText(
                          text: message.text,
                          style: TextStyle(
                              color: cs.onSurface,
                              fontSize: 15,
                              height: 1.4),
                        ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${message.time.hour.toString().padLeft(2, '0')}:${message.time.minute.toString().padLeft(2, '0')}',
                  style: TextStyle(
                      fontSize: 10,
                      color: cs.onSurfaceVariant.withOpacity(0.6)),
                ),
              ],
            ),
          ),
          if (isUser) ...[
            const SizedBox(width: 8),
            CircleAvatar(
              radius: 16,
              backgroundColor: cs.primaryContainer,
              child: Text('A',
                  style: TextStyle(
                      color: cs.onPrimaryContainer,
                      fontSize: 12,
                      fontWeight: FontWeight.bold)),
            ),
          ],
        ],
      ),
    );
  }
}
// ── Typing Indicator ──────────────────────────────────────────────────────
class _TypingBubble extends StatelessWidget {
  final ColorScheme cs;
  final String label;
  const _TypingBubble({required this.cs, this.label = ''});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: cs.tertiaryContainer,
            child: Text('B',
                style: TextStyle(
                    color: cs.onTertiaryContainer,
                    fontSize: 12,
                    fontWeight: FontWeight.bold)),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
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
                      style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant)),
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
        vsync: this,
        duration: const Duration(milliseconds: 600));
    _anim = Tween(begin: 0.3, end: 1.0).animate(
        CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
    Future.delayed(Duration(milliseconds: widget.delay), () {
      if (mounted) _ctrl.repeat(reverse: true);
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _anim,
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color:
              Theme.of(context).colorScheme.onSurfaceVariant,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

// ── Role Badge ────────────────────────────────────────────────────────────
class _RoleBadge extends StatelessWidget {
  final String label, role;
  final Color color;
  const _RoleBadge(
      {required this.label,
      required this.role,
      required this.color});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircleAvatar(
          radius: 10,
          backgroundColor: color.withOpacity(0.2),
          child: Text(role,
              style: TextStyle(
                  color: color,
                  fontSize: 10,
                  fontWeight: FontWeight.bold)),
        ),
        const SizedBox(width: 4),
        Text(label,
            style: TextStyle(
                fontSize: 12,
                color: color,
                fontWeight: FontWeight.w500)),
      ],
    );
  }
}